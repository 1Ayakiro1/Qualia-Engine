import 'dart:async';
import 'dart:ui' as ui;

import 'package:bci_engine/app.dart';
import 'package:bci_engine/core/logic/logic_blocks.dart';
import 'package:bci_engine/core/modules/module_runtime.dart';
import 'package:bci_engine/core/theme/app_palette.dart';
import 'package:bci_engine/core/workspace/visual_work.dart';
import 'package:bci_engine/core/workspace/workspace_archive.dart';
import 'package:bci_engine/core/workspace/workspace_model.dart';
import 'package:bci_engine/features/modules/canvas/render/workspace_flow_layer.dart';
import 'package:bci_engine/features/modules/workspace_connections.dart';
import 'package:bci_engine/state/workspace_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'workspace_manager_test.dart' show capture;

void main() {
  setUpAll(() async {
    for (final style in ['Regular', 'Fill']) {
      final asset = style == 'Regular' ? 'Phosphor.ttf' : 'Phosphor-Fill.ttf';
      await (FontLoader('packages/phosphor_icons/Phosphor$style')..addFont(
            rootBundle.load('packages/phosphor_icons/lib/fonts/$asset'),
          ))
          .load();
    }
  });
  setUp(
    () => SharedPreferences.setMockInitialValues({'qualia.language': 'ru'}),
  );

  testWidgets(
    'Visual work opens framed, runs both scripts, pauses and resumes from the canvas',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final scope = ProviderContainer();
      addTearDown(scope.dispose);
      final key = GlobalKey();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: RepaintBoundary(key: key, child: const BciApp()),
        ),
      );
      await tester.pumpAndSettle();
      final controller = scope.read(workspaceProvider.notifier);
      final routes = <WorkspaceTransfer>[];
      final sub = controller.transfers.listen(routes.add);
      addTearDown(sub.cancel);
      await tester.tap(find.byKey(const ValueKey('workspace project menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Visual work'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      final graph = scope.read(workspaceProvider);
      expect(graph.activeProject.name, 'Visual work');
      expect(graph.projects.first.nodes, isEmpty);
      final source = graph.nodes.singleWhere((n) => n.isEegReplay);
      final compare = graph.nodes.singleWhere(
        (n) => n.logicType == LogicBlockType.condition,
      );
      final scripts = graph.nodes.where(
        (n) => n.logicType == LogicBlockType.script,
      );
      final viewport = tester.getRect(find.byType(InteractiveViewer));
      final rail = tester.getRect(
        find.byKey(const ValueKey('workspace canvas tool rail')),
      );
      for (final node in graph.nodes) {
        final rect = tester.getRect(
          find.byKey(ValueKey('workspace node ${node.id}')),
        );
        expect(rect.overlaps(rail), isFalse);
        expect(
          viewport.contains(rect.topLeft) &&
              viewport.contains(rect.bottomRight),
          isTrue,
        );
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(routes.map((e) => e.link.output), ['features', 'output', 'false']);
      expect(compare.runtimeValues['lastPort'], 'false');
      expect(scripts.last.runtimeValues['lastOutput'], 55.1);
      expect(scripts.first.runtimeValues, isEmpty);
      routes.clear();
      await tester.pump(const Duration(milliseconds: 465));
      expect(routes.map((e) => e.link.output), ['features', 'output', 'true']);
      expect(scripts.first.runtimeValues['lastOutput'], 57.7);
      final control = find.descendant(
        of: find.byKey(ValueKey('workspace node ${source.id}')),
        matching: find.byKey(ValueKey('workspace replay ${source.id}')),
      );
      await tester.tap(control);
      await tester.pump(const Duration(seconds: 1));
      expect(source.runtimeStatus, 'paused');
      expect(source.runtimeValues['window'], 1);
      await tester.tap(control);
      await tester.pump();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 470));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pump(const Duration(milliseconds: 240));
      expect(source.runtimeValues['window'], 13);
      expect(
        scripts.every((n) => n.runtimeHistory['lastOutput']!.length > 2),
        isTrue,
      );
      await capture(tester, key, 'visual-work');
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'replay follows edited links, never leaks after switching or reload, and exports only the graph',
    (tester) async {
      final scope = ProviderContainer();
      addTearDown(scope.dispose);
      scope.read(workspaceProvider);
      await tester.pump();
      final controller = scope.read(workspaceProvider.notifier);
      controller.openVisualWork('Example');
      final graph = scope.read(workspaceProvider);
      final source = graph.nodes.singleWhere((n) => n.isEegReplay);
      final routes = <WorkspaceTransfer>[];
      final sub = controller.transfers.listen(routes.add);
      addTearDown(sub.cancel);
      controller.disconnect(graph.links.last);
      await controller.saveProgress();
      await tester.pump(const Duration(milliseconds: 500));
      expect(routes.map((t) => t.link.output), ['features', 'output']);
      expect(controller.hasUnsavedChanges, isFalse);
      final project = scope.read(workspaceProvider).activeProject;
      final copy = WorkspaceArchive.decode(WorkspaceArchive.encode(project));
      expect(
        copy.nodes.every(
          (node) => node.runtimeValues.isEmpty && node.runtimeHistory.isEmpty,
        ),
        isTrue,
      );
      expect(copy.links.length, 3);
      expect(copy.nodes.first.inputs, isEmpty);
      expect(copy.nodes.first.outputs, ['features']);
      controller.switchProject('default');
      controller.toggleReplay(source);
      routes.clear();
      await tester.pump(const Duration(seconds: 1));
      controller.switchProject(VisualWork.id);
      await tester.pump(const Duration(seconds: 1));
      expect(routes, isEmpty);
      controller.toggleReplay(source);
      await tester.pump(const Duration(milliseconds: 500));
      expect(routes.last.link.output, 'true');
      controller.removeNode(source.id);
      routes.clear();
      controller.undo();
      await tester.pump(const Duration(seconds: 1));
      expect(routes, isEmpty);
      expect(scope.read(workspaceProvider).nodes.first.runtimeStatus, 'idle');
    },
  );

  testWidgets(
    'the pulse advances only on the dispatched wire and disappears when traffic stops',
    (tester) async {
      final events = StreamController<WorkspaceTransfer>.broadcast(sync: true);
      addTearDown(events.close);
      final a = WorkspaceNode.logic(
        LogicBlockType.junction,
        const Offset(12, 30),
      );
      final b = WorkspaceNode.logic(
        LogicBlockType.junction,
        const Offset(212, 30),
      );
      final link = WorkspaceLink(
        source: a.id,
        output: 'output',
        target: b.id,
        input: 'input',
      );
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: AppThemeScope(
            palette: AppPalette.dark,
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 260,
                  height: 90,
                  child: WorkspaceFlowLayer(
                    project: 'active',
                    transfers: events.stream,
                    connections: WorkspaceConnectionsPainter(
                      nodes: [a, b],
                      links: [link],
                      neutral: Colors.grey,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      // Sample just outside the 2.2px base stroke, where only a pulse can draw.
      Future<int> pulseX() async => (await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final pixels = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        image.dispose();
        for (var x = 250; x >= 0; x--) {
          if (pixels.getUint8((47 * 260 + x) * 4 + 3) > 120) return x;
        }
        return -1;
      }))!;
      events.add((project: 'other', link: link, depth: 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(await pulseX(), -1);
      events.add((project: 'active', link: link, depth: 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(await pulseX(), inInclusiveRange(30, 110));
      await tester.pump(const Duration(milliseconds: 170));
      expect(await pulseX(), inInclusiveRange(145, 228));
      await tester.pump(const Duration(milliseconds: 110));
      expect(await pulseX(), -1);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
}
