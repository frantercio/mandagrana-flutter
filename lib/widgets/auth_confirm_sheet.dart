import 'dart:async';
import 'package:flutter/material.dart';

import '../services/app_lock_service.dart';
import '../state/app_controller.dart';

/// Solicita confirmação biométrica ou por PIN antes de uma operação sensível,
/// caso o bloqueio e a opção `requireAuthForActions` estejam ativos.
Future<bool> confirmSensitiveActionIfNeeded(
  BuildContext context,
  AppController controller, {
  String reason = 'Confirme para autorizar esta operação',
}) async {
  if (!await controller.shouldConfirmSensitiveAction()) return true;

  // Tenta biometria direto se estiver habilitada
  final cfg = controller.lockConfig;
  if (cfg != null && cfg.biometryEnabled) {
    final bioOk = await AppLockService.authenticateWithBiometry(reason: reason);
    if (bioOk) return true;
  }

  if (!context.mounted) return false;
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _AuthConfirmSheet(
      reason: reason,
      biometryEnabled: cfg?.biometryEnabled ?? false,
    ),
  );
  return result == true;
}

class _AuthConfirmSheet extends StatefulWidget {
  const _AuthConfirmSheet({
    required this.reason,
    required this.biometryEnabled,
  });

  final String reason;
  final bool biometryEnabled;

  @override
  State<_AuthConfirmSheet> createState() => _AuthConfirmSheetState();
}

class _AuthConfirmSheetState extends State<_AuthConfirmSheet> {
  String _pin = '';
  String _error = '';
  bool _checking = false;
  int _lockWait = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _syncLockout();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _syncLockout() async {
    final wait = await AppLockService.getLockoutRemainingSeconds();
    if (!mounted) return;
    setState(() => _lockWait = wait);
    if (wait > 0) {
      _startCountdown();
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
    final ok = await AppLockService.authenticateWithBiometry(reason: widget.reason);
    if (ok && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _onDigit(String d) async {
    if (_checking || _lockWait > 0 || _pin.length >= 4) return;
    final next = '$_pin$d';
    setState(() {
      _pin = next;
      _error = '';
    });
    if (next.length == 4) {
      setState(() => _checking = true);
      final res = await AppLockService.verifyPin(next);
      if (!mounted) return;
      if (res.ok) {
        Navigator.of(context).pop(true);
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
  }

  void _onBackspace() {
    if (_checking || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFFD1D5DB),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          const Icon(Icons.verified_user_outlined, size: 36, color: Color(0xFF00A86B)),
          const SizedBox(height: 10),
          const Text(
            'Confirmar operação',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            widget.reason,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF6B7280), fontSize: 13),
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(4, (i) {
              final filled = i < _pin.length;
              return Container(
                width: 14,
                height: 14,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: filled ? const Color(0xFF00A86B) : Colors.transparent,
                  border: Border.all(
                    color: _error.isNotEmpty
                        ? const Color(0xFFDC2626)
                        : const Color(0xFF9CA3AF),
                    width: 1.8,
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 20,
            child: Text(
              _lockWait > 0 ? 'Aguarde ${_lockWait}s para tentar novamente.' : _error,
              style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12.5),
            ),
          ),
          const SizedBox(height: 12),
          _PinKeypad(
            onDigit: _onDigit,
            onBackspace: _onBackspace,
            biometryButton: widget.biometryEnabled
                ? IconButton(
                    onPressed: _tryBiometry,
                    icon: const Icon(Icons.fingerprint, size: 28, color: Color(0xFF00A86B)),
                    tooltip: 'Usar biometria',
                  )
                : null,
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
  }
}

class _PinKeypad extends StatelessWidget {
  const _PinKeypad({
    required this.onDigit,
    required this.onBackspace,
    this.biometryButton,
  });

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final Widget? biometryButton;

  Widget _key(String label) {
    return SizedBox(
      width: 72,
      height: 56,
      child: Material(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => onDigit(label),
          child: Center(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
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
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [_key('1'), _key('2'), _key('3')],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [_key('4'), _key('5'), _key('6')],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [_key('7'), _key('8'), _key('9')],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            SizedBox(
              width: 72,
              height: 56,
              child: Center(child: biometryButton),
            ),
            _key('0'),
            SizedBox(
              width: 72,
              height: 56,
              child: IconButton(
                onPressed: onBackspace,
                icon: const Icon(Icons.backspace_outlined),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
