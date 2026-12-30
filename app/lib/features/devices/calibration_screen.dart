import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/runtime/headset_signal.dart';
import '../../core/runtime/motor_trial.dart';
import '../../core/runtime/runtime_events.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/desktop_metrics.dart';
import '../../l10n/app_strings.dart';
import '../../state/headset.dart';
import '../common/navigation_bindings.dart';
import 'devices_screen.dart';

class CalibrationScreen extends ConsumerStatefulWidget {
  const CalibrationScreen({super.key});
  @override
  ConsumerState<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends ConsumerState<CalibrationScreen> {
  late final HeadsetSession session;
  StreamSubscription<HeadsetPacket>? _subscription;
  MotorTrial? _trial;
  MotorProfile? _result;
  bool _left = false, _interrupted = false;
  int _generation = 0;
  final _clock = signalStopwatch();
  final _stop = FocusNode();

  @override
  void initState() {
    super.initState();
    session = ref.read(headsetProvider)..addListener(_onStatus);
  }

  void _onStatus() {
    if ((_trial != null || _result != null) &&
        session.discontinuities != _generation) {
      _cancel(interrupted: true);
    }
  }

  void _start() {
    if (!session.canCalibrate || _trial != null) return;
    session.restartWindow();
    _generation = session.discontinuities;
    setState(() {
      _result = null;
      _interrupted = false;
      _trial = MotorTrial(left: _left);
    });
    _clock
      ..reset()
      ..start();
    _subscription = session.packets.listen((packet) {
      final trial = _trial;
      if (trial == null || packet.power == null) return;
      // A burst of buffered samples cannot stand in for time spent on a cue.
      if (session.discontinuities != _generation ||
          (_clock.elapsedMilliseconds - 1000 * (trial.elapsed + 1)).abs() >
              750) {
        _cancel(interrupted: true);
        return;
      }
      setState(() {
        _result = trial.addSecond(packet.power!);
        if (trial.complete) {
          _clock.stop();
          _trial = null;
          _subscription?.cancel();
        }
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _trial != null) _stop.requestFocus();
    });
  }

  void _cancel({bool interrupted = false}) {
    _subscription?.cancel();
    _clock.stop();
    setState(() {
      _trial = null;
      _result = null;
      _interrupted = interrupted;
    });
  }

  @override
  void dispose() {
    session.removeListener(_onStatus);
    _subscription?.cancel();
    _stop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context).textTheme;
    final trial = _trial;
    final result = _result;
    return CallbackShortcuts(
      bindings: NavigationBindings.instance.callbacks({
        if (trial != null) NavigationAction.dismiss: _cancel,
      }),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l.trialTitle, style: theme.titleLarge),
                const SizedBox(height: 12),
                if (trial != null) ...[
                  Container(
                    decoration: BoxDecoration(
                      color: context.palette.background,
                      borderRadius: DesktopMetrics.panelRadius,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 24,
                    ),
                    child: Column(
                      children: [
                        Text(
                          '${trial.left ? l.trialLeft : l.trialRight} · ${trial.elapsed ~/ (2 * MotorTrial.phaseSeconds) + 1}/${MotorTrial.pairs}',
                        ),
                        const SizedBox(height: 14),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            trial.imagining ? l.trialImagine : l.trialRest,
                            textAlign: TextAlign.center,
                            style: theme.titleLarge,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text('${trial.remaining}', style: theme.headlineMedium),
                        const SizedBox(height: 16),
                        LinearProgressIndicator(
                          value: trial.elapsed / MotorTrial.duration,
                          semanticsLabel: l.calibration,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    focusNode: _stop,
                    onPressed: _cancel,
                    icon: const Icon(AppIcons.stop),
                    label: Text(l.trialStop),
                  ),
                ] else
                  ListenableBuilder(
                    listenable: session,
                    builder: (context, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l.trialIntro),
                        const SizedBox(height: 16),
                        HeadsetStatus(session),
                        if (session.demoActive) Text(l.trialDemo),
                        if (session.active != null &&
                            session.active!.nominalRate < 32)
                          Text(l.trialRate),
                        if (_interrupted)
                          Semantics(
                            liveRegion: true,
                            child: Text(l.trialInterrupted),
                          ),
                        if (result != null) ...[
                          const SizedBox(height: 16),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              '${l.trialResult}: ${result.correct}/${MotorTrial.pairs * 2}',
                              style: theme.titleMedium,
                            ),
                          ),
                          if (!result.usable && !session.demoActive)
                            Text(l.trialWeak),
                          if (result.usable && !session.demoActive)
                            FilledButton(
                              onPressed: session.ready
                                  ? () {
                                      setState(() => _result = null);
                                      session.configure(
                                        session.profile!.withMotor(result),
                                      );
                                    }
                                  : null,
                              child: Text(l.trialApply),
                            ),
                        ],
                        const SizedBox(height: 16),
                        if (session.active != null)
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final left in [true, false])
                                ChoiceChip(
                                  selected: _left == left,
                                  label: Text(
                                    left ? l.trialLeft : l.trialRight,
                                  ),
                                  onSelected: (_) => setState(() {
                                    _left = left;
                                    _result = null;
                                  }),
                                ),
                            ],
                          ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: session.canCalibrate ? _start : null,
                              icon: const Icon(AppIcons.play),
                              label: Text(l.trialStart),
                            ),
                            OutlinedButton(
                              onPressed: () => showHeadsetDialog(context),
                              child: Text(l.headsetSetup),
                            ),
                            if (session.profile?.motor != null)
                              TextButton(
                                onPressed: () {
                                  setState(() => _result = null);
                                  session.configure(
                                    session.profile!.withMotor(null),
                                  );
                                },
                                child: Text(l.trialClear),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
