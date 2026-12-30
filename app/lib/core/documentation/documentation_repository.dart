import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../privacy/privacy_http_client.dart';
import '../privacy/privacy_preferences.dart';
import 'documentation.dart';

/// One reader owns one short-lived HTTP request. No search text, account,
/// workspace or current page is sent when refreshing the language catalog.
class DocumentationRepository {
  DocumentationRepository({
    this.cacheDirectory = getApplicationCacheDirectory,
    this.timeout = const Duration(seconds: 8),
    this.clientFactory = PrivacyHttpClient.new,
  });

  final Future<Directory> Function() cacheDirectory;
  final http.Client Function() clientFactory;
  final Duration timeout;
  http.Client? _active;

  Future<File> _cache(String language) async {
    final directory = await cacheDirectory();
    return File(
      path.join(
        directory.path,
        'documentation-v${Documentation.schema}',
        Documentation.filename(language),
      ),
    );
  }

  Future<Documentation> local(String language) async {
    final filename = Documentation.filename(language);
    try {
      final file = await _cache(language);
      if (await file.exists() &&
          await file.length() <= Documentation.maxBytes) {
        return Documentation.parse(await file.readAsString(), language);
      }
    } catch (_) {
      // An unavailable cache or corrupted file must not block first launch.
    }
    final data = await rootBundle.load('assets/documentation/$filename');
    return Documentation.parse(
      utf8.decode(Uint8List.sublistView(data)),
      language,
    );
  }

  void cancel() {
    final client = _active;
    _active = null;
    client?.close();
  }

  Future<Documentation> refresh(String language) async {
    final url = Documentation.feed(language);
    final privacy = PrivacyPreferences.instance;
    privacy.requireExternalConsent();
    cancel();
    final client = _active = clientFactory();
    try {
      final source = await _download(client, url).timeout(timeout);
      final document = Documentation.parse(source, language);
      privacy.requireExternalConsent();
      if (_active != client) throw const HttpException('Cancelled');
      // Keep the last validated version intact until a complete write succeeds.
      try {
        final file = await _cache(language);
        await file.parent.create(recursive: true);
        final tempDir = await file.parent.createTemp('update-');
        try {
          final staging = File(path.join(tempDir.path, 'download.json'));
          await staging.writeAsString(source, flush: true);
          if (_active == client && privacy.externalData) {
            await staging.rename(file.path);
          }
        } finally {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {
        // The freshly verified document is still usable in read-only profiles.
      }
      if (_active != client || !privacy.externalData) {
        throw const HttpException('Cancelled');
      }
      return document;
    } finally {
      if (_active == client) cancel();
    }
  }

  Future<String> _download(http.Client client, Uri url) async {
    final response = await client.send(
      http.Request('GET', url)
        ..followRedirects = false
        ..headers['Accept'] = 'application/json',
    );
    if (response.statusCode != HttpStatus.ok ||
        (response.contentLength ?? 0) > Documentation.maxBytes) {
      throw const HttpException('Unavailable documentation');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      if (_active != client ||
          bytes.length + chunk.length > Documentation.maxBytes) {
        throw const HttpException('Incomplete documentation');
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  Future<bool> openArticle(Documentation document, String articleId) async {
    final url = document.articleUrl(articleId);
    await PrivacyHttpClient.auditBrowserLaunch(url, documentation: true);
    PrivacyPreferences.instance.requireExternalConsent();
    return launchUrl(url, mode: LaunchMode.externalApplication);
  }
}
