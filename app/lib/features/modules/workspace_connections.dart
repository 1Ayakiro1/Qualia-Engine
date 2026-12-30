import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/workspace/workspace_model.dart';
import 'workspace_colors.dart';

/// A connection inherits endpoint colors; uncolored endpoints stay neutral.
/// The gradient is anchored to actual ports, including reversed/vertical edges.
Paint workspaceConnectionPaint(
  Offset from,
  Offset to,
  Color output,
  Color input,
) {
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..isAntiAlias = true
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 2.2
    ..color = output;
  if (output != input && (to - from).distanceSquared > .001) {
    paint.shader = ui.Gradient.linear(from, to, [output, input]);
  }
  return paint;
}

double _bend(Offset from, Offset to) {
  final direction = to.dx >= from.dx ? 1.0 : -1.0;
  return direction * math.max(60.0, (to.dx - from.dx).abs() * .45);
}

/// Same cubic as the stroke, evaluated without flattening a Path each frame.
Offset workspaceConnectionPoint(Offset from, Offset to, double t) {
  final lerp = t * t * (3 - 2 * t);
  final offset = 3 * t * (1 - t) * (1 - 2 * t) * _bend(from, to);
  return Offset(
    from.dx + (to.dx - from.dx) * lerp + offset,
    from.dy + (to.dy - from.dy) * lerp,
  );
}

Path workspaceConnectionPath(Offset from, Offset to) {
  final bend = _bend(from, to);
  return Path()
    ..moveTo(from.dx, from.dy)
    ..cubicTo(from.dx + bend, from.dy, to.dx - bend, to.dy, to.dx, to.dy);
}

void paintWorkspaceConnection(
  Canvas canvas,
  Offset from,
  Offset to,
  Color output,
  Color input,
) {
  canvas.drawPath(
    workspaceConnectionPath(from, to),
    workspaceConnectionPaint(from, to, output, input),
  );
}

class WorkspaceConnectionsPainter extends CustomPainter {
  const WorkspaceConnectionsPainter({
    required this.nodes,
    required this.links,
    required this.neutral,
    this.dragOffset,
    this.dragIds = const {},
    this.pendingNode,
    this.pendingPort,
    this.pendingOutput = false,
    this.wireEnd,
    this.dimmedModuleIds = const {},
    this.dimmedNodeIds = const {},
  }) : super(repaint: dragOffset);
  final ValueNotifier<Offset>? dragOffset;
  final Set<String> dragIds;
  final List<WorkspaceNode> nodes;
  final List<WorkspaceLink> links;
  final Color neutral;
  final String? pendingNode;
  final String? pendingPort;
  final bool pendingOutput;
  final Offset? wireEnd;
  final Set<String> dimmedModuleIds;
  final Set<String> dimmedNodeIds;

  Offset endpoint(WorkspaceNode node, String port, bool output) =>
      node.portPosition(port, output) +
      (dragIds.contains(node.id)
          ? dragOffset?.value ?? Offset.zero
          : Offset.zero);

  bool dimmed(WorkspaceNode node) =>
      dimmedNodeIds.contains(node.id) ||
      dimmedModuleIds.contains(node.module.id) ||
      node.settings['enabled'] == false;

  @override
  void paint(Canvas canvas, Size size) {
    if (links.isEmpty && pendingNode == null) return;
    final byId = {for (final node in nodes) node.id: node};
    for (final link in links) {
      final source = byId[link.source];
      final target = byId[link.target];
      if (source == null || target == null) continue;
      final alpha = dimmed(source) || dimmed(target) ? 70 : 255;
      paintWorkspaceConnection(
        canvas,
        endpoint(source, link.output, true),
        endpoint(target, link.input, false),
        (source.portColor(link.output, true).tint ?? neutral).withAlpha(alpha),
        (target.portColor(link.input, false).tint ?? neutral).withAlpha(alpha),
      );
    }
    final node = byId[pendingNode];
    if (node != null && pendingPort != null && wireEnd != null) {
      final port = endpoint(node, pendingPort!, pendingOutput);
      final tint = node.portColor(pendingPort!, pendingOutput).tint ?? neutral;
      paintWorkspaceConnection(
        canvas,
        pendingOutput ? port : wireEnd!,
        pendingOutput ? wireEnd! : port,
        (pendingOutput ? tint : neutral).withAlpha(130),
        (pendingOutput ? neutral : tint).withAlpha(130),
      );
    }
  }

  @override
  bool shouldRepaint(covariant WorkspaceConnectionsPainter oldDelegate) =>
      oldDelegate.nodes != nodes ||
      oldDelegate.dragIds != dragIds ||
      oldDelegate.dragOffset != dragOffset ||
      oldDelegate.links != links ||
      oldDelegate.neutral != neutral ||
      oldDelegate.pendingNode != pendingNode ||
      oldDelegate.pendingPort != pendingPort ||
      oldDelegate.pendingOutput != pendingOutput ||
      oldDelegate.wireEnd != wireEnd ||
      oldDelegate.dimmedModuleIds != dimmedModuleIds ||
      oldDelegate.dimmedNodeIds != dimmedNodeIds;
}
