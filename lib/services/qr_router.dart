import 'lnurl_service.dart';
import 'nostr_service.dart';
import 'pix_service.dart';

enum QrPayloadKind {
  redeemCashu,
  pix,
  externalPaymentCode,
  recipientOrHandle,
  unknown,
}

class ParsedQrAction {
  final QrPayloadKind kind;
  final String raw;
  final ParsedRecipientInput? recipient;

  const ParsedQrAction({
    required this.kind,
    required this.raw,
    this.recipient,
  });
}

/// Classifica qualquer QR Code lido pela câmera para rotear automaticamente no app.
ParsedQrAction classifyQrPayload(String rawInput) {
  final clean = rawInput.trim();
  if (clean.isEmpty) {
    return const ParsedQrAction(kind: QrPayloadKind.unknown, raw: '');
  }

  if (clean.startsWith('cashuA') || clean.startsWith('cashuB')) {
    return ParsedQrAction(kind: QrPayloadKind.redeemCashu, raw: clean);
  }

  if (PixService.looksLikePixCode(clean)) {
    return ParsedQrAction(kind: QrPayloadKind.pix, raw: clean);
  }

  if (LnurlService.isPaymentCode(clean)) {
    return ParsedQrAction(kind: QrPayloadKind.externalPaymentCode, raw: clean);
  }

  final parsedRecipient = NostrService.parseRecipientInput(clean);
  if (parsedRecipient.pk != null || parsedRecipient.externalHandle != null) {
    return ParsedQrAction(
      kind: QrPayloadKind.recipientOrHandle,
      raw: clean,
      recipient: parsedRecipient,
    );
  }

  return ParsedQrAction(kind: QrPayloadKind.unknown, raw: clean);
}
