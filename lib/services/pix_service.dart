import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'lnurl_service.dart';

class PixService {
  static String normalizePixKey(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw Exception('Digite uma Chave Pix válida.');
    }

    if (trimmed.contains('@')) {
      final lower = trimmed.toLowerCase();
      if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(lower)) {
        throw Exception('E-mail de Chave Pix inválido.');
      }
      return lower;
    }

    if (RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(trimmed)) {
      return trimmed.toLowerCase();
    }

    if (trimmed.startsWith('+')) {
      final digits = trimmed.replaceAll(RegExp(r'\D'), '');
      if (digits.length < 10 || digits.length > 15) {
        throw Exception('Número de telefone Pix inválido. Exemplo: +5511999999999');
      }
      return '+$digits';
    }

    if (trimmed.contains('(') || trimmed.contains(')')) {
      final digits = trimmed.replaceAll(RegExp(r'\D'), '');
      if (digits.length == 10 || digits.length == 11) {
        return '+55$digits';
      }
    }

    final onlyDigits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (onlyDigits.length == 11 || onlyDigits.length == 14) {
      return onlyDigits;
    }

    throw Exception(
      'Chave Pix inválida. Use CPF, CNPJ, e-mail, celular (+55119...) ou chave aleatória.',
    );
  }

  static String crc16Ccitt(String payload) {
    final bytes = utf8.encode(payload);
    int crc = 0xffff;
    for (final b in bytes) {
      crc ^= (b << 8);
      for (int j = 0; j < 8; j++) {
        crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) : (crc << 1);
        crc &= 0xffff;
      }
    }
    return crc.toRadixString(16).toUpperCase().padLeft(4, '0');
  }

  static String _tlv(String id, String value) {
    final byteLen = utf8.encode(value).length;
    return '$id${byteLen.toString().padLeft(2, '0')}$value';
  }

  static String _sanitizeAsciiField(String raw, int maxLen, String fallback) {
    const accents = 'ÀÁÂÃÄÅàáâãäåÈÉÊËèéêëÌÍÎÏìíîïÒÓÔÕÖØòóôõöøÙÚÛÜùúûüÇçÑñÝýÿ';
    const plain = 'AAAAAAaaaaaaEEEEeeeeIIIIiiiiOOOOOOooooooUUUUuuuuCcNnYyy';
    var normalized = raw;
    for (int i = 0; i < accents.length; i++) {
      normalized = normalized.replaceAll(accents[i], plain[i]);
    }
    var cleaned = normalized
        .replaceAll(RegExp(r'[^A-Za-z0-9 .-]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length > maxLen) {
      cleaned = cleaned.substring(0, maxLen).trim();
    }
    return cleaned.isEmpty ? fallback : cleaned;
  }

  static String generatePixTxid() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final rand = Random.secure();
    final suffix = List.generate(8, (_) => chars[rand.nextInt(chars.length)]).join();
    final time = DateTime.now().millisecondsSinceEpoch.toRadixString(36).toUpperCase();
    final tail = time.length > 6 ? time.substring(time.length - 6) : time;
    final raw = 'MG$tail$suffix';
    return raw.length > 20 ? raw.substring(0, 20) : raw;
  }

  static String generatePixPayload({
    required String pixKey,
    required String merchantName,
    String city = 'BRASIL',
    double? amountBrl,
    String? txid,
  }) {
    final key = normalizePixKey(pixKey);
    final name = _sanitizeAsciiField(merchantName, 25, 'MandaGrana');
    final safeCity = _sanitizeAsciiField(city, 15, 'BRASIL');
    var cleanTxid = (txid ?? '***').replaceAll(RegExp(r'[^A-Za-z0-9*]'), '');
    if (cleanTxid.length > 25) cleanTxid = cleanTxid.substring(0, 25);
    if (cleanTxid.isEmpty) cleanTxid = '***';

    final merchantAccount = _tlv('00', 'br.gov.bcb.pix') + _tlv('01', key);
    final additionalData = _tlv('05', cleanTxid);

    final buf = StringBuffer()
      ..write(_tlv('00', '01'))
      ..write(_tlv('26', merchantAccount))
      ..write(_tlv('52', '0000'))
      ..write(_tlv('53', '986'));

    if (amountBrl != null && amountBrl > 0) {
      buf.write(_tlv('54', amountBrl.toStringAsFixed(2)));
    }

    buf
      ..write(_tlv('58', 'BR'))
      ..write(_tlv('59', name))
      ..write(_tlv('60', safeCity))
      ..write(_tlv('62', additionalData))
      ..write('6304');

    final body = buf.toString();
    return body + crc16Ccitt(body);
  }

  static bool isValidPixCode(String code) {
    final clean = code.trim();
    if (!clean.startsWith('000201') || clean.length < 24) return false;
    final bodyWithoutCrc = clean.substring(0, clean.length - 4);
    final crc = clean.substring(clean.length - 4).toUpperCase();
    return crc16Ccitt(bodyWithoutCrc) == crc;
  }

  static bool looksLikePixCode(String raw) {
    final clean = raw.trim();
    return clean.startsWith('000201') && clean.toLowerCase().contains('br.gov.bcb.pix');
  }

  static Future<({String pixCode, int? expiresAt})> requestPixBridgeDeposit(
    String bridgeUrl, {
    required double amountBrl,
    required int amountUnits,
    required String paymentCode,
    http.Client? client,
  }) async {
    final safeUrl = LnurlService.assertSafeHttpsUrl(bridgeUrl);
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final res = await httpClient
          .post(
            safeUrl,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'amountBrl': double.parse(amountBrl.toStringAsFixed(2)),
              'amountUnits': amountUnits,
              'paymentCode': paymentCode,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('A ponte Pix recusou ou não conseguiu gerar a cobrança agora.');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final pixCode =
          (data['pixCode'] ?? data['brcode'] ?? data['qrCodeText'] ?? '').toString().trim();
      if (pixCode.isEmpty || !isValidPixCode(pixCode)) {
        throw Exception(
          (data['error'] as String?) ?? 'A ponte Pix retornou um código Pix inválido.',
        );
      }
      return (pixCode: pixCode, expiresAt: (data['expiresAt'] as num?)?.toInt());
    } on Exception {
      rethrow;
    } catch (_) {
      throw Exception('Não foi possível conectar à ponte Pix configurada.');
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  static Future<({String paymentCode, int quoteUnits})> requestPixBridgeWithdraw(
    String bridgeUrl, {
    required String pixKey,
    required double amountBrl,
    required int amountUnits,
    http.Client? client,
  }) async {
    final safeUrl = LnurlService.assertSafeHttpsUrl(bridgeUrl);
    final cleanKey = normalizePixKey(pixKey);
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final res = await httpClient
          .post(
            safeUrl,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'action': 'withdraw',
              'pixKey': cleanKey,
              'amountBrl': double.parse(amountBrl.toStringAsFixed(2)),
              'amountUnits': amountUnits,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('A ponte Pix não aceitou este saque agora.');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final paymentCode =
          (data['paymentCode'] ?? data['pr'] ?? data['invoice'] ?? '').toString().trim();
      if (paymentCode.isEmpty || !LnurlService.isPaymentCode(paymentCode)) {
        throw Exception(
          (data['error'] as String?) ?? 'A ponte Pix retornou uma cobrança de saque inválida.',
        );
      }
      final quoteUnits = LnurlService.decodePaymentCodeUnits(paymentCode);
      if (quoteUnits == null || quoteUnits <= 0) {
        throw Exception('A ponte Pix retornou uma cobrança sem valor definido.');
      }
      final maxAllowed = max(amountUnits + 10, (amountUnits * 1.05).round());
      if (quoteUnits > maxAllowed) {
        throw Exception(
          'O valor cobrado pela ponte Pix está acima do esperado. Saque cancelado por segurança.',
        );
      }
      return (paymentCode: paymentCode, quoteUnits: quoteUnits);
    } on Exception {
      rethrow;
    } catch (_) {
      throw Exception('Não foi possível conectar à ponte Pix configurada.');
    } finally {
      if (ownsClient) httpClient.close();
    }
  }
}
