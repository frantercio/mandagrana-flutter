import 'package:flutter_test/flutter_test.dart';
import 'package:mandagrana_flutter/services/pix_service.dart';
import 'package:mandagrana_flutter/services/qr_router.dart';
import 'package:nostr/nostr.dart';

void main() {
  group('classifyQrPayload universal QR router', () {
    test('detects cashuA and cashuB tokens', () {
      expect(classifyQrPayload('cashuBabc123').kind, QrPayloadKind.redeemCashu);
      expect(classifyQrPayload('  cashuAxyz789  ').kind, QrPayloadKind.redeemCashu);
    });

    test('detects EMVCo Pix BRCode payloads', () {
      final pix = PixService.generatePixPayload(
        pixKey: 'teste@pix.com.br',
        merchantName: 'Loja Teste',
        amountBrl: 19.90,
      );
      final parsed = classifyQrPayload(pix);
      expect(parsed.kind, QrPayloadKind.pix);
      expect(parsed.raw, pix);
    });

    test('detects Bolt11 payment codes', () {
      final parsed = classifyQrPayload('lightning:lnbc50u1p0mockinvoice');
      expect(parsed.kind, QrPayloadKind.externalPaymentCode);
    });

    test('detects Nostr npub, MandaGrana charge URI, and external handle', () {
      final keys = Keys.generate();
      final uri = 'https://mandagrana.app/?para=${keys.npub}&valor=45.00&msg=Almoco';
      final parsed = classifyQrPayload(uri);
      expect(parsed.kind, QrPayloadKind.recipientOrHandle);
      expect(parsed.recipient?.pk, keys.public);
      expect(parsed.recipient?.amountBrl, 45.00);
      expect(parsed.recipient?.memo, 'Almoco');

      final handleParsed = classifyQrPayload('ana@carteira.app');
      expect(handleParsed.kind, QrPayloadKind.recipientOrHandle);
      expect(handleParsed.recipient?.externalHandle, 'ana@carteira.app');
    });

    test('returns unknown for unrecognized text', () {
      expect(classifyQrPayload('').kind, QrPayloadKind.unknown);
      expect(classifyQrPayload('texto qualquer').kind, QrPayloadKind.unknown);
    });
  });
}
