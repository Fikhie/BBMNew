import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';

class TauBubbleAvatar extends StatelessWidget {
  final String name;
  final String? photoBase64;
  final double size;
  final Color? bubbleColor;
  final Widget? fallbackIcon;
  final bool useQuoteDiamond;
  final bool? showQuotes;
  final double cropScale;
  final double cropOffsetX;
  final double cropOffsetY;

  const TauBubbleAvatar({
    super.key,
    required this.name,
    this.photoBase64,
    this.size = 44,
    this.bubbleColor,
    this.fallbackIcon,
    this.useQuoteDiamond = true,
    this.showQuotes,
    this.cropScale = 1.0,
    this.cropOffsetX = 0.0,
    this.cropOffsetY = 0.0,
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final emptyBg = bubbleColor ?? const Color(0xFFFBBB2D);
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'T';
    final shouldShowQuotes = showQuotes ?? (size >= 52);

    if (!useQuoteDiamond) {
      return SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _BubbleClipPainter(fillColor: bubbleColor ?? const Color(0xFF0098DA)),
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
                  ? Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..translateByDouble(cropOffsetX * size, cropOffsetY * size, 0, 1)
                        ..scaleByDouble(cropScale, cropScale, cropScale, 1),
                      child: Image.memory(bytes, fit: BoxFit.cover),
                    )
                  : Container(
                      color: bubbleColor ?? const Color(0xFF0098DA),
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

    final safeScale = cropScale.clamp(1.0, 3.0);
    final safeDx = cropOffsetX.clamp(-0.45, 0.45) * size;
    final safeDy = cropOffsetY.clamp(-0.45, 0.45) * size;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Transform.translate(
              offset: Offset(-size * 0.045, -size * 0.01),
              child: Transform.rotate(
                angle: math.pi / 4,
                child: Container(
                  margin: EdgeInsets.all(size * 0.21),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(size * 0.08),
                    border: Border.all(
                      color: isDark ? Colors.white.withValues(alpha: 0.85) : const Color(0xFF121820),
                      width: math.max(1.2, size * 0.022),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Transform.translate(
              offset: Offset(size * 0.03, 0),
              child: Transform.rotate(
                angle: math.pi / 4,
                child: Container(
                  margin: EdgeInsets.all(size * 0.22),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(size * 0.08),
                    child: bytes != null
                        ? Transform.rotate(
                            angle: -math.pi / 4,
                            child: Transform(
                              alignment: Alignment.center,
                              transform: Matrix4.identity()
                                ..translateByDouble(safeDx, safeDy, 0, 1)
                                ..scaleByDouble(safeScale * 1.38, safeScale * 1.38, safeScale * 1.38, 1),
                              child: Image.memory(
                                bytes,
                                fit: BoxFit.cover,
                                width: size,
                                height: size,
                              ),
                            ),
                          )
                        : Container(
                            color: emptyBg,
                            alignment: Alignment.center,
                            child: Transform.rotate(
                              angle: -math.pi / 4,
                              child: fallbackIcon ??
                                  Text(
                                    initial,
                                    style: TextStyle(
                                      color: const Color(0xFF121820),
                                      fontWeight: FontWeight.w800,
                                      fontSize: size * 0.26,
                                    ),
                                  ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
          if (shouldShowQuotes) ...[
            Positioned(
              left: size * 0.05,
              top: size * 0.14,
              child: _QuoteBadge(
                size: size * 0.22,
                isTop: true,
                isDark: isDark,
              ),
            ),
            Positioned(
              right: size * 0.05,
              bottom: size * 0.12,
              child: _QuoteBadge(
                size: size * 0.22,
                isTop: false,
                isDark: isDark,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QuoteBadge extends StatelessWidget {
  final double size;
  final bool isTop;
  final bool isDark;

  const _QuoteBadge({
    required this.size,
    required this.isTop,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDark ? const Color(0xFF0E141C) : Colors.white,
      ),
      alignment: Alignment.center,
      child: Icon(
        isTop ? Icons.format_quote_rounded : Icons.format_quote_rounded,
        size: size * 0.78,
        color: isDark ? Colors.white : const Color(0xFF121820),
      ),
    );
  }
}

class TauAvatarCropResult {
  final String photoBase64;
  final double scale;
  final double offsetX;
  final double offsetY;

  const TauAvatarCropResult({
    required this.photoBase64,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
  });
}

class TauAvatarCropDialog extends StatefulWidget {
  final Uint8List imageBytes;
  final String title;
  final double initialScale;
  final double initialOffsetX;
  final double initialOffsetY;

  const TauAvatarCropDialog({
    super.key,
    required this.imageBytes,
    this.title = 'Atur Posisi Foto Profil',
    this.initialScale = 1.0,
    this.initialOffsetX = 0.0,
    this.initialOffsetY = 0.0,
  });

  @override
  State<TauAvatarCropDialog> createState() => _TauAvatarCropDialogState();
}

class _TauAvatarCropDialogState extends State<TauAvatarCropDialog> {
  late double _scale;
  late double _offsetX;
  late double _offsetY;
  Offset _lastPan = Offset.zero;

  @override
  void initState() {
    super.initState();
    _scale = widget.initialScale.clamp(1.0, 2.8);
    _offsetX = widget.initialOffsetX.clamp(-0.4, 0.4);
    _offsetY = widget.initialOffsetY.clamp(-0.4, 0.4);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const previewSize = 240.0;

    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Geser foto untuk menyesuaikan posisi ke kotak, lalu atur zoom.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 14),
            GestureDetector(
              onPanStart: (d) => _lastPan = d.localPosition,
              onPanUpdate: (d) {
                final delta = d.localPosition - _lastPan;
                _lastPan = d.localPosition;
                setState(() {
                  _offsetX = (_offsetX + delta.dx / previewSize).clamp(-0.4, 0.4);
                  _offsetY = (_offsetY + delta.dy / previewSize).clamp(-0.4, 0.4);
                });
              },
              child: SizedBox(
                width: previewSize,
                height: previewSize,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Transform.translate(
                        offset: const Offset(-previewSize * 0.045, -previewSize * 0.01),
                        child: Transform.rotate(
                          angle: math.pi / 4,
                          child: Container(
                            margin: const EdgeInsets.all(previewSize * 0.21),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(previewSize * 0.08),
                              border: Border.all(
                                color: isDark ? Colors.white70 : const Color(0xFF121820),
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Transform.translate(
                        offset: const Offset(previewSize * 0.03, 0),
                        child: Transform.rotate(
                          angle: math.pi / 4,
                          child: Container(
                            margin: const EdgeInsets.all(previewSize * 0.22),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(previewSize * 0.08),
                              child: Transform.rotate(
                                angle: -math.pi / 4,
                                child: Transform(
                                  alignment: Alignment.center,
                                  transform: Matrix4.identity()
                                    ..translateByDouble(_offsetX * previewSize, _offsetY * previewSize, 0, 1)
                                    ..scaleByDouble(_scale * 1.38, _scale * 1.38, _scale * 1.38, 1),
                                  child: Image.memory(
                                    widget.imageBytes,
                                    fit: BoxFit.cover,
                                    width: previewSize,
                                    height: previewSize,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.zoom_out_rounded, size: 18),
                Expanded(
                  child: Slider(
                    min: 1.0,
                    max: 2.8,
                    value: _scale,
                    onChanged: (v) => setState(() => _scale = v),
                  ),
                ),
                const Icon(Icons.zoom_in_rounded, size: 18),
              ],
            ),
            TextButton.icon(
              onPressed: () => setState(() {
                _scale = 1.0;
                _offsetX = 0.0;
                _offsetY = 0.0;
              }),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Reset Posisi'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(
            context,
            TauAvatarCropResult(
              photoBase64: base64Encode(widget.imageBytes),
              scale: _scale,
              offsetX: _offsetX,
              offsetY: _offsetY,
            ),
          ),
          child: const Text('OK'),
        ),
      ],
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
