import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/lnurl_service.dart';

/// Seleciona um arquivo .json de backup do aparelho e retorna seu conteúdo UTF-8.
Future<String?> pickBackupJsonFromDevice() async {
  final file = await FilePicker.pickFile(
    dialogTitle: 'Selecionar arquivo de backup (.json)',
    type: FileType.any,
  );
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  final text = utf8.decode(bytes, allowMalformed: false).trim();
  if (text.isEmpty) {
    throw Exception('O arquivo selecionado está vazio.');
  }
  return text;
}

/// Abre opções nativas para escolher foto de perfil (galeria, câmera, link HTTPS ou remover).
Future<void> showProfilePhotoPickerSheet(
  BuildContext context, {
  String? currentPicture,
  required FutureOr<void> Function(String? nextPicture) onSelected,
  required ValueChanged<String> onError,
}) async {
  final hasPic = (currentPicture ?? '').isNotEmpty;

  Future<void> pickFromSource(ImageSource source) async {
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
        onError('A imagem selecionada ficou grande demais. Escolha outra menor.');
        return;
      }
      await onSelected(dataUri);
    } catch (_) {
      onError('Não foi possível acessar a imagem.');
    }
  }

  Future<void> enterHttpsUrl() async {
    final ctrl = TextEditingController(
      text: (currentPicture?.startsWith('https://') ?? false)
          ? currentPicture!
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
                Text(
                  errMsg!,
                  style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12.5),
                ),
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
                  final safe =
                      LnurlService.assertSafeHttpsUrl(ctrl.text.trim()).toString();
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
    if (url != null) {
      await onSelected(url);
    }
  }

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
              unawaited(pickFromSource(ImageSource.gallery));
            },
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined, color: Color(0xFF00A86B)),
            title: const Text('Tirar foto com a câmera'),
            onTap: () {
              Navigator.of(ctx).pop();
              unawaited(pickFromSource(ImageSource.camera));
            },
          ),
          ListTile(
            leading: const Icon(Icons.link_rounded, color: Color(0xFF00A86B)),
            title: const Text('Colar link de imagem (HTTPS)'),
            onTap: () {
              Navigator.of(ctx).pop();
              unawaited(enterHttpsUrl());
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
                unawaited(Future.sync(() => onSelected(null)));
              },
            ),
        ],
      ),
    ),
  );
}
