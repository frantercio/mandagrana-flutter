import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

class CurrencyService {
  static const int unitsPerWhole = 100000000;
  static const double fallbackBrlPerWhole = 580000.0;
  static const int cacheTtlMs = 5 * 60 * 1000;

  static final NumberFormat _brlFmt = NumberFormat.currency(
    locale: 'pt_BR',
    symbol: 'R\$',
    decimalDigits: 2,
  );

  static double unitsToBrl(int units, [double brlRate = fallbackBrlPerWhole]) {
    if (units <= 0 || brlRate <= 0) return 0.0;
    return (units / unitsPerWhole) * brlRate;
  }

  static int brlToUnits(double brl, [double brlRate = fallbackBrlPerWhole]) {
    if (!brl.isFinite || brl <= 0 || brlRate <= 0) return 0;
    return max(1, ((brl / brlRate) * unitsPerWhole).round());
  }

  static String formatBrl(double value) {
    final safe = value.isFinite ? value : 0.0;
    return _brlFmt.format(safe);
  }

  static String formatUnitsAsBrl(int units, [double brlRate = fallbackBrlPerWhole]) {
    return formatBrl(unitsToBrl(units, brlRate));
  }

  static double parseBrlInput(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'R\$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('.', '')
        .replaceAll(',', '.');
    final parsed = double.tryParse(cleaned);
    if (parsed == null || !parsed.isFinite || parsed <= 0) return 0.0;
    return parsed;
  }

  static String formatDateTime(int tsSecondsOrMs) {
    final ms = tsSecondsOrMs < 1000000000000 ? tsSecondsOrMs * 1000 : tsSecondsOrMs;
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d/$m $h:$min';
  }

  static bool _isValidRate(double? v) =>
      v != null && v.isFinite && v >= 50000 && v <= 20000000;

  static Future<double> fetchMedianBrlRate({http.Client? client}) async {
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final futures = <Future<double?>>[
        () async {
          try {
            final res = await httpClient
                .get(Uri.parse('https://economia.awesomeapi.com.br/json/last/BTC-BRL'))
                .timeout(const Duration(seconds: 6));
            if (res.statusCode != 200) return null;
            final data = jsonDecode(res.body) as Map<String, dynamic>;
            final bid = double.tryParse('${(data['BTCBRL'] as Map?)?['bid']}');
            return _isValidRate(bid) ? bid : null;
          } catch (_) {
            return null;
          }
        }(),
        () async {
          try {
            final res = await httpClient
                .get(Uri.parse(
                    'https://api.coingecko.com/api/v3/simple/price?ids=bitcoin&vs_currencies=brl'))
                .timeout(const Duration(seconds: 6));
            if (res.statusCode != 200) return null;
            final data = jsonDecode(res.body) as Map<String, dynamic>;
            final val = ((data['bitcoin'] as Map?)?['brl'] as num?)?.toDouble();
            return _isValidRate(val) ? val : null;
          } catch (_) {
            return null;
          }
        }(),
        () async {
          try {
            final res = await httpClient
                .get(Uri.parse('https://api.coinbase.com/v2/exchange-rates?currency=BTC'))
                .timeout(const Duration(seconds: 6));
            if (res.statusCode != 200) return null;
            final data = jsonDecode(res.body) as Map<String, dynamic>;
            final rates = (data['data'] as Map?)?['rates'] as Map?;
            final val = double.tryParse('${rates?['BRL']}');
            return _isValidRate(val) ? val : null;
          } catch (_) {
            return null;
          }
        }(),
      ];

      final results = (await Future.wait(futures)).whereType<double>().toList()..sort();
      if (results.isEmpty) return fallbackBrlPerWhole;
      return results[results.length ~/ 2];
    } finally {
      if (ownsClient) httpClient.close();
    }
  }
}
