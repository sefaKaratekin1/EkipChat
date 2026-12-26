import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

/// Minimalist Nested "eC" EkipChat brand mark (warm matte beige + ink black).
class EkipChatLogo extends StatelessWidget {
  final double size;
  final double? borderRadius;
  final bool showShadow;

  const EkipChatLogo({
    super.key,
    this.size = 42,
    this.borderRadius,
    this.showShadow = false,
  });

  static const Color backgroundColor = Color(0xFFEFEAE0);
  static const Color foregroundColor = Color(0xFF111111);

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? (size * 0.24);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: showShadow
            ? [
                BoxShadow(
                  color: foregroundColor.withValues(alpha: 0.16),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      child: CustomPaint(
        size: Size.square(size),
        painter: const _EkipChatLogoPainter(),
      ),
    );
  }
}

class _EkipChatLogoPainter extends CustomPainter {
  const _EkipChatLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 1024.0;
    final center = Offset(512.0 * s, 512.0 * s);

    // Outer "C" circle arc (opening ±42° on the right)
    final outerPaint = Paint()
      ..color = EkipChatLogo.foregroundColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 66.0 * s
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    const openRad = 42.0 * math.pi / 180.0;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: 295.0 * s),
      -openRad,
      -(2.0 * math.pi - 2.0 * openRad),
      false,
      outerPaint,
    );

    // Inner lowercase "e" (crossbar + concentric counter-clockwise arc stopping at +42°)
    final innerPaint = Paint()
      ..color = EkipChatLogo.foregroundColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 60.0 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final ePath = Path()
      ..moveTo(380.0 * s, 512.0 * s)
      ..lineTo(644.0 * s, 512.0 * s)
      ..arcTo(
        Rect.fromCircle(center: center, radius: 132.0 * s),
        0.0,
        -(2.0 * math.pi - openRad),
        false,
      );
    canvas.drawPath(ePath, innerPaint);
  }

  @override
  bool shouldRepaint(covariant _EkipChatLogoPainter oldDelegate) => false;
}
