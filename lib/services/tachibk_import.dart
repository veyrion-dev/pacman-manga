/// Tachiyomi / Mihon backup (.tachibk) importer (v2.1.0).
///
/// A .tachibk file is a gzip-compressed protobuf (kotlinx.serialization)
/// with no .proto upstream; field numbers mirror Mihon's
/// `data/backup/models/*.kt`:
///   Backup:        manga=1, categories=2, sources=101
///   BackupManga:   source=1, url=2, title=3, artist=4, author=5,
///                  description=6, genre=7, status=8, thumbnailUrl=9,
///                  dateAdded=13, chapters=16, categories=17,
///                  favorite=100 (default true), history=104,
///                  initialized=111
///   BackupChapter: url=1, name=2, scanlator=3, read=4, bookmark=5,
///                  lastPageRead=6, dateFetch=7, dateUpload=8,
///                  chapterNumber=9 (float), sourceOrder=10
///   BackupCategory: name=1, order=2, id=3
///   BackupHistory: url=1, lastRead=2, readDuration=3 (ms)
///   BackupSource:  name=1, sourceId=2
///
/// Parsed with a small hand-rolled wire reader — no protobuf dependency.
/// Import is a merge, never a wipe: existing library entries keep their
/// state, read/bookmark/progress only ever advance, and manga whose
/// source is not among our bundled/installed sources are skipped and
/// reported by name instead of failing the whole import.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/models.dart';
import '../core/store.dart';

class TachibkException implements Exception {
  const TachibkException(this.message);
  final String message;
  @override
  String toString() => message;
}

class TachibkChapter {
  TachibkChapter({
    required this.url,
    this.name = '',
    this.scanlator = '',
    this.read = false,
    this.bookmark = false,
    this.lastPageRead = 0,
    this.dateUpload = 0,
    this.number = -1,
  });
  final String url;
  String name;
  String scanlator;
  bool read;
  bool bookmark;
  int lastPageRead;
  int dateUpload;
  double number;
}

class TachibkHistory {
  const TachibkHistory({
    required this.url,
    required this.lastRead,
    this.readDurationMs = 0,
  });
  final String url;
  final int lastRead;
  final int readDurationMs;
}

class TachibkManga {
  TachibkManga({
    required this.sourceId,
    required this.url,
    this.title = '',
    this.artist = '',
    this.author = '',
    this.description = '',
    this.genres = const [],
    this.status = 0,
    this.thumbnailUrl = '',
    this.dateAdded = 0,
    this.favorite = true,
    this.initialized = false,
    List<TachibkChapter>? chapters,
    List<int>? categoryRefs,
    List<TachibkHistory>? history,
  }) : chapters = chapters ?? [],
       categoryRefs = categoryRefs ?? [],
       history = history ?? [];

  final int sourceId;
  final String url;
  String title;
  String artist;
  String author;
  String description;
  List<String> genres;
  int status;
  String thumbnailUrl;
  int dateAdded;
  bool favorite;
  bool initialized;
  final List<TachibkChapter> chapters;

  /// Category references: Mihon stores category *order* values here
  /// (newer backups also carry category ids in BackupCategory.id).
  final List<int> categoryRefs;
  final List<TachibkHistory> history;
}

class TachibkCategory {
  const TachibkCategory({required this.name, this.order = 0, this.id = 0});
  final String name;
  final int order;
  final int id;
}

class TachibkSource {
  const TachibkSource({required this.name, required this.sourceId});
  final String name;
  final int sourceId;
}

class TachibkBackup {
  const TachibkBackup({
    required this.manga,
    required this.categories,
    required this.sources,
  });
  final List<TachibkManga> manga;
  final List<TachibkCategory> categories;
  final List<TachibkSource> sources;
}

// ---------------------------------------------------------------------------
// Protobuf wire reader
// ---------------------------------------------------------------------------

class _Reader {
  _Reader(this.bytes);
  final Uint8List bytes;
  int pos = 0;

  bool get done => pos >= bytes.length;

  int varint() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (pos >= bytes.length) {
        throw const TachibkException('Truncated protobuf varint');
      }
      final byte = bytes[pos++];
      if (shift < 63) {
        result |= (byte & 0x7f) << shift;
      } else if (shift == 63) {
        result |= (byte & 0x01) << 63;
      }
      if (byte & 0x80 == 0) return result;
      shift += 7;
      if (shift > 70) {
        throw const TachibkException('Protobuf varint too long');
      }
    }
  }

  Uint8List lengthDelimited() {
    final length = varint();
    if (length < 0 || pos + length > bytes.length) {
      throw const TachibkException('Truncated protobuf field');
    }
    final out = Uint8List.sublistView(bytes, pos, pos + length);
    pos += length;
    return out;
  }

  String string() => utf8.decode(lengthDelimited(), allowMalformed: true);

  double float32() {
    if (pos + 4 > bytes.length) {
      throw const TachibkException('Truncated protobuf float');
    }
    final value = ByteData.sublistView(
      bytes,
      pos,
      pos + 4,
    ).getFloat32(0, Endian.little);
    pos += 4;
    return value;
  }

  void skip(int wireType) {
    switch (wireType) {
      case 0:
        varint();
      case 1:
        _advance(8);
      case 2:
        lengthDelimited();
      case 5:
        _advance(4);
      default:
        throw TachibkException('Unsupported protobuf wire type $wireType');
    }
  }

  void _advance(int count) {
    if (pos + count > bytes.length) {
      throw const TachibkException('Truncated protobuf field');
    }
    pos += count;
  }
}

/// Iterates fields of one message; [handle] returns true when it consumed
/// the field value, otherwise the value is skipped by wire type.
void _fields(
  Uint8List bytes,
  bool Function(int field, int wireType, _Reader reader) handle,
) {
  final reader = _Reader(bytes);
  while (!reader.done) {
    final tag = reader.varint();
    final field = tag >> 3;
    final wireType = tag & 7;
    if (field <= 0) {
      throw const TachibkException('Invalid protobuf field number');
    }
    if (!handle(field, wireType, reader)) reader.skip(wireType);
  }
}

/// Decompresses gzip when the magic bytes are present; bare protobuf
/// (some forks/tools) passes through. Size-capped so a hostile or
/// corrupt file cannot exhaust memory.
Uint8List tachibkDecompress(List<int> fileBytes, {int maxBytes = 256 << 20}) {
  if (fileBytes.length > maxBytes) {
    throw const TachibkException('Backup file is too large');
  }
  final isGzip =
      fileBytes.length >= 2 && fileBytes[0] == 0x1f && fileBytes[1] == 0x8b;
  if (!isGzip) return Uint8List.fromList(fileBytes);
  final List<int> decoded;
  try {
    decoded = GZipCodec().decode(fileBytes);
  } on FormatException catch (e) {
    throw TachibkException('Not a valid .tachibk gzip stream: ${e.message}');
  }
  if (decoded.length > maxBytes) {
    throw const TachibkException('Decompressed backup is too large');
  }
  return Uint8List.fromList(decoded);
}

TachibkBackup parseTachibk(List<int> fileBytes) {
  final bytes = tachibkDecompress(fileBytes);
  final manga = <TachibkManga>[];
  final categories = <TachibkCategory>[];
  final sources = <TachibkSource>[];
  _fields(bytes, (field, wire, r) {
    if (wire != 2) return false;
    switch (field) {
      case 1:
        manga.add(_parseManga(r.lengthDelimited()));
        return true;
      case 2:
        categories.add(_parseCategory(r.lengthDelimited()));
        return true;
      case 101:
        sources.add(_parseSource(r.lengthDelimited()));
        return true;
      default:
        return false;
    }
  });
  if (manga.isEmpty && categories.isEmpty && sources.isEmpty) {
    throw const TachibkException(
      'No manga, categories or sources found — not a Tachiyomi/Mihon backup',
    );
  }
  return TachibkBackup(manga: manga, categories: categories, sources: sources);
}

TachibkManga _parseManga(Uint8List bytes) {
  var sourceId = 0;
  var url = '';
  var title = '';
  var artist = '';
  var author = '';
  var description = '';
  final genres = <String>[];
  var status = 0;
  var thumbnailUrl = '';
  var dateAdded = 0;
  var favorite = true; // proto default
  var initialized = false;
  final chapters = <TachibkChapter>[];
  final categoryRefs = <int>[];
  final history = <TachibkHistory>[];
  _fields(bytes, (field, wire, r) {
    switch (field) {
      case 1 when wire == 0:
        sourceId = r.varint();
      case 2 when wire == 2:
        url = r.string();
      case 3 when wire == 2:
        title = r.string();
      case 4 when wire == 2:
        artist = r.string();
      case 5 when wire == 2:
        author = r.string();
      case 6 when wire == 2:
        description = r.string();
      case 7 when wire == 2:
        genres.add(r.string());
      case 8 when wire == 0:
        status = r.varint();
      case 9 when wire == 2:
        thumbnailUrl = r.string();
      case 13 when wire == 0:
        dateAdded = r.varint();
      case 16 when wire == 2:
        chapters.add(_parseChapter(r.lengthDelimited()));
      case 17 when wire == 0:
        categoryRefs.add(r.varint());
      case 17 when wire == 2: // packed repeated int64
        final packed = _Reader(r.lengthDelimited());
        while (!packed.done) {
          categoryRefs.add(packed.varint());
        }
      case 100 when wire == 0:
        favorite = r.varint() != 0;
      case 104 when wire == 2:
        history.add(_parseHistory(r.lengthDelimited()));
      case 111 when wire == 0:
        initialized = r.varint() != 0;
      default:
        return false;
    }
    return true;
  });
  return TachibkManga(
    sourceId: sourceId,
    url: url,
    title: title,
    artist: artist,
    author: author,
    description: description,
    genres: genres,
    status: status,
    thumbnailUrl: thumbnailUrl,
    dateAdded: dateAdded,
    favorite: favorite,
    initialized: initialized,
    chapters: chapters,
    categoryRefs: categoryRefs,
    history: history,
  );
}

TachibkChapter _parseChapter(Uint8List bytes) {
  var url = '';
  var name = '';
  var scanlator = '';
  var read = false;
  var bookmark = false;
  var lastPageRead = 0;
  var dateUpload = 0;
  var number = -1.0;
  _fields(bytes, (field, wire, r) {
    switch (field) {
      case 1 when wire == 2:
        url = r.string();
      case 2 when wire == 2:
        name = r.string();
      case 3 when wire == 2:
        scanlator = r.string();
      case 4 when wire == 0:
        read = r.varint() != 0;
      case 5 when wire == 0:
        bookmark = r.varint() != 0;
      case 6 when wire == 0:
        lastPageRead = r.varint();
      case 8 when wire == 0:
        dateUpload = r.varint();
      case 9 when wire == 5:
        number = r.float32();
      default:
        return false;
    }
    return true;
  });
  return TachibkChapter(
    url: url,
    name: name,
    scanlator: scanlator,
    read: read,
    bookmark: bookmark,
    lastPageRead: lastPageRead,
    dateUpload: dateUpload,
    number: number,
  );
}

TachibkCategory _parseCategory(Uint8List bytes) {
  var name = '';
  var order = 0;
  var id = 0;
  _fields(bytes, (field, wire, r) {
    switch (field) {
      case 1 when wire == 2:
        name = r.string();
      case 2 when wire == 0:
        order = r.varint();
      case 3 when wire == 0:
        id = r.varint();
      default:
        return false;
    }
    return true;
  });
  return TachibkCategory(name: name, order: order, id: id);
}

TachibkHistory _parseHistory(Uint8List bytes) {
  var url = '';
  var lastRead = 0;
  var readDuration = 0;
  _fields(bytes, (field, wire, r) {
    switch (field) {
      case 1 when wire == 2:
        url = r.string();
      case 2 when wire == 0:
        lastRead = r.varint();
      case 3 when wire == 0:
        readDuration = r.varint();
      default:
        return false;
    }
    return true;
  });
  return TachibkHistory(
    url: url,
    lastRead: lastRead,
    readDurationMs: readDuration,
  );
}

TachibkSource _parseSource(Uint8List bytes) {
  var name = '';
  var sourceId = 0;
  _fields(bytes, (field, wire, r) {
    switch (field) {
      case 1 when wire == 2:
        name = r.string();
      case 2 when wire == 0:
        sourceId = r.varint();
      default:
        return false;
    }
    return true;
  });
  return TachibkSource(name: name, sourceId: sourceId);
}

// ---------------------------------------------------------------------------
// Source mapping + import plan
// ---------------------------------------------------------------------------

/// One source we can import into: our app source id (`ext:<numeric>`),
/// the Mihon numeric id, display name and language.
class TachibkSourceCandidate {
  const TachibkSourceCandidate({
    required this.appSourceId,
    required this.numericId,
    required this.name,
    required this.lang,
  });
  final String appSourceId;
  final int numericId;
  final String name;
  final String lang;
}

/// Candidates from the bundled manifest (330 extensions), installed
/// extensions and registered sources, deduplicated by app source id.
List<TachibkSourceCandidate> tachibkCandidates(AppController controller) {
  final byAppId = <String, TachibkSourceCandidate>{};
  void add(int numericId, String name, String lang) {
    if (numericId == 0) return;
    final appId = 'ext:$numericId';
    byAppId.putIfAbsent(
      appId,
      () => TachibkSourceCandidate(
        appSourceId: appId,
        numericId: numericId,
        name: name,
        lang: lang,
      ),
    );
  }

  for (final ext in controller.bundledManifest) {
    for (final s in ext.sources) {
      add(
        (s['id'] as num?)?.toInt() ?? 0,
        '${s['name'] ?? ext.name}',
        '${s['lang'] ?? 'all'}',
      );
    }
  }
  for (final ext in controller.installedExtensions) {
    for (final s in ext.sources) {
      add(
        (s['id'] as num?)?.toInt() ?? 0,
        '${s['name'] ?? ext.name}',
        '${s['lang'] ?? 'all'}',
      );
    }
  }
  for (final source in controller.sources.values) {
    if (source.id.startsWith('ext:')) {
      add(int.tryParse(source.id.substring(4)) ?? 0, source.name, source.lang);
    }
  }
  return byAppId.values.toList();
}

String normalizeSourceName(String name) {
  var value = name.trim().toLowerCase();
  // Backup names sometimes carry a language suffix: "MangaDex (EN)".
  value = value.replaceAll(RegExp(r'\s*\((en|ar|all)\)\s*$'), '');
  return value.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
}

String? _nameLangHint(String name) {
  final match = RegExp(
    r'\((en|ar|all)\)\s*$',
    caseSensitive: false,
  ).firstMatch(name.trim());
  return match?.group(1)?.toLowerCase();
}

/// Resolves a backup source id to one of our sources: exact Mihon
/// numeric id first (our bundled ids are the same ids), then a unique
/// name match (language hint honoured when present). Ambiguous or
/// unknown sources return null and are reported, never guessed.
TachibkSourceCandidate? resolveTachibkSource(
  int sourceId,
  String backupName,
  List<TachibkSourceCandidate> candidates,
) {
  for (final candidate in candidates) {
    if (candidate.numericId == sourceId) return candidate;
  }
  final normalized = normalizeSourceName(backupName);
  if (normalized.isEmpty) return null;
  final byName = candidates
      .where((c) => normalizeSourceName(c.name) == normalized)
      .toList();
  if (byName.isEmpty) return null;
  final hint = _nameLangHint(backupName);
  if (hint != null) {
    final byLang = byName.where((c) => c.lang == hint).toList();
    if (byLang.length == 1) return byLang.single;
    if (byLang.isNotEmpty) return null;
  }
  return byName.length == 1 ? byName.single : null;
}

class TachibkUnmatchedSource {
  const TachibkUnmatchedSource({
    required this.name,
    required this.sourceId,
    required this.mangaCount,
  });
  final String name;
  final int sourceId;
  final int mangaCount;
}

class TachibkResolvedManga {
  const TachibkResolvedManga({required this.manga, required this.candidate});
  final TachibkManga manga;
  final TachibkSourceCandidate candidate;
  String get appMangaId => '${candidate.appSourceId}:${manga.url}';
}

/// Preview of what an import would do; built without mutating anything.
class TachibkImportPlan {
  const TachibkImportPlan({
    required this.backup,
    required this.resolved,
    required this.unmatched,
    required this.newManga,
    required this.existingManga,
    required this.chapterCount,
    required this.readChapterCount,
    required this.historyCount,
    required this.categoryCount,
  });

  final TachibkBackup backup;
  final List<TachibkResolvedManga> resolved;
  final List<TachibkUnmatchedSource> unmatched;
  final int newManga;
  final int existingManga;
  final int chapterCount;
  final int readChapterCount;
  final int historyCount;

  /// Non-default backup categories that would be created/reused.
  final int categoryCount;

  int get matchedManga => resolved.length;
  int get skippedManga => unmatched.fold(0, (sum, u) => sum + u.mangaCount);
}

bool _isDefaultCategoryName(String name) {
  final normalized = name.trim().toLowerCase();
  return normalized.isEmpty ||
      normalized == 'default' ||
      normalized == 'الافتراضي';
}

TachibkImportPlan planTachibkImport(
  AppController controller,
  TachibkBackup backup, {
  List<TachibkSourceCandidate>? candidates,
}) {
  final pool = candidates ?? tachibkCandidates(controller);
  final backupSourceNames = {
    for (final s in backup.sources) s.sourceId: s.name,
  };
  final resolvedByAppId = <String, TachibkResolvedManga>{};
  final unmatchedCounts = <int, int>{};
  for (final manga in backup.manga) {
    if (manga.url.isEmpty) {
      unmatchedCounts[manga.sourceId] =
          (unmatchedCounts[manga.sourceId] ?? 0) + 1;
      continue;
    }
    final candidate = resolveTachibkSource(
      manga.sourceId,
      backupSourceNames[manga.sourceId] ?? '',
      pool,
    );
    if (candidate == null) {
      unmatchedCounts[manga.sourceId] =
          (unmatchedCounts[manga.sourceId] ?? 0) + 1;
      continue;
    }
    final entry = TachibkResolvedManga(manga: manga, candidate: candidate);
    final previous = resolvedByAppId[entry.appMangaId];
    if (previous == null) {
      resolvedByAppId[entry.appMangaId] = entry;
    } else {
      // Same work twice in one backup: union chapters/history, keep the
      // richer metadata, favourite if either copy is.
      _mergeBackupManga(previous.manga, manga);
    }
  }
  final resolved = resolvedByAppId.values.toList();
  var newManga = 0;
  var chapters = 0;
  var readChapters = 0;
  var history = 0;
  for (final entry in resolved) {
    if (!controller.mangaById.containsKey(entry.appMangaId)) newManga++;
    chapters += entry.manga.chapters.length;
    readChapters += entry.manga.chapters.where((c) => c.read).length;
    history += entry.manga.history.length;
  }
  final unmatched = [
    for (final e in unmatchedCounts.entries)
      TachibkUnmatchedSource(
        name: backupSourceNames[e.key]?.trim().isNotEmpty == true
            ? backupSourceNames[e.key]!.trim()
            : 'Source ${e.key}',
        sourceId: e.key,
        mangaCount: e.value,
      ),
  ]..sort((a, b) => b.mangaCount.compareTo(a.mangaCount));
  return TachibkImportPlan(
    backup: backup,
    resolved: resolved,
    unmatched: unmatched,
    newManga: newManga,
    existingManga: resolved.length - newManga,
    chapterCount: chapters,
    readChapterCount: readChapters,
    historyCount: history,
    categoryCount: backup.categories
        .where((c) => !_isDefaultCategoryName(c.name))
        .length,
  );
}

void _mergeBackupManga(TachibkManga into, TachibkManga from) {
  if (into.title.isEmpty) into.title = from.title;
  if (into.author.isEmpty) into.author = from.author;
  if (into.artist.isEmpty) into.artist = from.artist;
  if (into.description.isEmpty) into.description = from.description;
  if (into.genres.isEmpty) into.genres = from.genres;
  if (into.thumbnailUrl.isEmpty) into.thumbnailUrl = from.thumbnailUrl;
  if (into.dateAdded == 0) into.dateAdded = from.dateAdded;
  into.favorite = into.favorite || from.favorite;
  into.initialized = into.initialized || from.initialized;
  final chapterUrls = into.chapters.map((c) => c.url).toSet();
  into.chapters.addAll(
    from.chapters.where((c) => !chapterUrls.contains(c.url)),
  );
  final historyUrls = into.history.map((h) => h.url).toSet();
  into.history.addAll(from.history.where((h) => !historyUrls.contains(h.url)));
  for (final ref in from.categoryRefs) {
    if (!into.categoryRefs.contains(ref)) into.categoryRefs.add(ref);
  }
}

MangaStatus tachibkStatus(int status) => switch (status) {
  1 => MangaStatus.ongoing,
  2 || 4 => MangaStatus.completed, // completed / publishing finished
  5 => MangaStatus.cancelled,
  6 => MangaStatus.hiatus,
  _ => MangaStatus.unknown, // 0 unknown, 3 licensed
};

class TachibkImportResult {
  const TachibkImportResult({
    required this.importedManga,
    required this.updatedManga,
    required this.importedChapters,
    required this.skippedManga,
    required this.unmatched,
  });
  final int importedManga;
  final int updatedManga;
  final int importedChapters;
  final int skippedManga;
  final List<TachibkUnmatchedSource> unmatched;
}

/// Applies a previewed plan as a merge. Existing entries are never
/// wiped or downgraded: read/bookmark/progress only advance, downloads
/// and local state are preserved, categories are unioned.
TachibkImportResult applyTachibkImport(
  AppController controller,
  TachibkImportPlan plan,
) {
  // Categories: reuse by name, otherwise append. Backup refs are
  // category order values; match by id first when the backup carries
  // ids, then by order. The implicit Default category maps to no
  // category (our library treats empty categoryIds as default).
  final categoryIdByRef = <int, String>{};
  final existingByName = {
    for (final c in controller.categories) c.name.trim().toLowerCase(): c,
  };
  for (final backupCategory in plan.backup.categories) {
    if (_isDefaultCategoryName(backupCategory.name)) continue;
    final found = existingByName[backupCategory.name.trim().toLowerCase()];
    final CategoryItem category;
    if (found != null) {
      category = found;
    } else {
      // Avoid id collisions with a different existing category.
      final baseId =
          'cat-tachibk-${backupCategory.order}-${backupCategory.name.hashCode.abs()}';
      var id = baseId;
      var suffix = 1;
      while (controller.categories.any((c) => c.id == id)) {
        id = '$baseId-${suffix++}';
      }
      category = CategoryItem(
        id: id,
        name: backupCategory.name.trim(),
        order: controller.categories.length,
      );
      controller.categories.add(category);
      existingByName[category.name.trim().toLowerCase()] = category;
    }
    categoryIdByRef[backupCategory.order] = category.id;
    if (backupCategory.id != 0) {
      categoryIdByRef[backupCategory.id] = category.id;
    }
  }

  var importedManga = 0;
  var updatedManga = 0;
  var importedChapters = 0;
  for (final entry in plan.resolved) {
    final backupManga = entry.manga;
    final appId = entry.appMangaId;
    final existing = controller.mangaById[appId];
    final categoryIds = <String>{
      ...?existing?.categoryIds,
      for (final ref in backupManga.categoryRefs)
        if (categoryIdByRef[ref] != null) categoryIdByRef[ref]!,
    }.toList();
    final item = MangaItem(
      sourceId: entry.candidate.appSourceId,
      sourceMangaId: backupManga.url,
      title: backupManga.title,
      author: backupManga.author,
      artist: backupManga.artist,
      description: backupManga.description,
      genres: backupManga.genres,
      status: tachibkStatus(backupManga.status),
      coverUrl: backupManga.thumbnailUrl,
      url: backupManga.url,
      inLibrary: backupManga.favorite,
      categoryIds: categoryIds,
      dateAdded: backupManga.dateAdded,
      initialized: backupManga.initialized,
    );
    if (existing == null) {
      controller.mangaById[appId] = item;
      importedManga++;
    } else {
      existing.mergeDetails(item);
      existing.inLibrary = existing.inLibrary || backupManga.favorite;
      existing.categoryIds = categoryIds;
      if (existing.dateAdded == 0 ||
          (backupManga.dateAdded > 0 &&
              backupManga.dateAdded < existing.dateAdded)) {
        existing.dateAdded = backupManga.dateAdded;
      }
      updatedManga++;
    }

    final chapterIds = <String>[...?controller.chapterIdsByManga[appId]];
    final seenChapterIds = chapterIds.toSet();
    for (final backupChapter in backupManga.chapters) {
      if (backupChapter.url.isEmpty) continue;
      final chapterId = '$appId|${backupChapter.url}';
      final existingChapter = controller.chapterById[chapterId];
      if (existingChapter == null) {
        controller.chapterById[chapterId] = ChapterItem(
          mangaId: appId,
          sourceChapterId: backupChapter.url,
          name: backupChapter.name,
          number: backupChapter.number > 0
              ? backupChapter.number
              : parseChapterNumber(backupChapter.name),
          scanlator: backupChapter.scanlator,
          language: entry.candidate.lang,
          dateUpload: backupChapter.dateUpload,
          read: backupChapter.read,
          bookmark: backupChapter.bookmark,
          lastPageRead: backupChapter.lastPageRead,
          url: backupChapter.url,
        );
        importedChapters++;
      } else {
        if (existingChapter.name.isEmpty) {
          existingChapter.name = backupChapter.name;
        }
        if (existingChapter.scanlator.isEmpty) {
          existingChapter.scanlator = backupChapter.scanlator;
        }
        if (existingChapter.number < 0 && backupChapter.number > 0) {
          existingChapter.number = backupChapter.number;
        }
        if (existingChapter.dateUpload == 0) {
          existingChapter.dateUpload = backupChapter.dateUpload;
        }
        existingChapter.read = existingChapter.read || backupChapter.read;
        existingChapter.bookmark =
            existingChapter.bookmark || backupChapter.bookmark;
        if (backupChapter.lastPageRead > existingChapter.lastPageRead) {
          existingChapter.lastPageRead = backupChapter.lastPageRead;
        }
      }
      if (seenChapterIds.add(chapterId)) chapterIds.add(chapterId);
    }
    controller.chapterIdsByManga[appId] = chapterIds;

    // History: one entry per chapter, newest read wins; reading time
    // accumulates into the per-manga total.
    var addedSeconds = 0;
    for (final backupHistory in backupManga.history) {
      if (backupHistory.url.isEmpty || backupHistory.lastRead <= 0) continue;
      final chapterId = '$appId|${backupHistory.url}';
      final chapter = controller.chapterById[chapterId];
      final existingIndex = controller.history.indexWhere(
        (h) => h.chapterId == chapterId,
      );
      if (existingIndex >= 0) {
        if (backupHistory.lastRead > controller.history[existingIndex].readAt) {
          controller.history[existingIndex]
            ..readAt = backupHistory.lastRead
            ..page =
                chapter?.lastPageRead ?? controller.history[existingIndex].page;
        }
      } else {
        controller.history.add(
          HistoryEntry(
            mangaId: appId,
            chapterId: chapterId,
            readAt: backupHistory.lastRead,
            page: chapter?.lastPageRead ?? 0,
          ),
        );
      }
      addedSeconds += backupHistory.readDurationMs ~/ 1000;
    }
    if (addedSeconds > 0) {
      controller.readingSecondsByManga[appId] =
          (controller.readingSecondsByManga[appId] ?? 0) + addedSeconds;
    }
  }
  controller.history.sort((a, b) => b.readAt.compareTo(a.readAt));
  if (controller.history.length > 500) {
    controller.history.removeRange(500, controller.history.length);
  }
  controller.touch();
  return TachibkImportResult(
    importedManga: importedManga,
    updatedManga: updatedManga,
    importedChapters: importedChapters,
    skippedManga: plan.skippedManga,
    unmatched: plan.unmatched,
  );
}
