import 'dart:async';

import 'package:flutter/material.dart';

import '../services/app_lock_service.dart';
import '../state/app_controller.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _pin = '';
  String _error = '';
  bool _checking = false;
  int _lockWait = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _initLock();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _initLock() async {
    final wait = await AppLockService.getLockoutRemainingSeconds();
    if (!mounted) return;
    setState(() => _lockWait = wait);
    if (wait > 0) {
      _startCountdown();
      return;
    }
    if (widget.controller.lockConfig?.biometryEnabled == true) {
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (mounted) await _tryBiometry();
    }
  }

  void _startCountdown() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_lockWait <= 1) {
        t.cancel();
        setState(() {
          _lockWait = 0;
          _error = '';
        });
      } else {
        setState(() => _lockWait -= 1);
      }
    });
  }

  Future<void> _tryBiometry() async {
    final ok = await AppLockService.authenticateWithBiometry();
    if (ok && mounted) {
      await widget.controller.unlockApp();
    }
  }

  Future<void> _onDigit(String d) async {
    if (_checking || _lockWait > 0 || _pin.length >= 4) return;
    final next = '$_pin$d';
    setState(() {
      _pin = next;
      _error = '';
    });
    if (next.length < 4) return;

    setState(() => _checking = true);
    final res = await AppLockService.verifyPin(next);
    if (!mounted) return;
    if (res.ok) {
      await widget.controller.unlockApp();
      return;
    }
    setState(() {
      _checking = false;
      _pin = '';
      _lockWait = res.waitSeconds;
      _error = res.waitSeconds > 0
          ? 'Muitas tentativas. Aguarde ${res.waitSeconds}s.'
          : 'PIN incorreto. Tente novamente.';
    });
    if (res.waitSeconds > 0) _startCountdown();
  }

  void _onBackspace() {
    if (_checking || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = '';
    });
  }

  Future<void> _confirmResetApp() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Esqueceu seu PIN?'),
        content: const Text(
          'Por segurança, o PIN não pode ser recuperado. Você pode limpar os dados deste celular e entrar novamente usando seu código secreto (nsec) ou arquivo de backup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Limpar este celular'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.resetAllAppState();
    }
  }

  Widget _digitBtn(String label) {
    return SizedBox(
      width: 76,
      height: 60,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        elevation: 0,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => _onDigit(label),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: Color(0xFF111827),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bioEnabled = widget.controller.lockConfig?.biometryEnabled == true;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE6F7F0),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(
                      Icons.lock_outline_rounded,
                      color: Color(0xFF00A86B),
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'MandaGrana bloqueado',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Digite o PIN de ${widget.controller.profile.name}',
                    style: const TextStyle(fontSize: 13.5, color: Color(0xFF6B7280)),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(4, (i) {
                      final filled = i < _pin.length;
                      return Container(
                        width: 16,
                        height: 16,
                        margin: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: filled ? const Color(0xFF00A86B) : Colors.transparent,
                          border: Border.all(
                            color: _error.isNotEmpty
                                ? const Color(0xFFDC2626)
                                : const Color(0xFF9CA3AF),
                            width: 2,
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 22,
                    child: Text(
                      _lockWait > 0
                          ? 'Aguarde ${_lockWait}s para tentar novamente.'
                          : _error,
                      style: const TextStyle(
                        color: Color(0xFFDC2626),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [_digitBtn('1'), _digitBtn('2'), _digitBtn('3')],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [_digitBtn('4'), _digitBtn('5'), _digitBtn('6')],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [_digitBtn('7'), _digitBtn('8'), _digitBtn('9')],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      SizedBox(
                        width: 76,
                        height: 60,
                        child: bioEnabled
                            ? IconButton(
                                onPressed: _tryBiometry,
                                icon: const Icon(
                                  Icons.fingerprint,
                                  size: 32,
                                  color: Color(0xFF00A86B),
                                ),
                                tooltip: 'Desbloquear com biometria',
                              )
                            : null,
                      ),
                      _digitBtn('0'),
                      SizedBox(
                        width: 76,
                        height: 60,
                        child: IconButton(
                          onPressed: _onBackspace,
                          icon: const Icon(Icons.backspace_outlined, size: 26),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  TextButton(
                    onPressed: _confirmResetApp,
                    child: const Text('Esqueci o PIN'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
