import 'dart:async';

import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../state/app_controller.dart';
import '../widgets/avatar_badge.dart';
import '../widgets/profile_photo_picker.dart';
import '../widgets/qr_scanner_screen.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _secretCtrl = TextEditingController();
  final TextEditingController _backupCtrl = TextEditingController();
  final TextEditingController _backupPassCtrl = TextEditingController();

  String _mode = 'create'; // 'create' | 'secret' | 'backup'
  String? _pickedPicture;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _secretCtrl.dispose();
    _backupCtrl.dispose();
    _backupPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickBackupFile() async {
    try {
      final text = await pickBackupJsonFromDevice();
      if (text == null || !mounted) return;
      setState(() {
        _backupCtrl.text = text;
        _error = null;
      });
    } catch (err) {
      if (mounted) {
        setState(() => _error = err.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _createAccount() async {
    final name = _nameCtrl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Escolha um nome ou apelido com pelo menos 2 letras.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await widget.controller.nostr.createNewIdentity();
      final prof = UserProfile(name: name, picture: _pickedPicture);
      await widget.controller.completeOnboarding(id, prof);
      unawaited(widget.controller.nostr.publishMyProfile(id.skHex, prof).catchError((_) {}));
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _restoreSecret() async {
    final secret = _secretCtrl.text.trim();
    if (secret.isEmpty) {
      setState(() => _error = 'Cole ou leia seu código de recuperação.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await widget.controller.nostr.restoreIdentityFromSecret(secret);
      final fetched = await widget.controller.nostr
          .fetchContactProfile(id.pk)
          .catchError((_) => Contact(
                pk: id.pk,
                accountCode: id.accountCode,
                name: 'Minha Conta',
                addedAt: 0,
              ));
      final customName = _nameCtrl.text.trim();
      final prof = UserProfile(
        name: customName.isNotEmpty ? customName : fetched.name,
        picture: fetched.picture,
        externalHandle: fetched.externalHandle,
        pixKey: fetched.pixKey,
        acceptsPixExchange: fetched.acceptsPixExchange,
      );
      await widget.controller.completeOnboarding(id, prof);
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _restoreBackup() async {
    final jsonText = _backupCtrl.text.trim();
    if (jsonText.isEmpty) {
      setState(() => _error = 'Cole o conteúdo do arquivo de backup.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.controller.vault.importFullBackup(
        jsonText,
        password: _backupPassCtrl.text,
      );
      await widget.controller.reloadAfterBackupRestore();
      widget.controller.showNotice('Conta e histórico restaurados com sucesso!');
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _scanSecret() async {
    final raw = await openQrScanner(context, title: 'Ler código secreto');
    if (raw == null || !mounted) return;
    setState(() {
      _secretCtrl.text = raw.trim();
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F8),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  Center(
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: const Color(0xFF00A86B),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Icon(
                        Icons.account_balance_wallet_rounded,
                        color: Colors.white,
                        size: 36,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'MandaGrana',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Seu dinheiro no celular, sem burocracia de banco.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: Color(0xFF6B7280)),
                  ),
                  const SizedBox(height: 24),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'create', label: Text('Criar')),
                      ButtonSegment(value: 'secret', label: Text('Código')),
                      ButtonSegment(value: 'backup', label: Text('Backup')),
                    ],
                    selected: {_mode},
                    onSelectionChanged: _busy
                        ? null
                        : (s) => setState(() {
                              _mode = s.first;
                              _error = null;
                            }),
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_mode == 'create') ...[
                          const Text(
                            'Criar nova carteira',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Como você quer aparecer para seus contatos?',
                            style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                          ),
                          const SizedBox(height: 14),
                          Center(
                            child: Column(
                              children: [
                                InkWell(
                                  borderRadius: BorderRadius.circular(36),
                                  onTap: () => showProfilePhotoPickerSheet(
                                    context,
                                    currentPicture: _pickedPicture,
                                    onSelected: (pic) {
                                      if (mounted) {
                                        setState(() => _pickedPicture = pic);
                                      }
                                    },
                                    onError: (msg) {
                                      if (mounted) setState(() => _error = msg);
                                    },
                                  ),
                                  child: AvatarBadge(
                                    name: _nameCtrl.text.trim().isEmpty
                                        ? 'MG'
                                        : _nameCtrl.text.trim(),
                                    picture: _pickedPicture,
                                    size: 64,
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () => showProfilePhotoPickerSheet(
                                    context,
                                    currentPicture: _pickedPicture,
                                    onSelected: (pic) {
                                      if (mounted) {
                                        setState(() => _pickedPicture = pic);
                                      }
                                    },
                                    onError: (msg) {
                                      if (mounted) setState(() => _error = msg);
                                    },
                                  ),
                                  icon: const Icon(Icons.add_a_photo_outlined, size: 16),
                                  label: Text(
                                    _pickedPicture == null
                                        ? 'Adicionar foto (opcional)'
                                        : 'Alterar foto',
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _nameCtrl,
                            textCapitalization: TextCapitalization.words,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Seu nome ou apelido',
                              hintText: 'Ex: Maria Silva',
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 10),
                            Text(_error!,
                                style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
                          ],
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _busy ? null : _createAccount,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF00A86B),
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _busy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Criar minha conta'),
                          ),
                        ] else if (_mode == 'secret') ...[
                          const Text(
                            'Entrar com código secreto',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Cole seu código secreto (nsec...) para recuperar sua identidade.',
                            style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _secretCtrl,
                            decoration: InputDecoration(
                              labelText: 'Código de recuperação',
                              hintText: 'nsec1...',
                              suffixIcon: IconButton(
                                onPressed: _scanSecret,
                                icon: const Icon(Icons.qr_code_scanner),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _nameCtrl,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              labelText: 'Seu nome (opcional)',
                              hintText: 'Puxa automático se já tiver salvo',
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 10),
                            Text(_error!,
                                style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
                          ],
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _busy ? null : _restoreSecret,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF00A86B),
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _busy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Entrar na conta'),
                          ),
                        ] else ...[
                          const Text(
                            'Restaurar cópia de segurança',
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Selecione o arquivo .json exportado anteriormente ou cole o conteúdo abaixo e digite a senha.',
                            style: TextStyle(fontSize: 13, color: Color(0xFF6B7280)),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _pickBackupFile,
                            icon: const Icon(Icons.folder_open_outlined, size: 18),
                            label: const Text('Escolher arquivo .json do celular'),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _backupCtrl,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              labelText: 'Conteúdo do arquivo de backup (.json)',
                              hintText: '{"version":2,...}',
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _backupPassCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Senha do backup',
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 10),
                            Text(_error!,
                                style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
                          ],
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _busy ? null : _restoreBackup,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF00A86B),
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _busy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Restaurar tudo'),
                          ),
                        ],
                      ],
                    ),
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
