import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

class PaymentEndpointInfo {
  final String callback;
  final int minUnits;
  final int maxUnits;
  final int commentAllowed;

  const PaymentEndpointInfo({
    required this.callback,
    required this.minUnits,
    required this.maxUnits,
    required this.commentAllowed,
  });
}

class LnurlService {
  static bool isPrivateOrLocalHost(String hostname) {
    final host = hostname.trim().toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    if (host.isEmpty ||
        host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host == '::1' ||
        host.startsWith('fe80:') ||
        host.startsWith('fc') ||
        host.startsWith('fd')) {
      return true;
    }

    final ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(host);
    if (ipv4 != null) {
      final a = int.parse(ipv4.group(1)!);
      final b = int.parse(ipv4.group(2)!);
      if (a == 0 ||
          a == 10 ||
          a == 127 ||
          (a == 169 && b == 254) ||
          (a == 172 && b >= 16 && b <= 31) ||
          (a == 192 && b == 168)) {
        return true;
      }
    }
    return false;
  }

  static Uri assertSafeHttpsUrl(String rawUrl) {
    Uri uri;
    try {
      uri = Uri.parse(rawUrl.trim());
    } catch (_) {
      throw Exception('Endereço de pagamento com formato inválido.');
    }
    if (uri.scheme.toLowerCase() != 'https') {
      throw Exception('Por segurança, apenas conexões seguras (HTTPS) são aceitas.');
    }
    if (uri.hasPort && uri.port != 443) {
      throw Exception('Endereço externo com porta não permitida.');
    }
    if (isPrivateOrLocalHost(uri.host) || !uri.host.contains('.')) {
      throw Exception('Endereço de servidor externo inválido.');
    }
    return uri;
  }

  static Future<PaymentEndpointInfo> resolveExternalHandle(
    String handle, {
    http.Client? client,
  }) async {
    final clean = handle.trim().toLowerCase();
    final parts = clean.split('@');
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) {
      throw Exception('Endereço de recebimento inválido. Exemplo: maria@carteira.com');
    }
    final user = parts[0];
    final domain = parts[1];
    if (domain.contains(':') || domain.contains('/') || isPrivateOrLocalHost(domain)) {
      throw Exception('Domínio do endereço de recebimento inválido.');
    }

    final endpointUrl = assertSafeHttpsUrl(
      'https://$domain/.well-known/lnurlp/${Uri.encodeComponent(user)}',
    );

    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final res = await httpClient.get(endpointUrl).timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Esse endereço de recebimento não foi encontrado.');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['status'] == 'ERROR' || data['callback'] == null) {
        throw Exception(
          (data['reason'] as String?) ?? 'Esse endereço não aceita pagamentos no momento.',
        );
      }

      final safeCallback = assertSafeHttpsUrl(data['callback'].toString());
      final minSendable = (data['minSendable'] as num?)?.toDouble() ?? 1000.0;
      final maxSendable = (data['maxSendable'] as num?)?.toDouble() ?? 100000000000.0;
      return PaymentEndpointInfo(
        callback: safeCallback.toString(),
        minUnits: max(1, (minSendable / 1000).ceil()),
        maxUnits: (maxSendable / 1000).floor(),
        commentAllowed: (data['commentAllowed'] as num?)?.toInt() ?? 0,
      );
    } on Exception {
      rethrow;
    } catch (_) {
      throw Exception('Não foi possível conectar ao serviço desse endereço agora.');
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  static Future<String> requestPaymentCodeForHandle(
    String handle,
    int amountUnits, {
    String? comment,
    http.Client? client,
  }) async {
    final info = await resolveExternalHandle(handle, client: client);
    if (amountUnits < info.minUnits) {
      throw Exception('O valor digitado é menor que o mínimo aceito por esse endereço.');
    }
    if (amountUnits > info.maxUnits) {
      throw Exception('O valor digitado é maior que o limite aceito por esse endereço.');
    }

    final base = assertSafeHttpsUrl(info.callback);
    final params = Map<String, String>.from(base.queryParameters);
    params['amount'] = '${amountUnits * 1000}';
    if (comment != null && comment.isNotEmpty && info.commentAllowed > 0) {
      params['comment'] =
          comment.length > info.commentAllowed ? comment.substring(0, info.commentAllowed) : comment;
    }
    final callbackUrl = base.replace(queryParameters: params);

    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final res = await httpClient.get(callbackUrl).timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Não foi possível gerar o código de pagamento para esse endereço.');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final pr = data['pr']?.toString();
      if (data['status'] == 'ERROR' || pr == null || pr.isEmpty) {
        throw Exception(
          (data['reason'] as String?) ?? 'Falha ao gerar cobrança para esse endereço.',
        );
      }

      final decodedUnits = decodePaymentCodeUnits(pr);
      if (decodedUnits == null || decodedUnits != amountUnits) {
        throw Exception(
          'O servidor de destino devolveu uma cobrança com valor diferente do solicitado. Operação cancelada por segurança.',
        );
      }
      return pr;
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  static int? decodePaymentCodeUnits(String rawCode) {
    final clean = rawCode.trim().toLowerCase().replaceFirst(RegExp(r'^lightning:'), '');
    final match = RegExp(
      r'^ln(?:bc|tb|bcrt)(\d+)([munp])?1[023456789acdefghjklmnpqrstuvwxyz]+$',
    ).firstMatch(clean);
    if (match == null) return null;
    final numVal = int.tryParse(match.group(1)!);
    if (numVal == null || numVal <= 0) return null;
    final mult = match.group(2);
    double units;
    switch (mult) {
      case 'm':
        units = numVal * 100000.0;
        break;
      case 'u':
        units = numVal * 100.0;
        break;
      case 'n':
        units = numVal * 0.1;
        break;
      case 'p':
        units = numVal * 0.0001;
        break;
      default:
        units = numVal * 100000000.0;
        break;
    }
    return units.round();
  }

  static bool isPaymentCode(String raw) {
    final clean = raw.trim().toLowerCase().replaceFirst(RegExp(r'^lightning:'), '');
    return RegExp(r'^ln(?:bc|tb|bcrt)[0-9a-z]+$').hasMatch(clean);
  }

  static bool isExternalHandle(String raw) {
    return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(raw.trim());
  }
}
