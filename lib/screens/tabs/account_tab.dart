import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/app_models.dart';
import '../../services/app_lock_service.dart';
import '../../services/currency_service.dart';
import '../../services/lnurl_service.dart';
import '../../services/nostr_service.dart';
import '../../services/notification_service.dart';
import '../../state/app_controller.dart';
import '../../widgets/auth_confirm_sheet.dart';
import '../../widgets/avatar_badge.dart';
import '../../widgets/pin_setup_sheet.dart';
import '../../widgets/pix_requests_sheet.dart';

class AccountTab extends StatefulWidget {
  const AccountTab({super.key, required this.controller});

  final AppController controller;

  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _pixKeyCtrl = TextEditingController();
  final TextEditingController _bridgeUrlCtrl = TextEditingController();
  final TextEditingController _extHandleCtrl = TextEditingController();
  final TextEditingController _newMintCtrl = TextEditingController();
  final TextEditingController _newRelayCtrl = TextEditingController();

  bool _acceptsPixExchange = false;
  bool _savingProfile = false;
  bool _loadingInfra = false;

  NotificationSettings _notifSettings = const NotificationSettings();
  bool _notifPermGranted = false;
  BiometryCapability _bioCap = const BiometryCapability(
    supported: false,
    hasFingerprint: false,
    hasFace: false,
    label: '',
  );
  List<MintBalanceInfo> _mints = [];
  List<RelayStatus> _relays = [];

  @override
  void initState() {
    super.initState();
    _syncControllers();
    _loadDiagnostics();
  }

  void _syncControllers() {
    final p = widget.controller.profile;
    _nameCtrl.text = p.name;
    _pixKeyCtrl.text = p.pixKey ?? '';
    _extHandleCtrl.text = p.externalHandle ?? '';
    _bridgeUrlCtrl.text = widget.controller.pixBridgeUrl;
    _acceptsPixExchange = p.acceptsPixExchange;
  }

  Future<void> _loadDiagnostics() async {
    setState(() => _loadingInfra = true);
    try {
      final results = await Future.wait([
        NotificationService.getSettings(),
        NotificationService.isPermissionGranted(),
        AppLockService.getBiometryCapability(),
        widget.controller.cashu.getBalancesByMint(),
        widget.controller.nostr.checkRelaysStatus(),
      ]);
      if (!mounted) return;
      setState(() {
        _notifSettings = results[0] as NotificationSettings;
        _notifPermGranted = results[1] as bool;
        _bioCap = results[2] as BiometryCapability;
        _mints = results[3] as List<MintBalanceInfo>;
        _relays = results[4] as List<RelayStatus>;
        _loadingInfra = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingInfra = false);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _pixKeyCtrl.dispose();
    _bridgeUrlCtrl.dispose();
    _extHandleCtrl.dispose();
    _newMintCtrl.dispose();
    _newRelayCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveProfile() async {
    final id = widget.controller.identity;
    if (id == null) return;
    final cleanName = _nameCtrl.text.trim();
    if (cleanName.length < 2) {
      widget.controller.showNotice('Digite um nome válido para seu perfil.');
      return;
    }
    setState(() => _savingProfile = true);
    try {
      final updated = widget.controller.profile.copyWith(
        name: cleanName,
        pixKey: _pixKeyCtrl.text.trim(),
        clearPixKey: _pixKeyCtrl.text.trim().isEmpty,
        externalHandle: _extHandleCtrl.text.trim(),
        clearExternal: _extHandleCtrl.text.trim().isEmpty,
        acceptsPixExchange:
            _acceptsPixExchange && _pixKeyCtrl.text.trim().isNotEmpty,
      );
      await widget.controller.updateProfile(
        updated,
        newBridgeUrl: _bridgeUrlCtrl.text.trim(),
      );
      await widget.controller.nostr.publishMyProfile(id.skHex, updated);
      widget.controller.showNotice('Perfil e configurações Pix salvos!');
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _applyPictureUpdate(String? nextPicture, String noticeText) async {
    final id = widget.controller.identity;
    if (id == null) return;
    final updated = nextPicture == null
        ? widget.controller.profile.copyWith(clearPicture: true)
        : widget.controller.profile.copyWith(picture: nextPicture);
    await widget.controller.updateProfile(updated);
    unawaited(
      widget.controller.nostr.publishMyProfile(id.skHex, updated).catchError((_) {}),
    );
    widget.controller.showNotice(noticeText);
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final xfile = await picker.pickImage(
        source: source,
        maxWidth: 256,
        maxHeight: 256,
        imageQuality: 78,
      );
      if (xfile == null) return;
      final bytes = await xfile.readAsBytes();
      final ext = xfile.path.toLowerCase().endsWith('.png') ? 'png' : 'jpeg';
      final dataUri = 'data:image/$ext;base64,${base64Encode(bytes)}';
      if (dataUri.length > 96000) {
        widget.controller.showNotice(
          'A imagem selecionada ficou grande demais. Escolha outra menor.',
        );
        return;
      }
      await _applyPictureUpdate(dataUri, 'Foto de perfil atualizada!');
    } catch (_) {
      widget.controller.showNotice('Não foi possível acessar a imagem.');
    }
  }

  Future<void> _setPhotoFromUrl() async {
    final ctrl = TextEditingController(
      text: (widget.controller.profile.picture?.startsWith('https://') ?? false)
          ? widget.controller.profile.picture!
          : '',
    );
    String? errMsg;
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Link da foto'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                decoration: const InputDecoration(
                  labelText: 'URL segura (https://...)',
                  hintText: 'https://...',
                ),
              ),
              if (errMsg != null) ...[
                const SizedBox(height: 8),
                Text(errMsg!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12.5)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final safe = LnurlService.assertSafeHttpsUrl(ctrl.text.trim()).toString();
                  Navigator.of(ctx).pop(safe);
                } catch (e) {
                  setDlg(() => errMsg = e.toString().replaceFirst('Exception: ', ''));
                }
              },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (url != null && mounted) {
      await _applyPictureUpdate(url, 'Foto de perfil atualizada!');
    }
  }

  Future<void> _openPhotoOptions() async {
    final hasPic = (widget.controller.profile.picture ?? '').isNotEmpty;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD1D5DB),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Foto do perfil',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: Color(0xFF00A86B)),
              title: const Text('Escolher da galeria'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_pickPhoto(ImageSource.gallery));
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined, color: Color(0xFF00A86B)),
              title: const Text('Tirar foto com a câmera'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_pickPhoto(ImageSource.camera));
              },
            ),
            ListTile(
              leading: const Icon(Icons.link_rounded, color: Color(0xFF00A86B)),
              title: const Text('Colar link de imagem (HTTPS)'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_setPhotoFromUrl());
              },
            ),
            if (hasPic)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Color(0xFFDC2626)),
                title: const Text(
                  'Remover foto',
                  style: TextStyle(color: Color(0xFFDC2626)),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  unawaited(_applyPictureUpdate(null, 'Foto de perfil removida.'));
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _revealRecoverySecret() async {
    final id = widget.controller.identity;
    if (id == null) return;
    final ok = await confirmSensitiveActionIfNeeded(
      context,
      widget.controller,
      reason: 'Confirmar para visualizar seu código secreto de recuperação',
    );
    if (!ok || !mounted) return;
    final nsec = NostrService.getRecoverySecret(id);

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Código secreto da conta'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Nunca compartilhe este código com ninguém. Quem tiver ele controla sua conta.',
              style: TextStyle(fontSize: 13, color: Color(0xFFDC2626)),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                nsec,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: nsec));
              widget.controller.showNotice('Código secreto copiado!');
            },
            child: const Text('Copiar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportBackup() async {
    final ok = await confirmSensitiveActionIfNeeded(
      context,
      widget.controller,
      reason: 'Confirmar para exportar cópia de segurança criptografada',
    );
    if (!ok || !mounted) return;

    final passCtrl = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Senha do backup'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Crie uma senha forte (mínimo 6 caracteres) para criptografar seu saldo, contatos e histórico.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: passCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Senha do arquivo'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(passCtrl.text),
            child: const Text('Gerar arquivo'),
          ),
        ],
      ),
    );
    passCtrl.dispose();
    if (password == null || !mounted) return;

    try {
      final jsonText = await widget.controller.vault.exportFullBackup(password);
      final dir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final file = File('${dir.path}/mandagrana-backup-$ts.json');
      await file.writeAsString(jsonText, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          text: 'Backup criptografado MandaGrana',
          files: [XFile(file.path)],
        ),
      );
      widget.controller.showNotice('Backup exportado!');
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _importBackupDialog() async {
    final jsonCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    String? errMsg;
    bool restoring = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Restaurar backup'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: jsonCtrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: 'Cole o arquivo .json',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Senha do backup'),
                ),
                if (errMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(errMsg!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12.5)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: restoring ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: restoring
                  ? null
                  : () async {
                      setDlgState(() {
                        restoring = true;
                        errMsg = null;
                      });
                      try {
                        await widget.controller.vault.importFullBackup(
                          jsonCtrl.text.trim(),
                          password: passCtrl.text,
                        );
                        await widget.controller.reloadAfterBackupRestore();
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        widget.controller.showNotice('Backup restaurado!');
                      } catch (e) {
                        setDlgState(() {
                          restoring = false;
                          errMsg = e.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: Text(restoring ? 'Restaurando...' : 'Restaurar'),
            ),
          ],
        ),
      ),
    );
    jsonCtrl.dispose();
    passCtrl.dispose();
  }

  Future<void> _addMint() async {
    final raw = _newMintCtrl.text.trim();
    if (raw.isEmpty) return;
    try {
      await widget.controller.cashu.addTrustedMint(raw);
      _newMintCtrl.clear();
      await _loadDiagnostics();
      await widget.controller.refreshWalletSnapshot();
      widget.controller.showNotice('Servidor de custódia adicionado!');
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _addRelay() async {
    final raw = _newRelayCtrl.text.trim();
    if (raw.isEmpty) return;
    try {
      await widget.controller.nostr.addNetworkRelay(raw);
      _newRelayCtrl.clear();
      widget.controller.restartRelays();
      await _loadDiagnostics();
    } catch (err) {
      widget.controller.showNotice(err.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _confirmLogout() async {
    final ok = await confirmSensitiveActionIfNeeded(
      context,
      widget.controller,
      reason: 'Confirmar saída e limpeza da conta neste celular',
    );
    if (!ok || !mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sair desta conta?'),
        content: const Text(
          'Antes de sair, tenha certeza de ter salvo seu código secreto ou arquivo de backup criptografado, senão você pode perder seu saldo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Limpar e sair'),
          ),
        ],
      ),
    );
    if (sure == true) {
      await widget.controller.resetAllAppState();
    }
  }

  Widget _card({required String title, required List<Widget> children}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final lock = c.lockConfig;
    final accountCode = c.identity?.accountCode ?? '';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        // Cabeçalho da conta
        Container(
          padding: const EdgeInsets.all(16),
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(32),
                    onTap: _openPhotoOptions,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        AvatarBadge(
                          name: c.profile.name,
                          picture: c.profile.picture,
                          size: 60,
                        ),
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: const Color(0xFF00A86B),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                            child: const Icon(
                              Icons.camera_alt_rounded,
                              size: 13,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.profile.name,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          NostrService.shortAccountCode(accountCode),
                          style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: accountCode));
                      c.showNotice('Código da conta copiado!');
                    },
                    icon: const Icon(Icons.copy),
                    tooltip: 'Copiar código da conta',
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _openPhotoOptions,
                  icon: const Icon(Icons.add_a_photo_outlined, size: 17),
                  label: Text(
                    (c.profile.picture ?? '').isNotEmpty
                        ? 'Alterar foto do perfil'
                        : 'Colocar foto no perfil',
                  ),
                ),
              ),
            ],
          ),
        ),

        // Perfil e Pix
        _card(
          title: 'Perfil e troca Pix',
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Nome visível na rede'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _pixKeyCtrl,
              decoration: const InputDecoration(
                labelText: 'Sua chave Pix (opcional)',
                hintText: 'CPF, telefone, e-mail ou chave aleatória',
              ),
            ),
            const SizedBox(height: 6),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _acceptsPixExchange,
              onChanged: (v) => setState(() => _acceptsPixExchange = v),
              activeTrackColor: const Color(0xFF00A86B),
              title: const Text(
                'Atuar como trocador Pix na rede',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
              subtitle: const Text(
                'Permite receber pedidos de depósito/saque Pix para conferir no seu banco.',
                style: TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _bridgeUrlCtrl,
              decoration: const InputDecoration(
                labelText: 'Link da Ponte Pix automática (opcional)',
                hintText: 'https://...',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _extHandleCtrl,
              decoration: const InputDecoration(
                labelText: 'Seu endereço externo (opcional)',
                hintText: 'voce@carteira.com',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: _savingProfile ? null : _saveProfile,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF00A86B),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    child: Text(_savingProfile ? 'Salvando...' : 'Salvar perfil'),
                  ),
                ),
                if (c.pixRequests.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => showPixRequestsSheet(context, c),
                    child: Text('Pedidos (${c.pendingPixCount})'),
                  ),
                ],
              ],
            ),
          ],
        ),

        // Segurança e Bloqueio
        _card(
          title: 'Segurança do aplicativo',
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    lock != null
                        ? 'Bloqueio por PIN de 4 números ativo'
                        : 'Bloqueio desativado',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                ),
                FilledButton.tonal(
                  onPressed: () => showPinSetupSheet(context, c),
                  child: Text(lock != null ? 'Alterar PIN' : 'Ativar PIN'),
                ),
              ],
            ),
            if (lock != null) ...[
              const SizedBox(height: 8),
              if (_bioCap.supported)
                SwitchListTile.adaptive(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: lock.biometryEnabled,
                  activeTrackColor: const Color(0xFF00A86B),
                  onChanged: (v) async {
                    try {
                      await AppLockService.toggleBiometry(v);
                      await c.refreshLockConfig();
                    } catch (e) {
                      c.showNotice(e.toString().replaceFirst('Exception: ', ''));
                    }
                  },
                  title: Text('Entrar com ${_bioCap.label.toLowerCase()}'),
                ),
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: lock.requireAuthForActions,
                activeTrackColor: const Color(0xFF00A86B),
                onChanged: (v) async {
                  await AppLockService.updatePreferences(requireAuthForActions: v);
                  await c.refreshLockConfig();
                },
                title: const Text('Pedir PIN/biometria ao enviar ou sacar'),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Bloquear em segundo plano após:',
                      style: TextStyle(fontSize: 13.5),
                    ),
                  ),
                  DropdownButton<int>(
                    value: [0, 30, 45, 120, 300].contains(lock.autoLockSeconds)
                        ? lock.autoLockSeconds
                        : 45,
                    items: const [
                      DropdownMenuItem(value: 0, child: Text('Imediato')),
                      DropdownMenuItem(value: 30, child: Text('30 seg')),
                      DropdownMenuItem(value: 45, child: Text('45 seg')),
                      DropdownMenuItem(value: 120, child: Text('2 min')),
                      DropdownMenuItem(value: 300, child: Text('5 min')),
                    ],
                    onChanged: (v) async {
                      if (v == null) return;
                      await AppLockService.updatePreferences(autoLockSeconds: v);
                      await c.refreshLockConfig();
                    },
                  ),
                ],
              ),
              TextButton(
                onPressed: () async {
                  final ok = await confirmSensitiveActionIfNeeded(
                    context,
                    c,
                    reason: 'Confirmar para desativar o bloqueio do app',
                  );
                  if (!ok) return;
                  await AppLockService.disableLock();
                  await c.refreshLockConfig();
                  c.showNotice('Bloqueio desativado.');
                },
                child: const Text(
                  'Desativar bloqueio',
                  style: TextStyle(color: Color(0xFFDC2626)),
                ),
              ),
            ],
          ],
        ),

        // Notificações
        _card(
          title: 'Alertas e notificações',
          children: [
            if (!_notifPermGranted)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final granted = await NotificationService.requestPermission();
                    if (mounted) setState(() => _notifPermGranted = granted);
                  },
                  icon: const Icon(Icons.notifications_active_outlined, size: 18),
                  label: const Text('Permitir notificações no Android'),
                ),
              ),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _notifSettings.enabled,
              activeTrackColor: const Color(0xFF00A86B),
              onChanged: (v) async {
                final next = _notifSettings.copyWith(enabled: v);
                await NotificationService.saveSettings(next);
                if (mounted) setState(() => _notifSettings = next);
              },
              title: const Text('Alertas ativados'),
            ),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _notifSettings.notifyMoney,
              activeTrackColor: const Color(0xFF00A86B),
              onChanged: (v) async {
                final next = _notifSettings.copyWith(notifyMoney: v);
                await NotificationService.saveSettings(next);
                if (mounted) setState(() => _notifSettings = next);
              },
              title: const Text('Avisar quando cair dinheiro ou depósito'),
            ),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _notifSettings.showAmountInAlert,
              activeTrackColor: const Color(0xFF00A86B),
              onChanged: (v) async {
                final next = _notifSettings.copyWith(showAmountInAlert: v);
                await NotificationService.saveSettings(next);
                if (mounted) setState(() => _notifSettings = next);
              },
              title: const Text('Mostrar valor na notificação da tela bloqueada'),
            ),
          ],
        ),

        // Custódia e Rede
        _card(
          title: 'Servidores de custódia e rede',
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Servidores de saldo (Mints)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                ),
                IconButton(
                  onPressed: _loadingInfra ? null : _loadDiagnostics,
                  icon: const Icon(Icons.refresh, size: 20),
                ),
              ],
            ),
            ..._mints.map((m) {
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  m.mintUrl.replaceFirst('https://', ''),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${CurrencyService.formatUnitsAsBrl(m.units, c.brlRate)} (${m.units} unid.)',
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (m.isPreferred)
                      const Chip(
                        label: Text('Padrão', style: TextStyle(fontSize: 11)),
                        visualDensity: VisualDensity.compact,
                      )
                    else
                      TextButton(
                        onPressed: () async {
                          await c.cashu.setPreferredMint(m.mintUrl);
                          await _loadDiagnostics();
                        },
                        child: const Text('Usar'),
                      ),
                    if (!m.isDefault && m.units == 0)
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () async {
                          await c.cashu.removeTrustedMint(m.mintUrl);
                          await _loadDiagnostics();
                        },
                      ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newMintCtrl,
                    decoration: const InputDecoration(
                      hintText: 'https://servidor-mint...',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: _addMint, child: const Text('Adicionar')),
              ],
            ),
            const Divider(height: 24),
            const Text(
              'Servidores de conexão (Relays)',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            const SizedBox(height: 6),
            ..._relays.map((r) {
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.circle,
                  size: 11,
                  color: r.ok ? const Color(0xFF00A86B) : const Color(0xFFDC2626),
                ),
                title: Text(
                  r.url.replaceFirst('wss://', ''),
                  style: const TextStyle(fontSize: 13),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      r.ok ? '${r.latencyMs ?? 0}ms' : 'off',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      onPressed: () async {
                        try {
                          await c.nostr.removeNetworkRelay(r.url);
                          c.restartRelays();
                          await _loadDiagnostics();
                        } catch (e) {
                          c.showNotice(e.toString().replaceFirst('Exception: ', ''));
                        }
                      },
                    ),
                  ],
                ),
              );
            }),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newRelayCtrl,
                    decoration: const InputDecoration(hintText: 'wss://relay...'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: _addRelay, child: const Text('Adicionar')),
              ],
            ),
          ],
        ),

        // Backup & Sair
        _card(
          title: 'Backup e recuperação',
          children: [
            OutlinedButton.icon(
              onPressed: _exportBackup,
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('Exportar backup criptografado (.json)'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _importBackupDialog,
              icon: const Icon(Icons.upload_outlined, size: 18),
              label: const Text('Importar arquivo de backup'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _revealRecoverySecret,
              icon: const Icon(Icons.key_outlined, size: 18),
              label: const Text('Ver código secreto da conta (nsec)'),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: _confirmLogout,
              icon: const Icon(Icons.logout, color: Color(0xFFDC2626), size: 18),
              label: const Text(
                'Sair e limpar conta deste celular',
                style: TextStyle(color: Color(0xFFDC2626)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
