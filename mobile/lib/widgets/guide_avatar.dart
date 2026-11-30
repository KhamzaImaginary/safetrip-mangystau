import 'package:flutter/material.dart';

/// Guide AI / Гид ИИ / Гид ЖИ - the companion's icon: a simple smiley face.
class GuideAvatar extends StatelessWidget {
  const GuideAvatar({super.key, this.size = 40, this.color = const Color(0xFFFFC928)});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: size, height: size, child: CustomPaint(painter: _SmileyPainter(color)));
}

class _SmileyPainter extends CustomPainter {
  _SmileyPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final c = Offset(size.width / 2, size.height / 2);
    final ink = Paint()
      ..color = const Color(0xFF1F2328)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.09
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r * 0.96, Paint()..color = color);
    canvas.drawCircle(c, r * 0.96, ink);
    final eye = Paint()..color = const Color(0xFF1F2328);
    canvas.drawCircle(c + Offset(-r * 0.33, -r * 0.22), r * 0.11, eye);
    canvas.drawCircle(c + Offset(r * 0.33, -r * 0.22), r * 0.11, eye);
    canvas.drawArc(Rect.fromCircle(center: c + Offset(0, r * 0.02), radius: r * 0.52), 0.35, 2.44, false, ink);
  }

  @override
  bool shouldRepaint(_SmileyPainter old) => old.color != color;
}
