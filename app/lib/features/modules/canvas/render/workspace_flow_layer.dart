import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../../core/modules/module_runtime.dart';
import '../../../../core/theme/app_palette.dart';
import '../../../../core/workspace/workspace_model.dart';
import '../../workspace_colors.dart';
import '../../workspace_connections.dart';

/// Static wires and a separate, repaint-only overlay. The host never waits
/// for a pulse: the small visual stagger only indicates the order of hops.
class WorkspaceFlowLayer extends StatefulWidget {
  const WorkspaceFlowLayer({
    super.key,
    required this.project,
    required this.transfers,
    required this.connections,
  });

  final String project;
  final Stream<WorkspaceTransfer> transfers;
  final WorkspaceConnectionsPainter connections;

  @override
  State<WorkspaceFlowLayer> createState() => _WorkspaceFlowLayerState();
}

const _travel = Duration(milliseconds: 300);

class _WorkspaceFlowLayerState extends State<WorkspaceFlowLayer>
    with SingleTickerProviderStateMixin {
  final _frame = ValueNotifier(Duration.zero);
  final _starts = <WorkspaceLink, Duration>{};
  late final Ticker _ticker;
  late StreamSubscription<WorkspaceTransfer> _subscription;
  late Map<String, WorkspaceNode> _visible;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _indexNodes();
    _subscription = widget.transfers.listen(_accept);
  }

  void _indexNodes() {
    final wires = widget.connections;
    _visible = {
      for (final node in wires.nodes)
        if (!wires.dimmed(node)) node.id: node,
    };
  }

  @override
  void didUpdateWidget(WorkspaceFlowLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _indexNodes();
    if (oldWidget.transfers != widget.transfers) {
      _subscription.cancel();
      _subscription = widget.transfers.listen(_accept);
    }
    if (oldWidget.project != widget.project) _starts.clear();
    if (_starts.isNotEmpty &&
        widget.connections.links != oldWidget.connections.links) {
      final linked = widget.connections.links.toSet();
      _starts.removeWhere((link, _) => !linked.contains(link));
    }
  }

  void _accept(WorkspaceTransfer transfer) {
    final link = transfer.link;
    if (transfer.project != widget.project ||
        !_visible.containsKey(link.source) ||
        !_visible.containsKey(link.target) ||
        _starts.containsKey(link) ||
        _starts.length >= 512) {
      return;
    }
    // Coalesce bursts rather than restarting a pulse at its source on every
    // packet. Even a continuous stream therefore reaches the other endpoint.
    if (!_ticker.isActive) {
      _frame.value = Duration.zero;
      _ticker.start();
    }
    _starts[link] =
        _frame.value + Duration(milliseconds: math.min(3, transfer.depth) * 80);
  }

  void _tick(Duration elapsed) {
    _starts.removeWhere((_, start) => elapsed - start >= _travel);
    _frame.value = elapsed;
    if (_starts.isEmpty) _ticker.stop();
  }

  @override
  void dispose() {
    _subscription.cancel();
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      CustomPaint(painter: widget.connections),
      RepaintBoundary(
        child: CustomPaint(
          willChange: true,
          painter: _PulsePainter(
            widget.connections,
            _visible,
            _starts,
            _frame,
            context.palette.text,
            MediaQuery.disableAnimationsOf(context),
          ),
        ),
      ),
    ],
  );
}

class _PulsePainter extends CustomPainter {
  _PulsePainter(
    this.wires,
    this.nodes,
    this.starts,
    this.frame,
    this.ink,
    this.still,
  ) : super(repaint: Listenable.merge([frame, wires.dragOffset]));

  final WorkspaceConnectionsPainter wires;
  final Map<String, WorkspaceNode> nodes;
  final Map<WorkspaceLink, Duration> starts;
  final ValueNotifier<Duration> frame;
  final Color ink;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    if (starts.isEmpty) return;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final entry in starts.entries) {
      final t =
          (frame.value - entry.value).inMicroseconds / _travel.inMicroseconds;
      if (t < 0 || t >= 1) continue;
      final link = entry.key;
      final source = nodes[link.source], target = nodes[link.target];
      if (source == null || target == null) continue;
      final from = wires.endpoint(source, link.output, true);
      final to = wires.endpoint(target, link.input, false);
      final color = Color.lerp(
        source.portColor(link.output, true).tint ?? ink,
        target.portColor(link.input, false).tint ?? ink,
        still ? .5 : t,
      )!;
      if (still) {
        canvas.drawPath(
          workspaceConnectionPath(from, to),
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = color,
        );
        continue;
      }
      final head = workspaceConnectionPoint(from, to, t);
      var previous = head;
      for (var i = 1; i <= 6; i++) {
        final p = workspaceConnectionPoint(from, to, math.max(0, t - i * .035));
        canvas.drawLine(
          previous,
          p,
          paint
            ..strokeWidth = 5
            ..color = color.withAlpha(200 - i * 30),
        );
        previous = p;
      }
      canvas.drawCircle(head, 8, paint..color = color.withAlpha(62));
      canvas.drawCircle(head, 4.5, paint..color = color);
      canvas.drawCircle(head, 2.5, paint..color = ink);
    }
  }

  @override
  bool shouldRepaint(_PulsePainter oldDelegate) =>
      starts.isNotEmpty ||
      oldDelegate.starts.isNotEmpty ||
      oldDelegate.wires != wires;
}
