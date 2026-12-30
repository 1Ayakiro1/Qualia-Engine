// Release-only smoke benchmark for the real workspace and the GTK frame clock.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FramePhase;

import 'package:bci_engine/app.dart';
import 'package:bci_engine/core/modules/module_registry.dart';
import 'package:bci_engine/state/workspace_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final scope = ProviderContainer();
  runApp(UncontrolledProviderScope(container: scope, child: const BciApp()));
  await binding.endOfFrame;
  const module = SystemModule(
    id: 'bench',
    name: 'Canvas benchmark',
    category: 'utility',
    description: '',
  );
  final graph = scope.read(workspaceProvider.notifier);
  for (var i = 0; i < 24; i++) {
    graph.addNode(
      module,
      Offset(4650 + 330.0 * (i % 6), 4650 + 260.0 * (i ~/ 6)),
    );
  }
  await binding.endOfFrame;
  TransformationController? controller;
  RenderBox? viewport;
  void visit(Element element) {
    final widget = element.widget;
    if (widget is InteractiveViewer) {
      controller = widget.transformationController;
      viewport = element.findRenderObject() as RenderBox;
    }
    element.visitChildren(visit);
  }

  visit(binding.rootElement!);
  if (controller == null) exit(2);
  if (Platform.environment['QUALIA_BENCH_DRAG'] == '1') {
    // Replay mouse input through Flutter's hit testing, independently of vsync.
    for (final dragNode in [true, false]) {
      final mode = dragNode ? 'node' : 'marquee';
      final pointer = dragNode ? 51 : 52;
      final origin = viewport!.localToGlobal(
        dragNode ? const Offset(250, 125) : const Offset(155, 90),
      );
      final frames = <FrameTiming>[];
      binding.addTimingsCallback(frames.addAll);
      final before = scope.read(workspaceProvider).nodes[7].position;
      binding.handlePointerEvent(
        PointerDownEvent(
          pointer: pointer,
          position: origin,
          kind: PointerDeviceKind.mouse,
        ),
      );
      var position = origin;
      final clock = Stopwatch()..start();
      final input = Timer.periodic(const Duration(milliseconds: 4), (_) {
        final t = clock.elapsedMicroseconds / 1e6;
        final next =
            origin +
            Offset(
              (dragNode ? 100 : 260) * (1 - math.cos(t * 4)),
              (dragNode ? 80 : 160) * (1 - math.cos(t * 3)),
            );
        binding.handlePointerEvent(
          PointerMoveEvent(
            pointer: pointer,
            position: next,
            delta: next - position,
            kind: PointerDeviceKind.mouse,
          ),
        );
        position = next;
      });
      await Future<void>.delayed(const Duration(seconds: 5));
      input.cancel();
      binding.handlePointerEvent(
        PointerUpEvent(
          pointer: pointer,
          position: position,
          kind: PointerDeviceKind.mouse,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      binding.removeTimingsCallback(frames.addAll);
      if (dragNode && scope.read(workspaceProvider).nodes[7].position == before) {
        exit(4);
      }
      report(mode, frames, 4900000);
    }
    exit(0);
  }
  final timings = <FrameTiming>[];
  binding.addTimingsCallback(timings.addAll);
  final timer = Stopwatch()..start();
  final ticker = Ticker((_) {
    final t = timer.elapsedMicroseconds / 1e6;
    controller!.value = Matrix4.identity()
      ..translateByDouble(
        -5000 + 240 * math.sin(t * 3),
        -4890 + 140 * math.cos(t * 2),
        0,
        1,
      );
  })..start();
  await Future<void>.delayed(const Duration(seconds: 8));
  ticker.dispose();
  await Future<void>.delayed(const Duration(seconds: 2));
  report('pan', timings, 7900000);
  exit(0);
}

void report(String mode, List<FrameTiming> timings, int until) {
  int start(FrameTiming f) => f.timestampInMicroseconds(FramePhase.buildStart);
  if (timings.length < 2) exit(3);
  final frames = timings
      .where(
        (f) =>
            start(f) - start(timings.first) >= 1000000 &&
            start(f) - start(timings.first) < until,
      )
      .toList();
  final intervals = [
    for (var i = 1; i < frames.length; i++)
      start(frames[i]) - start(frames[i - 1]),
  ];
  final fps =
      1e6 * intervals.length / (start(frames.last) - start(frames.first));
  String p95(List<int> values) {
    values.sort();
    return (values[(values.length * .95).floor()] / 1000).toStringAsFixed(2);
  }

  stdout.writeln(
    'Canvas $mode: ${fps.toStringAsFixed(1)} Flutter fps, p95 interval ${p95(intervals)} ms, build ${p95([for (final f in frames) f.buildDuration.inMicroseconds])} ms, raster ${p95([for (final f in frames) f.rasterDuration.inMicroseconds])} ms',
  );
}
