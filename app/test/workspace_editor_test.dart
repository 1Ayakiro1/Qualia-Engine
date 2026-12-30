import 'package:bci_engine/core/workspace/workspace_project.dart';
import 'package:bci_engine/features/modules/modules_screen.dart';
import 'package:bci_engine/features/modules/workspace_editor_dialog.dart';
import 'package:bci_engine/features/modules/workspace_manager.dart';
import 'package:bci_engine/state/workspace_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'workspace_manager_test.dart' show capture, themed;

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
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final name = find.byKey(const ValueKey('workspace name'));
  final description = find.byKey(const ValueKey('workspace description'));
  final editor = find.byType(WorkspaceEditorDialog);
  ProviderContainer prepare(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final scope = ProviderContainer();
    addTearDown(() {
      scope.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    return scope;
  }

  for (final light in [false, true]) {
    testWidgets(
      'one modal for the manager and editor, Escape, preview and Ctrl+Enter ($light)',
      (tester) async {
        final scope = prepare(tester, const Size(1024, 650));
        final key = GlobalKey();
        await tester.pumpWidget(
          themed(
            scope,
            ModulesScreen(
              modules: const [],
              onAdd: () {},
              onEdit: (_) {},
              onRemove: (_) {},
            ),
            language: 'ru',
            light: light,
            captureKey: key,
          ),
        );
        await tester.pumpAndSettle();
        final controller = scope.read(workspaceProvider.notifier);
        controller.openVisualWork('Пример');
        controller.toggleReplay(
          scope.read(workspaceProvider).nodes.singleWhere((n) => n.isEegReplay),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('workspace project menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Менеджер воркспейсов'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Новый воркспейс'));
        await tester.pumpAndSettle();
        expect(editor, findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('Менеджер воркспейсов'), findsNothing);
        expect(tester.widget<TextField>(name).autofocus, isTrue);
        expect(find.text('0 / 80'), findsOneWidget);
        expect(find.text('0 / 4000'), findsOneWidget);
        final suffix = light ? 'light' : 'dark';
        await capture(tester, key, 'workspace-new-$suffix');
        await tester.enterText(name, '    ');
        await tester.pumpAndSettle();
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(editor, findsNothing);
        expect(find.text('Менеджер воркспейсов'), findsOneWidget);
        expect(scope.read(workspaceProvider).projects, hasLength(2));
        await tester.tap(find.text('Новый воркспейс'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(name).controller!.text, isEmpty);
        await tester.enterText(name, '  Анализ ЭЭГ  ');
        await tester.enterText(
          description,
          'Сравнение сигналов слева и справа.\nДиапазон 8–12 Гц.',
        );
        await tester.pumpAndSettle();
        await capture(tester, key, 'workspace-filled-$suffix');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        final state = scope.read(workspaceProvider);
        expect(state.projects, hasLength(3));
        expect(state.activeProject.name, 'Анализ ЭЭГ');
        expect(
          state.activeProject.description,
          'Сравнение сигналов слева и справа.\nДиапазон 8–12 Гц.',
        );
        expect(editor, findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'compact manager keeps actions reachable and preserves complete characters and existing suffixes',
    (tester) async {
      final scope = prepare(tester, const Size(506, 300));
      await tester.pumpWidget(
        themed(
          scope,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showWorkspaceManager(context),
              child: const Text('Manage'),
            ),
          ),
        ),
      );
      scope.read(workspaceProvider);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New workspace'));
      await tester.pumpAndSettle();
      final controller = tester.widget<TextField>(name).controller!;
      await tester.enterText(name, '${'a' * 79}🎨');
      expect(controller.text, 'a' * 79);
      await tester.enterText(name, 'b' * 80);
      controller.selection = const TextSelection.collapsed(offset: 0);
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: 'Z${'b' * 80}',
          selection: const TextSelection.collapsed(offset: 1),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.text, 'b' * 80);
      await tester.ensureVisible(description);
      await tester.enterText(description, 'я' * 4005);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(description).controller!.text.length,
        WorkspaceProject.maxDescriptionLength,
      );
      await tester.ensureVisible(name);
      await tester.enterText(name, '  Fields  ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(scope.read(workspaceProvider).activeProject.name, 'Fields');
      expect(
        scope.read(workspaceProvider).activeProject.description.length,
        4000,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
