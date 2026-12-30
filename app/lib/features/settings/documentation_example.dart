import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/runtime/eeg_replay_data.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/desktop_metrics.dart';
import '../../core/workspace/visual_work.dart';
import '../../core/workspace/workspace_model.dart';
import '../../l10n/app_strings.dart';
import '../common/widgets.dart';
import '../modules/workspace_colors.dart';

/// Preview the first two replay samples without starting a session or touching
/// the current workspace. Only the explicit Open action enters the live graph.
class DocumentationExample extends StatefulWidget {
  const DocumentationExample({super.key, this.onOpen});
  final VoidCallback? onOpen;

  @override
  State<DocumentationExample> createState() => _DocumentationExampleState();
}

class _DocumentationExampleState extends State<DocumentationExample> {
  int _window = 0;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final palette = context.palette;
    final left = eegLeftShare[_window];
    final right = 1000 - left;
    final upper = left >= right;
    final ru = Localizations.localeOf(context).languageCode == 'ru';
    String percent(int value) {
      final number = (value / 10).toStringAsFixed(1);
      return '${ru ? number.replaceAll('.', ',') : number}%';
    }

    final labels = [l.docsFirstWindow, l.docsSecondWindow];
    return DesktopPane(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: widget.onOpen != null
                          ? IntrinsicWidth(
                              child: DesktopIconButton(
                                key: const ValueKey(
                                  'open documentation example',
                                ),
                                icon: AppIcons.arrowUpRight,
                                tooltip: l.docsOpenExample,
                                label: constraints.maxWidth >= 440
                                    ? l.docsOpenExample
                                    : constraints.maxWidth >= 345
                                    ? VisualWork.name
                                    : null,
                                onPressed: widget.onOpen,
                              ),
                            )
                          : const Padding(
                              padding: EdgeInsets.only(left: 8),
                              child: Text(
                                VisualWork.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DesktopMetrics.actionLabel,
                              ),
                            ),
                    ),
                  ),
                  for (final (index, label) in labels.indexed)
                    DesktopHoverTile(
                      key: ValueKey('example window $index'),
                      label: label,
                      selected: _window == index,
                      selectedColor: palette.hover,
                      onTap: () => setState(() => _window = index),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Text(
                          label,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: index == _window
                                    ? palette.text
                                    : palette.mutedText,
                              ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 2),
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(9),
              ),
              child: ColoredBox(
                color: palette.searchField,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = math.max(constraints.maxWidth, 392.0);
                    final nodeWidth = (width * .23).clamp(96.0, 136.0);
                    final blue = WorkspaceNodeColor.blue.tint!;
                    final green = WorkspaceNodeColor.green.tint!;
                    final orange = WorkspaceNodeColor.orange.tint!;
                    Widget node(
                      String title,
                      String values,
                      Color color, {
                      bool active = true,
                    }) => Container(
                      width: nodeWidth,
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 10,
                      ),
                      decoration: BoxDecoration(
                        color: palette.panel,
                        borderRadius: DesktopMetrics.controlRadius,
                        border: Border.all(
                          color: color.withAlpha(active ? 145 : 40),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: active
                                      ? Color.lerp(
                                          color,
                                          palette.text,
                                          palette.isDark ? 0 : .62,
                                        )
                                      : palette.mutedText,
                                ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            values,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ],
                      ),
                    );
                    return FittedBox(
                      fit: BoxFit.scaleDown,
                      child: SizedBox(
                        width: width,
                        height: 172,
                        child: CustomPaint(
                          painter: _ExampleLinks(upper, nodeWidth, palette),
                          child: Stack(
                            children: [
                              Positioned(
                                left: 18,
                                top: 0,
                                bottom: 0,
                                child: Center(
                                  child: node(
                                    l.docsEeg,
                                    'L   ${percent(left)}\nR   ${percent(right)}',
                                    blue,
                                  ),
                                ),
                              ),
                              Center(child: node('IF', 'L ≥ R', blue)),
                              Positioned(
                                right: 18,
                                top: 14,
                                child: node(
                                  '${l.logicScript} L',
                                  upper ? percent(left) : '—',
                                  green,
                                  active: upper,
                                ),
                              ),
                              Positioned(
                                right: 18,
                                bottom: 14,
                                child: node(
                                  '${l.logicScript} R',
                                  upper ? '—' : percent(right),
                                  orange,
                                  active: !upper,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExampleLinks extends CustomPainter {
  const _ExampleLinks(this.upper, this.nodeWidth, this.palette);
  final bool upper;
  final double nodeWidth;
  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final dots = Paint()..color = palette.mutedText.withAlpha(48);
    for (var y = 8.0; y < size.height; y += 14) {
      for (var x = 8.0; x < size.width; x += 14) {
        canvas.drawCircle(Offset(x, y), .85, dots);
      }
    }
    final center = size.center(Offset.zero);
    final origin = 18 + nodeWidth;
    final target = size.width - origin;
    final blue = WorkspaceNodeColor.blue.tint!;
    final line = Paint()
      ..color = blue
      ..strokeWidth = 1.6;
    final end = center.dx - nodeWidth / 2;
    canvas.drawLine(Offset(origin, center.dy), Offset(end, center.dy), line);
    canvas.drawCircle(Offset((origin + end) / 2, center.dy), 3.5, line);
    for (final top in [true, false]) {
      final x = center.dx + nodeWidth / 2;
      final y = center.dy + (top ? -10 : 10);
      final to = center.dy + (top ? -43 : 43);
      final color = top
          ? WorkspaceNodeColor.green.tint!
          : WorkspaceNodeColor.orange.tint!;
      final mid = (x + target) / 2;
      canvas.drawPath(
        Path()
          ..moveTo(x, y)
          ..cubicTo(mid, y, mid, to, target, to),
        line
          ..style = PaintingStyle.stroke
          ..color = color.withAlpha(top == upper ? 255 : 62),
      );
    }
  }

  @override
  bool shouldRepaint(_ExampleLinks oldDelegate) =>
      oldDelegate.upper != upper ||
      oldDelegate.nodeWidth != nodeWidth ||
      oldDelegate.palette != palette;
}
