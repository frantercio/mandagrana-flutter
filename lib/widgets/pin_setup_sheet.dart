import 'package:flutter/material.dart';

import '../services/app_lock_service.dart';
import '../state/app_controller.dart';

/// Abre o fluxo de criação de PIN de 4 dígitos + ativação opcional de biometria.
Future<bool> showPinSetupSheet(
  BuildContext context,
  AppController controller, {
  bool firstSetup = false,
}) async {
  final res = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => PinSetupSheet(controller: controller, firstSetup: firstSetup),
  );
  return res == true;
}

class PinSetupSheet extends StatefulWidget {
  const PinSetupSheet({
    super.key,
    required this.controller,
    this.firstSetup = false,
  });

  final AppController controller;
  final bool firstSetup;

  @override
  State<PinSetupSheet> createState() => _PinSetupSheetState();
}

class _PinSetupSheetState extends State<PinSetupSheet> {
  String _step1Pin = '';
  String _currentPin = '';
  int _step = 1; // 1 = escolher PIN, 2 = confirmar PIN
  String _error = '';
  bool _enableBiometry = true;
  BiometryCapability _bio = const BiometryCapability(
    supported: false,
    hasFingerprint: false,
    hasFace: false,
    label: '',
  );
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadBio();
  }

  Future<void> _loadBio() async {
    final cap = await AppLockService.getBiometryCapability();
    if (!mounted) return;
    setState(() {
      _bio = cap;
      _enableBiometry = cap.supported;
    });
  }

  Future<void> _onDigit(String d) async {
    if (_saving || _currentPin.length >= 4) return;
    final next = '$_currentPin$d';
    setState(() {
      _currentPin = next;
      _error = '';
    });
    if (next.length < 4) return;

    if (_step == 1) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted) return;
      setState(() {
        _step1Pin = next;
        _currentPin = '';
        _step = 2;
      });
      return;
    }

    if (next != _step1Pin) {
      setState(() {
        _currentPin = '';
        _step1Pin = '';
        _step = 1;
        _error = 'Os dois PINs não conferem. Escolha novamente.';
      });
      return;
    }

    setState(() => _saving = true);
    try {
      await AppLockService.savePinAndBiometry(
        pin: next,
        enableBiometry: _bio.supported && _enableBiometry,
      );
      await widget.controller.refreshLockConfig();
      if (widget.firstSetup) {
        widget.controller.dismissFirstPinSetup();
      }
      widget.controller.showNotice('Bloqueio do aplicativo ativado!');
      if (mounted) Navigator.of(context).pop(true);
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _currentPin = '';
        _error = err.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _onBackspace() {
    if (_saving || _currentPin.isEmpty) return;
    setState(() {
      _currentPin = _currentPin.substring(0, _currentPin.length - 1);
      _error = '';
    });
  }

  Widget _digitBtn(String label) {
    return SizedBox(
      width: 72,
      height: 54,
      child: Material(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _onDigit(label),
          child: Center(
            child: Text(
              label,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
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
          const Icon(Icons.lock_outline, size: 36, color: Color(0xFF00A86B)),
          const SizedBox(height: 10),
          Text(
            _step == 1 ? 'Crie seu PIN de 4 números' : 'Confirme o PIN de 4 números',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            widget.firstSetup
                ? 'Proteja sua carteira sempre que abrir o app ou confirmar um envio.'
                : 'Esse PIN protege a abertura do app e confirma envios e saques.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(4, (i) {
              final filled = i < _currentPin.length;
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
          const SizedBox(height: 8),
          SizedBox(
            height: 20,
            child: Text(
              _error,
              style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12.5),
            ),
          ),
          if (_bio.supported) ...[
            const SizedBox(height: 6),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _enableBiometry,
              onChanged: _saving ? null : (v) => setState(() => _enableBiometry = v),
              title: Text(
                'Entrar também com ${_bio.label.toLowerCase()}',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              activeTrackColor: const Color(0xFF00A86B),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [_digitBtn('1'), _digitBtn('2'), _digitBtn('3')],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [_digitBtn('4'), _digitBtn('5'), _digitBtn('6')],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [_digitBtn('7'), _digitBtn('8'), _digitBtn('9')],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              const SizedBox(width: 72, height: 54),
              _digitBtn('0'),
              SizedBox(
                width: 72,
                height: 54,
                child: IconButton(
                  onPressed: _onBackspace,
                  icon: const Icon(Icons.backspace_outlined),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: _saving
                ? null
                : () {
                    if (widget.firstSetup) {
                      widget.controller.dismissFirstPinSetup();
                    }
                    Navigator.of(context).pop(false);
                  },
            child: Text(widget.firstSetup ? 'Agora não' : 'Cancelar'),
          ),
        ],
      ),
    );
  }
}
