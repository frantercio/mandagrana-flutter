import 'package:flutter/material.dart';

/// Badge circular com as iniciais do usuário ou contato.
class AvatarBadge extends StatelessWidget {
  const AvatarBadge({
    super.key,
    required this.name,
    this.size = 44,
    this.backgroundColor,
    this.foregroundColor,
  });

  final String name;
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

  @override
  Widget build(BuildContext context) {
    final bg = backgroundColor ?? const Color(0xFFE6F7F0);
    final fg = foregroundColor ?? const Color(0xFF008F5A);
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
}
