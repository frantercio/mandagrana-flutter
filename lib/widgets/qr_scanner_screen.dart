import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Tela modal para ler QR Code pela câmera ou de uma imagem da galeria.
Future<String?> openQrScanner(BuildContext context, {String title = 'Ler QR Code'}) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => QrScannerScreen(title: title),
    ),
  );
}

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key, this.title = 'Ler QR Code'});

  final String title;

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _handled = false;
  bool _torchOn = false;
  bool _analyzingImage = false;
  String? _statusMsg;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _completeWithValue(String raw) {
    if (_handled) return;
    final clean = raw.trim();
    if (clean.isEmpty) return;
    _handled = true;
    Navigator.of(context).pop(clean);
  }

  Future<void> _pickFromGallery() async {
    if (_analyzingImage) return;
    setState(() {
      _analyzingImage = true;
      _statusMsg = null;
    });
    try {
      final picker = ImagePicker();
      final xfile = await picker.pickImage(source: ImageSource.gallery);
      if (xfile == null) {
        if (mounted) setState(() => _analyzingImage = false);
        return;
      }
      final capture = await _controller.analyzeImage(xfile.path);
      final value = capture?.barcodes.firstOrNull?.rawValue;
      if (value != null && value.trim().isNotEmpty) {
        if (mounted) _completeWithValue(value);
        return;
      }
      if (mounted) {
        setState(() {
          _analyzingImage = false;
          _statusMsg = 'Nenhum QR Code encontrado nessa imagem.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _analyzingImage = false;
          _statusMsg = 'Não foi possível ler a imagem selecionada.';
        });
      }
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {
      // Aparelho sem flash ou câmera indisponível
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title),
        actions: [
          IconButton(
            onPressed: _toggleTorch,
            icon: Icon(_torchOn ? Icons.flash_on : Icons.flash_off),
            tooltip: 'Lanterna',
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: (capture) {
              final value = capture.barcodes.firstOrNull?.rawValue;
              if (value != null && value.trim().isNotEmpty) {
                _completeWithValue(value);
              }
            },
            errorBuilder: (context, error) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.videocam_off, color: Colors.white70, size: 48),
                      const SizedBox(height: 12),
                      const Text(
                        'Câmera indisponível ou sem permissão.\nVocê pode escolher uma imagem da galeria abaixo.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 14),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF00A86B), width: 3),
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 32,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_statusMsg != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _statusMsg!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 13),
                    ),
                  ),
                const Text(
                  'Aponte a câmera para o QR Code',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _analyzingImage ? null : _pickFromGallery,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF00A86B),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _analyzingImage
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.photo_library_outlined),
                  label: Text(
                    _analyzingImage ? 'Analisando imagem...' : 'Escolher QR da galeria',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
