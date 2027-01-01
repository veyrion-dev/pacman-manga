import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'audio_models.dart';
import 'novel_models.dart';
import 'models.dart';
import 'profile.dart';
import 'source.dart';
import 'source_filter.dart';
import 'video_models.dart';

class StoreCorruptException implements Exception {
  const StoreCorruptException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Atomic JSON file store. Saves are serialised through a future chain so
/// concurrent unawaited saves cannot race on the same tmp file
/// (apk-build-errors.md, Laqtati 2026-12-27).
class LocalStore {
  LocalStore(this.file);

  final File file;
  Future<void> _chain = Future.value();
  Object? saveError;

  static Future<LocalStore> appDefault() async {
    final dir = await getApplicationDocumentsDirectory();
    return LocalStore(File('${dir.path}/pacman-manga-store.json'));
  }

  Future<Map<String, dynamic>?> load() async {
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    if (text.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) {
        throw const StoreCorruptException('Store root is not an object');
      }
      return decoded;
    } on FormatException catch (e) {
      throw StoreCorruptException('Store JSON is corrupt: ${e.message}');
    }
  }

  Future<void> save(Map<String, dynamic> data) {
    final snapshot = jsonEncode(data);
    _chain = _chain.then((_) async {
      try {
        await file.parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(snapshot, flush: true);
        await tmp.rename(file.path);
        saveError = null;
      } catch (e) {
        saveError = e;
      }
    });
    return _chain;
  }
}

class AppController extends ChangeNotifier {
  AppController({required this.store, required this.sources});

  final LocalStore store;

  /// Registered catalogue sources by id (MangaDex, local, future bridge).
  final Map<String, MangaSource> sources;

  final Map<String, MangaItem> mangaById = {};
  final Map<String, ChapterItem> chapterById = {};
  final Map<String, List<String>> chapterIdsByManga = {};
  final List<CategoryItem> categories = [];
  final List<HistoryEntry> history = [];
  final List<UpdateEntry> updates = [];
  final List<ExtensionRepo> extensionRepos = [];
  final List<InstalledExtension> installedExtensions = [];
  AppSettings settings = AppSettings();
  UserProfile profile = UserProfile();

  /// Persisted reading time per manga id, in seconds (reader sessions).
  final Map<String, int> readingSecondsByManga = {};

  /// Audiobooks (v1.6.0): known/saved books, saved listening position
  /// per book, user podcast feeds, downloaded chapter paths
  /// (`<bookId>|<chapterId>` -> local file). Account credentials are
  /// NEVER stored here; they live in flutter_secure_storage only.
  final Map<String, AudioBook> audioBooks = {};
  final Map<String, AudioProgress> audioProgress = {};
  final List<PodcastFeed> podcastFeeds = [];
  final Map<String, String> audioDownloads = {};

  /// Novels (v1.7.0): known/saved books, reading position+bookmarks,
  /// reader typography settings.
  final Map<String, NovelBook> novels = {};
  final Map<String, NovelProgress> novelProgress = {};
  NovelReaderSettings novelReaderSettings = NovelReaderSettings();

  /// LNReader (v1.8.0): hidden bundled plugin ids (restorable) and
  /// downloaded chapter text files keyed `<bookId>|<chapterPath>`.
  final Set<String> lnHiddenPlugins = {};
  final Map<String, String> lnChapterDownloads = {};

  /// Anime + Cartoon (v1.9.0): titles/progress partitioned by kind,
  /// hidden bundled sources (restorable), library customization.
  final Map<String, VideoTitle> videoTitles = {};
  final Map<String, VideoProgress> videoProgress = {};
  final Set<String> videoHiddenSources = {};
  VideoLibraryPrefs videoLibraryPrefs = VideoLibraryPrefs();

  /// Bundled dated source-health verdicts (broken / blocked-here).
  SourceHealth sourceHealth = SourceHealth.empty;

  /// Bundled extension pkg -> display name (for the Removed section).
  final Map<String, String> bundledNames = {};
  List<BundledExtension> bundledManifest = const [];

  bool loaded = false;
  String? loadError;

  static const schemaVersion = 1;

  Future<void> load() async {
    try {
      final data = await store.load();
      if (data != null) applyData(data, validate: true);
      loadError = null;
    } on StoreCorruptException catch (e) {
      // Fail closed: never overwrite a store we could not read.
      loadError = e.message;
    } catch (e) {
      loadError = '$e';
    }
    loaded = true;
    notifyListeners();
  }

  /// Explicit user choice on the recovery screen only.
  Future<void> startFresh() async {
    mangaById.clear();
    chapterById.clear();
    chapterIdsByManga.clear();
    categories.clear();
    history.clear();
    updates.clear();
    extensionRepos.clear();
    installedExtensions.clear();
    readingSecondsByManga.clear();
    audioBooks.clear();
    audioProgress.clear();
    podcastFeeds.clear();
    audioDownloads.clear();
    novels.clear();
    novelProgress.clear();
    novelReaderSettings = NovelReaderSettings();
    lnHiddenPlugins.clear();
    lnChapterDownloads.clear();
    videoTitles.clear();
    videoProgress.clear();
    videoHiddenSources.clear();
    videoLibraryPrefs = VideoLibraryPrefs();
    profile = UserProfile(joinedAt: DateTime.now().millisecondsSinceEpoch);
    settings = AppSettings();
    loadError = null;
    await _persist();
    notifyListeners();
  }

  Map<String, dynamic> exportData() => {
    'schema': schemaVersion,
    'manga': mangaById.values.map((m) => m.toJson()).toList(),
    'chapters': chapterById.values.map((c) => c.toJson()).toList(),
    'categories': categories.map((c) => c.toJson()).toList(),
    'history': history.map((h) => h.toJson()).toList(),
    'updates': updates.map((u) => u.toJson()).toList(),
    'extensionRepos': extensionRepos.map((r) => r.toJson()).toList(),
    'installedExtensions': installedExtensions.map((e) => e.toJson()).toList(),
    'settings': settings.toJson(),
    'profile': profile.toJson(),
    'readingSecondsByManga': readingSecondsByManga,
    'audioBooks': audioBooks.values.map((b) => b.toJson()).toList(),
    'audioProgress': audioProgress.values.map((p) => p.toJson()).toList(),
    'podcastFeeds': podcastFeeds.map((f) => f.toJson()).toList(),
    'audioDownloads': audioDownloads,
    'novels': novels.values.map((b) => b.toJson()).toList(),
    'novelProgress': novelProgress.values.map((p) => p.toJson()).toList(),
    'novelReaderSettings': novelReaderSettings.toJson(),
    'lnHiddenPlugins': lnHiddenPlugins.toList(),
    'lnChapterDownloads': lnChapterDownloads,
    'videoTitles': videoTitles.values.map((v) => v.toJson()).toList(),
    'videoProgress': videoProgress.values.map((v) => v.toJson()).toList(),
    'videoHiddenSources': videoHiddenSources.toList(),
    'videoLibraryPrefs': videoLibraryPrefs.toJson(),
  };

  /// Throws [StoreCorruptException] on invalid data without mutating state
  /// when [validate] first parses everything into temporaries.
  void applyData(Map<String, dynamic> data, {bool validate = false}) {
    List<Map<String, dynamic>> rows(String key) {
      final raw = data[key];
      if (raw == null) return const [];
      if (raw is! List) throw StoreCorruptException('$key is not a list');
      return raw.map((e) {
        if (e is! Map) throw StoreCorruptException('$key row is not object');
        return Map<String, dynamic>.from(e);
      }).toList();
    }

    final manga = rows('manga').map(MangaItem.fromJson).toList();
    final chapters = rows('chapters').map(ChapterItem.fromJson).toList();
    final cats = rows('categories').map(CategoryItem.fromJson).toList();
    final hist = rows('history').map(HistoryEntry.fromJson).toList();
    final ups = rows('updates').map(UpdateEntry.fromJson).toList();
    final repos = rows('extensionRepos').map(ExtensionRepo.fromJson).toList();
    final exts = rows('installedExtensions')
        .map(InstalledExtension.fromJson)
        .toList();
    final rawSettings = data['settings'];
    final parsedSettings = rawSettings is Map
        ? AppSettings.fromJson(Map<String, dynamic>.from(rawSettings))
        : AppSettings();
    final rawProfile = data['profile'];
    final parsedProfile = rawProfile is Map
        ? UserProfile.fromJson(Map<String, dynamic>.from(rawProfile))
        : UserProfile();
    final parsedAudioBooks = rows('audioBooks')
        .map(AudioBook.fromJson)
        .toList();
    final parsedAudioProgress = rows('audioProgress')
        .map(AudioProgress.fromJson)
        .toList();
    final parsedPodcastFeeds = rows('podcastFeeds')
        .map(PodcastFeed.fromJson)
        .toList();
    final rawAudioDownloads = data['audioDownloads'];
    final parsedAudioDownloads = <String, String>{
      if (rawAudioDownloads is Map)
        for (final e in rawAudioDownloads.entries) '${e.key}': '${e.value}',
    };
    final parsedNovels = rows('novels').map(NovelBook.fromJson).toList();
    final parsedNovelProgress = rows('novelProgress')
        .map(NovelProgress.fromJson)
        .toList();
    final rawNovelSettings = data['novelReaderSettings'];
    final parsedNovelSettings = rawNovelSettings is Map
        ? NovelReaderSettings.fromJson(
            Map<String, dynamic>.from(rawNovelSettings),
          )
        : NovelReaderSettings();
    final rawReading = data['readingSecondsByManga'];
    final parsedReading = <String, int>{
      if (rawReading is Map)
        for (final e in rawReading.entries)
          '${e.key}': (e.value as num?)?.toInt() ?? 0,
    };
    if (validate && manga.any((m) => m.sourceId.isEmpty)) {
      throw const StoreCorruptException('Manga row missing sourceId');
    }

    mangaById
      ..clear()
      ..addEntries(manga.map((m) => MapEntry(m.id, m)));
    chapterById
      ..clear()
      ..addEntries(chapters.map((c) => MapEntry(c.id, c)));
    chapterIdsByManga.clear();
    for (final c in chapters) {
      (chapterIdsByManga[c.mangaId] ??= []).add(c.id);
    }
    categories
      ..clear()
      ..addAll(cats)
      ..sort((a, b) => a.order.compareTo(b.order));
    history
      ..clear()
      ..addAll(hist);
    updates
      ..clear()
      ..addAll(ups);
    extensionRepos
      ..clear()
      ..addAll(repos);
    installedExtensions
      ..clear()
      ..addAll(exts);
    settings = parsedSettings;
    profile = parsedProfile;
    readingSecondsByManga
      ..clear()
      ..addAll(parsedReading);
    audioBooks
      ..clear()
      ..addEntries(parsedAudioBooks.map((b) => MapEntry(b.id, b)));
    audioProgress
      ..clear()
      ..addEntries(parsedAudioProgress.map((p) => MapEntry(p.bookId, p)));
    podcastFeeds
      ..clear()
      ..addAll(parsedPodcastFeeds);
    audioDownloads
      ..clear()
      ..addAll(parsedAudioDownloads);
    novels
      ..clear()
      ..addEntries(parsedNovels.map((b) => MapEntry(b.id, b)));
    novelProgress
      ..clear()
      ..addEntries(parsedNovelProgress.map((p) => MapEntry(p.bookId, p)));
    novelReaderSettings = parsedNovelSettings;
    lnHiddenPlugins
      ..clear()
      ..addAll([
        for (final v in (data['lnHiddenPlugins'] as List? ?? const [])) '$v',
      ]);
    lnChapterDownloads
      ..clear()
      ..addAll({
        for (final e
            in (data['lnChapterDownloads'] as Map? ?? const {}).entries)
          '${e.key}': '${e.value}',
      });
    videoTitles
      ..clear()
      ..addEntries(
        rows('videoTitles')
            .map(VideoTitle.fromJson)
            .map((v) => MapEntry(v.id, v)),
      );
    videoProgress
      ..clear()
      ..addEntries(
        rows('videoProgress')
            .map(VideoProgress.fromJson)
            .map((v) => MapEntry(v.titleId, v)),
      );
    videoHiddenSources
      ..clear()
      ..addAll([
        for (final v in (data['videoHiddenSources'] as List? ?? const [])) '$v',
      ]);
    final rawVideoPrefs = data['videoLibraryPrefs'];
    videoLibraryPrefs = rawVideoPrefs is Map
        ? VideoLibraryPrefs.fromJson(Map<String, dynamic>.from(rawVideoPrefs))
        : VideoLibraryPrefs();
    // Re-attach downloaded chapter paths to their chapters.
    for (final book in audioBooks.values) {
      for (final chapter in book.chapters) {
        final path = audioDownloads['${book.id}|${chapter.id}'];
        if (path != null && path.isNotEmpty) chapter.localPath = path;
      }
    }
  }

  Future<void> _persist() async {
    if (loadError != null) return; // never overwrite an unreadable store
    await store.save(exportData());
  }

  void _changed() {
    notifyListeners();
    unawaited(_persist());
  }

  // ---- Manga / chapters -------------------------------------------------

  MangaItem upsertManga(MangaItem manga) {
    final existing = mangaById[manga.id];
    if (existing == null) {
      mangaById[manga.id] = manga;
      return manga;
    }
    existing.mergeDetails(manga);
    return existing;
  }

  /// Merge a fresh chapter list, preserving read/bookmark/progress/download
  /// state. Returns chapters that were not known before (for Updates).
  List<ChapterItem> upsertChapters(
    String mangaId,
    List<ChapterItem> fresh, {
    bool notify = true,
  }) {
    final added = <ChapterItem>[];
    final ids = <String>[];
    for (final ch in fresh) {
      final existing = chapterById[ch.id];
      if (existing == null) {
        chapterById[ch.id] = ch;
        added.add(ch);
      } else {
        existing
          ..name = ch.name
          ..number = ch.number
          ..scanlator = ch.scanlator
          ..language = ch.language
          ..dateUpload = ch.dateUpload
          ..url = ch.url;
        if (ch.pagesCount > 0) existing.pagesCount = ch.pagesCount;
      }
      ids.add(ch.id);
    }
    // Keep chapters the source no longer lists (e.g. downloaded ones).
    final previous = chapterIdsByManga[mangaId] ?? const <String>[];
    for (final id in previous) {
      if (!ids.contains(id) && chapterById.containsKey(id)) ids.add(id);
    }
    chapterIdsByManga[mangaId] = ids;
    if (notify) _changed();
    return added;
  }

  List<ChapterItem> chaptersFor(String mangaId) =>
      (chapterIdsByManga[mangaId] ?? const [])
          .map((id) => chapterById[id])
          .whereType<ChapterItem>()
          .toList();

  List<MangaItem> get libraryManga =>
      mangaById.values.where((m) => m.inLibrary).toList();

  int unreadCount(String mangaId) =>
      chaptersFor(mangaId).where((c) => !c.read).length;

  int downloadedCount(String mangaId) =>
      chaptersFor(mangaId).where((c) => c.downloaded).length;

  int lastReadAt(String mangaId) {
    var best = 0;
    for (final h in history) {
      if (h.mangaId == mangaId && h.readAt > best) best = h.readAt;
    }
    return best;
  }

  void setInLibrary(MangaItem manga, bool value) {
    final stored = upsertManga(manga);
    stored.inLibrary = value;
    if (value && stored.dateAdded == 0) {
      stored.dateAdded = DateTime.now().millisecondsSinceEpoch;
    }
    _changed();
  }

  void setMangaCategories(String mangaId, List<String> categoryIds) {
    mangaById[mangaId]?.categoryIds = categoryIds;
    _changed();
  }

  void markChapterRead(ChapterItem chapter, bool read) {
    chapter.read = read;
    if (!read) chapter.lastPageRead = 0;
    _changed();
  }

  void toggleBookmark(ChapterItem chapter) {
    chapter.bookmark = !chapter.bookmark;
    _changed();
  }

  /// Reader progress. Incognito mode writes nothing.
  void saveProgress(ChapterItem chapter, int page, int pagesCount) {
    if (settings.incognito) return;
    chapter.lastPageRead = page;
    if (pagesCount > 0) chapter.pagesCount = pagesCount;
    if (pagesCount > 0 && page >= pagesCount - 1) chapter.read = true;
    _recordHistory(chapter, page);
    _changed();
  }

  void _recordHistory(ChapterItem chapter, int page) {
    history.removeWhere((h) => h.chapterId == chapter.id);
    history.insert(
      0,
      HistoryEntry(
        mangaId: chapter.mangaId,
        chapterId: chapter.id,
        readAt: DateTime.now().millisecondsSinceEpoch,
        page: page,
      ),
    );
    if (history.length > 500) history.removeRange(500, history.length);
  }

  void removeHistoryEntry(String chapterId) {
    history.removeWhere((h) => h.chapterId == chapterId);
    _changed();
  }

  void clearHistory() {
    history.clear();
    _changed();
  }

  // ---- Categories ---------------------------------------------------------

  CategoryItem addCategory(String name) {
    final cat = CategoryItem(
      id: 'cat-${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      order: categories.length,
    );
    categories.add(cat);
    _changed();
    return cat;
  }

  void renameCategory(String id, String name) {
    for (final c in categories) {
      if (c.id == id) c.name = name.trim();
    }
    _changed();
  }

  void deleteCategory(String id) {
    categories.removeWhere((c) => c.id == id);
    for (final m in mangaById.values) {
      m.categoryIds = m.categoryIds.where((c) => c != id).toList();
    }
    _reorderCategories();
    _changed();
  }

  /// [newIndex] is already adjusted for the removed item
  /// (ReorderableListView.onReorderItem semantics).
  void moveCategory(int oldIndex, int newIndex) {
    final item = categories.removeAt(oldIndex);
    categories.insert(newIndex, item);
    _reorderCategories();
    _changed();
  }

  void _reorderCategories() {
    for (var i = 0; i < categories.length; i++) {
      categories[i].order = i;
    }
  }

  // ---- Updates ------------------------------------------------------------

  void addUpdateEntries(List<UpdateEntry> entries) {
    final known = updates.map((u) => u.chapterId).toSet();
    updates.addAll(entries.where((e) => !known.contains(e.chapterId)));
    updates.sort((a, b) => b.foundAt.compareTo(a.foundAt));
    _changed();
  }

  void clearUpdates() {
    updates.clear();
    _changed();
  }

  // ---- Settings / repos / pins -------------------------------------------

  void updateSettings(void Function(AppSettings s) fn) {
    fn(settings);
    _changed();
  }

  void togglePinSource(String sourceId) {
    final pins = [...settings.pinnedSourceIds];
    pins.contains(sourceId) ? pins.remove(sourceId) : pins.add(sourceId);
    settings.pinnedSourceIds = pins;
    _changed();
  }

  bool addExtensionRepo(String url) {
    final clean = url.trim();
    if (clean.isEmpty || extensionRepos.any((r) => r.url == clean)) {
      return false;
    }
    extensionRepos.add(ExtensionRepo(url: clean));
    _changed();
    return true;
  }

  /// The default Keiyoushi repository ships with the app, pinned: it is
  /// (re)seeded whenever missing, and the legacy spelling migrates to it.
  void ensureDefaultRepo() {
    var changed = false;
    for (final repo in extensionRepos) {
      if (repo.url == legacyDefaultRepoUrl) {
        // ExtensionRepo.url is final; handled by rebuild below.
        changed = true;
      }
    }
    if (changed) {
      final urls = extensionRepos
          .map((r) => r.url == legacyDefaultRepoUrl ? defaultRepoUrl : r.url)
          .toSet();
      extensionRepos
        ..clear()
        ..addAll(urls.map((u) => ExtensionRepo(url: u)));
    }
    if (!extensionRepos.any((r) => r.url == defaultRepoUrl)) {
      extensionRepos.insert(0, ExtensionRepo(url: defaultRepoUrl));
      changed = true;
    }
    if (changed) _changed();
  }

  bool isDefaultRepo(String url) => url == defaultRepoUrl;

  void removeExtensionRepo(String url) {
    if (url == defaultRepoUrl) return; // pinned default repository
    extensionRepos.removeWhere((r) => r.url == url);
    _changed();
  }

  // ---- Hide / restore sources --------------------------------------------

  bool isHiddenKey(String key) => settings.hiddenSourceKeys.contains(key);

  void hideKey(String key) {
    if (!settings.hiddenSourceKeys.contains(key)) {
      settings.hiddenSourceKeys = [...settings.hiddenSourceKeys, key];
      _changed();
    }
  }

  void restoreKey(String key) {
    settings.hiddenSourceKeys = settings.hiddenSourceKeys
        .where((k) => k != key)
        .toList();
    _changed();
  }

  void restoreAllHidden() {
    settings.hiddenSourceKeys = const [];
    _changed();
  }

  /// Blocked-here extensions are hidden by default; restoring one opts it
  /// back in, hiding it again returns it to the hidden section.
  void restoreBlockedPkg(String pkg) {
    if (!settings.restoredBlockedPkgs.contains(pkg)) {
      settings.restoredBlockedPkgs = [...settings.restoredBlockedPkgs, pkg];
    }
    settings.hiddenSourceKeys = settings.hiddenSourceKeys
        .where((k) => k != extensionHideKey(pkg))
        .toList();
    _changed();
  }

  void hideBlockedPkg(String pkg) {
    settings.restoredBlockedPkgs = settings.restoredBlockedPkgs
        .where((p) => p != pkg)
        .toList();
    _changed();
  }

  bool isSourceVisible(MangaSource source) => sourceVisible(
    source,
    health: sourceHealth,
    hiddenKeys: settings.hiddenSourceKeys.toSet(),
    restoredBlockedPkgs: settings.restoredBlockedPkgs.toSet(),
  );

  List<MangaSource> get visibleSources =>
      sources.values.where(isSourceVisible).toList();

  void upsertInstalledExtension(InstalledExtension ext) {
    installedExtensions.removeWhere((e) => e.pkgName == ext.pkgName);
    installedExtensions.add(ext);
    _changed();
  }

  void removeInstalledExtension(String pkgName) {
    installedExtensions.removeWhere((e) => e.pkgName == pkgName);
    _changed();
  }

  void touch() => _changed();

  // ---- Audiobooks (v1.6.0) --------------------------------------------------

  /// Inserts or merges a book, keeping saved flag, known chapters and
  /// downloaded paths when the fresh copy is thinner.
  AudioBook upsertAudioBook(AudioBook book, {bool notify = true}) {
    final existing = audioBooks[book.id];
    if (existing == null) {
      audioBooks[book.id] = book;
      if (notify) _changed();
      return book;
    }
    existing
      ..title = book.title.isNotEmpty ? book.title : existing.title
      ..author = book.author.isNotEmpty ? book.author : existing.author
      ..narrator = book.narrator.isNotEmpty ? book.narrator : existing.narrator
      ..description = book.description.isNotEmpty
          ? book.description
          : existing.description
      ..coverUrl = book.coverUrl.isNotEmpty ? book.coverUrl : existing.coverUrl
      ..language = book.language.isNotEmpty ? book.language : existing.language
      ..sourceLabel = book.sourceLabel.isNotEmpty
          ? book.sourceLabel
          : existing.sourceLabel
      ..sourceUrl = book.sourceUrl.isNotEmpty
          ? book.sourceUrl
          : existing.sourceUrl;
    if (book.chapters.isNotEmpty) {
      final downloaded = {
        for (final c in existing.chapters)
          if (c.localPath.isNotEmpty) c.id: c.localPath,
      };
      for (final c in book.chapters) {
        final path = downloaded[c.id] ?? audioDownloads['${book.id}|${c.id}'];
        if (path != null && path.isNotEmpty) c.localPath = path;
      }
      existing.chapters = book.chapters;
    }
    if (notify) _changed();
    return existing;
  }

  void setAudioBookSaved(AudioBook book, bool saved) {
    final stored = upsertAudioBook(book, notify: false);
    // Explicitly saving a legacy local aggregate converts it into a
    // real book (titled by its first chapter) so it can appear in
    // the library; unsaved aggregates stay excluded from lists.
    if (saved && stored.isLocalAggregate && stored.chapters.isNotEmpty) {
      stored.title = stored.chapters.first.title;
    }
    stored.saved = saved;
    if (saved && stored.dateAdded == 0) {
      stored.dateAdded = DateTime.now().millisecondsSinceEpoch;
    }
    _changed();
  }

  List<AudioBook> get savedAudioBooks =>
      audioBooks.values.where((b) => b.saved && !b.isLocalAggregate).toList()
        ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));

  /// Persists the listening position (called throttled by the player,
  /// and on pause / chapter change / stop).
  void saveAudioProgress(
    String bookId, {
    required int chapterIndex,
    required int positionSeconds,
    bool finished = false,
  }) {
    if (settings.incognito) return;
    final progress = audioProgress[bookId] ?? AudioProgress(bookId: bookId);
    progress
      ..chapterIndex = chapterIndex
      ..positionSeconds = positionSeconds
      ..finished = finished
      ..updatedAt = DateTime.now().millisecondsSinceEpoch;
    audioProgress[bookId] = progress;
    _changed();
  }

  /// Books with a saved position, most recent first (continue listening).
  List<AudioBook> get continueListening {
    final entries =
        audioProgress.values
            .where(
              (p) =>
                  !p.finished &&
                  (p.chapterIndex > 0 || p.positionSeconds > 0) &&
                  audioBooks.containsKey(p.bookId) &&
                  !audioBooks[p.bookId]!.isLocalAggregate,
            )
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return [for (final p in entries) audioBooks[p.bookId]!];
  }

  double audioBookProgressFraction(AudioBook book) {
    final progress = audioProgress[book.id];
    if (progress == null || book.chapters.isEmpty) return 0;
    if (progress.finished) return 1;
    return audioProgressFraction(
      book.chapters,
      progress.chapterIndex,
      Duration(seconds: progress.positionSeconds),
    );
  }

  bool addPodcastFeed(PodcastFeed feed) {
    if (podcastFeeds.any((f) => f.url == feed.url)) return false;
    podcastFeeds.add(feed);
    _changed();
    return true;
  }

  void removePodcastFeed(String url) {
    podcastFeeds.removeWhere((f) => f.url == url);
    _changed();
  }

  void setAudioDownload(AudioBook book, AudioChapter chapter, String path) {
    audioDownloads['${book.id}|${chapter.id}'] = path;
    chapter.localPath = path;
    upsertAudioBook(book, notify: false);
    _changed();
  }

  void removeAudioDownload(AudioBook book, AudioChapter chapter) {
    audioDownloads.remove('${book.id}|${chapter.id}');
    chapter.localPath = '';
    _changed();
  }

  bool isAudioChapterDownloaded(AudioBook book, AudioChapter chapter) =>
      chapter.localPath.isNotEmpty ||
      (audioDownloads['${book.id}|${chapter.id}'] ?? '').isNotEmpty;

  // ---- Stats ---------------------------------------------------------------

  int get totalChaptersRead => chapterById.values.where((c) => c.read).length;
  int get totalDownloaded =>
      chapterById.values.where((c) => c.downloaded).length;

  int get totalReadingSeconds =>
      readingSecondsByManga.values.fold(0, (a, b) => a + b);

  /// Reader session time; incognito writes nothing.
  void addReadingTime(String mangaId, int seconds) {
    if (seconds <= 0 || settings.incognito) return;
    readingSecondsByManga[mangaId] =
        (readingSecondsByManga[mangaId] ?? 0) + seconds;
    _changed();
  }

  void updateProfile(void Function(UserProfile p) fn) {
    fn(profile);
    _changed();
  }

  /// Joined date = first launch, persisted once.
  void ensureJoinedDate() {
    if (profile.joinedAt == 0) {
      profile.joinedAt = DateTime.now().millisecondsSinceEpoch;
      _changed();
    }
  }

  // ---- Novels (v1.7.0) ------------------------------------------------------

  NovelBook upsertNovel(NovelBook book, {bool notify = true}) {
    final existing = novels[book.id];
    if (existing == null) {
      novels[book.id] = book;
      if (notify) _changed();
      return book;
    }
    existing
      ..title = book.title.isNotEmpty ? book.title : existing.title
      ..author = book.author.isNotEmpty ? book.author : existing.author
      ..description = book.description.isNotEmpty
          ? book.description
          : existing.description
      ..coverUrl = book.coverUrl.isNotEmpty ? book.coverUrl : existing.coverUrl
      ..language = book.language.isNotEmpty ? book.language : existing.language
      ..epubUrl = book.epubUrl.isNotEmpty ? book.epubUrl : existing.epubUrl
      ..textUrl = book.textUrl.isNotEmpty ? book.textUrl : existing.textUrl
      ..localPath = book.localPath.isNotEmpty
          ? book.localPath
          : existing.localPath
      ..pluginId = book.pluginId.isNotEmpty ? book.pluginId : existing.pluginId
      ..pluginPath = book.pluginPath.isNotEmpty
          ? book.pluginPath
          : existing.pluginPath
      ..chapterCount = book.chapterCount > 0
          ? book.chapterCount
          : existing.chapterCount;
    if (notify) _changed();
    return existing;
  }

  void setNovelSaved(NovelBook book, bool saved) {
    final stored = upsertNovel(book, notify: false);
    stored.saved = saved;
    if (saved && stored.dateAdded == 0) {
      stored.dateAdded = DateTime.now().millisecondsSinceEpoch;
    }
    _changed();
  }

  List<NovelBook> get savedNovels =>
      novels.values.where((b) => b.saved).toList()
        ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));

  void saveNovelProgress(
    String bookId, {
    required int chapterIndex,
    required int paragraphIndex,
    bool finished = false,
  }) {
    if (settings.incognito) return;
    final progress = novelProgress[bookId] ?? NovelProgress(bookId: bookId);
    progress
      ..chapterIndex = chapterIndex
      ..paragraphIndex = paragraphIndex
      ..finished = finished
      ..updatedAt = DateTime.now().millisecondsSinceEpoch;
    novelProgress[bookId] = progress;
    _changed();
  }

  bool toggleNovelBookmark(String bookId, int chapter, int paragraph) {
    final progress = novelProgress[bookId] ?? NovelProgress(bookId: bookId);
    final key = '$chapter:$paragraph';
    final added = !progress.bookmarks.contains(key);
    if (added) {
      progress.bookmarks.add(key);
    } else {
      progress.bookmarks.remove(key);
    }
    novelProgress[bookId] = progress;
    _changed();
    return added;
  }

  List<NovelBook> get continueReadingNovels {
    final entries =
        novelProgress.values
            .where((p) => !p.finished && novels.containsKey(p.bookId))
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return [for (final p in entries) novels[p.bookId]!];
  }

  void setNovelReaderSettings(NovelReaderSettings value) {
    novelReaderSettings = value;
    _changed();
  }

  void setLnPluginHidden(String pluginId, bool hidden) {
    if (hidden) {
      lnHiddenPlugins.add(pluginId);
    } else {
      lnHiddenPlugins.remove(pluginId);
    }
    _changed();
  }

  void recordLnChapterDownload(String bookId, String chapterPath, String file) {
    lnChapterDownloads['$bookId|$chapterPath'] = file;
    _changed();
  }

  // ---- Anime + Cartoon (v1.9.0) ------------------------------------------

  VideoTitle upsertVideoTitle(VideoTitle title, {bool notify = true}) {
    final existing = videoTitles[title.id];
    if (existing == null) {
      videoTitles[title.id] = title;
      if (notify) _changed();
      return title;
    }
    existing
      ..title = title.title.isNotEmpty ? title.title : existing.title
      ..description = title.description.isNotEmpty
          ? title.description
          : existing.description
      ..coverUrl = title.coverUrl.isNotEmpty
          ? title.coverUrl
          : existing.coverUrl;
    if (title.episodes.isNotEmpty) {
      final local = {
        for (final e in existing.episodes)
          if (e.localPath.isNotEmpty) e.id: e.localPath,
      };
      existing.episodes = title.episodes;
      for (final e in existing.episodes) {
        e.localPath = local[e.id] ?? e.localPath;
      }
    }
    if (notify) _changed();
    return existing;
  }

  void setVideoSaved(VideoTitle title, bool saved) {
    final stored = upsertVideoTitle(title, notify: false);
    stored.saved = saved;
    if (saved && stored.dateAdded == 0) {
      stored.dateAdded = DateTime.now().millisecondsSinceEpoch;
    }
    _changed();
  }

  List<VideoTitle> savedVideos(VideoKind kind) {
    var items = videoTitles.values
        .where((v) => v.kind == kind && v.saved)
        .toList();
    if (videoLibraryPrefs.hideFinished) {
      items = items
          .where((v) => videoProgress[v.id]?.finished != true)
          .toList();
    }
    switch (videoLibraryPrefs.sort) {
      case VideoLibrarySort.title:
        items.sort((a, b) => a.title.compareTo(b.title));
      case VideoLibrarySort.dateAdded:
        items.sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
      case VideoLibrarySort.recent:
        items.sort(
          (a, b) => (videoProgress[b.id]?.updatedAt ?? b.dateAdded).compareTo(
            videoProgress[a.id]?.updatedAt ?? a.dateAdded,
          ),
        );
    }
    return items;
  }

  List<VideoTitle> continueWatching(VideoKind kind) {
    final entries =
        videoProgress.values
            .where(
              (p) =>
                  !p.finished &&
                  p.positionMs > 0 &&
                  videoTitles[p.titleId]?.kind == kind,
            )
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return [for (final p in entries) videoTitles[p.titleId]!];
  }

  void saveVideoProgress(
    String titleId, {
    required String episodeId,
    required int positionMs,
    required int durationMs,
    bool episodeWatched = false,
    bool finished = false,
  }) {
    if (settings.incognito) return;
    final progress = videoProgress[titleId] ?? VideoProgress(titleId: titleId);
    progress
      ..episodeId = episodeId
      ..positionMs = positionMs
      ..durationMs = durationMs
      ..finished = finished
      ..updatedAt = DateTime.now().millisecondsSinceEpoch;
    if (episodeWatched && !progress.watchedEpisodeIds.contains(episodeId)) {
      progress.watchedEpisodeIds.add(episodeId);
    }
    videoProgress[titleId] = progress;
    _changed();
  }

  void setVideoSourceHidden(String sourceId, bool hidden) {
    if (hidden) {
      videoHiddenSources.add(sourceId);
    } else {
      videoHiddenSources.remove(sourceId);
    }
    _changed();
  }

  void setVideoLibraryPrefs(void Function(VideoLibraryPrefs p) fn) {
    fn(videoLibraryPrefs);
    _changed();
  }

  void recordEpisodeDownload(String titleId, String episodeId, String path) {
    final title = videoTitles[titleId];
    if (title != null) {
      for (final e in title.episodes) {
        if (e.id == episodeId) e.localPath = path;
      }
    }
    _changed();
  }
}
