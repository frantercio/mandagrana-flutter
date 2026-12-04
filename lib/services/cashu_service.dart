import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cbor/cbor.dart';
import 'package:convert/convert.dart' as conv;
import 'package:crypto/crypto.dart';
import 'package:dostr_secp256k1/dostr_secp256k1.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/app_models.dart';
import 'currency_service.dart';
import 'lnurl_service.dart';
import 'vault_service.dart';

class MintKeysetInfo {
  final String id;
  final String unit;
  final bool active;
  final Map<int, String> keys; // amount -> compressed pubkey hex

  const MintKeysetInfo({
    required this.id,
    required this.unit,
    required this.active,
    required this.keys,
  });
}

class DecodedCashuToken {
  final String mintUrl;
  final String unit;
  final String memo;
  final List<Map<String, dynamic>> proofs;

  const DecodedCashuToken({
    required this.mintUrl,
    required this.unit,
    required this.memo,
    required this.proofs,
  });
}

class _BlindedOutputItem {
  final String keysetId;
  final int amount;
  final String blindedMessageHex;
  final String secret;
  final BigInt r;

  const _BlindedOutputItem({
    required this.keysetId,
    required this.amount,
    required this.blindedMessageHex,
    required this.secret,
    required this.r,
  });

  Map<String, dynamic> toJson() => {
        'amount': amount,
        'id': keysetId,
        'B_': blindedMessageHex,
      };
}

class CashuService {
  static const String primaryMint = 'https://mint.minibits.cash/Bitcoin';
  static const String _hashToCurveDomain = 'Secp256k1_HashToCurve_Cashu_';

  static const String _trustedMintsKey = 'mandagrana.v1.trustedMints';
  static const String _preferredMintKey = 'mandagrana.v1.preferredMint';
  static const String _pendingDepositsKey = 'mandagrana.v1.pendingDeposits';
  static const String _pendingOutboundKey = 'mandagrana.v1.pendingOutbound';
  static const String _pendingPixWithdrawalsKey = 'mandagrana.v1.pendingPixWithdrawals';

  static final Random _random = Random.secure();
  static const Uuid _uuid = Uuid();

  final VaultService vault;
  final http.Client _client;
  final Map<String, List<MintKeysetInfo>> _keysetsCache = {};
  Future<void> _lockChain = Future.value();

  CashuService({required this.vault, http.Client? client})
      : _client = client ?? http.Client();

  static String normalizeMintUrl(String raw) =>
      raw.trim().replaceAll(RegExp(r'/+$'), '');

  Future<T> _withWalletLock<T>(Future<T> Function() fn) {
    final completer = Completer<T>();
    _lockChain = _lockChain.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  // ---- Pure-Dart BDHKE & NUT-00 Helpers ----

  static Uint8List _randomBytes(int len) =>
      Uint8List.fromList(List<int>.generate(len, (_) => _random.nextInt(256)));

  static String _randomSecretHex() => conv.hex.encode(_randomBytes(32));

  static BigInt _randomScalar() {
    while (true) {
      final scalar = BigInt.parse(conv.hex.encode(_randomBytes(32)), radix: 16);
      if (scalar > BigInt.zero && scalar < secp256k1Order) return scalar;
    }
  }

  static Secp256k1Point hashToCurve(String secret) {
    final msgHash = sha256.convert([
      ...utf8.encode(_hashToCurveDomain),
      ...utf8.encode(secret),
    ]).bytes;

    for (var counter = 0; counter < 65536; counter++) {
      final counterBytes = Uint8List(4)
        ..buffer.asByteData().setUint32(0, counter, Endian.little);
      final x = sha256.convert([...msgHash, ...counterBytes]).bytes;
      final point = Secp256k1Point.fromSec1([2, ...x]);
      if (point != null) return point;
    }
    throw Exception('Falha criptográfica ao gerar ponto Cashu.');
  }

  static String _pointToHex(Secp256k1Point p) =>
      conv.hex.encode(p.toSec1(compressed: true));

  static Secp256k1Point _pointFromHex(String hexStr) {
    final bytes = Uint8List.fromList(conv.hex.decode(hexStr));
    final pt = Secp256k1Point.fromSec1(bytes);
    if (pt == null) {
      throw FormatException('Ponto secp256k1 inválido: $hexStr');
    }
    return pt;
  }

  static ({String blindedMessageHex, BigInt r}) blindMessage(
    String secret, {
    BigInt? r,
  }) {
    final y = hashToCurve(secret);
    final scalar = r ?? _randomScalar();
    final b = y + Secp256k1Point.generator * scalar;
    if (b.isInfinity) {
      throw Exception('Falha ao cegar mensagem.');
    }
    return (blindedMessageHex: _pointToHex(b), r: scalar);
  }

  static String unblindSignature({
    required String cBlindHex,
    required String mintPubkeyHex,
    required BigInt r,
  }) {
    final cBlind = _pointFromHex(cBlindHex);
    final k = _pointFromHex(mintPubkeyHex);
    final c = cBlind - (k * r);
    if (c.isInfinity) {
      throw Exception('Falha ao descegar assinatura do servidor.');
    }
    return _pointToHex(c);
  }

  static List<int> splitAmount(int value) {
    final out = <int>[];
    var v = value;
    for (var i = 0; v > 0; i++, v >>= 1) {
      if ((v & 1) == 1) out.add(1 << i);
    }
    return out;
  }

  static int calculateBlankOutputsCount(int feeReserveSat) {
    if (feeReserveSat <= 0) return 0;
    return max((log(feeReserveSat) / ln2).ceil(), 1);
  }

  static int sumProofs(List<Map<String, dynamic>> proofs) {
    var sum = 0;
    for (final p in proofs) {
      sum += (p['amount'] as num?)?.toInt() ?? 0;
    }
    return sum;
  }

  static String _base64UrlNoPad(Uint8List bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  static Uint8List _decodeBase64Url(String raw) {
    var norm = raw.replaceAll('-', '+').replaceAll('_', '/');
    while (norm.length % 4 != 0) {
      norm += '=';
    }
    return Uint8List.fromList(base64Decode(norm));
  }

  static String encodeTokenV4({
    required String mintUrl,
    required List<Map<String, dynamic>> proofs,
    String unit = 'sat',
    String? memo,
  }) {
    final byKeyset = <String, List<Map<String, dynamic>>>{};
    for (final p in proofs) {
      final kid = p['id'].toString();
      byKeyset.putIfAbsent(kid, () => []).add(p);
    }

    final tokenList = CborList([
      for (final entry in byKeyset.entries)
        CborMap({
          CborString('i'): CborBytes(conv.hex.decode(entry.key)),
          CborString('p'): CborList([
            for (final p in entry.value)
              CborMap({
                CborString('a'): CborInt(BigInt.from((p['amount'] as num).toInt())),
                CborString('s'): CborString(p['secret'].toString()),
                CborString('c'): CborBytes(conv.hex.decode(p['C'].toString())),
              }),
          ]),
        }),
    ]);

    final root = CborMap({
      CborString('m'): CborString(mintUrl),
      CborString('u'): CborString(unit),
      if (memo != null && memo.isNotEmpty) CborString('d'): CborString(memo),
      CborString('t'): tokenList,
    });

    final encoded = Uint8List.fromList(cbor.encode(root));
    return 'cashuB${_base64UrlNoPad(encoded)}';
  }

  static DecodedCashuToken decodeToken(String rawToken) {
    final clean = rawToken.trim();
    if (clean.startsWith('cashuB')) {
      final bytes = _decodeBase64Url(clean.substring(6));
      final val = cbor.decode(bytes);
      if (val is! CborMap) {
        throw Exception('Código de dinheiro digital inválido.');
      }
      String readStringKey(CborMap m, String key) {
        final v = m[CborString(key)];
        if (v is CborString) return v.toString();
        return v?.toString() ?? '';
      }

      String readHexKey(CborMap m, String key) {
        final v = m[CborString(key)];
        if (v is CborBytes) return conv.hex.encode(v.bytes).toLowerCase();
        if (v is CborString) return v.toString().toLowerCase();
        return '';
      }

      final mint = readStringKey(val, 'm');
      final unit = readStringKey(val, 'u');
      final memo = readStringKey(val, 'd');
      final tVal = val[CborString('t')];
      if (mint.isEmpty || tVal is! CborList) {
        throw Exception('Código de dinheiro digital incompleto.');
      }

      final proofs = <Map<String, dynamic>>[];
      for (final item in tVal) {
        if (item is! CborMap) continue;
        final keysetId = readHexKey(item, 'i');
        final pList = item[CborString('p')];
        if (pList is! CborList) continue;
        for (final pVal in pList) {
          if (pVal is! CborMap) continue;
          final aVal = pVal[CborString('a')];
          final amount = aVal is CborInt
              ? aVal.toInt()
              : int.tryParse(aVal?.toString() ?? '') ?? 0;
          final secret = readStringKey(pVal, 's');
          final cHex = readHexKey(pVal, 'c');
          if (amount > 0 && secret.isNotEmpty && cHex.isNotEmpty) {
            proofs.add({
              'id': keysetId,
              'amount': amount,
              'secret': secret,
              'C': cHex,
            });
          }
        }
      }

      return DecodedCashuToken(
        mintUrl: mint,
        unit: unit.isEmpty ? 'sat' : unit,
        memo: memo,
        proofs: proofs,
      );
    }

    if (clean.startsWith('cashuA')) {
      final bytes = _decodeBase64Url(clean.substring(6));
      final jsonMap = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final unit = (jsonMap['unit'] as String?) ?? 'sat';
      final memo = (jsonMap['memo'] as String?) ?? '';
      final entries = jsonMap['token'] as List<dynamic>? ?? const [];
      if (entries.isEmpty) {
        throw Exception('Código de dinheiro digital vazio.');
      }
      final first = Map<String, dynamic>.from(entries.first as Map);
      final mint = (first['mint'] as String?) ?? '';
      final rawProofs = first['proofs'] as List<dynamic>? ?? const [];
      final proofs = rawProofs
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      return DecodedCashuToken(
        mintUrl: mint,
        unit: unit,
        memo: memo,
        proofs: proofs,
      );
    }

    throw Exception('Formato do código recebido não é compatível.');
  }

  // ---- Trusted Mint Configuration ----

  Future<List<String>> getTrustedMints() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_trustedMintsKey);
    final set = <String>{normalizeMintUrl(primaryMint)};
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final item in list) {
          if (item is String && item.trim().isNotEmpty) {
            try {
              LnurlService.assertSafeHttpsUrl(item);
              set.add(normalizeMintUrl(item));
            } catch (_) {
              // ignore invalid
            }
          }
        }
      } catch (_) {
        // ignore
      }
    }
    return set.toList();
  }

  Future<String> getPreferredMint() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_preferredMintKey) ?? '';
    final list = await getTrustedMints();
    if (saved.isNotEmpty) {
      final norm = normalizeMintUrl(saved);
      if (list.contains(norm)) return norm;
    }
    return list.first;
  }

  Future<String> setPreferredMint(String mintUrl) async {
    final norm = normalizeMintUrl(mintUrl);
    final trusted = await getTrustedMints();
    if (!trusted.contains(norm)) {
      throw Exception('Servidor não está na sua lista de servidores confiáveis.');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_preferredMintKey, norm);
    return norm;
  }

  Future<List<String>> addTrustedMint(String rawUrl) async {
    final safe = LnurlService.assertSafeHttpsUrl(rawUrl.trim());
    final norm = normalizeMintUrl(safe.toString());
    final current = await getTrustedMints();
    if (current.contains(norm)) return current;

    try {
      await fetchKeysets(norm, forceRefresh: true);
    } catch (_) {
      throw Exception('Não foi possível conectar ou validar este servidor de custódia.');
    }

    final next = [...current, norm];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_trustedMintsKey, jsonEncode(next));
    return next;
  }

  Future<List<String>> removeTrustedMint(String mintUrl) async {
    final norm = normalizeMintUrl(mintUrl);
    if (norm == normalizeMintUrl(primaryMint)) {
      throw Exception('O servidor principal padrão não pode ser removido.');
    }
    if (sumProofs(vault.getProofs(norm)) > 0) {
      throw Exception('Transfira ou gaste o saldo deste servidor antes de removê-lo.');
    }
    final next = (await getTrustedMints()).where((m) => m != norm).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_trustedMintsKey, jsonEncode(next));
    if (await getPreferredMint() == norm) {
      await prefs.setString(_preferredMintKey, normalizeMintUrl(primaryMint));
    }
    return next;
  }

  Future<bool> isTrustedMint(String mintUrl) async {
    final norm = normalizeMintUrl(mintUrl);
    return (await getTrustedMints()).contains(norm);
  }

  Future<int> getTotalBalanceUnits() async {
    final mints = await getTrustedMints();
    var total = 0;
    for (final m in mints) {
      total += sumProofs(vault.getProofs(m));
    }
    return total;
  }

  Future<List<MintBalanceInfo>> getBalancesByMint() async {
    final mints = await getTrustedMints();
    final preferred = await getPreferredMint();
    final primary = normalizeMintUrl(primaryMint);
    return mints
        .map(
          (m) => MintBalanceInfo(
            mintUrl: m,
            units: sumProofs(vault.getProofs(m)),
            isPreferred: m == preferred,
            isDefault: m == primary,
          ),
        )
        .toList();
  }

  // ---- Mint HTTP API ----

  Future<List<MintKeysetInfo>> fetchKeysets(
    String mintUrl, {
    bool forceRefresh = false,
  }) async {
    final norm = normalizeMintUrl(mintUrl);
    if (!forceRefresh && _keysetsCache.containsKey(norm)) {
      return _keysetsCache[norm]!;
    }

    final keysRes = await _client
        .get(Uri.parse('$norm/v1/keys'))
        .timeout(const Duration(seconds: 10));
    if (keysRes.statusCode != 200) {
      throw Exception('Servidor de custódia indisponível (${keysRes.statusCode}).');
    }
    final keysBody = jsonDecode(keysRes.body) as Map<String, dynamic>;
    final rawKeysets = keysBody['keysets'] as List<dynamic>? ?? const [];

    final activeMap = <String, bool>{};
    try {
      final ksRes = await _client
          .get(Uri.parse('$norm/v1/keysets'))
          .timeout(const Duration(seconds: 10));
      if (ksRes.statusCode == 200) {
        final ksBody = jsonDecode(ksRes.body) as Map<String, dynamic>;
        for (final item in (ksBody['keysets'] as List<dynamic>? ?? const [])) {
          if (item is Map) {
            final id = item['id']?.toString() ?? '';
            activeMap[id] = item['active'] != false;
          }
        }
      }
    } catch (_) {
      // fallback assume active
    }

    final parsed = <MintKeysetInfo>[];
    for (final ks in rawKeysets) {
      if (ks is! Map) continue;
      final id = ks['id']?.toString() ?? '';
      final unit = ks['unit']?.toString() ?? 'sat';
      final rawMap = ks['keys'] as Map? ?? {};
      final keyMap = <int, String>{};
      for (final e in rawMap.entries) {
        final amt = int.tryParse(e.key.toString());
        if (amt != null && e.value != null) {
          keyMap[amt] = e.value.toString();
        }
      }
      if (id.isNotEmpty && keyMap.isNotEmpty) {
        parsed.add(
          MintKeysetInfo(
            id: id,
            unit: unit,
            active: activeMap[id] ?? true,
            keys: keyMap,
          ),
        );
      }
    }

    final satActive = parsed.where((k) => k.unit == 'sat').toList();
    if (satActive.isEmpty) {
      throw Exception('Servidor não possui chaves em unidade compatível.');
    }
    _keysetsCache[norm] = parsed;
    return parsed;
  }

  Future<MintKeysetInfo> _getActiveSatKeyset(String mintUrl) async {
    final all = await fetchKeysets(mintUrl);
    return all.firstWhere(
      (k) => k.unit == 'sat' && k.active,
      orElse: () => all.firstWhere((k) => k.unit == 'sat'),
    );
  }

  List<_BlindedOutputItem> _buildBlindedOutputs(
    MintKeysetInfo keyset,
    List<int> amounts,
  ) {
    final out = <_BlindedOutputItem>[];
    for (final amt in amounts) {
      final secret = _randomSecretHex();
      final blinded = blindMessage(secret);
      out.add(
        _BlindedOutputItem(
          keysetId: keyset.id,
          amount: amt,
          blindedMessageHex: blinded.blindedMessageHex,
          secret: secret,
          r: blinded.r,
        ),
      );
    }
    return out;
  }

  List<Map<String, dynamic>> _unblindList({
    required List<dynamic> rawSigs,
    required List<_BlindedOutputItem> outputs,
    required List<MintKeysetInfo> keysets,
  }) {
    final proofs = <Map<String, dynamic>>[];
    for (var i = 0; i < rawSigs.length && i < outputs.length; i++) {
      final sigMap = Map<String, dynamic>.from(rawSigs[i] as Map);
      final amt = (sigMap['amount'] as num).toInt();
      final sigId = (sigMap['id'] as String?) ?? outputs[i].keysetId;
      final cBlind = sigMap['C_'].toString();
      final ks = keysets.firstWhere(
        (k) => k.id == sigId,
        orElse: () => keysets.first,
      );
      final mintPub = ks.keys[amt];
      if (mintPub == null) {
        throw Exception('Chave pública do servidor não encontrada para $amt.');
      }
      final c = unblindSignature(
        cBlindHex: cBlind,
        mintPubkeyHex: mintPub,
        r: outputs[i].r,
      );
      proofs.add({
        'id': sigId,
        'amount': amt,
        'secret': outputs[i].secret,
        'C': c,
      });
    }
    return proofs;
  }

  Future<List<Map<String, dynamic>>> _swapProofs({
    required String mintUrl,
    required List<Map<String, dynamic>> inputs,
    required List<int> targetAmounts,
  }) async {
    final norm = normalizeMintUrl(mintUrl);
    final keysets = await fetchKeysets(norm);
    final activeKs = await _getActiveSatKeyset(norm);
    final outputs = _buildBlindedOutputs(activeKs, targetAmounts);

    final res = await _client
        .post(
          Uri.parse('$norm/v1/swap'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'inputs': inputs,
            'outputs': outputs.map((o) => o.toJson()).toList(),
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (res.statusCode != 200) {
      String detail = res.body;
      try {
        final errJson = jsonDecode(res.body) as Map;
        detail = errJson['detail']?.toString() ?? detail;
      } catch (_) {}
      throw Exception('Operação recusada pelo servidor ($detail).');
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final sigs = body['signatures'] as List<dynamic>? ?? const [];
    return _unblindList(rawSigs: sigs, outputs: outputs, keysets: keysets);
  }

  ({List<Map<String, dynamic>> chosen, List<Map<String, dynamic>> remaining})
      _selectProofs(List<Map<String, dynamic>> allProofs, int targetUnits) {
    final sorted = List<Map<String, dynamic>>.from(allProofs)
      ..sort((a, b) =>
          ((b['amount'] as num).toInt()).compareTo((a['amount'] as num).toInt()));

    final chosen = <Map<String, dynamic>>[];
    final remaining = <Map<String, dynamic>>[];
    var acc = 0;

    for (final p in sorted) {
      if (acc < targetUnits) {
        chosen.add(p);
        acc += (p['amount'] as num).toInt();
      } else {
        remaining.add(p);
      }
    }

    if (acc < targetUnits) {
      throw Exception('Saldo insuficiente para este valor.');
    }
    return (chosen: chosen, remaining: remaining);
  }

  // ---- Pending Storage Helpers ----

  Future<List<PendingDeposit>> getPendingDeposits() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingDepositsKey);
    if (raw == null) return const [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .whereType<Map>()
          .map((e) => PendingDeposit.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _savePendingDeposits(List<PendingDeposit> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingDepositsKey,
      jsonEncode(list.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> removePendingDeposit(String quoteId) async {
    final next =
        (await getPendingDeposits()).where((d) => d.quoteId != quoteId).toList();
    await _savePendingDeposits(next);
  }

  Future<List<PendingOutboundTransfer>> getPendingOutbound() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingOutboundKey);
    if (raw == null) return const [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .whereType<Map>()
          .map((e) => PendingOutboundTransfer.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _savePendingOutboundItem(PendingOutboundTransfer item) async {
    final prev =
        (await getPendingOutbound()).where((x) => x.id != item.id).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingOutboundKey,
      jsonEncode([item.toJson(), ...prev.map((e) => e.toJson())]),
    );
  }

  Future<void> clearPendingOutboundItem(String id) async {
    final next = (await getPendingOutbound()).where((x) => x.id != id).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingOutboundKey,
      jsonEncode(next.map((e) => e.toJson()).toList()),
    );
  }

  Future<List<PendingPixWithdrawal>> getPendingPixWithdrawals() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingPixWithdrawalsKey);
    if (raw == null) return const [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .whereType<Map>()
          .map((e) => PendingPixWithdrawal.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> savePendingPixWithdrawal(PendingPixWithdrawal item) async {
    final prev = (await getPendingPixWithdrawals())
        .where((x) => x.requestId != item.requestId)
        .toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingPixWithdrawalsKey,
      jsonEncode([item.toJson(), ...prev.map((e) => e.toJson())]),
    );
  }

  Future<void> removePendingPixWithdrawal(String requestId) async {
    final next = (await getPendingPixWithdrawals())
        .where((x) => x.requestId != requestId)
        .toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingPixWithdrawalsKey,
      jsonEncode(next.map((e) => e.toJson()).toList()),
    );
  }

  // ---- Deposit / Mint ----

  Future<PendingDeposit> createDepositOrder({
    required int amountUnits,
    required double amountBrl,
    String? memo,
  }) async {
    if (amountUnits <= 0) {
      throw Exception('Digite um valor maior que zero para depositar.');
    }
    final preferred = await getPreferredMint();
    final all = await getTrustedMints();
    final candidates = [preferred, ...all.where((m) => m != preferred)];

    String? chosenMint;
    Map<String, dynamic>? quoteData;

    for (final mintUrl in candidates) {
      try {
        await fetchKeysets(mintUrl);
        final res = await _client
            .post(
              Uri.parse('$mintUrl/v1/mint/quote/bolt11'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'amount': amountUnits,
                'unit': 'sat',
                if (memo != null && memo.isNotEmpty) 'description': memo,
              }),
            )
            .timeout(const Duration(seconds: 12));
        if (res.statusCode == 200) {
          quoteData = jsonDecode(res.body) as Map<String, dynamic>;
          chosenMint = mintUrl;
          break;
        }
      } catch (_) {
        // try next backup mint
      }
    }

    if (chosenMint == null || quoteData == null) {
      throw Exception('Serviço de depósito temporariamente indisponível. Tente em instantes.');
    }

    final pending = PendingDeposit(
      quoteId: quoteData['quote'].toString(),
      mintUrl: chosenMint,
      paymentCode: quoteData['request'].toString(),
      amountUnits: amountUnits,
      amountBrl: amountBrl,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      expiresAt: (quoteData['expiry'] as num?)?.toInt(),
    );
    final prev = (await getPendingDeposits())
        .where((d) => d.quoteId != pending.quoteId)
        .toList();
    await _savePendingDeposits([pending, ...prev]);
    return pending;
  }

  Future<({String status, int unitsCredited})> checkAndCreditDeposit(
    PendingDeposit deposit,
  ) async {
    if (!await isTrustedMint(deposit.mintUrl)) {
      await removePendingDeposit(deposit.quoteId);
      throw Exception('Depósito de servidor não confiável foi cancelado por segurança.');
    }

    final norm = normalizeMintUrl(deposit.mintUrl);
    final statusRes = await _client
        .get(Uri.parse('$norm/v1/mint/quote/bolt11/${deposit.quoteId}'))
        .timeout(const Duration(seconds: 10));
    if (statusRes.statusCode != 200) {
      return (status: 'waiting', unitsCredited: 0);
    }

    final statusData = jsonDecode(statusRes.body) as Map<String, dynamic>;
    final state = (statusData['state']?.toString() ?? '').toUpperCase();
    final paidBool = statusData['paid'] == true;

    if (state == 'ISSUED') {
      await removePendingDeposit(deposit.quoteId);
      return (status: 'already_credited', unitsCredited: 0);
    }
    if (state != 'PAID' && !paidBool) {
      return (status: 'waiting', unitsCredited: 0);
    }

    return _withWalletLock(() async {
      final keysets = await fetchKeysets(norm);
      final activeKs = await _getActiveSatKeyset(norm);
      final amounts = splitAmount(deposit.amountUnits);
      final outputs = _buildBlindedOutputs(activeKs, amounts);

      final mintRes = await _client
          .post(
            Uri.parse('$norm/v1/mint/bolt11'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'quote': deposit.quoteId,
              'outputs': outputs.map((o) => o.toJson()).toList(),
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (mintRes.statusCode != 200) {
        // Check again if already issued concurrently
        if (mintRes.body.toLowerCase().contains('issued')) {
          await removePendingDeposit(deposit.quoteId);
          return (status: 'already_credited', unitsCredited: 0);
        }
        throw Exception('Não foi possível creditar o depósito agora.');
      }

      final mintBody = jsonDecode(mintRes.body) as Map<String, dynamic>;
      final sigs = mintBody['signatures'] as List<dynamic>? ?? const [];
      final newProofs = _unblindList(
        rawSigs: sigs,
        outputs: outputs,
        keysets: keysets,
      );

      final existing = vault.getProofs(norm);
      await vault.setProofs(norm, [...existing, ...newProofs]);
      await removePendingDeposit(deposit.quoteId);
      return (status: 'paid', unitsCredited: sumProofs(newProofs));
    });
  }

  // ---- Send / Claim ----

  Future<({String pendingId, String token, String mintUrl, int units})>
      prepareTransferToken({
    required int amountUnits,
    String? recipientPk,
    required String recipientName,
    String? memo,
  }) async {
    if (amountUnits <= 0) {
      throw Exception('Escolha um valor válido para enviar.');
    }

    return _withWalletLock(() async {
      final mints = await getTrustedMints();
      String? chosenMint;
      for (final m in mints) {
        if (sumProofs(vault.getProofs(m)) >= amountUnits) {
          chosenMint = m;
          break;
        }
      }

      if (chosenMint == null) {
        final total = await getTotalBalanceUnits();
        if (total >= amountUnits) {
          throw Exception(
            'Seu saldo está dividido entre servidores diferentes. Envie um valor menor por vez ou pague um QR externo.',
          );
        }
        throw Exception(
          'Saldo insuficiente. Você tem ${CurrencyService.formatUnitsAsBrl(total)} disponíveis no app.',
        );
      }

      final proofs = vault.getProofs(chosenMint);
      final sel = _selectProofs(proofs, amountUnits);
      final selectedSum = sumProofs(sel.chosen);
      final changeAmt = selectedSum - amountUnits;

      final sendAmounts = splitAmount(amountUnits);
      final changeAmounts = changeAmt > 0 ? splitAmount(changeAmt) : const <int>[];

      final swapped = await _swapProofs(
        mintUrl: chosenMint,
        inputs: sel.chosen,
        targetAmounts: [...sendAmounts, ...changeAmounts],
      );

      final sendProofs = swapped.sublist(0, sendAmounts.length);
      final changeProofs = swapped.sublist(sendAmounts.length);

      await vault.setProofs(chosenMint, [...sel.remaining, ...changeProofs]);

      final token = encodeTokenV4(
        mintUrl: chosenMint,
        proofs: sendProofs,
        unit: 'sat',
        memo: memo,
      );
      final units = sumProofs(sendProofs);
      final pendingId = _uuid.v4();
      await _savePendingOutboundItem(
        PendingOutboundTransfer(
          id: pendingId,
          token: token,
          amountUnits: units,
          recipientPk: recipientPk,
          recipientName: recipientName,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      return (pendingId: pendingId, token: token, mintUrl: chosenMint, units: units);
    });
  }

  Future<({int units, String mintUrl})> claimDigitalMoney(String tokenString) async {
    final clean = tokenString.trim();
    if (clean.isEmpty) throw Exception('Código vazio.');
    final decoded = decodeToken(clean);
    if (decoded.unit != 'sat') {
      throw Exception('Moeda ou unidade do código recebido não é compatível.');
    }
    final mintUrl = normalizeMintUrl(decoded.mintUrl);
    if (!await isTrustedMint(mintUrl)) {
      throw Exception(
        'Transferência bloqueada por segurança: veio de um servidor não reconhecido pelo app.',
      );
    }

    final totalIn = sumProofs(decoded.proofs);
    if (totalIn <= 0) {
      throw Exception('Código sem valor válido.');
    }

    return _withWalletLock(() async {
      final freshProofs = await _swapProofs(
        mintUrl: mintUrl,
        inputs: decoded.proofs,
        targetAmounts: splitAmount(totalIn),
      );
      final existing = vault.getProofs(mintUrl);
      await vault.setProofs(mintUrl, [...existing, ...freshProofs]);
      return (units: sumProofs(freshProofs), mintUrl: mintUrl);
    });
  }

  Future<int> recoverPendingOutboundTransfers() async {
    final items = await getPendingOutbound();
    var recoveredUnits = 0;
    for (final item in items) {
      try {
        final res = await claimDigitalMoney(item.token);
        recoveredUnits += res.units;
        await clearPendingOutboundItem(item.id);
      } catch (_) {
        if (DateTime.now().millisecondsSinceEpoch - item.createdAt > 5 * 60 * 1000) {
          await clearPendingOutboundItem(item.id);
        }
      }
    }
    return recoveredUnits;
  }

  // ---- Melt / External Payment ----

  Future<({int amountUnits, int maxFeeUnits, String mintUrl, String quoteId})>
      estimateExternalPayment(String paymentCode) async {
    final clean = paymentCode.trim().replaceFirst(RegExp(r'^lightning:', caseSensitive: false), '');
    final mints = await getTrustedMints();
    String? candidate;
    for (final m in mints) {
      if (sumProofs(vault.getProofs(m)) > 0) {
        candidate = m;
        break;
      }
    }
    candidate ??= await getPreferredMint();

    final res = await _client
        .post(
          Uri.parse('$candidate/v1/melt/quote/bolt11'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'request': clean, 'unit': 'sat'}),
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('Não foi possível calcular o valor dessa cobrança externa.');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (
      amountUnits: (data['amount'] as num).toInt(),
      maxFeeUnits: (data['fee_reserve'] as num?)?.toInt() ?? 0,
      mintUrl: candidate,
      quoteId: data['quote'].toString(),
    );
  }

  Future<({int amountUnits, int feeUnits})> payExternalPaymentCode(
    String paymentCode, {
    int? expectedUnits,
  }) async {
    final clean = paymentCode.trim().replaceFirst(RegExp(r'^lightning:', caseSensitive: false), '');

    return _withWalletLock(() async {
      final mints = (await getTrustedMints())
          .where((m) => sumProofs(vault.getProofs(m)) > 0)
          .toList();
      if (mints.isEmpty) {
        throw Exception('Seu saldo no app está zerado. Deposite antes de pagar.');
      }

      Object? lastErr;
      for (final mintUrl in mints) {
        try {
          return await _meltBolt11OnMint(
            mintUrl: mintUrl,
            bolt11: clean,
            expectedUnits: expectedUnits,
          );
        } catch (err) {
          lastErr = err;
        }
      }

      if (lastErr is Exception) throw lastErr;
      throw Exception('Não foi possível concluir o pagamento.');
    });
  }

  /// Executa melt Bolt11 em um servidor específico com isolamento de inputs e recuperação segura.
  Future<({int amountUnits, int feeUnits})> _meltBolt11OnMint({
    required String mintUrl,
    required String bolt11,
    int? expectedUnits,
  }) async {
    final allProofs = vault.getProofs(mintUrl);
    final available = sumProofs(allProofs);
    final quoteRes = await _client
        .post(
          Uri.parse('$mintUrl/v1/melt/quote/bolt11'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'request': bolt11, 'unit': 'sat'}),
        )
        .timeout(const Duration(seconds: 12));
    if (quoteRes.statusCode != 200) {
      throw Exception('Cobrança externa não aceita pelo servidor.');
    }
    final quote = jsonDecode(quoteRes.body) as Map<String, dynamic>;
    final quoteAmount = (quote['amount'] as num).toInt();
    final feeReserve = (quote['fee_reserve'] as num?)?.toInt() ?? 0;
    final quoteId = quote['quote'].toString();

    if (expectedUnits != null && quoteAmount != expectedUnits) {
      throw Exception(
        'O valor da cobrança externa não confere com o valor digitado. Pagamento cancelado.',
      );
    }

    final need = quoteAmount + feeReserve;
    if (available < need) {
      throw Exception(
        'Saldo insuficiente. Precisa de cerca de ${CurrencyService.formatUnitsAsBrl(need)} (com reserva de taxa).',
      );
    }

    // Isolate exact needed proofs before melting
    final sel = _selectProofs(allProofs, need);
    final selectedSum = sumProofs(sel.chosen);
    final preChange = selectedSum - need;
    final needAmounts = splitAmount(need);
    final keepAmounts = preChange > 0 ? splitAmount(preChange) : const <int>[];

    final swapped = await _swapProofs(
      mintUrl: mintUrl,
      inputs: sel.chosen,
      targetAmounts: [...needAmounts, ...keepAmounts],
    );

    final meltInputs = swapped.sublist(0, needAmounts.length);
    final keepProofs = [...sel.remaining, ...swapped.sublist(needAmounts.length)];
    await vault.setProofs(mintUrl, keepProofs);

    final keysets = await fetchKeysets(mintUrl);
    final activeKs = await _getActiveSatKeyset(mintUrl);
    final blankCount = calculateBlankOutputsCount(feeReserve);
    final blankOutputs = _buildBlindedOutputs(
      activeKs,
      List<int>.filled(blankCount, 1),
    );

    try {
      final meltRes = await _client
          .post(
            Uri.parse('$mintUrl/v1/melt/bolt11'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'quote': quoteId,
              'inputs': meltInputs,
              if (blankOutputs.isNotEmpty)
                'outputs': blankOutputs.map((o) => o.toJson()).toList(),
            }),
          )
          .timeout(const Duration(seconds: 30));

      if (meltRes.statusCode != 200) {
        throw Exception('O pagamento externo não pôde ser concluído.');
      }
      final meltData = jsonDecode(meltRes.body) as Map<String, dynamic>;
      final paid = meltData['paid'] == true ||
          meltData['state']?.toString().toUpperCase() == 'PAID';
      if (!paid) {
        throw Exception('Pagamento externo não foi confirmado.');
      }

      final rawChange = meltData['change'] as List<dynamic>? ?? const [];
      final changeProofs = rawChange.isEmpty
          ? const <Map<String, dynamic>>[]
          : _unblindList(
              rawSigs: rawChange,
              outputs: blankOutputs,
              keysets: keysets,
            );

      if (changeProofs.isNotEmpty) {
        await vault.setProofs(
          mintUrl,
          [...vault.getProofs(mintUrl), ...changeProofs],
        );
      }
      final feeUnits = max(0, sumProofs(meltInputs) - quoteAmount - sumProofs(changeProofs));
      return (amountUnits: quoteAmount, feeUnits: feeUnits);
    } catch (_) {
      try {
        final recovered = await _swapProofs(
          mintUrl: mintUrl,
          inputs: meltInputs,
          targetAmounts: splitAmount(sumProofs(meltInputs)),
        );
        await vault.setProofs(
          mintUrl,
          [...vault.getProofs(mintUrl), ...recovered],
        );
      } catch (_) {
        // already spent on mint side
      }
      rethrow;
    }
  }

  /// Unifica saldos de servidores secundários para o servidor padrão via Lightning interno.
  Future<({int movedUnits, int feeUnits, int skippedSmall, int failures})>
      consolidateMintsToPreferred({double brlRate = CurrencyService.fallbackBrlPerWhole}) async {
    final preferred = await getPreferredMint();
    final trusted = await getTrustedMints();
    final secondaries = trusted.where((m) => m != preferred).toList();

    var moved = 0;
    var fees = 0;
    var skippedSmall = 0;
    var failures = 0;

    for (final srcMint in secondaries) {
      final avail = sumProofs(vault.getProofs(srcMint));
      if (avail <= 0) continue;

      final reserve = max(2, (avail * 0.03).ceil());
      if (avail <= reserve) {
        skippedSmall += 1;
        continue;
      }
      final targetUnits = avail - reserve;

      try {
        await fetchKeysets(preferred);
        final quoteRes = await _client
            .post(
              Uri.parse('$preferred/v1/mint/quote/bolt11'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'amount': targetUnits,
                'unit': 'sat',
                'description': 'Consolidação MandaGrana',
              }),
            )
            .timeout(const Duration(seconds: 12));
        if (quoteRes.statusCode != 200) {
          failures += 1;
          continue;
        }
        final qData = jsonDecode(quoteRes.body) as Map<String, dynamic>;
        final pending = PendingDeposit(
          quoteId: qData['quote'].toString(),
          mintUrl: preferred,
          paymentCode: qData['request'].toString(),
          amountUnits: targetUnits,
          amountBrl: CurrencyService.unitsToBrl(targetUnits, brlRate),
          createdAt: DateTime.now().millisecondsSinceEpoch,
          expiresAt: (qData['expiry'] as num?)?.toInt(),
        );
        final prevPending = (await getPendingDeposits())
            .where((d) => d.quoteId != pending.quoteId)
            .toList();
        await _savePendingDeposits([pending, ...prevPending]);

        final meltRes = await _withWalletLock(
          () => _meltBolt11OnMint(
            mintUrl: srcMint,
            bolt11: pending.paymentCode,
            expectedUnits: targetUnits,
          ),
        );

        final credit = await checkAndCreditDeposit(pending);
        if (credit.status == 'paid') {
          moved += credit.unitsCredited;
          fees += meltRes.feeUnits;
        } else {
          moved += targetUnits;
          fees += meltRes.feeUnits;
        }
      } catch (_) {
        failures += 1;
      }
    }

    return (
      movedUnits: moved,
      feeUnits: fees,
      skippedSmall: skippedSmall,
      failures: failures,
    );
  }
}
