import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mandagrana_flutter/models/app_models.dart';
import 'package:mandagrana_flutter/screens/onboarding_screen.dart';
import 'package:mandagrana_flutter/screens/tabs/home_tab.dart';
import 'package:mandagrana_flutter/state/app_controller.dart';
import 'package:mandagrana_flutter/widgets/avatar_badge.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Widget tests', () {
    testWidgets('AvatarBadge renders initials and handles valid base64 data URI',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AvatarBadge(name: 'Maria Silva'),
          ),
        ),
      );
      expect(find.text('MS'), findsOneWidget);

      // 1x1 transparent PNG base64
      const tinyPng =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AvatarBadge(name: 'Maria Silva', picture: tinyPng),
          ),
        ),
      );
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('OnboardingScreen switches modes and validates short name',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();

      await tester.pumpWidget(
        MaterialApp(
          home: OnboardingScreen(controller: controller),
        ),
      );

      expect(find.text('Criar nova carteira'), findsOneWidget);
      expect(find.text('Adicionar foto (opcional)'), findsOneWidget);

      // Tentar criar sem nome
      await tester.ensureVisible(find.text('Criar minha conta'));
      await tester.tap(find.text('Criar minha conta'));
      await tester.pump();
      expect(
        find.text('Escolha um nome ou apelido com pelo menos 2 letras.'),
        findsOneWidget,
      );

      // Trocar para aba Backup
      await tester.ensureVisible(find.text('Backup'));
      await tester.tap(find.text('Backup'));
      await tester.pumpAndSettle();
      expect(find.text('Escolher arquivo .json do celular'), findsOneWidget);
    });

    testWidgets('HomeTab displays balance toggle, quick actions, and pending Pix withdrawal',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController()
        ..profile = const UserProfile(name: 'João')
        ..balanceUnits = 10000
        ..brlRate = 500000.0
        ..pendingPixWithdrawals = [
          const PendingPixWithdrawal(
            requestId: 'req-1',
            txid: 'MG1234',
            exchangerPk: 'pk1',
            exchangerName: 'Trocador Teste',
            destinationPixKey: '11999999999',
            amountBrl: 50.0,
            amountUnits: 10000,
            token: 'cashuBtest',
            createdAt: 1700000000000,
          ),
        ]
        ..transactions = [
          const TransactionRecord(
            id: 'tx-1',
            type: TransactionType.received,
            status: TransactionStatus.confirmed,
            amountUnits: 10000,
            amountBrlSnapshot: 50.0,
            counterpartyName: 'Ana',
            memo: 'Almoço',
            createdAt: 1700000000,
          ),
        ];

      var transferTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: controller,
              builder: (_, __) => HomeTab(
                controller: controller,
                onGoTransfer: () => transferTapped = true,
                onPrefillTransfer: (_) {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Olá, João'), findsOneWidget);
      expect(find.text('Ler QR'), findsOneWidget);
      expect(find.text('Recuperar'), findsOneWidget);
      expect(find.text('Ana'), findsOneWidget);

      // Esconder saldo
      await tester.tap(find.byTooltip('Esconder saldo'));
      await tester.pump();
      expect(find.text('R\$ •••••'), findsOneWidget);

      // Botão Enviar
      await tester.tap(find.text('Enviar'));
      expect(transferTapped, isTrue);

      // Filtro de busca
      await tester.enterText(
        find.byType(TextField),
        'Almoço',
      );
      await tester.pump();
      expect(find.text('Ana'), findsOneWidget);

      final encodedJson = jsonEncode(controller.profile.toJson());
      expect(encodedJson, contains('João'));
    });
  });
}
