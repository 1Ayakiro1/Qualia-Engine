import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/app_palette.dart';
import '../../../../core/theme/desktop_metrics.dart';
import '../../../../core/workspace/workspace_model.dart';
import '../../../../l10n/app_strings.dart';
import '../../../../state/workspace_state.dart';
import '../../../common/signal_trace_painter.dart';
import '../../../common/widgets.dart';
import '../../workspace_colors.dart';

/// Logic ports are fixed. Use their spare control row for the most recent
/// emitted port and a bounded numeric trace, without dumping object payloads.
class LogicOutputStrip extends StatelessWidget {
  const LogicOutputStrip(this.node, {super.key});
  final WorkspaceNode node;

  @override
  Widget build(BuildContext context) {
    if (node.isEegReplay) return _ReplayControl(node);
    final port = node.runtimeValues['lastPort'];
    final value = node.runtimeValues['lastOutput'];
    final status = node.runtimeStatus;
    if (status != 'running' || port is! String) {
      return Center(
        child: Text(
          status == 'running'
              ? 'drop'
              : status == null || status == 'idle'
              ? '—'
              : status,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: context.palette.mutedText),
        ),
      );
    }
    final color = node.portColor(port, true).tint ?? context.palette.text;
    final history = node.runtimeHistory['lastOutput'];
    return Padding(
      padding: DesktopMetrics.controlPadding,
      child: Row(
        children: [
          Icon(AppIcons.waveform, color: color, size: DesktopMetrics.icon),
          const SizedBox(width: DesktopMetrics.gap),
          Flexible(
            child: Text(
              node.portLabel(port, true),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (value is num && value.isFinite) ...[
            const SizedBox(width: DesktopMetrics.gap),
            Expanded(
              child: CustomPaint(
                size: const Size.fromHeight(DesktopMetrics.compact),
                painter: SignalTracePainter(
                  history == null ? const [] : List.of(history),
                  color,
                ),
              ),
            ),
            const SizedBox(width: DesktopMetrics.gap),
            Text(
              value.toString().length <= 8
                  ? value.toString()
                  : value.toStringAsPrecision(4),
              style: TextStyle(
                color: context.palette.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReplayControl extends ConsumerWidget {
  const _ReplayControl(this.node);
  final WorkspaceNode node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = node.runtimeStatus == 'running';
    final frame = node.runtimeValues['lastOutput'];
    String share(String side) {
      final value = frame is Map ? frame[side] : null;
      return value is num ? '${value.toStringAsFixed(1)}%' : '—';
    }

    return Padding(
      padding: DesktopMetrics.controlPadding,
      child: Row(
        children: [
          DesktopIconButton(
            key: ValueKey('workspace replay ${node.id}'),
            size: DesktopMetrics.compact,
            icon: playing ? AppIcons.pause : AppIcons.play,
            tooltip: playing
                ? context.l10n.textPause15
                : frame == null
                ? context.l10n.textStart283
                : context.l10n.textResume14,
            onPressed: node.runtimeStatus == 'stopped'
                ? null
                : () => ref.read(workspaceProvider.notifier).toggleReplay(node),
          ),
          const SizedBox(width: DesktopMetrics.inset),
          Flexible(
            child: Text(
              'L  ${share('left')}     R  ${share('right')}',
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
