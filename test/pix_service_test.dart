import 'package:flutter_test/flutter_test.dart';
import 'package:mandagrana_flutter/services/pix_service.dart';

void main() {
  group('PixService', () {
    test('normalizes CPF, phone, email, and random EVP keys', () {
      expect(PixService.normalizePixKey('123.456.789-01'), '12345678901');
      expect(PixService.normalizePixKey('(11) 98765-4321'), '+5511987654321');
      expect(PixService.normalizePixKey('  Maria@Email.COM '), 'maria@email.com');
      const evp = '550e8400-e29b-41d4-a716-446655440000';
      expect(PixService.normalizePixKey(evp), evp);
    });

    test('generates valid EMVCo Pix BRCode with valid CRC16-CCITT', () {
      final txid = PixService.generatePixTxid();
      expect(txid.startsWith('MG'), isTrue);
      expect(txid.length, lessThanOrEqualTo(20));

      final payload = PixService.generatePixPayload(
        pixKey: 'maria@mandagrana.app',
        merchantName: 'Maria Silva',
        amountBrl: 42.50,
        txid: txid,
      );

      expect(PixService.isValidPixCode(payload), isTrue);
      expect(PixService.looksLikePixCode(payload), isTrue);
      expect(payload, contains('br.gov.bcb.pix'));
      expect(payload, contains('540542.50'));

      // Corromper o último dígito deve invalidar o CRC16
      final last = payload[payload.length - 1];
      final tampered =
          payload.substring(0, payload.length - 1) + (last == 'A' ? 'B' : 'A');
      expect(PixService.isValidPixCode(tampered), isFalse);
    });
  });
}
