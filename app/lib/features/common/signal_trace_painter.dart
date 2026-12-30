import 'dart:math' as math;

import 'package:flutter/material.dart';

class SignalTracePainter extends CustomPainter {
  SignalTracePainter(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final background = Paint()..color = color.withValues(alpha: .06);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(10)),
      background,
    );
    if (values.length < 2) return;
    final min = values.reduce(math.min), max = values.reduce(math.max);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = i / (values.length - 1) * size.width;
      final fraction = max == min ? .5 : (values[i] - min) / (max - min);
      final y = size.height - (fraction * (size.height - 12) + 6);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant SignalTracePainter old) =>
      old.values != values || old.color != color;
}
