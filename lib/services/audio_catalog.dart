import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../core/audio_models.dart';

/// Audiobook catalogue sources, proven live 2027-01-01
/// (docs/audio-sources-proof.md):
/// - Archive.org advancedsearch over the librivoxaudio +
///   audio_bookspoetry collections with a real language filter
///   (ara/eng); chapters from the metadata API, preferring the
///   smaller `_64kb` mp3 of each section.
/// - LibriVox API title search as a secondary, labelled source (its
///   language filter does not work, so it is search-only).
/// - User RSS podcast feeds, parsed with a small own XML reader.
/// Parsers are pure/static so fixtures can test them offline.
class AudioCatalog {
  AudioCatalog({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static const _timeout = Duration(seconds: 30);
  static const _headers = {'User-Agent': 'nounManga/1.6 (audiobooks)'};

  // ---- Archive.org -------------------------------------------------------

  /// Builds the advancedsearch URL. [filter] ar -> language:ara,
  /// en -> language:eng, all -> no language clause.
  static Uri archiveSearchUri({
    required AudioLanguageFilter filter,
    String query = '',
    int rows = 30,
  }) {
    final clauses = <String>[
      '(collection:librivoxaudio OR collection:audio_bookspoetry)',
      if (filter.archiveCode != null) 'language:${filter.archiveCode}',
      if (query.trim().isNotEmpty) 'title:(${escapeLucene(query.trim())})',
    ];
    final q = clauses.join(' AND ');
    final params = <String>[
      'q=${Uri.encodeQueryComponent(q)}',
      for (final f in [
        'identifier',
        'title',
        'creator',
        'description',
        'language',
        'downloads',
      ])
        'fl[]=${Uri.encodeQueryComponent(f)}',
      'rows=$rows',
      'page=1',
      'sort[]=${Uri.encodeQueryComponent('downloads desc')}',
      'output=json',
    ];
    return Uri.parse(
      'https://archive.org/advancedsearch.php?${params.join('&')}',
    );
  }

  /// Escapes Lucene special characters so a query containing
  /// parentheses/colons/quotes cannot break the search clause.
  static String escapeLucene(String query) => query.replaceAllMapped(
    RegExp(r'([+\-!(){}[\]^"~*?:\\/]|&&|\|\|)'),
    (m) => '\\${m.group(0)}',
  );

  static String archiveCoverUrl(String identifier) =>
      'https://archive.org/services/img/$identifier';

  static List<AudioBook> parseArchiveSearch(Map<String, dynamic> json) {
    final docs = (json['response'] as Map?)?['docs'];
    if (docs is! List) return const [];
    final books = <AudioBook>[];
    for (final raw in docs) {
      if (raw is! Map) continue;
      final doc = Map<String, dynamic>.from(raw);
      final id = '${doc['identifier'] ?? ''}'.trim();
      final title = '${doc['title'] ?? ''}'.trim();
      if (id.isEmpty || title.isEmpty) continue;
      books.add(
        AudioBook(
          id: 'archive:$id',
          title: title,
          author: _stringOrList(doc['creator']),
          description: _stripHtml(_stringOrList(doc['description'])),
          coverUrl: archiveCoverUrl(id),
          language: normalizeAudioLanguage(
            doc['language'] is List
                ? (doc['language'] as List).firstOrNull
                : doc['language'],
          ),
          kind: AudioSourceKind.archive,
          sourceLabel: 'Archive.org',
        ),
      );
    }
    return books;
  }

  /// Chapters from archive.org metadata: mp3 files deduped by section
  /// (same base name), preferring `_64kb` for size, then the plain
  /// file, then the smallest other variant.
  static List<AudioChapter> parseArchiveChapters(
    String identifier,
    Map<String, dynamic> json,
  ) {
    final files = json['files'];
    if (files is! List) return const [];
    final bySection = <String, List<Map<String, dynamic>>>{};
    for (final raw in files) {
      if (raw is! Map) continue;
      final file = Map<String, dynamic>.from(raw);
      final name = '${file['name'] ?? ''}';
      if (!RegExp(
        r'\.(mp3|m4a|ogg|opus|wav|flac)$',
        caseSensitive: false,
      ).hasMatch(name)) {
        continue;
      }
      final base = name
          .replaceAll(RegExp(r'\.[a-z0-9]+$', caseSensitive: false), '')
          .replaceAll(
            RegExp(r'_(64kb|128kb|256kb|vbr)$', caseSensitive: false),
            '',
          );
      (bySection[base] ??= []).add(file);
    }
    int rank(Map<String, dynamic> f) {
      final name = '${f['name']}'.toLowerCase();
      if (name.contains('_64kb')) return 0;
      if (name.endsWith('.mp3') &&
          !RegExp(r'_(128kb|256kb|vbr)\.mp3$').hasMatch(name)) {
        return 1;
      }
      if (name.endsWith('.m4a') || name.endsWith('.ogg')) return 2;
      return 3;
    }

    final chapters = <AudioChapter>[];
    for (final entry in bySection.entries) {
      final variants = [...entry.value]
        ..sort((a, b) {
          final r = rank(a).compareTo(rank(b));
          if (r != 0) return r;
          final sa = int.tryParse('${a['size'] ?? ''}') ?? 1 << 62;
          final sb = int.tryParse('${b['size'] ?? ''}') ?? 1 << 62;
          return sa.compareTo(sb);
        });
      final file = variants.first;
      final name = '${file['name']}';
      final rawTitle = '${file['title'] ?? ''}'.trim();
      chapters.add(
        AudioChapter(
          id: entry.key,
          title: rawTitle.isNotEmpty ? rawTitle : _chapterTitleFromFile(name),
          url:
              'https://archive.org/download/$identifier/${name.split('/').map(Uri.encodeComponent).join('/')}',
          durationSeconds: parseAudioDurationSeconds(file['length']),
          sizeBytes: int.tryParse('${file['size'] ?? ''}') ?? 0,
        ),
      );
    }
    chapters.sort((a, b) => _naturalCompare(a.id, b.id));
    return chapters;
  }

  /// Fills title/author/description/language from metadata when the
  /// search row was thin.
  static void applyArchiveMetadata(AudioBook book, Map<String, dynamic> json) {
    final meta = json['metadata'];
    if (meta is! Map) return;
    final m = Map<String, dynamic>.from(meta);
    if (book.title.isEmpty) book.title = '${m['title'] ?? ''}';
    if (book.author.isEmpty) book.author = _stringOrList(m['creator']);
    if (book.description.isEmpty) {
      book.description = _stripHtml(_stringOrList(m['description']));
    }
    if (book.language.isEmpty) {
      book.language = normalizeAudioLanguage(
        m['language'] is List
            ? (m['language'] as List).firstOrNull
            : m['language'],
      );
    }
  }

  Future<List<AudioBook>> searchArchive({
    required AudioLanguageFilter filter,
    String query = '',
  }) async {
    final uri = archiveSearchUri(filter: filter, query: query);
    final res = await _client.get(uri, headers: _headers).timeout(_timeout);
    if (res.statusCode != 200) {
      throw HttpException('Archive.org ${res.statusCode}', uri: uri);
    }
    return parseArchiveSearch(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  /// Loads (and attaches) the chapter list for an archive book.
  Future<List<AudioChapter>> archiveChapters(AudioBook book) async {
    final identifier = book.id.replaceFirst('archive:', '');
    final uri = Uri.parse('https://archive.org/metadata/$identifier');
    final res = await _client.get(uri, headers: _headers).timeout(_timeout);
    if (res.statusCode != 200) {
      throw HttpException('Archive.org metadata ${res.statusCode}', uri: uri);
    }
    final json = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    applyArchiveMetadata(book, json);
    book.chapters = parseArchiveChapters(identifier, json);
    return book.chapters;
  }

  // ---- LibriVox (secondary, title search only) ---------------------------

  static Uri librivoxSearchUri(String query) => Uri.https(
    'librivox.org',
    '/api/feed/audiobooks/',
    {'title': query.trim(), 'format': 'json', 'extended': '1', 'limit': '30'},
  );

  static List<AudioBook> parseLibrivoxSearch(Map<String, dynamic> json) {
    final books = json['books'];
    if (books is! List) return const [];
    final out = <AudioBook>[];
    for (final raw in books) {
      if (raw is! Map) continue;
      final b = Map<String, dynamic>.from(raw);
      final id = '${b['id'] ?? ''}'.trim();
      final title = '${b['title'] ?? ''}'.trim();
      if (id.isEmpty || title.isEmpty) continue;
      final authors = <String>[];
      if (b['authors'] is List) {
        for (final a in b['authors'] as List) {
          if (a is Map) {
            final name = '${a['first_name'] ?? ''} ${a['last_name'] ?? ''}'
                .trim();
            if (name.isNotEmpty) authors.add(name);
          }
        }
      }
      final book = AudioBook(
        id: 'librivox:$id',
        title: title,
        author: authors.join(', '),
        description: _stripHtml('${b['description'] ?? ''}'),
        language: normalizeAudioLanguage(b['language']),
        kind: AudioSourceKind.librivox,
        sourceLabel: 'LibriVox',
      );
      if (b['sections'] is List) {
        book.chapters = parseLibrivoxSections(b['sections'] as List);
      }
      out.add(book);
    }
    return out;
  }

  static List<AudioChapter> parseLibrivoxSections(List<dynamic> sections) {
    final chapters = <AudioChapter>[];
    for (final raw in sections) {
      if (raw is! Map) continue;
      final s = Map<String, dynamic>.from(raw);
      final url = '${s['listen_url'] ?? ''}'.trim();
      if (url.isEmpty) continue;
      chapters.add(
        AudioChapter(
          id: '${s['id'] ?? s['section_number'] ?? url}',
          title: '${s['title'] ?? ''}'.trim().isEmpty
              ? 'Section ${s['section_number'] ?? chapters.length + 1}'
              : '${s['title']}'.trim(),
          url: url,
          durationSeconds: parseAudioDurationSeconds(
            s['playtime_secs'] ?? s['playtime'],
          ),
        ),
      );
    }
    final seen = <String>{};
    chapters.retainWhere((c) => seen.add(c.id));
    chapters.sort(
      (a, b) => _naturalCompare('${a.id} ${a.title}', '${b.id} ${b.title}'),
    );
    return chapters;
  }

  Future<List<AudioBook>> searchLibrivox(String query) async {
    if (query.trim().isEmpty) return const [];
    final uri = librivoxSearchUri(query);
    final res = await _client.get(uri, headers: _headers).timeout(_timeout);
    if (res.statusCode != 200) {
      throw HttpException('LibriVox ${res.statusCode}', uri: uri);
    }
    return parseLibrivoxSearch(
      jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<List<AudioChapter>> librivoxChapters(AudioBook book) async {
    if (book.chapters.isNotEmpty) return book.chapters;
    final id = book.id.replaceFirst('librivox:', '');
    final uri = Uri.https('librivox.org', '/api/feed/audiotracks/', {
      'project_id': id,
      'format': 'json',
    });
    final res = await _client.get(uri, headers: _headers).timeout(_timeout);
    if (res.statusCode != 200) {
      throw HttpException('LibriVox tracks ${res.statusCode}', uri: uri);
    }
    final json = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final sections = json['sections'];
    book.chapters = sections is List
        ? parseLibrivoxSections(sections)
        : const [];
    return book.chapters;
  }

  // ---- RSS podcasts -------------------------------------------------------

  static String podcastBookId(String feedUrl) {
    var hash = 0x811c9dc5;
    for (final unit in feedUrl.trim().codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 'podcast:${hash.toRadixString(16)}';
  }

  /// Parses an RSS 2.0 podcast feed: channel title/cover and items
  /// with an audio enclosure become chapters (feed order kept).
  static AudioBook parseRssPodcast(String feedUrl, String xml) {
    final channel = _tagContent(xml, 'channel') ?? xml;
    // Channel-level fields live before the first <item>.
    final head = channel.split(RegExp(r'<item[\s>]')).first;
    final title = _xmlText(_tagContent(head, 'title')) ?? feedUrl;
    final description = _stripHtml(
      _xmlText(_tagContent(head, 'description')) ?? '',
    );
    var cover = '';
    final itunesImage = RegExp(
      r"""<itunes:image[^>]*href=(?:\"([^\"]+)\"|'([^']+)')""",
    ).firstMatch(head);
    if (itunesImage != null) {
      cover = _decodeEntities(itunesImage.group(1) ?? itunesImage.group(2)!);
    }
    if (cover.isEmpty) {
      final imageBlock = _tagContent(head, 'image');
      if (imageBlock != null) {
        cover = _xmlText(_tagContent(imageBlock, 'url')) ?? '';
      }
    }
    final language = normalizeAudioLanguage(
      _xmlText(_tagContent(head, 'language'))?.split('-').first,
    );

    final chapters = <AudioChapter>[];
    for (final match in RegExp(
      r'<item(?:\s[^>]*)?>(.*?)</item>',
      dotAll: true,
    ).allMatches(channel)) {
      final item = match.group(1)!;
      final enclosure =
          RegExp(r"""<enclosure[^>]*url=(?:\"([^\"]+)\"|'([^']+)')[^>]*>""")
              .firstMatch(item) ??
          RegExp(r"""<media:content[^>]*url=(?:\"([^\"]+)\"|'([^']+)')[^>]*>""")
              .firstMatch(item);
      if (enclosure == null) continue;
      final url = _decodeEntities(enclosure.group(1) ?? enclosure.group(2)!);
      final typeMatch = RegExp(r"""type=(?:\"([^\"]+)\"|'([^']+)')""")
          .firstMatch(enclosure.group(0)!);
      final type = typeMatch?.group(1) ?? typeMatch?.group(2);
      if (type != null && !type.startsWith('audio')) continue;
      final guid = _xmlText(_tagContent(item, 'guid'));
      chapters.add(
        AudioChapter(
          id: (guid == null || guid.isEmpty) ? url : guid,
          title:
              _xmlText(_tagContent(item, 'title')) ??
              'Episode ${chapters.length + 1}',
          url: url,
          durationSeconds: parseAudioDurationSeconds(
            _xmlText(_tagContent(item, 'itunes:duration')),
          ),
          sizeBytes:
              int.tryParse(_attr(enclosure.group(0)!, 'length') ?? '') ?? 0,
        ),
      );
    }
    final seenIds = <String>{};
    chapters.retainWhere((c) => seenIds.add(c.id));
    return AudioBook(
      id: podcastBookId(feedUrl),
      title: title,
      description: description,
      coverUrl: cover,
      language: language,
      kind: AudioSourceKind.podcast,
      sourceLabel: 'Podcast',
      sourceUrl: feedUrl.trim(),
      chapters: chapters,
    );
  }

  Future<AudioBook> fetchPodcast(String feedUrl) async {
    final uri = Uri.parse(feedUrl.trim());
    final res = await _client.get(uri, headers: _headers).timeout(_timeout);
    if (res.statusCode != 200) {
      throw HttpException('Podcast feed ${res.statusCode}', uri: uri);
    }
    return parseRssPodcast(feedUrl, utf8.decode(res.bodyBytes));
  }

  // ---- Offline download ---------------------------------------------------

  /// Downloads one chapter into app documents
  /// (`audio_downloads/<book>/<chapter>.mp3`) with progress 0..1.
  Future<String> downloadChapter(
    AudioBook book,
    AudioChapter chapter, {
    void Function(double progress)? onProgress,
  }) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/audio_downloads/${_safeName(book.id)}');
    await dir.create(recursive: true);
    final extMatch = RegExp(r'\.(mp3|m4a|aac|ogg|opus|wav|flac)(\?|$)')
        .firstMatch(chapter.url.toLowerCase());
    final ext = extMatch?.group(1) ?? 'mp3';
    final file = File('${dir.path}/${_safeName(chapter.id)}.$ext');
    final part = File('${file.path}.part');
    final request = http.Request('GET', Uri.parse(chapter.url))
      ..headers.addAll(_headers);
    final response = await _client.send(request).timeout(_timeout);
    if (response.statusCode != 200) {
      throw HttpException(
        'Download ${response.statusCode}',
        uri: Uri.parse(chapter.url),
      );
    }
    final total = response.contentLength ?? chapter.sizeBytes;
    var received = 0;
    final sink = part.openWrite();
    try {
      await for (final chunk in response.stream.timeout(_timeout)) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress?.call((received / total).clamp(0, 1));
      }
      await sink.flush();
      await sink.close();
      if (total > 0 && received < total) {
        throw HttpException(
          'Download incomplete $received/$total',
          uri: Uri.parse(chapter.url),
        );
      }
      await part.rename(file.path);
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      rethrow;
    }
    return file.path;
  }

  // ---- helpers ------------------------------------------------------------

  static String? _attr(String tag, String name) {
    final m = RegExp(
      '$name=(?:"([^"]+)"|'
      "'([^']+)'"
      ')',
    ).firstMatch(tag);
    return m?.group(1) ?? m?.group(2);
  }

  static String _safeName(String raw) =>
      raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');

  static String _stringOrList(Object? raw) {
    if (raw is List) return raw.map((e) => '$e').join(', ');
    if (raw == null) return '';
    return '$raw';
  }

  static String _stripHtml(String raw) =>
      _decodeEntities(raw.replaceAll(RegExp(r'<[^>]+>'), ' '))
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  static String _chapterTitleFromFile(String name) {
    var base = name
        .split('/')
        .last
        .replaceAll(RegExp(r'\.[a-z0-9]+$', caseSensitive: false), '');
    base = base.replaceAll(
      RegExp(r'_(64kb|128kb|256kb|vbr)$', caseSensitive: false),
      '',
    );
    return base.replaceAll('_', ' ').trim();
  }

  /// Natural sort: `section2` before `section10`.
  static int _naturalCompare(String a, String b) {
    final pa = RegExp(r'\d+|\D+')
        .allMatches(a)
        .map((m) => m.group(0)!)
        .toList();
    final pb = RegExp(r'\d+|\D+')
        .allMatches(b)
        .map((m) => m.group(0)!)
        .toList();
    for (var i = 0; i < pa.length && i < pb.length; i++) {
      final na = int.tryParse(pa[i]);
      final nb = int.tryParse(pb[i]);
      final c = (na != null && nb != null)
          ? na.compareTo(nb)
          : pa[i].compareTo(pb[i]);
      if (c != 0) return c;
    }
    return pa.length.compareTo(pb.length);
  }

  static String? _tagContent(String xml, String tag) {
    final match = RegExp(
      '<$tag(?:\\s[^>]*)?>(.*?)</$tag>',
      dotAll: true,
    ).firstMatch(xml);
    return match?.group(1);
  }

  static String? _xmlText(String? raw) {
    if (raw == null) return null;
    var v = raw.trim();
    final cdata = RegExp(r'<!\[CDATA\[(.*?)\]\]>', dotAll: true).firstMatch(v);
    if (cdata != null) v = cdata.group(1)!.trim();
    v = _decodeEntities(v.replaceAll(RegExp(r'<[^>]+>'), '')).trim();
    return v.isEmpty ? null : v;
  }

  static String _decodeEntities(String raw) => raw
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
        final code = int.tryParse(m.group(1)!);
        return code == null ? m.group(0)! : String.fromCharCode(code);
      })
      .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
        final code = int.tryParse(m.group(1)!, radix: 16);
        return code == null ? m.group(0)! : String.fromCharCode(code);
      });
}
