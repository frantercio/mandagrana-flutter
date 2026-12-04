import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart' as conv;
import 'package:dostr_secp256k1/dostr_secp256k1.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mandagrana_flutter/services/cashu_service.dart';
import 'package:mandagrana_flutter/services/vault_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryVault extends VaultService {
  String? _sk;
  final Map<String, List<Map<String, dynamic>>> _proofs = {};

  @override
  Future<void> initAndUnlock() async {}

  @override
  String? getSkHex() => _sk;

  @override
  Future<void> setSkHex(String? skHex) async {
    _sk = skHex;
  }

  @override
  List<Map<String, dynamic>> getProofs(String mintUrl) =>
      (_proofs[mintUrl] ?? const []).map((e) => Map<String, dynamic>.from(e)).toList();

  @override
  Future<void> setProofs(String mintUrl, List<Map<String, dynamic>> proofs) async {
    _proofs[mintUrl] = proofs.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  @override
  Map<String, List<Map<String, dynamic>>> getAllProofsMap() =>
      Map.unmodifiable(_proofs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CashuService end-to-end mocked HTTP flows', () {
    test('deposit -> credit -> prepare transfer -> claim token roundtrip', () async {
      SharedPreferences.setMockInitialValues({});
      const keysetId = '009a1f293253e41e';

      // Mint de teste com chave privada k = 11 para cada denominação
      final mintPriv = BigInt.from(11);
      final mintPubHex =
          conv.hex.encode((Secp256k1Point.generator * mintPriv).toSec1(compressed: true));
      final keysMap = <String, String>{
        for (final amt in [1, 2, 4, 8, 16, 32, 64]) '$amt': mintPubHex,
      };

      List<Map<String, dynamic>> signOutputs(List<dynamic> outputs) {
        return outputs.map((o) {
          final map = o as Map<String, dynamic>;
          final bPoint = Secp256k1Point.fromSec1(
            Uint8List.fromList(conv.hex.decode(map['B_'].toString())),
          )!;
          final cBlind = conv.hex.encode((bPoint * mintPriv).toSec1(compressed: true));
          return {
            'id': map['id'],
            'amount': map['amount'],
            'C_': cBlind,
          };
        }).toList();
      }

      var quotePaid = true;
      final mockClient = MockClient((req) async {
        final path = req.url.path;
        if (path.endsWith('/v1/keys')) {
          return http.Response(
            jsonEncode({
              'keysets': [
                {'id': keysetId, 'unit': 'sat', 'keys': keysMap},
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/v1/keysets')) {
          return http.Response(
            jsonEncode({
              'keysets': [
                {'id': keysetId, 'unit': 'sat', 'active': true},
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/v1/mint/quote/bolt11')) {
          return http.Response(
            jsonEncode({
              'quote': 'q-test-1',
              'request': 'lnbc100n1p0mockinvoice',
              'state': 'UNPAID',
              'expiry': 9999999999,
            }),
            200,
          );
        }
        if (path.contains('/v1/mint/quote/bolt11/')) {
          return http.Response(
            jsonEncode({'state': quotePaid ? 'PAID' : 'UNPAID', 'paid': quotePaid}),
            200,
          );
        }
        if (path.endsWith('/v1/mint/bolt11')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final sigs = signOutputs(body['outputs'] as List<dynamic>);
          quotePaid = false;
          return http.Response(jsonEncode({'signatures': sigs}), 200);
        }
        if (path.endsWith('/v1/swap')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final sigs = signOutputs(body['outputs'] as List<dynamic>);
          return http.Response(jsonEncode({'signatures': sigs}), 200);
        }
        return http.Response('Not found', 404);
      });

      final vault = _InMemoryVault();
      final cashu = CashuService(vault: vault, client: mockClient);

      // 1. Criar ordem de depósito e creditar
      final dep = await cashu.createDepositOrder(amountUnits: 20, amountBrl: 10.0);
      expect(dep.quoteId, 'q-test-1');

      final credited = await cashu.checkAndCreditDeposit(dep);
      expect(credited.status, 'paid');
      expect(credited.unitsCredited, 20);
      expect(await cashu.getTotalBalanceUnits(), 20);

      // 2. Preparar transferência de 7 unidades (fica com 13 de troco)
      final prep = await cashu.prepareTransferToken(
        amountUnits: 7,
        recipientName: 'Carlos',
        memo: 'Café',
      );
      expect(prep.units, 7);
      expect(prep.token.startsWith('cashuB'), isTrue);
      expect(await cashu.getTotalBalanceUnits(), 13);

      // 3. Resgatar o token de volta (ex: destinatário ou estorno)
      final claimed = await cashu.claimDigitalMoney(prep.token);
      expect(claimed.units, 7);
      expect(await cashu.getTotalBalanceUnits(), 20);
    });
  });
}
