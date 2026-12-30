import 'dart:io';

import 'package:bci_engine/app.dart';
import 'package:bci_engine/core/documentation/documentation.dart';
import 'package:bci_engine/core/documentation/documentation_repository.dart';
import 'package:bci_engine/core/workspace/visual_work.dart';
import 'package:bci_engine/features/settings/documentation_panel.dart';
import 'package:bci_engine/features/settings/settings_screen.dart';
import 'package:bci_engine/state/workspace_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'workspace_manager_test.dart' show capture, themed;

class _Guide extends DocumentationRepository {
  bool fail = false;
  int requests = 0;
  Uri? opened;

  @override
  Future<Documentation> local(String language) async => Documentation.parse(
    File('assets/documentation/${Documentation.filename(language)}')
        .readAsStringSync(),
    language,
  );

  @override
  Future<Documentation> refresh(String language) async {
    requests++;
    if (fail) throw const HttpException('offline');
    return local(language);
  }

  @override
  Future<bool> openArticle(Documentation document, String articleId) async {
    opened = document.articleUrl(articleId);
    return true;
  }
}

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
  setUp(() {
    SharedPreferences.setMockInitialValues({'qualia.language': 'ru'});
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
  });

  ProviderContainer prepare(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final container = ProviderContainer();
    addTearDown(() {
      container.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    return container;
  }

  final title = find.byKey(const ValueKey('documentation title'));
  final search = find.byKey(const ValueKey('documentation search'));
  String heading(WidgetTester tester) => tester.widget<Text>(title).data!;

  testWidgets(
    'Help and Settings open the same native guide and reuse the editable example',
    (tester) async {
      final scope = prepare(tester, const Size(1440, 900));
      final key = GlobalKey();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: RepaintBoundary(key: key, child: const BciApp()),
        ),
      );
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('Help menu button'));
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Документация'));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 50),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 4),
      );
      expect(heading(tester), 'Быстрый старт');
      expect(find.text('Локальная копия'), findsOneWidget);
      expect(find.byTooltip('Открыть статью на сайте'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(scope.read(workspaceProvider).projects, hasLength(1));
      await tester.tap(find.text('Окно 2'));
      await tester.pumpAndSettle();
      expect(find.text('57,7%'), findsOneWidget);
      expect(scope.read(workspaceProvider).projects, hasLength(1));
      await tester.tap(find.text('Локальная копия'));
      await tester.pumpAndSettle();
      expect(find.text('Приватность данных'), findsWidgets);
      await tester.tap(find.text('Документация'));
      await tester.pumpAndSettle();
      expect(heading(tester), 'Быстрый старт');
      await tester.tap(find.byKey(const ValueKey('topic workspaces')));
      await tester.pumpAndSettle();
      expect(heading(tester), 'Воркспейсы');
      await tester.tap(find.byTooltip('Настройки').first);
      await tester.pumpAndSettle();
      expect(find.text('Приватность данных'), findsWidgets);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Документация').last);
      await tester.pumpAndSettle();
      expect(heading(tester), 'Воркспейсы');
      await tester.tap(find.byKey(const ValueKey('topic quick-start')));
      await tester.pumpAndSettle();
      final open = find.byKey(const ValueKey('open documentation example'));
      await tester.tap(open);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(scope.read(workspaceProvider).activeProjectId, VisualWork.id);
      expect(scope.read(workspaceProvider).projects, hasLength(2));
      final controller = scope.read(workspaceProvider.notifier);
      controller.editProject(VisualWork.id, 'Моя версия', '');
      controller.switchProject('default');
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Документация'));
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(scope.read(workspaceProvider).activeProject.name, 'Моя версия');
      expect(scope.read(workspaceProvider).projects, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keyboard filtering, table of contents, crosslinks, copy and online retry',
    (tester) async {
      final scope = prepare(tester, const Size(1280, 780));
      final key = GlobalKey();
      final repo = _Guide()..fail = true;
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'];
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        themed(
          scope,
          DocumentationPanel(
            language: 'en',
            online: true,
            onSettings: () {},
            onPrivacy: () {},
            repository: repo,
          ),
          light: true,
          captureKey: key,
        ),
      );
      await tester.pumpAndSettle();
      expect(repo.requests, 1);
      expect(heading(tester), 'Quick start');
      expect(find.text('Local copy'), findsOneWidget);
      repo.fail = false;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(repo.requests, 2);
      expect(find.text('Local copy'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await capture(tester, key, 'documentation-engine-en-light');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      await tester.enterText(search, 'no matching article 123');
      await tester.pumpAndSettle();
      expect(find.text('No articles found'), findsOneWidget);
      await tester.enterText(search, 'workspaces');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(heading(tester), 'Workspaces');
      expect(repo.requests, 2);
      await tester.tap(find.byTooltip('Copy link'));
      await tester.pumpAndSettle();
      expect(copied, 'https://nervegears.ru/docs/?lang=en#workspaces');
      await tester.tap(find.byTooltip('Open article on the website'));
      await tester.pumpAndSettle();
      expect(repo.opened.toString(), copied);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('section 1')));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title).dy, lessThan(0));
      final previous = find.byKey(const ValueKey('previous article'));
      await tester.ensureVisible(previous);
      await tester.pumpAndSettle();
      await tester.tap(previous);
      await tester.pumpAndSettle();
      expect(heading(tester), 'Quick start');
      expect(tester.getTopLeft(title).dy, greaterThan(0));
      final copy = find.byTooltip('Copy').first;
      await tester.ensureVisible(copy);
      await tester.pumpAndSettle();
      await tester.tap(copy);
      await tester.pumpAndSettle();
      expect(copied, 'value.left >= value.right');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      final related = find.byKey(const ValueKey('related canvas'));
      await tester.ensureVisible(related);
      await tester.pumpAndSettle();
      await tester.tap(related);
      await tester.pumpAndSettle();
      expect(heading(tester), 'Canvas and connections');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'settings search continues in the guide and the article survives resizing',
    (tester) async {
      final scope = prepare(tester, const Size(1360, 884));
      final key = GlobalKey();
      await tester.pumpWidget(
        themed(
          scope,
          SettingsScreen(onBack: () {}),
          language: 'ru',
          captureKey: key,
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('settings search'));
      await tester.enterText(field, 'калибровка');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(heading(tester), 'Калибровка движения');
      expect(tester.widget<TextField>(search).controller!.text, 'калибровка');
      await tester.tap(find.byTooltip('Очистить поиск'));
      await tester.pumpAndSettle();
      final quickStart = find.byKey(const ValueKey('topic quick-start'));
      await tester.ensureVisible(quickStart);
      await tester.pumpAndSettle();
      await tester.tap(quickStart);
      await tester.pumpAndSettle();
      await capture(tester, key, 'documentation-engine-ru');
      for (final width in [
        1136.0,
        920.0,
        860.0,
        775.0,
        720.0,
        719.0,
        506.0,
        1280.0,
      ]) {
        tester.view.physicalSize = Size(width, 520);
        await tester.pumpAndSettle();
        expect(heading(tester), 'Быстрый старт');
        expect(search, width < 720 ? findsNothing : findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'width $width');
      }
    },
  );

  testWidgets('failed refresh leaves room for navigation and retry on resize', (
    tester,
  ) async {
    final scope = prepare(tester, const Size(1360, 720));
    final repo = _Guide()..fail = true;
    await tester.pumpWidget(
      themed(
        scope,
        DocumentationPanel(
          language: 'ru',
          online: true,
          onBack: () {},
          onSettings: () {},
          onPrivacy: () {},
          onOpenExample: () {},
          repository: repo,
        ),
        language: 'ru',
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.requests, 1);
    expect(find.text('Локальная копия'), findsOneWidget);
    final retry = find.byTooltip('Обновить');
    for (final width in [920.0, 900.0, 860.0, 859.0, 720.0, 506.0]) {
      tester.view.physicalSize = Size(width, 440);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'width $width');
      expect(heading(tester), 'Быстрый старт');
      expect(retry.hitTestable(), findsOneWidget);
    }
    repo.fail = false;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(repo.requests, 2);
    expect(heading(tester), 'Быстрый старт');
  });

  for (final language in Documentation.locales) {
    testWidgets(
      'every article stays readable at compact window sizes ($language)',
      (tester) async {
        final scope = prepare(tester, const Size(506, 300));
        final repo = _Guide();
        final document = await repo.local(language);
        await tester.pumpWidget(
          themed(
            scope,
            DocumentationPanel(
              language: language,
              online: false,
              onSettings: () {},
              onPrivacy: () {},
              repository: repo,
            ),
            language: language,
            light: language == 'en',
          ),
        );
        await tester.pumpAndSettle();
        expect(search, findsNothing);
        final contents = find.byTooltip(
          language == 'ru' ? 'Содержание' : 'Contents',
        );
        for (final article in document.articles) {
          await tester.tap(contents);
          await tester.pumpAndSettle();
          final topic = find.byKey(ValueKey('topic ${article.id}'));
          await tester.ensureVisible(topic);
          await tester.pumpAndSettle();
          await tester.tap(topic);
          await tester.pumpAndSettle();
          expect(heading(tester), article.title);
          expect(tester.takeException(), isNull);
        }
        expect(repo.requests, 0);
      },
    );
  }
}
