import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_scope.dart';
import '../core/audio_models.dart';
import '../core/icons.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/audio_catalog.dart';
import '../services/audio_metadata.dart';
import '../services/audio_player.dart';
import '../services/cover_palette.dart';
import 'common.dart';
import 'cover_zoom.dart';

/// Audiobooks (v1.6.0): Archive.org catalogue (Arabic/English),
/// LibriVox title search, RSS podcasts, local files and account
/// sources. Bottom glass bar structure is unchanged; entry points
/// are More and Browse.
class AudiobooksScreen extends StatefulWidget {
  const AudiobooksScreen({
    super.key,
    this.catalog,
    this.previewArabic,
    this.previewEnglish,
    this.embedded = false,
  });

  /// Embedded under Browse's Audiobooks content-type tab: no own
  /// AppBar (Browse header + type tabs are the chrome).
  final bool embedded;

  final AudioCatalog? catalog;

  /// Injected catalogue rows (tests/screenshots); skips network.
  final List<AudioBook>? previewArabic;
  final List<AudioBook>? previewEnglish;

  @override
  State<AudiobooksScreen> createState() => _AudiobooksScreenState();
}

class _AudiobooksScreenState extends State<AudiobooksScreen> {
  late final AudioCatalog _catalog = widget.catalog ?? AudioCatalog();
  AudioLanguageFilter _filter = AudioLanguageFilter.all;
  final _searchController = TextEditingController();
  String _query = '';
  Future<List<AudioBook>>? _arabic;
  Future<List<AudioBook>>? _english;
  Future<List<AudioBook>>? _searchResults;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _loadPicks();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _loadPicks() {
    _arabic = widget.previewArabic != null
        ? Future.value(widget.previewArabic)
        : _catalog.searchArchive(filter: AudioLanguageFilter.ar);
    _english = widget.previewEnglish != null
        ? Future.value(widget.previewEnglish)
        : _catalog.searchArchive(filter: AudioLanguageFilter.en);
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _searchResults = _query.isEmpty ? null : _search(_query);
      });
    });
  }

  Future<List<AudioBook>> _search(String query) async {
    // Archive.org is primary (real language filter); LibriVox title
    // search is secondary and labelled. Either may fail alone.
    final results = <AudioBook>[];
    Object? firstError;
    // Both sources in parallel: sequential search doubled the wait.
    final archiveFuture = _catalog
        .searchArchive(filter: _filter, query: query)
        .then<List<AudioBook>?>((v) => v)
        .catchError((Object e) {
          firstError ??= e;
          return null;
        });
    final librivoxFuture = _catalog
        .searchLibrivox(query)
        .then<List<AudioBook>?>((v) => v)
        .catchError((Object e) {
          firstError ??= e;
          return null;
        });
    final archive = await archiveFuture;
    if (archive != null) results.addAll(archive);
    final librivox = await librivoxFuture;
    if (librivox != null) {
      results.addAll(librivox.where((b) => _filter.accepts(b.language)));
    }
    if (results.isEmpty && firstError != null) throw firstError!;
    return results;
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: Text(s.audiobooks)),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final continueBooks = controller.continueListening;
          final saved = controller.savedAudioBooks;
          final localBooks = controller.audioBooks.values
              .where((b) => b.kind == AudioSourceKind.local)
              .toList();
          return ListView(
            padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  controller: _searchController,
                  onChanged: _onQueryChanged,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: s.t(
                      'ابحث عن كتاب صوتي...',
                      'Search audiobooks...',
                    ),
                    prefixIcon: const Padding(
                      padding: EdgeInsets.all(12),
                      child: NounIcon(NounIconName.search, size: 22),
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const NounIcon(NounIconName.close, size: 20),
                            onPressed: () {
                              _searchController.clear();
                              _onQueryChanged('');
                            },
                          ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Row(
                  children: [
                    for (final (filter, label) in [
                      (AudioLanguageFilter.all, s.all),
                      (AudioLanguageFilter.ar, s.arabic),
                      (AudioLanguageFilter.en, s.english),
                    ]) ...[
                      ChoiceChip(
                        label: Text(label),
                        selected: _filter == filter,
                        onSelected: (_) => setState(() {
                          _filter = filter;
                          if (_query.isNotEmpty) {
                            _searchResults = _search(_query);
                          }
                        }),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              if (_searchResults != null)
                _futureSection(
                  s,
                  title: s.t('نتائج البحث', 'Search results'),
                  future: _searchResults!,
                  horizontal: false,
                )
              else ...[
                if (continueBooks.isNotEmpty)
                  _bookSection(
                    context,
                    s,
                    title: s.continueListening,
                    books: continueBooks,
                    showProgress: true,
                  ),
                if (saved.isNotEmpty)
                  _bookSection(
                    context,
                    s,
                    title: s.savedAudio,
                    books: saved,
                    showProgress: true,
                  ),
                if (_filter != AudioLanguageFilter.en)
                  _futureSection(
                    s,
                    title: s.arabicPicks,
                    future: _arabic!,
                    horizontal: true,
                  ),
                if (_filter != AudioLanguageFilter.ar)
                  _futureSection(
                    s,
                    title: s.englishPicks,
                    future: _english!,
                    horizontal: true,
                  ),
                _podcastsSection(context, s),
                _localSection(context, s, localBooks),
                const AccountSourcesSection(),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _sectionTitle(S s, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
    child: Text(
      title,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
    ),
  );

  Widget _futureSection(
    S s, {
    required String title,
    required Future<List<AudioBook>> future,
    required bool horizontal,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(s, title),
        FutureBuilder<List<AudioBook>>(
          future: future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: SourceErrorBox(
                  error: snap.error!,
                  onRetry: () => setState(() {
                    _loadPicks();
                    if (_query.isNotEmpty) _searchResults = _search(_query);
                  }),
                ),
              );
            }
            final books = snap.data ?? const [];
            if (books.isEmpty) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(s.noResults),
              );
            }
            return horizontal
                ? _horizontalBooks(context, books)
                : Column(
                    children: [
                      for (final book in books) AudioBookTile(book: book),
                    ],
                  );
          },
        ),
      ],
    );
  }

  Widget _bookSection(
    BuildContext context,
    S s, {
    required String title,
    required List<AudioBook> books,
    bool showProgress = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(s, title),
        _horizontalBooks(context, books, showProgress: showProgress),
      ],
    );
  }

  Widget _horizontalBooks(
    BuildContext context,
    List<AudioBook> books, {
    bool showProgress = false,
  }) {
    return SizedBox(
      height: 218,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: books.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) =>
            AudioBookCard(book: books[i], showProgress: showProgress),
      ),
    );
  }

  Widget _podcastsSection(BuildContext context, S s) {
    final scope = AppScope.of(context);
    final feeds = scope.controller.podcastFeeds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(s, s.podcasts),
        for (final feed in feeds)
          ListTile(
            leading: const NounIcon(NounIconName.rss, size: 24),
            title: Text(
              feed.title.isEmpty ? feed.url : feed.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              feed.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              icon: const NounIcon(NounIconName.trash, size: 20),
              tooltip: s.delete,
              onPressed: () => scope.controller.removePodcastFeed(feed.url),
            ),
            onTap: () => _openPodcast(context, feed),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: OutlinedButton.icon(
            onPressed: () => _addPodcast(context),
            icon: const NounIcon(NounIconName.plus, size: 18),
            label: Text(s.addPodcast),
          ),
        ),
      ],
    );
  }

  Future<void> _openPodcast(BuildContext context, PodcastFeed feed) async {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    try {
      final book = await _catalog.fetchPodcast(feed.url);
      if (!context.mounted) return;
      final stored = scope.controller.upsertAudioBook(book);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AudioBookDetailsScreen(book: stored),
        ),
      );
    } catch (e) {
      if (context.mounted) showMessage(context, sourceErrorMessage(s, e));
    }
  }

  Future<void> _addPodcast(BuildContext context) async {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final textController = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.addPodcast),
        content: TextField(
          controller: textController,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://example.com/feed.xml',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, textController.text),
            child: Text(s.add),
          ),
        ],
      ),
    );
    textController.dispose();
    if (url == null || url.trim().isEmpty || !context.mounted) return;
    try {
      final book = await _catalog.fetchPodcast(url.trim());
      if (!context.mounted) return;
      if (book.chapters.isEmpty) {
        showMessage(
          context,
          s.t('لا حلقات صوتية في هذا الرابط', 'No audio episodes in this feed'),
        );
        return;
      }
      scope.controller.addPodcastFeed(
        PodcastFeed(
          url: url.trim(),
          title: book.title,
          coverUrl: book.coverUrl,
        ),
      );
      final stored = scope.controller.upsertAudioBook(book);
      scope.controller.setAudioBookSaved(stored, true);
      if (context.mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AudioBookDetailsScreen(book: stored),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) showMessage(context, sourceErrorMessage(s, e));
    }
  }

  Widget _localSection(BuildContext context, S s, List<AudioBook> books) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(s, s.localAudio),
        if (books.isNotEmpty) _horizontalBooks(context, books),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: OutlinedButton.icon(
            onPressed: () => _addLocalAudio(context),
            icon: const NounIcon(NounIconName.folder, size: 18),
            label: Text(s.addLocalAudio),
          ),
        ),
      ],
    );
  }

  Future<void> _addLocalAudio(BuildContext context) async {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp3', 'm4a', 'aac', 'ogg', 'opus', 'wav', 'flac'],
    );
    final files = result.where((f) => f.path != null).toList()
      // Picker order is arbitrary; episodes must play in name order
      // (natural: 2 before 10).
      ..sort((a, b) => naturalNameCompare(a.name, b.name));
    if (files.isEmpty || !context.mounted) return;
    final chapters = [
      for (final file in files)
        AudioChapter(
          id: file.path!,
          title: file.name.replaceAll(
            RegExp(r'\.[a-z0-9]+$', caseSensitive: false),
            '',
          ),
          url: file.path!,
          localPath: file.path!,
          sizeBytes: file.lengthSync() ?? 0,
        ),
    ];
    // Embedded artwork/title/artist/duration from the files
    // themselves (ID3 APIC etc.), cached on device.
    var coverPath = '';
    var embeddedTitle = '';
    var embeddedArtist = '';
    for (var i = 0; i < chapters.length; i++) {
      try {
        final extracted = await extractAudioMetadata(chapters[i].url);
        if (extracted.meta.title.isNotEmpty) {
          chapters[i] = AudioChapter(
            id: chapters[i].id,
            title: extracted.meta.title,
            url: chapters[i].url,
            localPath: chapters[i].localPath,
            sizeBytes: chapters[i].sizeBytes,
            durationSeconds: extracted.meta.durationSeconds,
          );
        }
        if (coverPath.isEmpty) coverPath = extracted.coverPath;
        if (embeddedTitle.isEmpty) embeddedTitle = extracted.meta.album;
        if (embeddedArtist.isEmpty) embeddedArtist = extracted.meta.artist;
      } catch (_) {
        // Metadata is best-effort; filename titles remain.
      }
    }
    if (!context.mounted) return;
    final book = AudioBook(
      id: 'local:${DateTime.now().millisecondsSinceEpoch}',
      author: embeddedArtist,
      coverUrl: coverPath,
      title: embeddedTitle.isNotEmpty
          ? embeddedTitle
          : files.length == 1
          ? chapters.first.title
          : s.t(
              'ملفات محلية (${files.length})',
              'Local files (${files.length})',
            ),
      kind: AudioSourceKind.local,
      sourceLabel: s.t('محلي', 'Local'),
      chapters: chapters,
    );
    // Reuse an identical earlier import instead of duplicating it,
    // and never auto-save: a local import bucket is not a saved
    // book until Ahmed saves it himself from details.
    final chapterIds = chapters.map((c) => c.id).toSet();
    final existing = scope.controller.audioBooks.values.where(
      (b) =>
          b.kind == AudioSourceKind.local &&
          b.chapters.length == chapters.length &&
          b.chapters.every((c) => chapterIds.contains(c.id)),
    );
    final stored = existing.isNotEmpty
        ? existing.first
        : scope.controller.upsertAudioBook(book);
    if (context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AudioBookDetailsScreen(book: stored),
        ),
      );
    }
  }
}

/// Square audio cover with a generated B/W fallback (own artwork).
class AudioCover extends StatelessWidget {
  const AudioCover({
    super.key,
    required this.book,
    this.radius = 20,
    this.zoomable = false,
  });

  final AudioBook book;
  final double radius;
  final bool zoomable;

  @override
  Widget build(BuildContext context) {
    Widget fallback() => Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0A0A0A), Color(0xFF333333)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Center(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                NounIcon(
                  NounIconName.headphones,
                  size: constraints.maxWidth > 140 ? 44 : 30,
                  color: Colors.white,
                ),
                if (constraints.maxWidth > 84) ...[
                  const SizedBox(height: 8),
                  Flexible(
                    child: Text(
                      book.title,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: book.coverUrl.isEmpty
          ? fallback()
          : !book.coverUrl.startsWith('http')
          ? Image.file(
              File(book.coverUrl),
              fit: BoxFit.cover,
              cacheWidth: 420,
              errorBuilder: (_, _, _) => fallback(),
            )
          : Image.network(
              book.coverUrl,
              fit: BoxFit.cover,
              cacheWidth: 420,
              errorBuilder: (_, _, _) => fallback(),
              loadingBuilder: (context, child, progress) =>
                  progress == null ? child : fallback(),
            ),
    );
    if (!zoomable) return cover;
    return GestureDetector(
      onTap: () =>
          openCoverZoom(context, title: book.title, coverUrl: book.coverUrl),
      child: cover,
    );
  }
}

void openAudioBook(BuildContext context, AudioBook book) {
  final stored = AppScope.of(context).controller.upsertAudioBook(book);
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => AudioBookDetailsScreen(book: stored),
    ),
  );
}

class AudioBookCard extends StatelessWidget {
  const AudioBookCard({
    super.key,
    required this.book,
    this.showProgress = false,
  });

  final AudioBook book;
  final bool showProgress;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final progress = showProgress
        ? scope.controller.audioBookProgressFraction(book)
        : 0.0;
    return PressScale(
      onTap: () => openAudioBook(context, book),
      child: SizedBox(
        width: 132,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 132, height: 132, child: AudioCover(book: book)),
            const SizedBox(height: 7),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                height: 1.3,
              ),
            ),
            if (book.author.isNotEmpty)
              Text(
                book.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            if (showProgress && progress > 0)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class AudioBookTile extends StatelessWidget {
  const AudioBookTile({super.key, required this.book});

  final AudioBook book;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    return PressScale(
      onTap: () => openAudioBook(context, book),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 5, 16, 5),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cardColor(context),
          borderRadius: BorderRadius.circular(24),
          boxShadow: softShadow(context, 4),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 58,
              height: 58,
              child: AudioCover(book: book, radius: 16),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      if (book.author.isNotEmpty) book.author,
                      book.sourceLabel,
                      if (book.language == 'ar')
                        s.arabic
                      else if (book.language == 'en')
                        s.english,
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const NounIcon(NounIconName.headphones, size: 22),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Details: chapters, download, save, play/continue
// ---------------------------------------------------------------------------

class AudioBookDetailsScreen extends StatefulWidget {
  const AudioBookDetailsScreen({super.key, required this.book, this.catalog});

  final AudioBook book;
  final AudioCatalog? catalog;

  @override
  State<AudioBookDetailsScreen> createState() => _AudioBookDetailsScreenState();
}

class _AudioBookDetailsScreenState extends State<AudioBookDetailsScreen> {
  late final AudioCatalog _catalog = widget.catalog ?? AudioCatalog();
  bool _loading = false;
  Object? _error;
  final Map<String, double> _downloadProgress = {};

  AudioBook get book => widget.book;

  @override
  void initState() {
    super.initState();
    if (book.chapters.isEmpty) _loadChapters();
    if (book.kind == AudioSourceKind.local &&
        book.coverUrl.isEmpty &&
        book.chapters.isNotEmpty) {
      _backfillArtwork();
    }
  }

  /// Existing local books imported before v1.7.0: extract embedded
  /// artwork/title/artist once and persist.
  Future<void> _backfillArtwork() async {
    for (final chapter in book.chapters) {
      try {
        final extracted = await extractAudioMetadata(chapter.playablePath);
        if (extracted.coverPath.isNotEmpty && mounted) {
          book.coverUrl = extracted.coverPath;
          if (book.author.isEmpty) book.author = extracted.meta.artist;
          AppScope.of(context).controller.upsertAudioBook(book);
          setState(() {});
          return;
        }
      } catch (_) {}
    }
  }

  Future<void> _loadChapters() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      switch (book.kind) {
        case AudioSourceKind.archive:
          await _catalog.archiveChapters(book);
        case AudioSourceKind.librivox:
          await _catalog.librivoxChapters(book);
        case AudioSourceKind.podcast:
          // Saved podcast with no episodes: refetch from its feed
          // URL (stored on the book, or found via the feeds list).
          final feedUrl = book.sourceUrl.isNotEmpty
              ? book.sourceUrl
              : AppScope.of(context).controller.podcastFeeds
                    .where((f) => AudioCatalog.podcastBookId(f.url) == book.id)
                    .firstOrNull
                    ?.url;
          if (feedUrl != null && feedUrl.isNotEmpty) {
            final fresh = await _catalog.fetchPodcast(feedUrl);
            book.chapters = fresh.chapters;
            book.sourceUrl = feedUrl;
          }
        case AudioSourceKind.local:
          break;
      }
      if (mounted) {
        AppScope.of(context).controller.upsertAudioBook(book);
      }
    } catch (e) {
      _error = e;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _play({int? fromChapter}) async {
    final scope = AppScope.of(context);
    if (book.chapters.isEmpty) return;
    await clearStaleAudioDownloads(scope.controller, book);
    scope.controller.upsertAudioBook(book);
    final saved = scope.controller.audioProgress[book.id];
    final startIndex =
        fromChapter ??
        (saved != null && !saved.finished
            ? saved.chapterIndex.clamp(0, book.chapters.length - 1)
            : 0);
    final startPosition =
        fromChapter == null && saved != null && !saved.finished
        ? Duration(seconds: saved.positionSeconds)
        : Duration.zero;
    await scope.audio.playBook(
      book,
      book.chapters,
      startIndex: startIndex,
      startPosition: startPosition,
    );
    if (mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const AudioPlayerScreen()),
      );
    }
  }

  Future<void> _toggleDownload(AudioChapter chapter) async {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    if (scope.controller.isAudioChapterDownloaded(book, chapter)) {
      if (scope.audio.book?.id == book.id &&
          scope.audio.chapter?.id == chapter.id &&
          scope.audio.playing) {
        showMessage(
          context,
          s.t(
            'أوقف التشغيل قبل حذف هذا الفصل',
            'Pause playback before deleting this chapter',
          ),
        );
        return;
      }
      final path = chapter.localPath;
      scope.controller.removeAudioDownload(book, chapter);
      if (path.isNotEmpty && book.kind != AudioSourceKind.local) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
      if (mounted) setState(() {});
      return;
    }
    setState(() => _downloadProgress[chapter.id] = 0);
    try {
      final path = await _catalog.downloadChapter(
        book,
        chapter,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress[chapter.id] = p);
        },
      );
      scope.controller.setAudioDownload(book, chapter, path);
      if (mounted) {
        showMessage(
          context,
          s.t(
            'تم التنزيل للاستماع دون اتصال',
            'Downloaded for offline listening',
          ),
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, sourceErrorMessage(s, e));
    }
    if (mounted) {
      setState(() => _downloadProgress.remove(chapter.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) => IconButton(
              tooltip: book.saved ? s.removeFromLibrary : s.addToLibrary,
              icon: NounIcon(
                NounIconName.bookmark,
                size: 23,
                filled: book.saved,
              ),
              onPressed: () => controller.setAudioBookSaved(book, !book.saved),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([controller, scope.audio]),
        builder: (context, _) {
          final progress = controller.audioProgress[book.id];
          final fraction = controller.audioBookProgressFraction(book);
          final total = formatAudioDuration(
            book.totalDurationSeconds,
            ar: s.ar,
          );
          return ListView(
            padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 128,
                      height: 128,
                      child: AudioCover(book: book, radius: 24, zoomable: true),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            book.title,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              height: 1.35,
                            ),
                          ),
                          if (book.author.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              book.author,
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              CapsuleBadge(
                                label: book.sourceLabel,
                                icon: NounIconName.headphones,
                              ),
                              if (book.language == 'ar' ||
                                  book.language == 'en')
                                CapsuleBadge(
                                  label: book.language == 'ar'
                                      ? s.arabic
                                      : s.english,
                                  icon: NounIconName.globe,
                                ),
                              if (book.chapters.isNotEmpty)
                                CapsuleBadge(
                                  label: s.t(
                                    '${book.chapters.length} فصل',
                                    '${book.chapters.length} chapters',
                                  ),
                                  icon: NounIconName.list,
                                ),
                              if (total.isNotEmpty)
                                CapsuleBadge(
                                  label: total,
                                  icon: NounIconName.clock,
                                ),
                            ],
                          ),
                          if (fraction > 0) ...[
                            const SizedBox(height: 12),
                            LinearProgressIndicator(
                              value: fraction,
                              minHeight: 6,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              s.t(
                                'استمعت إلى ${(fraction * 100).round()}٪',
                                '${(fraction * 100).round()}% listened',
                              ),
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
                child: FilledButton.icon(
                  onPressed: book.chapters.isEmpty ? null : () => _play(),
                  icon: const NounIcon(NounIconName.play, size: 20),
                  label: Text(
                    progress != null && !progress.finished && fraction > 0
                        ? s.continueListening
                        : s.t('ابدأ الاستماع', 'Start listening'),
                  ),
                ),
              ),
              if (book.description.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    s.description,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: BidiParagraphs(text: book.description),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                child: Text(
                  s.chapters,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: SourceErrorBox(error: _error!, onRetry: _loadChapters),
                )
              else if (book.chapters.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(s.noResults),
                )
              else
                for (var i = 0; i < book.chapters.length; i++)
                  _chapterRow(context, s, i),
            ],
          );
        },
      ),
    );
  }

  Widget _chapterRow(BuildContext context, S s, int i) {
    final scope = AppScope.of(context);
    final chapter = book.chapters[i];
    final isCurrent = scope.audio.book?.id == book.id && scope.audio.index == i;
    final downloaded = scope.controller.isAudioChapterDownloaded(book, chapter);
    final downloading = _downloadProgress[chapter.id];
    final duration = formatAudioDuration(chapter.durationSeconds, ar: s.ar);
    return PressScale(
      onTap: () => _play(fromChapter: i),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        decoration: BoxDecoration(
          color: cardColor(context),
          borderRadius: BorderRadius.circular(22),
          boxShadow: softShadow(context, 3),
          border: isCurrent
              ? Border.all(color: context.soft.accentInk, width: 1.6)
              : null,
        ),
        child: Row(
          children: [
            NounIcon(
              isCurrent && scope.audio.playing
                  ? NounIconName.volume
                  : NounIconName.play,
              size: 22,
              color: isCurrent ? context.soft.accentInk : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    chapter.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  if (duration.isNotEmpty || downloaded)
                    Text(
                      [
                        if (duration.isNotEmpty) duration,
                        if (downloaded) s.downloaded,
                      ].join(' • '),
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            if (book.kind != AudioSourceKind.local)
              downloading != null
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          value: downloading > 0 ? downloading : null,
                          strokeWidth: 2.6,
                        ),
                      ),
                    )
                  : IconButton(
                      tooltip: downloaded ? s.delete : s.download,
                      icon: NounIcon(
                        downloaded ? NounIconName.check : NounIconName.download,
                        size: 21,
                        filled: downloaded,
                      ),
                      onPressed: () => _toggleDownload(chapter),
                    ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Full player + mini player
// ---------------------------------------------------------------------------

class AudioPlayerScreen extends StatefulWidget {
  const AudioPlayerScreen({super.key});

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> {
  /// Slider drag position 0..1; seek happens once on release
  /// instead of firing a seek on every drag tick.
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final audio = scope.audio;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('المشغّل', 'Player'))),
      body: ListenableBuilder(
        listenable: audio,
        builder: (context, _) {
          final book = audio.book;
          final chapter = audio.chapter;
          if (book == null || chapter == null) {
            return Center(
              child: Text(s.t('لا شيء يُشغَّل الآن', 'Nothing playing')),
            );
          }
          return CoverAccentBuilder(
            coverUrl: book.coverUrl,
            builder: (context, palette) {
              final accent = palette?.accent ?? context.soft.accent;
              final onAccent = palette?.onAccent ?? context.soft.onAccent;
              final duration = audio.duration > Duration.zero
                  ? audio.duration
                  : chapter.duration;
              return ListView(
                padding: EdgeInsets.fromLTRB(
                  24,
                  8,
                  24,
                  bottomBarClearance(context),
                ),
                children: [
                  Center(
                    child: SizedBox(
                      width: 264,
                      height: 264,
                      child: AudioCover(book: book, radius: 32, zoomable: true),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    book.title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    chapter.title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.t(
                      'الفصل ${audio.index + 1} من ${audio.chapters.length} • ${(audio.bookProgress * 100).round()}٪ من الكتاب',
                      'Chapter ${audio.index + 1} of ${audio.chapters.length} • ${(audio.bookProgress * 100).round()}% of the book',
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 14),
                  SliderTheme(
                    data: SliderTheme.of(context)
                        .copyWith(activeTrackColor: accent, thumbColor: accent),
                    child: Slider(
                      value:
                          _dragValue ??
                          (duration.inMilliseconds == 0
                              ? 0
                              : (audio.position.inMilliseconds /
                                        duration.inMilliseconds)
                                    .clamp(0.0, 1.0)),
                      onChanged: duration.inMilliseconds == 0
                          ? null
                          : (v) => setState(() => _dragValue = v),
                      onChangeEnd: duration.inMilliseconds == 0
                          ? null
                          : (v) {
                              setState(() => _dragValue = null);
                              audio.seek(
                                Duration(
                                  milliseconds: (v * duration.inMilliseconds)
                                      .round(),
                                ),
                              );
                            },
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        formatAudioClock(
                          _dragValue == null
                              ? audio.position
                              : Duration(
                                  milliseconds:
                                      (_dragValue! * duration.inMilliseconds)
                                          .round(),
                                ),
                        ),
                      ),
                      if (audio.buffering)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2.4),
                        ),
                      Text(formatAudioClock(duration)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      GlassCircleButton(
                        icon: NounIconName.skipBack,
                        tooltip: s.previousChapter,
                        onTap: audio.hasPrevious ? audio.previous : null,
                      ),
                      const SizedBox(width: 6),
                      _seekButton(
                        context,
                        label: '-15',
                        onTap: () => audio.seekBy(const Duration(seconds: -15)),
                      ),
                      const SizedBox(width: 8),
                      PressScale(
                        onTap: audio.toggle,
                        child: Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: accent,
                            boxShadow: context.soft.raised(5),
                          ),
                          child: Center(
                            child: NounIcon(
                              audio.playing
                                  ? NounIconName.pause
                                  : NounIconName.play,
                              size: 34,
                              color: onAccent,
                              filled: true,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _seekButton(
                        context,
                        label: '+30',
                        onTap: () => audio.seekBy(const Duration(seconds: 30)),
                      ),
                      const SizedBox(width: 6),
                      GlassCircleButton(
                        icon: NounIconName.skipForward,
                        tooltip: s.nextChapter,
                        onTap: audio.hasNext ? audio.next : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _speedButton(context, s, audio),
                      _sleepButton(context, s, audio),
                      TextButton.icon(
                        onPressed: () => _showChapters(context, s, audio),
                        icon: const NounIcon(NounIconName.list, size: 20),
                        label: Text(s.chapters),
                      ),
                    ],
                  ),
                  if (audio.error != null) ...[
                    const SizedBox(height: 12),
                    SourceErrorBox(
                      error: audio.error!,
                      center: true,
                      onRetry: () => audio.skipTo(audio.index),
                    ),
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _seekButton(
    BuildContext context, {
    required String label,
    required VoidCallback onTap,
  }) {
    return PressScale(
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: cardColor(context),
          boxShadow: softShadow(context, 3),
        ),
        child: Center(
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
        ),
      ),
    );
  }

  Widget _speedButton(BuildContext context, S s, AudioPlayerController audio) {
    return PopupMenuButton<double>(
      tooltip: s.speed,
      initialValue: audio.speed,
      onSelected: audio.setSpeed,
      itemBuilder: (_) => [
        for (final speed in kAudioSpeeds)
          PopupMenuItem(
            value: speed,
            child: Text(
              '${speed == speed.roundToDouble() ? speed.toStringAsFixed(0) : speed}×',
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const NounIcon(NounIconName.zap, size: 20),
            const SizedBox(width: 5),
            Text(
              '${audio.speed == audio.speed.roundToDouble() ? audio.speed.toStringAsFixed(0) : audio.speed}×',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sleepButton(BuildContext context, S s, AudioPlayerController audio) {
    final remaining = audio.sleepRemaining;
    return PopupMenuButton<int>(
      tooltip: s.sleepTimer,
      onSelected: (minutes) =>
          audio.setSleepTimer(minutes == 0 ? null : minutes),
      itemBuilder: (_) => [
        for (final minutes in kSleepTimerMinutes)
          PopupMenuItem(
            value: minutes,
            child: Text(
              minutes == 0
                  ? s.t('إيقاف المؤقت', 'Timer off')
                  : s.t('$minutes دقيقة', '$minutes min'),
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            NounIcon(NounIconName.moon, size: 20, filled: remaining != null),
            const SizedBox(width: 5),
            Text(
              remaining == null ? s.sleepTimer : formatAudioClock(remaining),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }

  void _showChapters(BuildContext context, S s, AudioPlayerController audio) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => ListenableBuilder(
        listenable: audio,
        builder: (context, _) => ListView.builder(
          shrinkWrap: true,
          itemCount: audio.chapters.length,
          itemBuilder: (context, i) {
            final chapter = audio.chapters[i];
            final current = i == audio.index;
            return ListTile(
              leading: NounIcon(
                current && audio.playing
                    ? NounIconName.volume
                    : NounIconName.play,
                size: 21,
                filled: current,
              ),
              title: Text(
                chapter.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: current ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
              trailing: Text(
                formatAudioDuration(chapter.durationSeconds, ar: s.ar),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                audio.skipTo(i);
              },
            );
          },
        ),
      ),
    );
  }
}

/// Mini-player floating above the bottom glass bar (HomeShell).
class AudioMiniPlayer extends StatelessWidget {
  const AudioMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final audio = scope.audio;
    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) {
        final book = audio.book;
        final chapter = audio.chapter;
        if (book == null || chapter == null) return const SizedBox.shrink();
        final duration = audio.duration > Duration.zero
            ? audio.duration
            : chapter.duration;
        final fraction = duration.inMilliseconds == 0
            ? 0.0
            : (audio.position.inMilliseconds / duration.inMilliseconds).clamp(
                0.0,
                1.0,
              );
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: PressScale(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const AudioPlayerScreen(),
              ),
            ),
            child: GlassSurface(
              radius: 26,
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: AudioCover(book: book, radius: 14),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              book.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              chapter.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: NounIcon(
                          audio.playing
                              ? NounIconName.pause
                              : NounIconName.play,
                          size: 26,
                          filled: true,
                        ),
                        onPressed: audio.toggle,
                      ),
                      IconButton(
                        icon: const NounIcon(
                          NounIconName.skipForward,
                          size: 23,
                        ),
                        onPressed: audio.hasNext ? audio.next : null,
                      ),
                      IconButton(
                        icon: const NounIcon(NounIconName.close, size: 20),
                        onPressed: audio.stopAndClear,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: fraction,
                    minHeight: 3.5,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Account sources (official sites only; no DRM bypass, no downloads)
// ---------------------------------------------------------------------------

class AccountSource {
  const AccountSource({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.url,
    required this.noteAr,
    required this.noteEn,
    this.hasCredentialWindow = false,
  });

  final String id;
  final String nameAr;
  final String nameEn;
  final String url;
  final String noteAr;
  final String noteEn;
  final bool hasCredentialWindow;
}

const List<AccountSource> kAccountSources = [
  AccountSource(
    id: 'arabcast',
    nameAr: 'عرب كاست (مكتبة المنارة)',
    nameEn: 'Arabcast (AlManarah Library)',
    url: 'https://arabcast.org',
    noteAr: 'الموقع الرسمي داخل التطبيق؛ سجّل دخولك بحسابك هناك',
    noteEn: 'Official site in-app; sign in with your account there',
    hasCredentialWindow: true,
  ),
  AccountSource(
    id: 'storytel',
    nameAr: 'ستوريتل',
    nameEn: 'Storytel',
    url: 'https://www.storytel.com',
    noteAr: 'مشغّل الويب الرسمي فقط',
    noteEn: 'Official web player only',
  ),
  AccountSource(
    id: 'audible',
    nameAr: 'أوديبل',
    nameEn: 'Audible',
    url: 'https://www.audible.com',
    noteAr: 'مشغّل الويب الرسمي فقط',
    noteEn: 'Official web player only',
  ),
  AccountSource(
    id: 'iqraaly',
    nameAr: 'اقرأ لي',
    nameEn: 'Iqraaly',
    url: 'https://iqraaly.com',
    noteAr: 'الموقع الرسمي فقط',
    noteEn: 'Official site only',
  ),
];

class AccountSourcesSection extends StatelessWidget {
  const AccountSourcesSection({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
          child: Text(
            s.accountSources,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
        ),
        for (final source in kAccountSources)
          ListTile(
            leading: const NounIcon(NounIconName.key, size: 23),
            title: Text(s.ar ? source.nameAr : source.nameEn),
            subtitle: Text(s.ar ? source.noteAr : source.noteEn),
            trailing: const NounIcon(NounIconName.external, size: 20),
            onTap: () => _openAccountSource(context, source),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Text(
            s.t(
              'هذه المنصات محمية بحقوق نشر (DRM): الاستماع يكون من مشغّلها الرسمي فقط، ولا ينزّل التطبيق منها شيئًا ولا يتجاوز حمايتها. بيانات دخول عرب كاست التي تحفظها تبقى مشفّرة على جهازك فقط ولا تُرسل لأي مكان.',
              'These platforms are DRM-protected: listening happens in their official player only; the app downloads nothing from them and does not bypass their protection. Arabcast login details you save stay encrypted on your device only and are never sent anywhere.',
            ),
            style: TextStyle(
              fontSize: 12.5,
              height: 1.6,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openAccountSource(
    BuildContext context,
    AccountSource source,
  ) async {
    if (source.hasCredentialWindow) {
      await showDialog<void>(
        context: context,
        builder: (_) => _CredentialDialog(source: source),
      );
      return;
    }
    await launchUrl(Uri.parse(source.url), mode: LaunchMode.inAppBrowserView);
  }
}

/// Credential window for Arabcast: saves ONLY to secure storage,
/// opens the official site in the in-app browser for sign-in.
class _CredentialDialog extends StatefulWidget {
  const _CredentialDialog({required this.source});

  final AccountSource source;

  @override
  State<_CredentialDialog> createState() => _CredentialDialogState();
}

class _CredentialDialogState extends State<_CredentialDialog> {
  final _credentials = AccountCredentials();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _hasSaved = false;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final saved = await _credentials.read(widget.source.id);
      if (!mounted) return;
      setState(() {
        _hasSaved = saved != null;
        if (saved != null) _username.text = saved.username;
      });
    } catch (_) {
      // Secure storage unavailable: window still opens the site.
    }
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    return AlertDialog(
      title: Text(s.ar ? widget.source.nameAr : widget.source.nameEn),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.t(
              'احفظ بيانات دخولك هنا مشفّرة على جهازك فقط، ثم سجّل دخولك بنفسك في الموقع الرسمي. التطبيق لا يرسلها لأي خادم.',
              'Save your login here encrypted on your device only, then sign in yourself on the official site. The app never sends it to any server.',
            ),
            style: const TextStyle(fontSize: 13, height: 1.6),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _username,
            autofillHints: const [AutofillHints.username],
            decoration: InputDecoration(
              labelText: s.t('اسم المستخدم / البريد', 'Username / email'),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: _obscure,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: s.t('كلمة المرور', 'Password'),
              hintText: _hasSaved
                  ? s.t(
                      'محفوظة — اتركها فارغة للإبقاء عليها',
                      'Saved — leave empty to keep it',
                    )
                  : null,
              suffixIcon: IconButton(
                icon: NounIcon(
                  _obscure ? NounIconName.eye : NounIconName.eyeOff,
                  size: 20,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          if (_hasSaved)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () async {
                  await _credentials.clear(widget.source.id);
                  if (mounted) {
                    setState(() {
                      _hasSaved = false;
                      _username.clear();
                      _password.clear();
                    });
                  }
                },
                child: Text(s.t('حذف المحفوظة', 'Delete saved login')),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton.icon(
          onPressed: () async {
            final username = _username.text.trim();
            final password = _password.text;
            if (username.isNotEmpty && password.isNotEmpty) {
              await _credentials.save(widget.source.id, username, password);
            }
            if (!context.mounted) return;
            Navigator.pop(context);
            await launchUrl(
              Uri.parse(widget.source.url),
              mode: LaunchMode.inAppBrowserView,
            );
          },
          icon: const NounIcon(NounIconName.external, size: 18),
          label: Text(s.t('حفظ وفتح الموقع', 'Save & open site')),
        ),
      ],
    );
  }
}

/// Plays a saved audiobook directly (Library): loads chapters first
/// when the saved copy has none, resumes the saved position, opens
/// the full player.
Future<void> playAudioBookDirect(BuildContext context, AudioBook book) async {
  final scope = AppScope.of(context);
  final s = scope.strings(context);
  final stored = scope.controller.upsertAudioBook(book);
  if (stored.chapters.isEmpty) {
    try {
      final catalog = AudioCatalog();
      switch (stored.kind) {
        case AudioSourceKind.archive:
          await catalog.archiveChapters(stored);
        case AudioSourceKind.librivox:
          await catalog.librivoxChapters(stored);
        case AudioSourceKind.podcast:
          final feedUrl = stored.sourceUrl.isNotEmpty
              ? stored.sourceUrl
              : scope.controller.podcastFeeds
                    .where(
                      (f) => AudioCatalog.podcastBookId(f.url) == stored.id,
                    )
                    .firstOrNull
                    ?.url;
          if (feedUrl != null && feedUrl.isNotEmpty) {
            final fresh = await catalog.fetchPodcast(feedUrl);
            stored.chapters = fresh.chapters;
            stored.sourceUrl = feedUrl;
          }
        case AudioSourceKind.local:
          break;
      }
      scope.controller.upsertAudioBook(stored);
    } catch (e) {
      if (context.mounted) showMessage(context, sourceErrorMessage(s, e));
      return;
    }
  }
  if (stored.chapters.isEmpty || !context.mounted) return;
  await clearStaleAudioDownloads(scope.controller, stored);
  if (!context.mounted) return;
  final saved = scope.controller.audioProgress[stored.id];
  await scope.audio.playBook(
    stored,
    stored.chapters,
    startIndex: saved != null && !saved.finished
        ? saved.chapterIndex.clamp(0, stored.chapters.length - 1)
        : 0,
    startPosition: saved != null && !saved.finished
        ? Duration(seconds: saved.positionSeconds)
        : Duration.zero,
  );
  if (context.mounted) {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const AudioPlayerScreen()));
  }
}

/// Natural name order: `episode2` before `episode10`.
int naturalNameCompare(String a, String b) {
  final pa = RegExp(r'\d+|\D+').allMatches(a).map((m) => m.group(0)!).toList();
  final pb = RegExp(r'\d+|\D+').allMatches(b).map((m) => m.group(0)!).toList();
  for (var i = 0; i < pa.length && i < pb.length; i++) {
    final na = int.tryParse(pa[i]);
    final nb = int.tryParse(pb[i]);
    final c = (na != null && nb != null)
        ? na.compareTo(nb)
        : pa[i].toLowerCase().compareTo(pb[i].toLowerCase());
    if (c != 0) return c;
  }
  return pa.length.compareTo(pb.length);
}

/// A downloaded chapter whose file was deleted outside the app must
/// fall back to streaming instead of failing to play.
Future<void> clearStaleAudioDownloads(
  dynamic controller,
  AudioBook book,
) async {
  if (book.kind == AudioSourceKind.local) return;
  var changed = false;
  for (final chapter in book.chapters) {
    if (chapter.localPath.isNotEmpty &&
        !await File(chapter.localPath).exists()) {
      controller.removeAudioDownload(book, chapter);
      changed = true;
    }
  }
  if (changed) controller.upsertAudioBook(book);
}
