import 'dart:convert';

/// The site and desktop reader share a declarative, text-only format. Check the
/// whole index, including cross-references, before replacing a working copy.
class Documentation {
  Documentation._(this.locale, this.articles, this.byId);

  static const maxBytes = 512 * 1024;
  static const locales = ['ru', 'en'];
  static const schema = 1;
  static final _id = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');

  final String locale;
  final List<DocArticle> articles;
  final Map<String, DocArticle> byId;

  static String filename(String locale) => switch (locale) {
    'en' => 'content.en.json',
    'ru' => 'content.json',
    _ => throw ArgumentError.value(locale, 'locale'),
  };

  static Uri feed(String locale) =>
      Uri.https('nervegears.ru', '/docs/${filename(locale)}');

  Uri articleUrl(String id) {
    if (!byId.containsKey(id)) throw ArgumentError.value(id, 'id');
    return Uri.https(
      'nervegears.ru',
      '/docs/',
      locale == 'en' ? {'lang': 'en'} : null,
    ).replace(fragment: id);
  }

  factory Documentation.parse(String source, String locale) {
    if (source.length > maxBytes || utf8.encode(source).length > maxBytes) {
      throw const FormatException('Documentation exceeds size limit');
    }
    final root = _object(jsonDecode(source));
    if (root['schema'] != schema ||
        root['locale'] != locale ||
        !locales.contains(locale)) {
      throw const FormatException('Incompatible documentation');
    }
    final articles = <String, DocArticle>{};
    for (final item in _array(root['groups'], 32)) {
      final group = _object(item);
      final title = _text(group['title'], 120);
      for (final record in _array(group['articles'], 100)) {
        final entry = _object(record);
        final id = _text(entry['id'], 64);
        if (!_id.hasMatch(id) ||
            articles.containsKey(id) ||
            articles.length >= 200) {
          throw const FormatException('Invalid article index');
        }
        articles[id] = DocArticle._(
          id: id,
          group: title,
          title: _text(entry['title'], 160),
          summary: _text(entry['summary'], 1000),
          keywords: _strings(entry['keywords'], 64, 120),
          related: _strings(entry['related'], 16, 64),
          sections: [
            for (final section in _array(entry['sections'], 32))
              _section(_object(section)),
          ],
        );
      }
    }
    for (final article in articles.values) {
      if (article.related.any(
            (id) => id == article.id || !articles.containsKey(id),
          ) ||
          article.related.toSet().length != article.related.length) {
        throw const FormatException('Invalid related article');
      }
    }
    return Documentation._(
      locale,
      articles.values.toList(growable: false),
      Map.unmodifiable(articles),
    );
  }

  static Map<String, dynamic> _object(dynamic value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected an object');
    }
    return value;
  }

  static List<dynamic> _array(dynamic value, int max, {bool optional = false}) {
    if (optional && value == null) return const [];
    if (value is! List || (!optional && value.isEmpty) || value.length > max) {
      throw const FormatException('Invalid collection');
    }
    return value;
  }

  static String _text(dynamic value, int max) {
    if (value is! String || value.length > max || value.trim().isEmpty) {
      throw const FormatException('Invalid article text');
    }
    return value;
  }

  static List<String> _strings(dynamic items, int count, int length) => [
    for (final item in _array(items, count, optional: true))
      _text(item, length),
  ];

  static DocSection _section(Map<String, dynamic> value) => (
    title: _text(value['title'], 200),
    blocks: [for (final b in _array(value['blocks'], 64)) _block(_object(b))],
  );

  static DocBlock _block(Map<String, dynamic> value) {
    final type = DocBlockType.values
        .where((type) => type.name == value['type'])
        .firstOrNull;
    if (type == null) throw const FormatException('Unknown block type');
    final isList = type == DocBlockType.list || type == DocBlockType.steps;
    return (
      type: type,
      lines: isList
          ? [for (final line in _array(value['items'], 50)) _text(line, 2000)]
          : [_text(value['text'], type == DocBlockType.code ? 8192 : 4000)],
    );
  }

  /// All words must match. Title and keyword hits precede body-only matches.
  List<DocArticle> search(String query) {
    final text = _normalize(query.trim());
    if (text.isEmpty) return articles;
    final terms = text.split(RegExp(r'\s+')).toSet();
    final titles = <DocArticle>[],
        keywords = <DocArticle>[],
        body = <DocArticle>[];
    for (final article in articles) {
      if (terms.every(article._title.contains)) {
        titles.add(article);
      } else if (terms.every(article._topics.contains)) {
        keywords.add(article);
      } else if (terms.every(article._index.contains)) {
        body.add(article);
      }
    }
    return [...titles, ...keywords, ...body];
  }
}

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll('**', '')
    .replaceAll('`', '');

class DocArticle {
  DocArticle._({
    required this.id,
    required this.group,
    required this.title,
    required this.summary,
    required this.keywords,
    required this.related,
    required this.sections,
  });

  final String id, group, title, summary;
  final List<String> keywords, related;
  final List<DocSection> sections;
  late final String _title = _normalize(title);
  late final String _topics = _normalize([title, id, ...keywords].join(' '));
  late final String _index = _normalize(
    [
      _topics,
      group,
      summary,
      for (final section in sections) ...[
        section.title,
        for (final block in section.blocks) ...block.lines,
      ],
    ].join(' '),
  );
}

typedef DocSection = ({String title, List<DocBlock> blocks});
typedef DocBlock = ({DocBlockType type, List<String> lines});

enum DocBlockType { paragraph, steps, list, note, warning, code }
