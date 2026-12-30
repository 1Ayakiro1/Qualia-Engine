import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/runtime/headset_signal.dart';
import '../../core/runtime/runtime_events.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/desktop_metrics.dart';
import '../../l10n/app_strings.dart';
import '../../state/headset.dart';
import '../common/signal_trace_painter.dart';
import '../common/widgets.dart';

class HeadsetSettings extends StatefulWidget {
  const HeadsetSettings({
    super.key,
    required this.session,
    required this.onApply,
    required this.bind,
  });
  final HeadsetSession session;
  final ValueChanged<HeadsetProfile> onApply;
  final bool bind;
  @override
  State<HeadsetSettings> createState() => _HeadsetSettingsState();
}

class _HeadsetSettingsState extends State<HeadsetSettings> {
  late List<String> labels;
  late Set<int> selected;
  late double gain;
  late bool average, sync;
  late int tolerance, offset;
  bool reset = false;

  @override
  void initState() {
    super.initState();
    _load(widget.session.profile!);
  }

  void _load(HeadsetProfile profile) {
    labels = profile.labels;
    selected = profile.selected.toSet();
    gain = profile.gain;
    average = profile.averageReference;
    sync = profile.sync;
    tolerance = profile.toleranceMs;
    offset = profile.offsetMs;
  }

  Future<void> _editLabels() async {
    final l = context.l10n;
    var value = labels.join(', ');
    final form = GlobalKey<FormState>();
    List<String> parse() => value.split(',').map((s) => s.trim()).toList();
    final updated = await showDialog<List<String>>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.headsetEditLabels),
        scrollable: true,
        content: SizedBox(
          width: 450,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${l.headsetLabels} (${labels.length})'),
                const SizedBox(height: 12),
                TextFormField(
                  autofocus: true,
                  initialValue: value,
                  minLines: 2,
                  maxLines: 8,
                  decoration: InputDecoration(
                    labelText: l.headsetChannels,
                    errorMaxLines: 4,
                  ),
                  onChanged: (s) => value = s,
                  validator: (_) {
                    final list = parse();
                    return list.length != labels.length ||
                            list.any((s) => s.isEmpty || s.length > 16) ||
                            list.map((s) => s.toLowerCase()).toSet().length !=
                                labels.length
                        ? l.headsetLabelsError
                        : null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.textCancel198),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, parse());
              }
            },
            child: Text(l.textSave203),
          ),
        ],
      ),
    );
    if (mounted && updated != null) setState(() => labels = updated);
  }

  void _toggle(int i) => setState(() {
    if (selected.contains(i)) {
      if (selected.length > 1) selected.remove(i);
    } else {
      selected.add(i);
    }
    if (selected.length < 2) average = false;
  });

  Widget _slider(
    String label,
    String unit,
    double value,
    double min,
    double max,
    int divisions,
    ValueChanged<double> onChanged,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('$label   $unit'),
      Semantics(
        label: label,
        child: Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          label: unit,
          onChanged: onChanged,
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final initial = widget.session.profile!;
    final draft = HeadsetProfile(
      labels: labels,
      selected: selected,
      gain: gain,
      averageReference: average,
      sync: sync,
      toleranceMs: tolerance,
      offsetMs: offset,
    );
    final keepMotor =
        !reset &&
        listEquals(initial.labels, labels) &&
        setEquals(initial.selected.toSet(), selected) &&
        initial.gain == gain &&
        initial.averageReference == average;
    final map = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${l.headsetChannels}   ${selected.length}/${labels.length}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 10),
        _Electrodes(labels: labels, selected: selected, onToggle: _toggle),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: selected.length == labels.length
                  ? null
                  : () => setState(
                      () =>
                          selected = Iterable<int>.generate(labels.length)
                              .toSet(),
                    ),
              child: Text(l.headsetAll),
            ),
            TextButton(
              onPressed: _editLabels,
              child: Text(l.headsetEditLabels),
            ),
          ],
        ),
      ],
    );
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Preview(session: widget.session, profile: draft),
        const SizedBox(height: 12),
        _slider(
          l.headsetGain,
          '×${gain.toStringAsFixed(1)}',
          gain,
          .1,
          10,
          99,
          (v) => setState(() => gain = (v * 10).round() / 10),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l.headsetAverage),
          value: average,
          onChanged: selected.length < 2
              ? null
              : (v) => setState(() => average = v!),
        ),
        if (!widget.session.demoActive) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.headsetSync),
            value: sync,
            onChanged: (v) => setState(() => sync = v!),
          ),
          if (sync)
            _slider(
              l.headsetTolerance,
              '$tolerance ms',
              tolerance.toDouble(),
              1,
              50,
              49,
              (v) => setState(() => tolerance = v.round()),
            ),
        ],
        const SizedBox(height: 8),
        _slider(
          l.headsetOffset,
          '$offset ms',
          offset.toDouble(),
          -250,
          250,
          500,
          (v) => setState(() => offset = v.round()),
        ),
        if (!keepMotor && initial.motor != null) Text(l.headsetRecalibrate),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (_, constraints) => constraints.maxWidth < 630
              ? Column(children: [map, const SizedBox(height: 16), controls])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: map),
                    const SizedBox(width: 32),
                    Expanded(child: controls),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            TextButton(
              onPressed: () => setState(() {
                reset = true;
                _load(
                  HeadsetProfile.initial(
                    labels.length,
                    demo: widget.session.demoActive,
                  ),
                );
              }),
              child: Text(l.headsetReset),
            ),
            FilledButton(
              onPressed: widget.session.busy
                  ? null
                  : () => widget.onApply(
                      keepMotor ? draft.withMotor(initial.motor) : draft,
                    ),
              child: Text(widget.bind ? l.headsetBind : l.headsetSave),
            ),
          ],
        ),
      ],
    );
  }
}

/// Preview the draft locally. It never changes the running workspace signal.
class _Preview extends StatefulWidget {
  const _Preview({required this.session, required this.profile});
  final HeadsetSession session;
  final HeadsetProfile profile;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late final StreamSubscription<RuntimeSignalBlock> _blocks;
  final _values = <double>[];
  int _pending = 0;
  bool _paused = false;
  @override
  void initState() {
    super.initState();
    _blocks = widget.session.preview.listen(_receive);
  }

  @override
  void didUpdateWidget(_Preview old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.profile.selected, widget.profile.selected) ||
        old.profile.averageReference != widget.profile.averageReference ||
        widget.session.issue == HeadsetIssue.lost) {
      _values.clear();
    }
  }

  void _receive(RuntimeSignalBlock block) {
    if (_paused) return;
    final p = widget.profile;
    final count = block.sampleRate.round().clamp(2, 512);
    for (var i = math.max(0, block.frames - count); i < block.frames; i++) {
      final base = i * block.channels;
      _values.add(
        block.samples[base + p.selected.first] -
            p.referenceAt(block.samples, base),
      );
    }
    if (_values.length > count) _values.removeRange(0, _values.length - count);
    _pending += block.frames;
    if (_pending >= block.sampleRate / 10) setState(() => _pending = 0);
  }

  @override
  void dispose() {
    _blocks.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final values = [for (final sample in _values) sample * widget.profile.gain];
    final rms = values.isEmpty
        ? null
        : math.sqrt(
            values.fold<double>(0, (sum, v) => sum + v * v) / values.length,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${widget.profile.labels[widget.profile.selected.first]} · ${rms == null ? context.l10n.headsetWaiting : 'RMS ${rms.toStringAsPrecision(4)}'}',
              ),
            ),
            DesktopIconButton(
              icon: _paused ? AppIcons.play : AppIcons.pause,
              tooltip: _paused
                  ? context.l10n.textResume14
                  : context.l10n.textPause15,
              onPressed: () => setState(() {
                _paused = !_paused;
                if (!_paused) _values.clear();
              }),
            ),
          ],
        ),
        SizedBox(
          height: 72,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: SignalTracePainter(values, context.palette.text),
            ),
          ),
        ),
      ],
    );
  }
}

class _Electrodes extends StatelessWidget {
  const _Electrodes({
    required this.labels,
    required this.selected,
    required this.onToggle,
  });
  final List<String> labels;
  final Set<int> selected;
  final ValueChanged<int> onToggle;
  static const positions = {
    'fp1': Offset(.36, .15),
    'fp2': Offset(.64, .15),
    'f7': Offset(.16, .32),
    'f3': Offset(.33, .32),
    'fz': Offset(.5, .32),
    'f4': Offset(.67, .32),
    'f8': Offset(.84, .32),
    't7': Offset(.1, .5),
    'c3': Offset(.3, .5),
    'cz': Offset(.5, .5),
    'c4': Offset(.7, .5),
    't8': Offset(.9, .5),
    'p7': Offset(.16, .68),
    'p3': Offset(.33, .68),
    'pz': Offset(.5, .68),
    'p4': Offset(.67, .68),
    'p8': Offset(.84, .68),
    'o1': Offset(.36, .85),
    'oz': Offset(.5, .85),
    'o2': Offset(.64, .85),
  };

  Widget _button(BuildContext context, int i, {bool round = false}) {
    final active = selected.contains(i);
    final palette = context.palette;
    return Semantics(
      selected: active,
      child: OutlinedButton(
        key: ValueKey('electrode $i'),
        style:
            OutlinedButton.styleFrom(
              shape: round ? const CircleBorder() : null,
              backgroundColor: active ? palette.text : palette.background,
              foregroundColor: active ? palette.background : palette.text,
              disabledBackgroundColor: palette.text,
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: 5),
            ).copyWith(
              side: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.focused)) {
                  return BorderSide(
                    color: active ? palette.background : palette.text,
                    width: 4,
                  );
                }
                return BorderSide(color: palette.mutedText);
              }),
            ),
        onPressed: active && selected.length == 1 ? null : () => onToggle(i),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            labels[i],
            style: TextStyle(
              fontWeight: active ? FontWeight.w700 : FontWeight.normal,
              color: active ? palette.background : palette.text,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      final size = constraints.maxWidth.clamp(0.0, 332.0);
      final placed = <int, Offset>{
        if (size >= 316 && MediaQuery.textScalerOf(context).scale(14) <= 18)
          for (final (i, label) in labels.indexed)
            if (positions[label.toLowerCase()] case final Offset point)
              i: point,
      };
      return Container(
        decoration: BoxDecoration(
          color: context.palette.background,
          borderRadius: DesktopMetrics.panelRadius,
        ),
        child: Column(
          children: [
            if (placed.isNotEmpty)
              SizedBox.square(
                dimension: size,
                child: CustomPaint(
                  painter: _Scalp(context.palette.mutedText),
                  child: Stack(
                    children: [
                      for (final e in placed.entries)
                        Positioned(
                          left: size * e.value.dx - 22,
                          top: size * e.value.dy - 22,
                          width: 44,
                          height: 44,
                          child: _button(context, e.key, round: true),
                        ),
                    ],
                  ),
                ),
              ),
            if (placed.length != labels.length)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < labels.length; i++)
                      if (!placed.containsKey(i)) _button(context, i),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _Scalp extends CustomPainter {
  const _Scalp(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = 1.5;
    canvas.drawCircle(size.center(Offset.zero), s * .44, paint);
    canvas.drawPath(
      Path()
        ..moveTo(.46 * s, .062 * s)
        ..lineTo(.5 * s, .016 * s)
        ..lineTo(.54 * s, .062 * s),
      paint,
    );
    for (final side in [-1, 1]) {
      final x = (.5 + .44 * side) * s;
      canvas.drawPath(
        Path()
          ..moveTo(x, .43 * s)
          ..quadraticBezierTo(x + side * .08 * s, .5 * s, x, .57 * s),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Scalp oldDelegate) => oldDelegate.color != color;
}
