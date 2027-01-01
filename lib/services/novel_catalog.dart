/// Novel catalogue sources (v1.7.0): Project Gutenberg via Gutendex
/// (English), Safahat/Hindawi (Arabic free EPUBs), Archive.org texts
/// (ar/en). Live proof + honest scope: docs/novel-sources-proof.md.
/// Parsers are pure functions over response bodies for fixture tests.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/novel_models.dart';
import '../core/source.dart';
import 'epub_parser.dart';

const _ua =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36';

Future<http.Response> _get(Uri uri) async {
  try {
    final res = await http
        .get(uri, headers: {'User-Agent': _ua})
        .timeout(const Duration(seconds: 30));
    if (res.statusCode == 429) {
      throw const SourceException(SourceErrorKind.rateLimited, 'HTTP 429');
    }
    if (res.statusCode == 404) {
      throw const SourceException(SourceErrorKind.notFound, 'HTTP 404');
    }
    if (res.statusCode != 200) {
      throw SourceException(SourceErrorKind.http, 'HTTP ${res.statusCode}');
    }
    return res;
  } on SourceException {
    rethrow;
  } catch (e) {
    throw SourceException(classifyErrorMessage('$e'), '$e');
  }
}

// ---- Gutenberg / Gutendex -------------------------------------------------

List<NovelBook> parseGutendex(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final results = decoded['results'];
  if (results is! List) return const [];
  final books = <NovelBook>[];
  for (final raw in results) {
    if (raw is! Map) continue;
    final formats = raw['formats'] is Map
        ? Map<String, dynamic>.from(raw['formats'] as Map)
        : const <String, dynamic>{};
    String format(String prefix) {
      for (final e in formats.entries) {
        if (e.key.startsWith(prefix)) return '${e.value}';
      }
      return '';
    }

    final authors = raw['authors'];
    final author = authors is List && authors.isNotEmpty && authors.first is Map
        ? '${(authors.first as Map)['name'] ?? ''}'
        : '';
    final languages = raw['languages'];
    final language = languages is List && languages.isNotEmpty
        ? '${languages.first}'
        : 'en';
    final subjects = raw['subjects'];
    books.add(
      NovelBook(
        id: 'gutenberg:${raw['id']}',
        title: '${raw['title'] ?? ''}',
        author: author,
        description: subjects is List
            ? subjects.take(6).map((s) => '$s').join(' · ')
            : '',
        coverUrl: format('image/jpeg'),
        language: language == 'ar' ? 'ar' : 'en',
        kind: NovelSourceKind.gutenberg,
        sourceLabel: 'Project Gutenberg',
        epubUrl: format('application/epub+zip'),
        textUrl: format('text/plain'),
      ),
    );
  }
  return books.where((b) => b.title.isNotEmpty).toList();
}

Future<List<NovelBook>> gutenbergBooks({String query = ''}) async {
  final uri = Uri.https('gutendex.com', '/books', {
    'languages': 'en',
    if (query.trim().isNotEmpty) 'search': query.trim(),
    'sort': 'popular',
  });
  return parseGutendex((await _get(uri)).body);
}

// ---- Safahat / Hindawi ----------------------------------------------------

/// Parses a Safahat listing/search page (documented markup:
/// `<li class="bookCover"><a href="/books/<id>/"><img alt="...">`).
List<NovelBook> parseSafahatList(String html) {
  final books = <NovelBook>[];
  final seen = <String>{};
  for (final m in RegExp(
    r'''<a[^>]*href=["']/books/(\d+)/["'][^>]*>([\s\S]*?)</a>''',
  ).allMatches(html)) {
    final id = m.group(1)!;
    if (!seen.add(id)) continue;
    final inner = m.group(2)!;
    final img = RegExp(r'<img[^>]*>').firstMatch(inner)?.group(0) ?? '';
    String attrOf(String tag, String name) =>
        RegExp('$name\\s*=\\s*"([^"]*)"').firstMatch(tag)?.group(1) ??
        RegExp("$name\\s*=\\s*'([^']*)'").firstMatch(tag)?.group(1) ??
        '';
    var title = decodeEntities(attrOf(img, 'alt'))
        .replaceFirst(RegExp(r'^كتاب بعنوان\s*'), '')
        .trim();
    if (title.isEmpty) title = stripHtml(inner).trim();
    if (title.isEmpty) continue;
    var cover = attrOf(img, 'src');
    if (cover.startsWith('//')) cover = 'https:$cover';
    if (cover.startsWith('/')) cover = 'https://www.safahat.org$cover';
    books.add(
      NovelBook(
        id: 'safahat:$id',
        title: title,
        coverUrl: cover,
        language: 'ar',
        kind: NovelSourceKind.safahat,
        sourceLabel: 'صفحات | Safahat',
        epubUrl: 'https://downloads.hindawi.org/books/$id.epub',
      ),
    );
  }
  return books;
}

/// Enriches a Safahat book from its detail page (title/author/desc).
NovelBook parseSafahatDetail(String html, NovelBook book) {
  final h1 = RegExp(
    r'<h1[^>]*>([\s\S]*?)</h1>',
    caseSensitive: false,
  ).firstMatch(html);
  if (h1 != null) {
    final title = stripHtml(h1.group(1)!).trim();
    if (title.isNotEmpty) book.title = title;
  }
  final author = RegExp(
    r'href=["'
    "'"
    r']/authors/[^"'
    "'"
    r']*["'
    "'"
    r'][^>]*>([\s\S]*?)</a>',
  ).firstMatch(html);
  if (author != null) book.author = stripHtml(author.group(1)!).trim();
  final epub = RegExp(
    r'href=["'
    "'"
    r'](https://downloads\.hindawi\.org/books/\d+\.epub)["'
    "'"
    r']',
  ).firstMatch(html);
  if (epub != null) book.epubUrl = epub.group(1)!;
  return book;
}

Future<List<NovelBook>> safahatBooks({String query = ''}) async {
  if (query.trim().isEmpty) {
    final res = await _get(Uri.https('www.safahat.org', '/books/'));
    return parseSafahatList(utf8.decode(res.bodyBytes, allowMalformed: true));
  }
  try {
    final res = await http
        .post(
          Uri.https('www.safahat.org', '/layout/search/'),
          headers: {'User-Agent': _ua},
          body: {'keyword': query.trim()},
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw SourceException(SourceErrorKind.http, 'HTTP ${res.statusCode}');
    }
    return parseSafahatList(utf8.decode(res.bodyBytes, allowMalformed: true));
  } on SourceException {
    rethrow;
  } catch (e) {
    throw SourceException(classifyErrorMessage('$e'), '$e');
  }
}

// ---- Archive.org texts ----------------------------------------------------

List<NovelBook> parseArchiveTexts(String body) {
  final decoded = jsonDecode(body);
  final response = decoded is Map ? decoded['response'] : null;
  final docs = response is Map ? response['docs'] : null;
  if (docs is! List) return const [];
  final books = <NovelBook>[];
  for (final raw in docs) {
    if (raw is! Map) continue;
    final identifier = '${raw['identifier'] ?? ''}';
    if (identifier.isEmpty) continue;
    final creator = raw['creator'];
    final rawLanguage = raw['language'];
    final language =
        (rawLanguage is List
                ? (rawLanguage.isEmpty ? '' : '${rawLanguage.first}')
                : '${rawLanguage ?? ''}')
            .toLowerCase();
    books.add(
      NovelBook(
        id: 'archive:$identifier',
        title: '${raw['title'] ?? identifier}',
        author: creator is List
            ? creator.map((Object? c) => '$c').join(', ')
            : '${creator ?? ''}',
        description: '${raw['description'] ?? ''}',
        coverUrl: 'https://archive.org/services/img/$identifier',
        language: (language == 'ara' || language == 'ar') ? 'ar' : 'en',
        kind: NovelSourceKind.archive,
        sourceLabel: 'Archive.org',
        epubUrl: 'https://archive.org/download/$identifier/$identifier.epub',
        textUrl:
            'https://archive.org/download/$identifier/${identifier}_djvu.txt',
      ),
    );
  }
  return books;
}

Future<List<NovelBook>> archiveNovels({
  String query = '',
  NovelLanguageFilter filter = NovelLanguageFilter.all,
}) async {
  final lang = switch (filter) {
    NovelLanguageFilter.ar => 'language:ara',
    NovelLanguageFilter.en => 'language:eng',
    NovelLanguageFilter.all => '(language:ara OR language:eng)',
  };
  final q = StringBuffer('$lang AND mediatype:texts AND format:"EPUB"');
  if (query.trim().isNotEmpty) q.write(' AND title:(${query.trim()})');
  final uri = Uri.https('archive.org', '/advancedsearch.php', {
    'q': q.toString(),
    'fl[]': 'identifier,title,creator,language,description',
    'rows': '40',
    'sort[]': 'downloads desc',
    'output': 'json',
  });
  return parseArchiveTexts((await _get(uri)).body);
}

/// Downloads the book file (EPUB preferred, TXT fallback) into
/// [dirPath] and returns the local path. Throws [SourceException]
/// with a friendly kind on failure (e.g. Safahat Cloudflare 403).
Future<String> downloadNovel(NovelBook book, String dirPath) async {
  final candidates = <(String, String)>[
    if (book.epubUrl.isNotEmpty) (book.epubUrl, 'epub'),
    if (book.textUrl.isNotEmpty) (book.textUrl, 'txt'),
  ];
  if (candidates.isEmpty) {
    throw const SourceException(SourceErrorKind.notFound, 'no file URL');
  }
  Object? lastError;
  for (final (url, ext) in candidates) {
    try {
      final res = await _get(Uri.parse(url));
      if (res.bodyBytes.length < 200) {
        throw const SourceException(SourceErrorKind.http, 'file too small');
      }
      final safeId = book.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final file = File('$dirPath/$safeId.$ext');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(res.bodyBytes, flush: true);
      return file.path;
    } catch (e) {
      lastError = e;
    }
  }
  throw lastError ?? const SourceException(SourceErrorKind.unknown, '');
}
