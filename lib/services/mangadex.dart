import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/source.dart';

/// MangaDex source backed by the real public MangaDex API
/// (https://api.mangadex.org). Only `safe` + `suggestive` content ratings
/// are ever requested.
class MangaDexSource implements MangaSource {
  MangaDexSource({
    http.Client? client,
    List<String> languages = const ['en', 'ar'],
  }) : languages = languages
           .where((l) => l == 'en' || l == 'ar')
           .toList(growable: false),
       _client = client ?? http.Client();

  final http.Client _client;

  /// Preferred chapter/title languages (settings.sourceLanguages).
  final List<String> languages;

  static const _apiBase = 'https://api.mangadex.org';
  static const _uploadsBase = 'https://uploads.mangadex.org';
  static const userAgent = 'PacManManga/1.0';
  static const _pageSize = 30;
  static const _chapterCap = 2000;

  @override
  String get id => 'mangadex';

  @override
  String get name => 'MangaDex';

  @override
  String get lang => 'all';

  @override
  String get pkgName => '';

  @override
  bool get supportsLatest => true;

  @override
  bool get isOnline => true;

  // ---- HTTP plumbing ------------------------------------------------------

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final http.Response response;
    try {
      response = await _client
          .get(uri, headers: {'User-Agent': userAgent})
          .timeout(const Duration(seconds: 30));
    } on TimeoutException catch (e) {
      throw SourceException(SourceErrorKind.network, 'timeout: $e');
    } on SocketException catch (e) {
      throw SourceException(SourceErrorKind.network, e.message);
    } on http.ClientException catch (e) {
      throw SourceException(SourceErrorKind.network, e.message);
    }
    if (response.statusCode == 429) {
      throw const SourceException(
        SourceErrorKind.rateLimited,
        'MangaDex rate limit (429)',
      );
    }
    if (response.statusCode == 404) {
      throw SourceException(SourceErrorKind.notFound, 'MangaDex 404 for $uri');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SourceException(
        SourceErrorKind.http,
        'MangaDex HTTP ${response.statusCode}',
      );
    }
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const SourceException(
          SourceErrorKind.parse,
          'MangaDex response root is not an object',
        );
      }
      return decoded;
    } on FormatException catch (e) {
      throw SourceException(SourceErrorKind.parse, e.message);
    }
  }

  Uri _mangaListUri(int page, Map<String, String> extra) {
    final params = <String, List<String>>{
      'limit': ['$_pageSize'],
      'offset': ['${(page - 1) * _pageSize}'],
      'contentRating[]': ['safe', 'suggestive'],
      'includes[]': ['cover_art', 'author', 'artist'],
      'availableTranslatedLanguage[]': languages,
    };
    extra.forEach((k, v) => params[k] = [v]);
    return Uri.parse('$_apiBase/manga').replace(queryParameters: params);
  }

  Future<SourcePage> _listPage(Uri uri, int page) async {
    final json = await _getJson(uri);
    final manga = parseMangaList(json);
    final total = (json['total'] as num?)?.toInt() ?? manga.length;
    final hasNext = page * _pageSize < total;
    return SourcePage(manga: manga, hasNextPage: hasNext);
  }

  @override
  Future<SourcePage> popular(int page) =>
      _listPage(_mangaListUri(page, {'order[followedCount]': 'desc'}), page);

  @override
  Future<SourcePage> latest(int page) => _listPage(
    _mangaListUri(page, {'order[latestUploadedChapter]': 'desc'}),
    page,
  );

  @override
  Future<SourcePage> search(String query, int page) =>
      _listPage(_mangaListUri(page, {'title': query}), page);

  @override
  Future<MangaItem> details(MangaItem manga) async {
    final uri = Uri.parse('$_apiBase/manga/${manga.sourceMangaId}').replace(
      queryParameters: {
        'includes[]': ['cover_art', 'author', 'artist'],
      },
    );
    final json = await _getJson(uri);
    final data = json['data'];
    if (data is! Map<String, dynamic>) {
      throw const SourceException(
        SourceErrorKind.parse,
        'MangaDex details response has no data object',
      );
    }
    return parseManga(data);
  }

  @override
  Future<List<ChapterItem>> chapters(MangaItem manga) async {
    final mangaId = manga.id;
    final all = <ChapterItem>[];
    var offset = 0;
    while (all.length < _chapterCap) {
      final uri = Uri.parse('$_apiBase/manga/${manga.sourceMangaId}/feed')
          .replace(
            queryParameters: {
              'limit': ['500'],
              'offset': ['$offset'],
              'translatedLanguage[]': languages,
              'contentRating[]': ['safe', 'suggestive'],
              'order[chapter]': 'desc',
              'includes[]': ['scanlation_group'],
            },
          );
      final json = await _getJson(uri);
      final batch = parseChapterFeed(json, mangaId);
      all.addAll(batch);
      final total = (json['total'] as num?)?.toInt() ?? 0;
      final rawCount = (json['data'] as List?)?.length ?? 0;
      offset += rawCount;
      if (rawCount == 0 || offset >= total) break;
    }
    return all.length > _chapterCap ? all.sublist(0, _chapterCap) : all;
  }

  @override
  Future<List<PageItem>> pages(ChapterItem chapter) async {
    final json = await _getJson(
      Uri.parse('$_apiBase/at-home/server/${chapter.sourceChapterId}'),
    );
    final pages = parseAtHome(json);
    if (pages.isEmpty) {
      throw const SourceException(
        SourceErrorKind.parse,
        'MangaDex at-home response has no pages',
      );
    }
    return pages;
  }

  // ---- Pure parsers (unit-tested with fixtures) ---------------------------

  /// Pick en, then ar, then the first non-empty value of a localized map.
  static String _localized(Object? raw) {
    if (raw is! Map) return '';
    for (final key in const ['en', 'ar']) {
      final v = raw[key];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    for (final v in raw.values) {
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return '';
  }

  static MangaStatus _status(Object? raw) => switch (raw) {
    'ongoing' => MangaStatus.ongoing,
    'completed' => MangaStatus.completed,
    'hiatus' => MangaStatus.hiatus,
    'cancelled' => MangaStatus.cancelled,
    _ => MangaStatus.unknown,
  };

  /// Parse one manga object (`data` element of a list or details response).
  static MangaItem parseManga(Map<String, dynamic> data) {
    final mangaId = data['id'] as String? ?? '';
    final attrs = (data['attributes'] as Map?) ?? const {};

    var title = _localized(attrs['title']);
    if (title.isEmpty) {
      final altTitles = attrs['altTitles'];
      if (altTitles is List) {
        for (final alt in altTitles) {
          title = _localized(alt);
          if (title.isNotEmpty) break;
        }
      }
    }

    final genres = <String>[];
    final tags = attrs['tags'];
    if (tags is List) {
      for (final tag in tags) {
        if (tag is! Map) continue;
        final tagAttrs = (tag['attributes'] as Map?) ?? const {};
        final group = tagAttrs['group'];
        if (group != 'genre' && group != 'theme') continue;
        final tagName = _localized(tagAttrs['name']);
        if (tagName.isNotEmpty) genres.add(tagName);
      }
    }

    var author = '';
    var artist = '';
    var coverUrl = '';
    final relationships = data['relationships'];
    if (relationships is List) {
      for (final rel in relationships) {
        if (rel is! Map) continue;
        final relAttrs = (rel['attributes'] as Map?) ?? const {};
        switch (rel['type']) {
          case 'author':
            if (author.isEmpty) author = relAttrs['name'] as String? ?? '';
          case 'artist':
            if (artist.isEmpty) artist = relAttrs['name'] as String? ?? '';
          case 'cover_art':
            final fileName = relAttrs['fileName'] as String? ?? '';
            if (fileName.isNotEmpty && mangaId.isNotEmpty) {
              coverUrl = '$_uploadsBase/covers/$mangaId/$fileName.256.jpg';
            }
        }
      }
    }

    return MangaItem(
      sourceId: 'mangadex',
      sourceMangaId: mangaId,
      title: title,
      author: author,
      artist: artist,
      description: _localized(attrs['description']),
      genres: genres,
      status: _status(attrs['status']),
      coverUrl: coverUrl,
      url: mangaId.isEmpty ? '' : 'https://mangadex.org/title/$mangaId',
      initialized: true,
    );
  }

  /// Parse a `/manga` list response.
  static List<MangaItem> parseMangaList(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is! List) return const [];
    return data
        .whereType<Map<String, dynamic>>()
        .map(parseManga)
        .where((m) => m.sourceMangaId.isNotEmpty)
        .toList();
  }

  /// Parse one `/manga/{id}/feed` page. External chapters are skipped.
  static List<ChapterItem> parseChapterFeed(
    Map<String, dynamic> json,
    String mangaId,
  ) {
    final data = json['data'];
    if (data is! List) return const [];
    final chapters = <ChapterItem>[];
    for (final entry in data) {
      if (entry is! Map<String, dynamic>) continue;
      final attrs = (entry['attributes'] as Map?) ?? const {};
      final externalUrl = attrs['externalUrl'];
      if (externalUrl is String && externalUrl.isNotEmpty) continue;

      final chapterRaw = attrs['chapter'];
      final number = chapterRaw is String
          ? (double.tryParse(chapterRaw) ?? -1)
          : (chapterRaw as num?)?.toDouble() ?? -1;
      final chapterTitle = (attrs['title'] as String? ?? '').trim();
      final numberLabel = number >= 0
          ? (number == number.roundToDouble() ? '${number.toInt()}' : '$number')
          : '';
      var name = numberLabel.isEmpty ? 'Chapter' : 'Chapter $numberLabel';
      if (chapterTitle.isNotEmpty) name = '$name: $chapterTitle';

      var scanlator = '';
      final relationships = entry['relationships'];
      if (relationships is List) {
        for (final rel in relationships) {
          if (rel is Map && rel['type'] == 'scanlation_group') {
            final relAttrs = (rel['attributes'] as Map?) ?? const {};
            scanlator = relAttrs['name'] as String? ?? '';
            if (scanlator.isNotEmpty) break;
          }
        }
      }

      final publishAt = attrs['publishAt'] as String?;
      final dateUpload = publishAt == null
          ? 0
          : (DateTime.tryParse(publishAt)?.millisecondsSinceEpoch ?? 0);
      final pagesCount = (attrs['pages'] as num?)?.toInt() ?? 0;

      chapters.add(
        ChapterItem(
          mangaId: mangaId,
          sourceChapterId: entry['id'] as String? ?? '',
          name: name,
          number: number,
          scanlator: scanlator,
          language: attrs['translatedLanguage'] as String? ?? '',
          dateUpload: dateUpload,
          pagesCount: pagesCount,
        ),
      );
    }
    return chapters.where((c) => c.sourceChapterId.isNotEmpty).toList();
  }

  /// Parse an `/at-home/server/{chapterId}` response into full page URLs.
  static List<PageItem> parseAtHome(Map<String, dynamic> json) {
    final baseUrl = json['baseUrl'] as String? ?? '';
    final chapter = json['chapter'];
    if (baseUrl.isEmpty || chapter is! Map) return const [];
    final hash = chapter['hash'] as String? ?? '';
    final data = chapter['data'];
    if (hash.isEmpty || data is! List) return const [];
    final pages = <PageItem>[];
    for (var i = 0; i < data.length; i++) {
      final file = data[i];
      if (file is! String || file.isEmpty) continue;
      pages.add(
        PageItem(
          index: pages.length,
          imageUrl: '$baseUrl/data/$hash/$file',
          headers: const {'User-Agent': userAgent},
        ),
      );
    }
    return pages;
  }
}
