import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bci_engine/core/documentation/documentation.dart';
import 'package:bci_engine/core/documentation/documentation_repository.dart';
import 'package:bci_engine/core/privacy/privacy_http_client.dart';
import 'package:bci_engine/core/privacy/privacy_preferences.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final consent = PrivacyPreferences.instance;
  late String ru, en;
  late Directory cache;
  late DocumentationRepository repository;
  late Future<http.Response> Function(http.Request) respond;
  final events = <Map<String, Object?>>[];
  final requests = <http.Request>[];
  setUpAll(() async {
    ru = await rootBundle.loadString('assets/documentation/content.json');
    en = await rootBundle.loadString('assets/documentation/content.en.json');
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await consent.load();
    cache = await Directory.systemTemp.createTemp('qualia-doc-test-');
    requests.clear();
    events.clear();
    respond = (_) async => http.Response.bytes(utf8.encode(ru), 200);
    repository = DocumentationRepository(
      cacheDirectory: () async => cache,
      clientFactory: () => PrivacyHttpClient(
        audit: (event) async => events.add(event),
        inner: MockClient((request) {
          requests.add(request);
          return respond(request);
        }),
      ),
    );
  });
  tearDown(() async {
    repository.cancel();
    await cache.delete(recursive: true);
  });

  test(
    'bundled catalogs share ordered, addressable articles and sections',
    () async {
      final primary = await repository.local('ru');
      final translation = await repository.local('en');
      expect(primary.byId.keys, orderedEquals(translation.byId.keys));
      expect(primary.articles.length, greaterThanOrEqualTo(14));
      for (final article in primary.articles) {
        expect(
          translation.byId[article.id]!.sections.length,
          article.sections.length,
        );
        expect(article.related, isNot(contains(article.id)));
        expect(primary.articleUrl(article.id).fragment, article.id);
      }
      expect(
        primary.articleUrl('canvas').toString(),
        'https://nervegears.ru/docs/#canvas',
      );
      expect(
        translation.articleUrl('canvas').toString(),
        'https://nervegears.ru/docs/?lang=en#canvas',
      );
      expect(() => primary.articleUrl('../example'), throwsArgumentError);
      expect(() => Documentation.feed('../en'), throwsArgumentError);
      expect(requests, isEmpty);
    },
  );

  test('search covers localized titles, keywords and examples and ranks title hits', () {
    final docs = Documentation.parse(ru, 'ru');
    expect(docs.search('   '), docs.articles);
    expect(docs.search('  ВОРКСПЕЙСЫ ').first.id, 'workspaces');
    expect(docs.search('ПрИмер   граф').first.id, 'quick-start');
    expect(
      docs.search('value.left  57.7').map((a) => a.id),
      contains('quick-start'),
    );
    expect(docs.search('unmatched-random-term'), isEmpty);
    expect(
      Documentation.parse(en, 'en').search('WORKSPACES').first.id,
      'workspaces',
    );
  });

  test('invalid catalogs fail as a whole, including malformed or dangling navigation', () {
    final corruptions = <void Function(dynamic root, dynamic page)>[
      (root, page) => root['schema'] = 2,
      (root, page) => root['groups'] = [],
      (root, page) => page['id'] = '../redirect',
      (root, page) => page['id'] = 'workspaces',
      (root, page) => page['summary'] = ' ',
      (root, page) => page['title'] = 'ø' * 161,
      (root, page) => page['related'] = ['missing'],
      (root, page) => page['related'] = ['quick-start'],
      (root, page) => page['related'] = ['logic', 'logic'],
      (root, page) => page['sections'][0]['blocks'][0]['type'] = 'html',
      (root, page) => page['sections'][0]['blocks'][0]['items'] = [],
    ];
    for (final corrupt in corruptions) {
      final data = jsonDecode(ru);
      corrupt(data, data['groups'][0]['articles'][0]);
      expect(
        () => Documentation.parse(jsonEncode(data), 'ru'),
        throwsFormatException,
      );
    }
    expect(() => Documentation.parse(en, 'ru'), throwsFormatException);
    expect(
      () => Documentation.parse('я' * (Documentation.maxBytes ~/ 2 + 1), 'ru'),
      throwsFormatException,
    );
  });

  test('the external opt-in covers both network and browser launch', () async {
    final local = await repository.local('ru');
    await expectLater(repository.refresh('ru'), throwsStateError);
    await expectLater(
      repository.openArticle(local, 'quick-start'),
      throwsStateError,
    );
    expect(requests, isEmpty);
    expect(events, isEmpty);
    expect(cache.listSync(), isEmpty);
  });

  test(
    'only an audited HTTPS GET for the selected language leaves the app',
    () async {
      await consent.setExternalData(true);
      final fresh = ru.replaceFirst('Быстрый старт', 'Новая статья');
      respond = (_) async => http.Response.bytes(utf8.encode(fresh), 200);
      final updated = await repository.refresh('ru');
      expect(updated.articles.first.title, 'Новая статья');
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.toString(), 'https://nervegears.ru/docs/content.json');
      expect(request.followRedirects, isFalse);
      expect(request.bodyBytes, isEmpty);
      expect(request.headers['authorization'], isNull);
      expect(request.headers['cookie'], isNull);
      expect(events.map((event) => event['phase']), ['attempt', 'response']);
      expect(events.first['category'], 'documentation');
      expect(events.first['fields'], isEmpty);
      expect(events.first['bodyBytes'], 0);
      await consent.setExternalData(false);
      final offline = DocumentationRepository(
        cacheDirectory: () async => cache,
      );
      expect((await offline.local('ru')).articles.first.title, 'Новая статья');
      expect((await offline.local('en')).locale, 'en');
      expect(requests, hasLength(1));
    },
  );

  test('redirects, oversized responses, invalid JSON and other locales keep a working copy', () async {
    await consent.setExternalData(true);
    final valid = ru.replaceFirst('Быстрый старт', 'Сохранённая версия');
    respond = (_) async => http.Response.bytes(utf8.encode(valid), 200);
    await repository.refresh('ru');
    for (final response in [
      http.Response('', 302, headers: {'location': 'https://example.com'}),
      http.Response('server error', 503),
      http.Response('<html></html>', 200),
      http.Response.bytes([255, 0, 255], 200),
      http.Response.bytes(utf8.encode(en), 200),
      http.Response(' ' * (Documentation.maxBytes + 1), 200),
    ]) {
      respond = (_) async => response;
      await expectLater(repository.refresh('ru'), throwsA(isA<Exception>()));
      expect(
        (await repository.local('ru')).articles.first.title,
        'Сохранённая версия',
      );
    }
    expect(
      requests.every((request) => request.url == Documentation.feed('ru')),
      isTrue,
    );
    final file = cache.listSync(recursive: true).whereType<File>().single;
    await file.writeAsString('damaged');
    expect(
      (await repository.local('ru')).articles.first.title,
      'Быстрый старт',
    );
  });

  test(
    'timeout or consent withdrawal during transfer prevents cache replacement',
    () async {
      await consent.setExternalData(true);
      final blocked = Completer<http.Response>();
      final slow = DocumentationRepository(
        cacheDirectory: () async => cache,
        timeout: const Duration(milliseconds: 20),
        clientFactory: () => MockClient((_) => blocked.future),
      );
      await expectLater(slow.refresh('ru'), throwsA(isA<TimeoutException>()));
      blocked.complete(http.Response.bytes(utf8.encode(ru), 200));
      respond = (_) async {
        await consent.setExternalData(false);
        return http.Response.bytes(utf8.encode(ru), 200);
      };
      await expectLater(repository.refresh('ru'), throwsStateError);
      expect(cache.listSync(), isEmpty);
    },
  );

  test('a read-only profile can still read bundled and live guides', () async {
    final reader = DocumentationRepository(
      cacheDirectory: () async => throw const FileSystemException('read-only'),
      clientFactory: () => MockClient((request) async {
        expect(
          request.url.toString(),
          'https://nervegears.ru/docs/content.en.json',
        );
        return http.Response.bytes(utf8.encode(en), 200);
      }),
    );
    expect((await reader.local('ru')).locale, 'ru');
    await consent.setExternalData(true);
    expect((await reader.refresh('en')).locale, 'en');
  });
}
