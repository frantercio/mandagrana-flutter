import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_models.dart';

class BiometryCapability {
  final bool supported;
  final bool hasFingerprint;
  final bool hasFace;
  final String label;

  const BiometryCapability({
    required this.supported,
    required this.hasFingerprint,
    required this.hasFace,
    required this.label,
  });
}

class AppLockService {
  static const String _lockConfigKey = 'mandagrana.v1.appLock';
  static const String _attemptsKey = 'mandagrana.v1.appLockAttempts';
  static const FlutterSecureStorage _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );
  static final LocalAuthentication _auth = LocalAuthentication();

  static String _hashPin(String pin, String saltB64) {
    final salt = base64Decode(saltB64);
    final pbkdf2 = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64));
    pbkdf2.init(Pbkdf2Parameters(salt, 150000, 32));
    final bits = pbkdf2.process(Uint8List.fromList(utf8.encode(pin)));
    return base64Encode(bits);
  }

  static bool _constantTimeEqual(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static Future<AppLockConfig?> getConfig() async {
    final raw = await _secure.read(key: _lockConfigKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final cfg = AppLockConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      if (!cfg.enabled || cfg.pinSalt.isEmpty || cfg.pinHash.isEmpty) return null;
      return cfg;
    } catch (_) {
      return null;
    }
  }

  static Future<void> disableLock() async {
    await _secure.delete(key: _lockConfigKey);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_attemptsKey);
  }

  static Future<BiometryCapability> getBiometryCapability() async {
    try {
      final canCheck = await _auth.canCheckBiometrics;
      final isSupported = await _auth.isDeviceSupported();
      final available = await _auth.getAvailableBiometrics();

      final hasFace = available.contains(BiometricType.face);
      final hasFingerprint =
          available.contains(BiometricType.fingerprint) ||
          available.contains(BiometricType.strong) ||
          available.contains(BiometricType.weak);
      final supported = canCheck || isSupported;

      var label = 'Dedo, rosto ou senha do aparelho';
      if (hasFingerprint && hasFace) {
        label = 'Dedo ou rosto';
      } else if (hasFingerprint) {
        label = 'Impressão digital';
      } else if (hasFace) {
        label = 'Reconhecimento facial';
      }
      return BiometryCapability(
        supported: supported,
        hasFingerprint: hasFingerprint,
        hasFace: hasFace,
        label: label,
      );
    } catch (_) {
      return const BiometryCapability(
        supported: false,
        hasFingerprint: false,
        hasFace: false,
        label: '',
      );
    }
  }

  static Future<AppLockConfig> savePinAndBiometry({
    required String pin,
    required bool enableBiometry,
  }) async {
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) {
      throw Exception('O PIN precisa ter 4 números.');
    }

    var finalBio = enableBiometry;
    if (enableBiometry) {
      final ok = await _auth.authenticate(
        localizedReason: 'Confirme sua digital ou rosto para ativar a entrada rápida',
      );
      if (!ok) {
        finalBio = false;
      }
    }

    final prev = await getConfig();
    final rand = Random.secure();
    final salt = Uint8List.fromList(List.generate(16, (_) => rand.nextInt(256)));
    final saltB64 = base64Encode(salt);
    final hash = _hashPin(pin, saltB64);

    final cfg = AppLockConfig(
      enabled: true,
      pinSalt: saltB64,
      pinHash: hash,
      biometryEnabled: finalBio,
      autoLockSeconds: prev?.autoLockSeconds ?? 45,
      requireAuthForActions: prev?.requireAuthForActions ?? true,
    );

    await _secure.write(key: _lockConfigKey, value: jsonEncode(cfg.toJson()));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_attemptsKey, jsonEncode({'failedCount': 0, 'lockUntil': 0}));
    return cfg;
  }

  static Future<AppLockConfig?> updatePreferences({
    int? autoLockSeconds,
    bool? requireAuthForActions,
  }) async {
    final cfg = await getConfig();
    if (cfg == null) return null;
    final next = cfg.copyWith(
      autoLockSeconds: autoLockSeconds,
      requireAuthForActions: requireAuthForActions,
    );
    await _secure.write(key: _lockConfigKey, value: jsonEncode(next.toJson()));
    return next;
  }

  static Future<AppLockConfig> toggleBiometry(bool enable) async {
    final cfg = await getConfig();
    if (cfg == null) throw Exception('Ative primeiro um PIN de 4 números.');
    if (enable) {
      final ok = await _auth.authenticate(
        localizedReason: 'Confirme sua digital ou rosto para ativar a entrada rápida',
      );
      if (!ok) {
        throw Exception('Biometria não confirmada.');
      }
    }
    final next = cfg.copyWith(biometryEnabled: enable);
    await _secure.write(key: _lockConfigKey, value: jsonEncode(next.toJson()));
    return next;
  }

  static Future<int> getLockoutRemainingSeconds() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_attemptsKey);
    if (raw == null) return 0;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final lockUntil = (data['lockUntil'] as num?)?.toInt() ?? 0;
      final diff = lockUntil - DateTime.now().millisecondsSinceEpoch;
      return diff > 0 ? (diff / 1000).ceil() : 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<({bool ok, int waitSeconds})> verifyPin(String pin) async {
    final wait = await getLockoutRemainingSeconds();
    if (wait > 0) return (ok: false, waitSeconds: wait);

    final cfg = await getConfig();
    if (cfg == null) return (ok: true, waitSeconds: 0);

    final prefs = await SharedPreferences.getInstance();
    final candidate = _hashPin(pin, cfg.pinSalt);
    if (_constantTimeEqual(candidate, cfg.pinHash)) {
      await prefs.setString(_attemptsKey, jsonEncode({'failedCount': 0, 'lockUntil': 0}));
      return (ok: true, waitSeconds: 0);
    }

    var failedCount = 0;
    final raw = prefs.getString(_attemptsKey);
    if (raw != null) {
      try {
        failedCount = ((jsonDecode(raw) as Map<String, dynamic>)['failedCount'] as num?)?.toInt() ?? 0;
      } catch (_) {
        failedCount = 0;
      }
    }
    failedCount += 1;
    final lockUntil =
        failedCount >= 5 ? DateTime.now().millisecondsSinceEpoch + 30000 : 0;
    await prefs.setString(
      _attemptsKey,
      jsonEncode({
        'failedCount': failedCount >= 5 ? 0 : failedCount,
        'lockUntil': lockUntil,
      }),
    );
    return (ok: false, waitSeconds: lockUntil > 0 ? 30 : 0);
  }

  static Future<bool> authenticateWithBiometry({
    String reason = 'Use seu dedo ou rosto para entrar no MandaGrana',
  }) async {
    final cfg = await getConfig();
    if (cfg == null || !cfg.biometryEnabled) return false;
    try {
      return await _auth.authenticate(localizedReason: reason);
    } catch (_) {
      return false;
    }
  }
}
