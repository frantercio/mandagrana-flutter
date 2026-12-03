import 'package:flutter_test/flutter_test.dart';
import 'package:mandagrana_flutter/services/lnurl_service.dart';
import 'package:mandagrana_flutter/services/nostr_service.dart';
import 'package:nostr/nostr.dart';

void main() {
  group('LnurlService & NostrService helpers', () {
    test('blocks private or non-https URLs (SSRF guard)', () {
      expect(LnurlService.isPrivateOrLocalHost('localhost'), isTrue);
      expect(LnurlService.isPrivateOrLocalHost('127.0.0.1'), isTrue);
      expect(LnurlService.isPrivateOrLocalHost('192.168.1.10'), isTrue);
      expect(LnurlService.isPrivateOrLocalHost('10.0.0.1'), isTrue);
      expect(LnurlService.isPrivateOrLocalHost('mint.example.com'), isFalse);

      expect(
        () => LnurlService.assertSafeHttpsUrl('http://mint.example.com'),
        throwsException,
      );
      expect(
        () => LnurlService.assertSafeHttpsUrl('https://127.0.0.1/api'),
        throwsException,
      );
      expect(
        LnurlService.assertSafeHttpsUrl('https://mint.example.com').host,
        'mint.example.com',
      );
    });

    test('decodes bolt11 amounts and detects external handles', () {
      expect(LnurlService.isExternalHandle('maria@carteira.com'), isTrue);
      expect(LnurlService.isExternalHandle('npub1xyz'), isFalse);
      expect(LnurlService.isPaymentCode('lnbc10u1p0test'), isTrue);
      expect(LnurlService.decodePaymentCodeUnits('lnbc10u1p0test'), 1000);
      expect(LnurlService.decodePaymentCodeUnits('lnbc250n1p0test'), 25);
    });

    test('parses Nostr npub, payment URI, and external handle', () {
      final keys = Keys.generate();
      final npub = keys.npub;
      expect(NostrService.encodeAccountCode(keys.public), npub);

      final p1 = NostrService.parseRecipientInput('nostr:$npub');
      expect(p1.pk, keys.public);
      expect(p1.accountCode, npub);

      final p2 = NostrService.parseRecipientInput(
        'https://mandagrana.app/?para=$npub&valor=35.50&msg=Cafe',
      );
      expect(p2.pk, keys.public);
      expect(p2.amountBrl, 35.50);
      expect(p2.memo, 'Cafe');

      final p3 = NostrService.parseRecipientInput('joao@carteira.org');
      expect(p3.externalHandle, 'joao@carteira.org');
    });

    test('validates safe HTTPS and compact raster data URI profile pictures', () {
      expect(
        NostrService.sanitizeProfileImage('https://example.com/avatar.jpg'),
        'https://example.com/avatar.jpg',
      );
      expect(
        NostrService.sanitizeProfileImage('data:image/jpeg;base64,/9j/4AAQ'),
        'data:image/jpeg;base64,/9j/4AAQ',
      );
      expect(
        NostrService.sanitizeProfileImage('http://example.com/avatar.jpg'),
        isNull,
      );
      expect(
        NostrService.sanitizeProfileImage('data:image/svg+xml;base64,PHN2Zz4='),
        isNull,
      );
      expect(
        NostrService.sanitizeProfileImage('https://127.0.0.1/avatar.png'),
        isNull,
      );
    });
  });
}
