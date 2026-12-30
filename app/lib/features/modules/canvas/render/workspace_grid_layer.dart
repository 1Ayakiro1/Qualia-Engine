import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../../core/render/render_preferences.dart';
import '../../../../core/theme/desktop_metrics.dart';
import '../../workspace_grid.dart';

const canvasRulerExtent = 22.0;

/// Owned by one viewport. Panning shifts the repeating pattern, without
/// reprojecting every dot or laying out identical tick labels each frame.
class WorkspaceGridCache {
  final _points = <WorkspaceGridLevel, Float32List>{};
  final _labels = <int, TextPainter>{};
  Size _extent = Size.zero;
  Color? _color;

  Float32List dots(WorkspaceGridLevel level, Size extent) {
    if (_extent != extent) {
      _extent = extent;
      _points.clear();
    }
    return _points.putIfAbsent(level, () {
      final step = level.spacing;
      final period = WorkspaceGridLevel.levels.first.spacing;
      final points = <double>[];
      for (var x = -period; x <= extent.width + step; x += step) {
        for (var y = -period; y <= extent.height + step; y += step) {
          if (step < period && x % (2 * step) == 0 && y % (2 * step) == 0) {
            continue;
          }
          points
            ..add(x)
            ..add(y);
        }
      }
      return Float32List.fromList(points);
    });
  }

  TextPainter label(int value, Color color) {
    if (_color != color) {
      _clearLabels();
      _color = color;
    }
    return _labels.putIfAbsent(value, () {
      if (_labels.length >= 128) _labels.remove(_labels.keys.first)!.dispose();
      return TextPainter(
        text: TextSpan(
          text: '$value',
          style: TextStyle(color: color, fontSize: DesktopMetrics.caption),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }

  void _clearLabels() {
    for (final label in _labels.values) {
      label.dispose();
    }
    _labels.clear();
  }

  void dispose() {
    _clearLabels();
    _points.clear();
  }
}

class WorkspaceGridPainter extends CustomPainter {
  WorkspaceGridPainter({
    required this.controller,
    required this.cache,
    required this.color,
    required this.background,
    this.rulersOnly = false,
    this.fadeScale,
    this.quality = RenderQuality.balanced,
  }) : super(repaint: controller);

  final TransformationController controller;
  final WorkspaceGridCache cache;
  final Color color;
  final Color background;
  final bool rulersOnly;
  final double? fadeScale;
  final RenderQuality quality;

  @override
  void paint(Canvas canvas, Size size) {
    final transform = controller.value;
    final scale = transform.getMaxScaleOnAxis();
    if (scale <= 0 || !scale.isFinite) return;
    final tx = transform.storage[12];
    final ty = transform.storage[13];
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (!rulersOnly) {
      final period = WorkspaceGridLevel.levels.first.spacing * scale;
      canvas.translate(tx % period, ty % period);
      canvas.scale(scale);
      final paint = Paint()
        ..strokeWidth = (quality == RenderQuality.high ? 2 : 1.5) / scale
        ..strokeCap = StrokeCap.round;
      for (final level in WorkspaceGridLevel.levels) {
        final alpha = (85 * level.opacity(fadeScale ?? scale)).round();
        if (alpha == 0) continue;
        paint.color = color.withAlpha(alpha);
        canvas.drawRawPoints(
          ui.PointMode.points,
          cache.dots(level, size / scale),
          paint,
        );
        if (quality == RenderQuality.low) break;
      }
    } else {
      const ruler = canvasRulerExtent;
      final surface = Paint()..color = background;
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, ruler), surface);
      canvas.drawRect(Rect.fromLTWH(0, 0, ruler, size.height), surface);
      final ticks = Paint()..color = color.withAlpha(90);
      final step = (120 / scale / 24).ceil() * 24.0;
      for (
        var x = ((ruler - tx) / scale / step).ceil() * step;
        x * scale + tx <= size.width;
        x += step
      ) {
        final dx = x * scale + tx;
        canvas.drawLine(Offset(dx, ruler - 4), Offset(dx, ruler), ticks);
        cache.label((x - 5000).round(), color).paint(canvas, Offset(dx + 4, 4));
      }
      for (
        var y = ((ruler - ty) / scale / step).ceil() * step;
        y * scale + ty <= size.height;
        y += step
      ) {
        final dy = y * scale + ty;
        canvas.drawLine(Offset(ruler - 4, dy), Offset(ruler, dy), ticks);
        canvas.save();
        canvas.translate(4, dy - 4);
        canvas.rotate(-math.pi / 2);
        cache.label((y - 5000).round(), color).paint(canvas, Offset.zero);
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant WorkspaceGridPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.cache != cache ||
      oldDelegate.color != color ||
      oldDelegate.background != background ||
      oldDelegate.fadeScale != fadeScale ||
      oldDelegate.quality != quality ||
      oldDelegate.rulersOnly != rulersOnly;
}
