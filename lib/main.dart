import 'dart:async';

import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'screens/lock_screen.dart';
import 'screens/onboarding_screen.dart';
import 'state/app_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MandaGranaApp());
}

class MandaGranaApp extends StatefulWidget {
  const MandaGranaApp({super.key});

  @override
  State<MandaGranaApp> createState() => _MandaGranaAppState();
}

class _MandaGranaAppState extends State<MandaGranaApp> with WidgetsBindingObserver {
  final AppController _controller = AppController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_controller.init());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(_controller.handleLifecycleChange(state));
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'MandaGrana',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF00A86B),
        scaffoldBackgroundColor: const Color(0xFFF4F6F8),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF9FAFB),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFD1D5DB)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF00A86B), width: 1.6),
          ),
        ),
      ),
      home: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          if (!_controller.ready) {
            return const Scaffold(
              backgroundColor: Color(0xFF00A86B),
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.account_balance_wallet_rounded,
                      size: 54,
                      color: Colors.white,
                    ),
                    SizedBox(height: 16),
                    CircularProgressIndicator(color: Colors.white),
                  ],
                ),
              ),
            );
          }

          if (_controller.locked) {
            return LockScreen(controller: _controller);
          }

          if (_controller.identity == null) {
            return OnboardingScreen(controller: _controller);
          }

          return HomeScreen(controller: _controller);
        },
      ),
    );
  }
}
