import 'package:flutter/widgets.dart';

/// Google's mark in its own colours, as in the approved design.
class GoogleMark extends StatelessWidget {
  const GoogleMark({super.key});
  @override
  Widget build(BuildContext context) => const ExcludeSemantics(
    child: CustomPaint(size: Size.square(20), painter: _Mark()),
  );
}

class _Mark extends CustomPainter {
  const _Mark();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    canvas.drawPath(
      Path()
        ..moveTo(23.745, 12.27)
        ..cubicTo(23.745, 11.57, 23.685, 10.87, 23.555, 10.2)
        ..lineTo(12, 10.2)
        ..lineTo(12, 14.71)
        ..lineTo(18.6, 14.71)
        ..cubicTo(18.31, 16.23, 17.46, 17.53, 16.2, 18.39)
        ..lineTo(16.2, 21.44)
        ..lineTo(20.08, 21.44)
        ..cubicTo(22.35, 19.35, 23.745, 16.27, 23.745, 12.27)
        ..close(),
      Paint()..color = const Color(0xFF4285F4),
    );
    canvas.drawPath(
      Path()
        ..moveTo(12, 24)
        ..cubicTo(15.24, 24, 17.95, 22.92, 19.93, 21.09)
        ..lineTo(16.05, 18.04)
        ..cubicTo(14.97, 18.76, 13.6, 19.2, 12, 19.2)
        ..cubicTo(8.88, 19.2, 6.23, 17.09, 5.28, 14.24)
        ..lineTo(1.29, 14.24)
        ..lineTo(1.29, 17.38)
        ..cubicTo(3.26, 21.3, 7.31, 24, 12, 24)
        ..close(),
      Paint()..color = const Color(0xFF34A853),
    );
    canvas.drawPath(
      Path()
        ..moveTo(5.28, 14.24)
        ..cubicTo(5.04, 13.52, 4.9, 12.75, 4.9, 12)
        ..cubicTo(4.9, 11.25, 5.04, 10.48, 5.28, 9.76)
        ..lineTo(5.28, 6.62)
        ..lineTo(1.29, 6.62)
        ..cubicTo(0.47, 8.24, 0, 10.06, 0, 12)
        ..cubicTo(0, 13.94, 0.47, 15.76, 1.29, 17.38)
        ..lineTo(5.28, 14.24)
        ..close(),
      Paint()..color = const Color(0xFFFBBC05),
    );
    canvas.drawPath(
      Path()
        ..moveTo(12, 4.75)
        ..cubicTo(13.77, 4.75, 15.35, 5.36, 16.6, 6.55)
        ..lineTo(20.02, 3.13)
        ..cubicTo(17.95, 1.19, 15.24, 0, 12, 0)
        ..cubicTo(7.31, 0, 3.26, 2.7, 1.29, 6.62)
        ..lineTo(5.28, 9.76)
        ..cubicTo(6.23, 6.91, 8.88, 4.8, 12, 4.8)
        ..close(),
      Paint()..color = const Color(0xFFEA4335),
    );
  }

  @override
  bool shouldRepaint(_Mark old) => false;
}
