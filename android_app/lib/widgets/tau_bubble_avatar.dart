import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';

class TauBubbleAvatar extends StatelessWidget {
  final String name;
  final String? photoBase64;
  final double size;
  final Color? bubbleColor;
  final Widget? fallbackIcon;

  const TauBubbleAvatar({
    super.key,
    required this.name,
    this.photoBase64,
    this.size = 44,
    this.bubbleColor,
    this.fallbackIcon,
  });

  Uint8List? _tryDecode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final cleaned = raw.contains(',') ? raw.split(',').last.trim() : raw.trim();
      return base64Decode(cleaned);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _tryDecode(photoBase64);
    final bg = bubbleColor ?? const Color(0xFF0098DA);
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'T';

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _BubbleClipPainter(fillColor: bg),
        child: Padding(
          padding: EdgeInsets.only(
            bottom: size * 0.14,
            left: size * 0.04,
            right: size * 0.04,
            top: size * 0.04,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(size * 0.18),
            child: bytes != null
                ? Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                  )
                : Container(
                    color: bg,
                    alignment: Alignment.center,
                    child: fallbackIcon ??
                        Text(
                          initial,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: size * 0.36,
                          ),
                        ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _BubbleClipPainter extends CustomPainter {
  final Color fillColor;

  _BubbleClipPainter({required this.fillColor});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final r = w * 0.18;
    final bodyBottom = h * 0.80;

    final path = Path()
      ..moveTo(r, 0)
      ..lineTo(w - r, 0)
      ..quadraticBezierTo(w, 0, w, r)
      ..lineTo(w, bodyBottom - r)
      ..quadraticBezierTo(w, bodyBottom, w - r, bodyBottom)
      ..lineTo(w * 0.30, bodyBottom)
      ..lineTo(w * 0.13, h)
      ..lineTo(w * 0.16, bodyBottom)
      ..lineTo(r, bodyBottom)
      ..quadraticBezierTo(0, bodyBottom, 0, bodyBottom - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();

    final paint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BubbleClipPainter oldDelegate) =>
      oldDelegate.fillColor != fillColor;
}
