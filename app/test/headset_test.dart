import 'dart:math' as math;

import 'package:bci_engine/app.dart';
import 'package:bci_engine/core/logic/logic_blocks.dart';
import 'package:bci_engine/core/native/engine_bindings.dart';
import 'package:bci_engine/core/runtime/headset_signal.dart';
import 'package:bci_engine/core/runtime/lsl_source.dart';
import 'package:bci_engine/core/runtime/motor_trial.dart';
import 'package:bci_engine/core/runtime/runtime_events.dart';
import 'package:bci_engine/core/workspace/workspace_model.dart';
import 'package:bci_engine/features/devices/calibration_screen.dart';
import 'package:bci_engine/features/devices/devices_screen.dart';
import 'package:bci_engine/features/devices/headset_settings.dart';
import 'package:bci_engine/features/modules/modules_screen.dart';
import 'package:bci_engine/state/headset.dart';
import 'package:bci_engine/state/workspace_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'workspace_manager_test.dart' show capture, themed;

class _Inlet extends LslRuntimeSource {
  _Inlet(RuntimeEventHub events) : super('fixture', events: events);
  @override
  Future<bool> start(LslStreamDescriptor stream) async {
    active = stream;
    notifyListeners();
    return true;
  }

  @override
  Future<void> stop() async {
    active = null;
    notifyListeners();
  }
}

const source = LslStreamDescriptor(
  name: 'EEG fixture',
  type: 'EEG',
  sourceId: 'fixture',
  channels: 2,
  nominalRate: 100,
  channelFormat: 'float32',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'selected interleaved frames, reference, gain, clock gate and offsets',
    () {
      final profile = HeadsetProfile(
        labels: ['C3', 'Cz', 'C4'],
        selected: [2, 0],
        gain: 2,
        averageReference: true,
        sync: true,
        offsetMs: 10,
      );
      final pipeline = HeadsetProcessor(profile, 20);
      List<HeadsetPacket> push(double time, double uncertainty) => pipeline
          .process(
            RuntimeSignalBlock(
              [1, 99, 4],
              20,
              0,
              channels: 3,
              timestampSeconds: time,
              correction: (-.025, uncertainty),
            ),
          )
          .toList();
      expect(push(0, .001), isEmpty);
      expect(push(.05, .008), isEmpty);
      expect(pipeline.locked, isFalse);
      expect(push(.10, .001), isEmpty);
      final packet = push(.15, .001).single;
      expect(packet.signal['samples'], [-3, 3, -3, 3]);
      expect(packet.signal['electrodes'], ['C3', 'C4']);
      expect(packet.signal['sourceTimestamp'], .10);
      expect(packet.signal['timestamp'], closeTo(.085, 1e-9));
      expect(packet.level, 3);
      expect(packet.movement, isNull);
      expect(
        () => HeadsetProfile(labels: ['C3'], selected: []),
        throwsFormatException,
      );
      expect(
        () => HeadsetProfile(labels: ['C3'], selected: [1]),
        throwsFormatException,
      );
    },
  );

  test('calibration rejects flat signals and validates each pair without training on it', () {
    MotorProfile run(List<double> phases) {
      final trial = MotorTrial(left: false);
      MotorProfile? result;
      for (final phase in phases) {
        for (final value in [1000.0, phase, phase, phase]) {
          result = trial.addSecond(value);
        }
      }
      return result!;
    }

    expect(run(List.filled(8, 0.0)).usable, isFalse);
    final result = run([1, 0, 1, 0, 1, 0, 0, 1]);
    expect(result.correct, 6);
    expect(result.rest, .75);
    expect(result.score(1), 0);
    expect(result.score(0), 1);
  });

  testWidgets(
    'only explicitly bound nodes route, through active workspace links',
    (tester) async {
      final events = RuntimeEventHub();
      final session = HeadsetSession(events, null);
      final container = ProviderContainer(
        overrides: [headsetProvider.overrideWithValue(session)],
      );
      final c = container.read(workspaceProvider.notifier);
      await tester.pump();
      await session.connect(HeadsetSession.demo);
      final node = c.addLogicBlock(LogicBlockType.headset, Offset.zero);
      final receiver = c.addLogicBlock(
        LogicBlockType.filter,
        const Offset(400, 0),
      );
      final second = c.addLogicBlock(
        LogicBlockType.headset,
        const Offset(0, 400),
      );
      expect(
        c.connect(
          WorkspaceLink(
            source: node.id,
            output: 'signal',
            target: receiver.id,
            input: 'input',
          ),
        ),
        isNull,
      );
      void send([String id = 'simulator']) => events.publishSignal(
        List.filled(26 * 8, 1.0),
        channels: 8,
        sourceId: id,
        timestampSeconds: 0,
      );
      c.bindHeadset(second, session.connection);
      send();
      expect(receiver.runtimeValues, isEmpty);
      c.bindHeadset(node, session.connection);
      send('different');
      expect(receiver.runtimeValues, isEmpty);
      send();
      expect(receiver.runtimeValues['lastOutput']['channels'], 8);
      final copy = WorkspaceNode.fromJson(node.toJson());
      expect(copy.inputs, isEmpty);
      expect(copy.headsetBinding, isNull);
      receiver.runtimeValues.clear();
      c.setParameter(node.id, 'enabled', false);
      send();
      expect(receiver.runtimeValues, isEmpty);
      c.setParameter(node.id, 'enabled', true);
      final project = container.read(workspaceProvider).activeProjectId;
      c.createProject('next');
      send();
      expect(receiver.runtimeValues, isEmpty);
      c.switchProject(project);
      await session.connect(null);
      await session.connect(HeadsetSession.demo);
      send();
      expect(receiver.runtimeValues, isEmpty);
      container.dispose();
      session.dispose();
    },
  );

  testWidgets(
    'trial consumes actual samples, cancels on loss, applies and clears a calibrated score',
    (tester) async {
      final events = RuntimeEventHub();
      final inlet = _Inlet(events);
      final session = HeadsetSession(events, inlet);
      final container = ProviderContainer(
        overrides: [headsetProvider.overrideWithValue(session)],
      );
      final connecting = session.connect(source);
      await tester.pump();
      await connecting;
      var time = 0;
      void send(double amplitude) {
        events.publishSignal(
          List.generate(
            200,
            (i) => amplitude * math.sin(2 * math.pi * (i ~/ 2) / 10),
          ),
          sampleRate: 100,
          channels: 2,
          sourceId: source.sourceId,
          timestampSeconds: (time++).toDouble(),
        );
      }

      send(1);
      await tester.pumpWidget(themed(container, const CalibrationScreen()));
      await tester.tap(find.text('Start trial'));
      await tester.pump();
      expect(find.text('Relax your hands'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.textContaining('changed or stopped'), findsOneWidget);
      send(1);
      await tester.pump();
      await tester.tap(find.text('Left hand'));
      await tester.pump();
      await tester.tap(find.text('Start trial'));
      await tester.pump();
      for (var second = 0; second < MotorTrial.duration; second++) {
        await tester.pump(const Duration(seconds: 1));
        send((second ~/ 4).isEven ? 1 : .2);
        await tester.pump();
        if (second == 3) {
          expect(find.text('Imagine closing your fist'), findsOneWidget);
        }
      }
      expect(find.textContaining('8/8'), findsOneWidget);
      await tester.tap(find.text('Apply to movement'));
      await tester.pump();
      expect(session.profile!.motor!.left, isTrue);
      final scores = <double>[];
      session.packets.listen((packet) {
        if (packet.movement != null) scores.add(packet.movement!);
      });
      send(.2);
      send(1);
      expect(scores.first, greaterThan(.9));
      expect(scores.last, lessThan(.1));
      await tester.pump();
      await tester.tap(find.text('Clear calibration'));
      await tester.pump();
      expect(session.profile!.motor, isNull);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      session.dispose();
      inlet.dispose();
    },
  );

  for (final light in [true, false]) {
    testWidgets(
      'electrode draft, validation, persistence and cancel: light=$light',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = light
            ? const Size(420, 720)
            : const Size(1100, 850);
        addTearDown(tester.view.reset);
        final key = GlobalKey();
        final session = HeadsetSession(RuntimeEventHub(), null);
        final container = ProviderContainer(
          overrides: [headsetProvider.overrideWithValue(session)],
        );
        await tester.pumpWidget(
          themed(
            container,
            const DevicesScreen(),
            light: light,
            captureKey: key,
          ),
        );
        await tester.tap(find.textContaining('EEG simulator'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Configure headset'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('C3'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('C3'));
        await tester.pumpAndSettle();
        await capture(tester, key, 'headset-${light ? 'light' : 'dark'}');
        await tester.ensureVisible(find.text('Map channels'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Map channels'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), 'C3, C3');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.textContaining('one unique label'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Apply settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply settings'));
        await tester.pumpAndSettle();
        expect(session.profile!.selected, isNot(contains(2)));
        await session.connect(null);
        await session.connect(HeadsetSession.demo);
        await tester.pumpAndSettle();
        expect(session.profile!.selected, hasLength(7));
        await tester.tap(find.text('Configure headset'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Select all'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(session.profile!.selected, hasLength(7));
        await tester.pumpWidget(const SizedBox());
        container.dispose();
        session.dispose();
      },
    );
  }

  testWidgets(
    'keyboard only: open, cycle and close tabs, configure node, move and link ports',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1500, 950);
      addTearDown(tester.view.reset);
      final container = ProviderContainer();
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: const BciApp()),
      );
      await tester.pumpAndSettle();
      Future<void> press(
        LogicalKeyboardKey key, {
        bool ctrl = false,
        bool shift = false,
        bool alt = false,
      }) async {
        if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(key);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 320));
        await tester.pump();
      }

      Future<void> tabTo(String label) async {
        for (var i = 0; i < 65; i++) {
          if (FocusManager.instance.primaryFocus?.debugLabel?.startsWith(
                label,
              ) ==
              true) {
            return;
          }
          await press(LogicalKeyboardKey.tab);
        }
        fail('Tab could not reach $label');
      }

      await tabTo('Calibration');
      await press(LogicalKeyboardKey.enter);
      expect(find.byType(CalibrationScreen), findsOneWidget);
      await press(LogicalKeyboardKey.tab, ctrl: true);
      expect(find.byType(ModulesScreen), findsOneWidget);
      await press(LogicalKeyboardKey.tab, ctrl: true, shift: true);
      expect(find.byType(CalibrationScreen), findsOneWidget);
      await press(LogicalKeyboardKey.keyW, ctrl: true);
      expect(find.byType(ModulesScreen), findsOneWidget);
      await press(LogicalKeyboardKey.keyT, ctrl: true);
      expect(find.text('New tab'), findsOneWidget);
      await press(LogicalKeyboardKey.escape);
      await press(LogicalKeyboardKey.keyB, ctrl: true, shift: true);
      expect(find.text('Configure headset'), findsOneWidget);
      final session = container.read(headsetProvider);
      await press(LogicalKeyboardKey.tab);
      await press(LogicalKeyboardKey.tab);
      await press(LogicalKeyboardKey.tab);
      await press(LogicalKeyboardKey.enter);
      expect(session.demoActive, isTrue);
      expect(find.byType(HeadsetSettings), findsOneWidget);
      for (var i = 0; i < 28; i++) {
        if (FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<FilledButton>() !=
            null) {
          break;
        }
        await press(LogicalKeyboardKey.tab);
      }
      await press(LogicalKeyboardKey.enter);
      expect(find.byType(HeadsetSettings), findsNothing);
      final node = container.read(workspaceProvider).nodes.single;
      expect(node.headsetBinding?.connection, same(session.connection));
      final receiver = container
          .read(workspaceProvider.notifier)
          .addLogicBlock(LogicBlockType.filter, const Offset(5530, 4900));
      await tester.pump();
      await press(LogicalKeyboardKey.digit1, alt: true);
      final old = node.position;
      await press(LogicalKeyboardKey.arrowRight);
      expect(node.position.dx, old.dx + 24);
      await tabTo('signal ·');
      await press(LogicalKeyboardKey.enter);
      await tabTo('input ·');
      await press(LogicalKeyboardKey.space);
      expect(
        container.read(workspaceProvider).links.single.target,
        receiver.id,
      );
      expect(receiver.runtimeValues['lastInput']['channels'], 8);
      await press(LogicalKeyboardKey.f10, shift: true);
      expect(find.text('Disconnect ports'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowRight);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.enter);
      expect(container.read(workspaceProvider).links.single.output, 'level');
      expect(receiver.runtimeValues['lastInput'], isA<double>());
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    },
  );
}
