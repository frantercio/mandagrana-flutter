import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mandagrana_flutter/services/vault_service.dart';

void main() {
  group('VaultService PBKDF2 + AES-256-GCM backup crypto', () {
    test('encrypts and decrypts backup payload preserving data', () {
      final sampleData = <String, dynamic>{
        'mandagrana.v1.secret':
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        'mandagrana.v1.profile': {'name': 'Maria'},
        'mandagrana.v1.proofs:https://mint.example.com': [
          {'id': '009a1f293253e41e', 'amount': 16, 'secret': 's1', 'C': '02aa'},
        ],
      };

      final encrypted = VaultService.encryptBackupPayload(
        password: 'MinhaSenhaForte!99',
        backupData: sampleData,
      );

      expect(VaultService.isEncryptedBackup(encrypted), isTrue);
      final parsed = jsonDecode(encrypted) as Map<String, dynamic>;
      expect(parsed['version'], 2);
      expect(parsed['app'], 'MandaGrana');

      final restored = VaultService.decryptAndValidateBackup(
        encrypted,
        password: 'MinhaSenhaForte!99',
      );
      expect(restored['mandagrana.v1.secret'], sampleData['mandagrana.v1.secret']);
      expect((restored['mandagrana.v1.profile'] as Map)['name'], 'Maria');
    });

    test('rejects weak password, wrong password, and tampered ciphertext', () {
      expect(
        () => VaultService.encryptBackupPayload(
          password: '123',
          backupData: {'mandagrana.v1.secret': 'abc'},
        ),
        throwsException,
      );

      final encrypted = VaultService.encryptBackupPayload(
        password: 'SenhaCorreta123',
        backupData: {'mandagrana.v1.secret': 'abc'},
      );

      expect(
        () => VaultService.decryptAndValidateBackup(
          encrypted,
          password: 'SenhaErrada123',
        ),
        throwsException,
      );

      final map = jsonDecode(encrypted) as Map<String, dynamic>;
      final ct = base64Decode(map['ciphertext'] as String);
      ct[0] = ct[0] ^ 0xff;
      map['ciphertext'] = base64Encode(ct);

      expect(
        () => VaultService.decryptAndValidateBackup(
          jsonEncode(map),
          password: 'SenhaCorreta123',
        ),
        throwsException,
      );
    });
  });
}
