import 'package:flutter_test/flutter_test.dart';
import 'package:mandagrana_flutter/services/currency_service.dart';

void main() {
  group('CurrencyService', () {
    test('converts between BRL and units accurately', () {
      const rate = 500000.0;
      expect(CurrencyService.unitsToBrl(100000000, rate), 500000.0);
      expect(CurrencyService.unitsToBrl(10000, rate), closeTo(50.0, 0.0001));
      expect(CurrencyService.brlToUnits(50.0, rate), 10000);
      expect(CurrencyService.brlToUnits(0.0, rate), 0);
      expect(CurrencyService.unitsToBrl(-5, rate), 0.0);
    });

    test('parses Brazilian currency strings cleanly', () {
      expect(CurrencyService.parseBrlInput('R\$ 1.234,56'), closeTo(1234.56, 0.001));
      expect(CurrencyService.parseBrlInput('25,50'), closeTo(25.50, 0.001));
      expect(CurrencyService.parseBrlInput('abc'), 0.0);
      expect(CurrencyService.parseBrlInput('-10,00'), 0.0);
    });

    test('formats BRL and timestamps', () {
      final formatted = CurrencyService.formatBrl(25.5);
      expect(formatted, contains('25,50'));
      expect(formatted, contains('R\$'));

      final ts = DateTime(2026, 6, 15, 9, 5).millisecondsSinceEpoch ~/ 1000;
      expect(CurrencyService.formatDateTime(ts), '15/06 09:05');
    });
  });
}
