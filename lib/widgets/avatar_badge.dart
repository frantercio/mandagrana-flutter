import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Badge circular com foto de perfil (data URI base64 ou HTTPS) ou iniciais.
class AvatarBadge extends StatelessWidget {
  const AvatarBadge({
    super.key,
    required this.name,
    this.picture,
    this.size = 44,
    this.backgroundColor,
    this.foregroundColor,
  });

  final String name;
  final String? picture;
  final double size;
  final Color? backgroundColor;
  final Color? foregroundColor;

  String _initials(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'MG';
    final parts = trimmed.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  Uint8List? _decodeDataUri(String raw) {
    final comma = raw.indexOf(',');
    if (comma <= 0 || !raw.startsWith('data:image/')) return null;
    try {
      return base64Decode(raw.substring(comma + 1));
    } catch (_) {
      return null;
    }
  }

  Widget _fallback(Color bg, Color fg) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
        border: Border.all(color: fg.withValues(alpha: 0.18)),
      ),
      alignment: Alignment.center,
      child: Text(
        _initials(name),
        style: TextStyle(
          color: fg,
          fontWeight: FontWeight.w700,
          fontSize: size * 0.36,
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bg = backgroundColor ?? const Color(0xFFE6F7F0);
    final fg = foregroundColor ?? const Color(0xFF008F5A);
    final pic = picture?.trim() ?? '';

    if (pic.isNotEmpty) {
      final bytes = _decodeDataUri(pic);
      if (bytes != null) {
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: fg.withValues(alpha: 0.25)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => _fallback(bg, fg),
          ),
        );
      }

      if (pic.startsWith('https://')) {
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: fg.withValues(alpha: 0.25)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.network(
            pic,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _fallback(bg, fg),
          ),
        );
      }
    }

    return _fallback(bg, fg);
  }
}
