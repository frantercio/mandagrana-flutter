import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart' as conv;
import 'package:dostr_secp256k1/dostr_secp256k1.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mandagrana_flutter/services/cashu_service.dart';

void main() {
  group('CashuService pure-Dart BDHKE & token codec', () {
    test('splitAmount decomposes integers into powers of two', () {
      expect(CashuService.splitAmount(13), [1, 4, 8]);
      expect(CashuService.splitAmount(1), [1]);
      expect(CashuService.splitAmount(0), isEmpty);
    });

    test('BDHKE blind -> mint sign -> unblind verifies against Y*k', () {
      // Chave privada de teste do mint: k = 7
      final mintPriv = BigInt.from(7);
      final mintPub = Secp256k1Point.generator * mintPriv;
      final mintPubHex = conv.hex.encode(mintPub.toSec1(compressed: true));

      const secret = 'test-secret-mandagrana-001';
      final r = BigInt.from(123456789);
      final blinded = CashuService.blindMessage(secret, r: r);

      // Mint assina: C_ = B_ * k
      final bPoint = Secp256k1Point.fromSec1(
        Uint8List.fromList(conv.hex.decode(blinded.blindedMessageHex)),
      )!;
      final cBlindHex = conv.hex.encode((bPoint * mintPriv).toSec1(compressed: true));

      final unblindedHex = CashuService.unblindSignature(
        cBlindHex: cBlindHex,
        mintPubkeyHex: mintPubHex,
        r: blinded.r,
      );

      // Verifica: C == hash_to_curve(secret) * k
      final y = CashuService.hashToCurve(secret);
      final expectedHex = conv.hex.encode((y * mintPriv).toSec1(compressed: true));
      expect(unblindedHex, expectedHex);
    });

    test('encodes and decodes cashuB (v4 CBOR) and cashuA (v3 JSON) tokens', () {
      const mintUrl = 'https://mint.example.com';
      final cBytes = Secp256k1Point.generator.toSec1(compressed: true);
      final cHex = conv.hex.encode(cBytes);
      const keysetId = '009a1f293253e41e';

      final proofs = [
        {'id': keysetId, 'amount': 8, 'secret': 'sec-a', 'C': cHex},
        {'id': keysetId, 'amount': 4, 'secret': 'sec-b', 'C': cHex},
      ];

      final v4 = CashuService.encodeTokenV4(
        mintUrl: mintUrl,
        proofs: proofs,
        unit: 'sat',
        memo: 'Almoço',
      );
      expect(v4.startsWith('cashuB'), isTrue);

      final decodedV4 = CashuService.decodeToken(v4);
      expect(decodedV4.mintUrl, mintUrl);
      expect(decodedV4.unit, 'sat');
      expect(decodedV4.memo, 'Almoço');
      expect(decodedV4.proofs.length, 2);
      expect(CashuService.sumProofs(decodedV4.proofs), 12);

      // Cashu v3 JSON token
      final v3Payload = jsonEncode({
        'unit': 'sat',
        'memo': 'Teste v3',
        'token': [
          {'mint': mintUrl, 'proofs': proofs},
        ],
      });
      final v3 =
          'cashuA${base64UrlEncode(utf8.encode(v3Payload)).replaceAll('=', '')}';
      final decodedV3 = CashuService.decodeToken(v3);
      expect(decodedV3.mintUrl, mintUrl);
      expect(decodedV3.memo, 'Teste v3');
      expect(CashuService.sumProofs(decodedV3.proofs), 12);
    });
  });
}
