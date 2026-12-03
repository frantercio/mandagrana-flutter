import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

class VaultData {
  final String? skHex;
  final Map<String, List<Map<String, dynamic>>> proofsByMint;

  const VaultData({
    this.skHex,
    this.proofsByMint = const {},
  });

  Map<String, dynamic> toJson() => {
        'skHex': skHex,
        'proofsByMint': proofsByMint,
      };

  factory VaultData.fromJson(Map<String, dynamic> json) {
    final rawProofs = json['proofsByMint'] as Map<String, dynamic>? ?? {};
    final parsed = <String, List<Map<String, dynamic>>>{};
    for (final entry in rawProofs.entries) {
      if (entry.value is List) {
        parsed[entry.key] = (entry.value as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    }
    return VaultData(
      skHex: json['skHex'] as String?,
      proofsByMint: parsed,
    );
  }
}

class VaultService {
  static const String _vaultStorageKey = 'mandagrana.v1.secure_vault';
  static const String _legacySkPrefix = 'mandagrana.v1.skHex';
  static const String _proofsKeyPrefix = 'mandagrana.v1.proofs.';

  static const FlutterSecureStorage _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );

  VaultData _cache = const VaultData();
  bool _unlocked = false;
  Future<void> _writeChain = Future.value();

  bool get isUnlocked => _unlocked;

  Future<bool> hasPersistedAccount() async {
    final raw = await _secure.read(key: _vaultStorageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final parsed = VaultData.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        return parsed.skHex != null && parsed.skHex!.isNotEmpty;
      } catch (_) {
        return true;
      }
    }
    return false;
  }

  Future<void> initAndUnlock() async {
    await _writeChain;
    final raw = await _secure.read(key: _vaultStorageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        _cache = VaultData.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {
        _cache = const VaultData();
      }
    } else {
      _cache = const VaultData();
    }
    _unlocked = true;
  }

  void lockInMemory() {
    _unlocked = false;
    _cache = const VaultData();
  }

  String? getSkHex() => _unlocked ? _cache.skHex : null;

  Future<void> setSkHex(String? skHex) {
    _unlocked = true;
    _cache = VaultData(
      skHex: skHex,
      proofsByMint: Map.from(_cache.proofsByMint),
    );
    return _persist();
  }

  List<Map<String, dynamic>> getProofs(String mintUrl) {
    final list = _cache.proofsByMint[mintUrl];
    if (list == null) return const [];
    return list.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> setProofs(String mintUrl, List<Map<String, dynamic>> proofs) {
    _unlocked = true;
    final nextMap = Map<String, List<Map<String, dynamic>>>.from(_cache.proofsByMint);
    nextMap[mintUrl] = proofs.map((e) => Map<String, dynamic>.from(e)).toList();
    _cache = VaultData(skHex: _cache.skHex, proofsByMint: nextMap);
    return _persist();
  }

  Map<String, List<Map<String, dynamic>>> getAllProofsMap() =>
      Map.unmodifiable(_cache.proofsByMint);

  Future<void> _persist() {
    final snapshot = jsonEncode(_cache.toJson());
    _writeChain = _writeChain.then((_) async {
      await _secure.write(key: _vaultStorageKey, value: snapshot);
    });
    return _writeChain;
  }

  Future<void> clearAll() async {
    _cache = const VaultData();
    _unlocked = false;
    await _writeChain;
    await _secure.delete(key: _vaultStorageKey);
  }

  // ---- Portable AES-256-GCM + PBKDF2-SHA256 Encrypted Backup (compatible with MandaGrana v2) ----

  static Uint8List _deriveAesKey(String password, Uint8List salt) {
    final pbkdf2 = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64));
    pbkdf2.init(Pbkdf2Parameters(salt, 200000, 32));
    return pbkdf2.process(Uint8List.fromList(utf8.encode(password)));
  }

  static Uint8List _randomBytes(int count) {
    final rand = Random.secure();
    return Uint8List.fromList(List<int>.generate(count, (_) => rand.nextInt(256)));
  }

  static Uint8List _aesGcmProcess({
    required bool encrypt,
    required Uint8List key,
    required Uint8List iv,
    required Uint8List input,
  }) {
    final cipher = GCMBlockCipher(AESEngine());
    cipher.init(
      encrypt,
      AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)),
    );
    return cipher.process(input);
  }

  static String encryptBackupPayload({
    required String password,
    required Map<String, dynamic> backupData,
  }) {
    if (password.trim().length < 6) {
      throw Exception('Crie uma senha de pelo menos 6 caracteres para proteger sua cópia.');
    }
    final plainPayload = jsonEncode({
      'app': 'MandaGrana',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'data': backupData,
    });
    final salt = _randomBytes(16);
    final iv = _randomBytes(12);
    final key = _deriveAesKey(password, salt);
    final cipherBytes = _aesGcmProcess(
      encrypt: true,
      key: key,
      iv: iv,
      input: Uint8List.fromList(utf8.encode(plainPayload)),
    );
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'MandaGrana',
      'encrypted': true,
      'version': 2,
      'salt': base64Encode(salt),
      'iv': base64Encode(iv),
      'ciphertext': base64Encode(cipherBytes),
    });
  }

  static bool isEncryptedBackup(String jsonText) {
    try {
      final parsed = jsonDecode(jsonText);
      return parsed is Map &&
          parsed['app'] == 'MandaGrana' &&
          parsed['encrypted'] == true;
    } catch (_) {
      return false;
    }
  }

  static Map<String, dynamic> decryptAndValidateBackup(
    String jsonText, {
    String? password,
  }) {
    final envelope = jsonDecode(jsonText);
    if (envelope is! Map || envelope['app'] != 'MandaGrana') {
      throw Exception('Este arquivo não é uma cópia de segurança válida do MandaGrana.');
    }

    Map<String, dynamic> plainObj;
    if (envelope['encrypted'] == true) {
      if (password == null || password.isEmpty) {
        throw Exception('Digite a senha que você usou ao salvar esta cópia.');
      }
      final saltStr = envelope['salt'] as String?;
      final ivStr = envelope['iv'] as String?;
      final ctStr = envelope['ciphertext'] as String?;
      if (saltStr == null || ivStr == null || ctStr == null) {
        throw Exception('Arquivo de cópia criptografada está corrompido.');
      }
      try {
        final salt = base64Decode(saltStr);
        final iv = base64Decode(ivStr);
        final ct = base64Decode(ctStr);
        final key = _deriveAesKey(password, salt);
        final plainBytes = _aesGcmProcess(
          encrypt: false,
          key: key,
          iv: iv,
          input: ct,
        );
        plainObj = jsonDecode(utf8.decode(plainBytes)) as Map<String, dynamic>;
      } catch (_) {
        throw Exception('Senha incorreta ou arquivo alterado.');
      }
    } else {
      plainObj = Map<String, dynamic>.from(envelope);
    }

    if (plainObj['app'] != 'MandaGrana' || plainObj['data'] is! Map) {
      throw Exception('Este arquivo não é uma cópia de segurança válida do MandaGrana.');
    }
    final data = Map<String, dynamic>.from(plainObj['data'] as Map);
    if (data[_legacySkPrefix] is! String) {
      throw Exception('Cópia de segurança incompleta: conta não encontrada.');
    }
    return data;
  }

  Future<String> exportFullBackup(String password) async {
    final prefs = await SharedPreferences.getInstance();
    final data = <String, dynamic>{};
    for (final k in prefs.getKeys()) {
      if (k.startsWith('mandagrana.v1.') && k != 'mandagrana.v1.vault') {
        final raw = prefs.getString(k);
        if (raw != null) {
          try {
            data[k] = jsonDecode(raw);
          } catch (_) {
            data[k] = raw;
          }
        }
      }
    }
    final sk = getSkHex();
    if (sk != null) {
      data[_legacySkPrefix] = sk;
    }
    for (final entry in _cache.proofsByMint.entries) {
      if (entry.value.isNotEmpty) {
        data['$_proofsKeyPrefix${entry.key}'] = entry.value;
      }
    }
    return encryptBackupPayload(password: password, backupData: data);
  }

  Future<void> importFullBackup(String jsonText, {String? password}) async {
    final data = decryptAndValidateBackup(jsonText, password: password);
    final prefs = await SharedPreferences.getInstance();

    await clearAll();
    final toRemove = prefs.getKeys().where((k) => k.startsWith('mandagrana.v1.')).toList();
    for (final k in toRemove) {
      await prefs.remove(k);
    }

    for (final entry in data.entries) {
      final k = entry.key;
      final v = entry.value;
      if (!k.startsWith('mandagrana.v1.') || k == 'mandagrana.v1.vault') continue;
      if (k == _legacySkPrefix && v is String) {
        await setSkHex(v);
        continue;
      }
      if (k.startsWith(_proofsKeyPrefix) && v is List) {
        final mint = k.substring(_proofsKeyPrefix.length);
        final list = v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        await setProofs(mint, list);
        continue;
      }
      await prefs.setString(k, jsonEncode(v));
    }
  }
}
