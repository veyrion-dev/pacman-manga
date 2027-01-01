import 'package:material_ui/material_ui.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/models.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/cover_palette.dart';
import '../services/rust_core.dart';
import '../core/audio_models.dart';
import 'audiobooks.dart';
import 'common.dart';
import 'content_type_tabs.dart';
import 'novels.dart';
import 'reader.dart';
import '../core/video_models.dart';
import 'video.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  /// Library partitioned by content type: saved manga, saved
  /// audiobooks and novels never mix.
  ContentType _type = ContentType.manga;
  String _query = '';
  String? _categoryId; // null = all, '' = default/uncategorized
  bool _unreadOnly = false;
  bool _completedOnly = false;
  final Set<String> _selected = {};
  bool _checking = false;

  List<MangaItem> _visible(AppScope scope) {
    final controller = scope.controller;
    var items = controller.libraryManga;
    if (_categoryId == '') {
      items = items.where((m) => m.categoryIds.isEmpty).toList();
    } else if (_categoryId != null) {
      items = items.where((m) => m.categoryIds.contains(_categoryId)).toList();
    }
    final q = _query.trim();
    if (q.isNotEmpty) {
      // Rust normalized ar/en ranked search; Dart fallback inside.
      final hits = searchTitlesFast([for (final m in items) m.title], q);
      items = [for (final i in hits) items[i]];
    }
    if (_unreadOnly) {
      items = items.where((m) => controller.unreadCount(m.id) > 0).toList();
    }
    if (controller.settings.downloadedOnly) {
      items = items.where((m) => controller.downloadedCount(m.id) > 0).toList();
    }
    if (_completedOnly) {
      items = items.where((m) => m.status == MangaStatus.completed).toList();
    }
    switch (controller.settings.librarySort) {
      case LibrarySort.title:
        items.sort((a, b) => naturalCompare(a.title, b.title));
      case LibrarySort.lastRead:
        items.sort(
          (a, b) => controller
              .lastReadAt(b.id)
              .compareTo(controller.lastReadAt(a.id)),
        );
      case LibrarySort.dateAdded:
        items.sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
      case LibrarySort.unreadCount:
        items.sort(
          (a, b) => controller
              .unreadCount(b.id)
              .compareTo(controller.unreadCount(a.id)),
        );
    }
    return items;
  }

  Future<void> _checkUpdates(AppScope scope, S s) async {
    if (_checking) return;
    setState(() => _checking = true);
    final controller = scope.controller;
    var found = 0;
    var failed = 0;
    for (final manga in controller.libraryManga) {
      final source = controller.sources[manga.sourceId];
      if (source == null || !source.isOnline) continue;
      try {
        final fresh = await source.chapters(manga);
        final hadAny = controller.chaptersFor(manga.id).isNotEmpty;
        final added = controller.upsertChapters(manga.id, fresh, notify: false);
        manga.lastUpdateCheck = DateTime.now().millisecondsSinceEpoch;
        if (hadAny && added.isNotEmpty) {
          found += added.length;
          controller.addUpdateEntries([
            for (final ch in added)
              UpdateEntry(
                mangaId: manga.id,
                chapterId: ch.id,
                foundAt: DateTime.now().millisecondsSinceEpoch,
              ),
          ]);
        }
      } catch (_) {
        failed++;
      }
    }
    controller.touch();
    if (!mounted) return;
    setState(() => _checking = false);
    showMessage(
      context,
      found > 0
          ? s.t('وجدنا $found فصلًا جديدًا', 'Found $found new chapters')
          : failed > 0
          ? s.t(
              'لا فصول جديدة، وتعذر فحص $failed عملًا',
              'No new chapters; $failed titles could not be checked',
            )
          : s.t('لا فصول جديدة', 'No new chapters'),
    );
  }

  double? _progress(AppScope scope, String mangaId) {
    if (!scope.controller.settings.showProgressBar) return null;
    final chapters = scope.controller.chaptersFor(mangaId);
    if (chapters.isEmpty) return null;
    return chapters.where((c) => c.read).length / chapters.length;
  }

  Widget _glassBtn(
    PacIconName icon, {
    required String tooltip,
    required VoidCallback? onTap,
    bool filled = false,
  }) {
    final t = context.soft;
    return Tooltip(
      message: tooltip,
      child: PressScale(
        onTap: onTap,
        child: SoftSurface(
          radius: 999,
          depth: 3,
          padding: const EdgeInsets.all(14),
          child: PacIcon(
            icon,
            size: 20,
            color: filled ? t.accentInk : t.textPrimary,
            filled: filled,
          ),
        ),
      ),
    );
  }

  Widget _continueCard(AppScope scope, S s) {
    final controller = scope.controller;
    HistoryEntry? entry;
    for (final h in controller.history) {
      if (controller.mangaById.containsKey(h.mangaId) &&
          controller.chapterById.containsKey(h.chapterId)) {
        entry = h;
        break;
      }
    }
    if (entry == null) return const SizedBox.shrink();
    final manga = controller.mangaById[entry.mangaId]!;
    final chapter = controller.chapterById[entry.chapterId]!;
    final progress = _progress(scope, manga.id);
    final t = context.soft;
    return CoverAccentBuilder(
      coverUrl: manga.coverUrl,
      coverPath: manga.coverPath,
      enabled:
          controller.settings.dynamicCoverColors &&
          !controller.settings.hideCovers,
      cacheOnly: controller.settings.dataSaver,
      fallback: CoverPalette(
        seed: t.accent,
        accent: t.accent,
        onAccent: t.onAccent,
        ink: t.accentInk,
      ),
      builder: (context, palette) {
        final accent = palette?.accent ?? t.accent;
        final onAccent = palette?.onAccent ?? t.onAccent;
        final ink = palette?.ink ?? t.accentInk;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: PressScale(
            onTap: () => openManga(context, manga),
            child: SoftSurface(
              radius: 24,
              depth: 4,
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  SizedBox(
                    width: 64,
                    height: 92,
                    child: CoverImage(manga: manga, radius: 16),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.continueReading,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          manga.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          chapter.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: t.textSecondary,
                          ),
                        ),
                        if (progress != null) ...[
                          const SizedBox(height: 9),
                          Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value: progress,
                                    minHeight: 5,
                                    backgroundColor: t.inset,
                                    color: accent,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${(progress * 100).round()}%',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ink,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: onAccent,
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ReaderScreen(
                          mangaId: manga.id,
                          chapterId: chapter.id,
                        ),
                      ),
                    ),
                    icon: PacIcon(
                      PacIconName.play,
                      size: 17,
                      color: onAccent,
                      filled: true,
                    ),
                    label: Text(s.t('تابع', 'Continue')),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final items = _visible(scope);
        final selecting = _selected.isNotEmpty;
        final settings = controller.settings;
        return Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            selecting
                                ? s.t(
                                    '${_selected.length} محدد',
                                    '${_selected.length} selected',
                                  )
                                : s.library,
                            maxLines: 1,
                            softWrap: false,
                            style: const TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                      if (selecting) ...[
                        _glassBtn(
                          PacIconName.layers,
                          tooltip: s.categories,
                          onTap: () => _assignCategories(scope, s),
                        ),
                        const SizedBox(width: 8),
                        _glassBtn(
                          PacIconName.trash,
                          tooltip: s.removeFromLibrary,
                          onTap: () {
                            for (final id in _selected) {
                              final manga = controller.mangaById[id];
                              if (manga != null) {
                                controller.setInLibrary(manga, false);
                              }
                            }
                            setState(_selected.clear);
                          },
                        ),
                        const SizedBox(width: 8),
                        _glassBtn(
                          PacIconName.close,
                          tooltip: s.cancel,
                          onTap: () => setState(_selected.clear),
                        ),
                      ] else ...[
                        Tooltip(
                          message: s.checkForUpdates,
                          child: PressScale(
                            onTap: () => _checkUpdates(scope, s),
                            child: SoftSurface(
                              radius: 999,
                              depth: 3,
                              padding: const EdgeInsets.all(14),
                              child: _checking
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : PacIcon(
                                      PacIconName.refresh,
                                      size: 20,
                                      color: context.soft.textPrimary,
                                    ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _glassBtn(
                          settings.libraryGrid
                              ? PacIconName.list
                              : PacIconName.grid,
                          tooltip: s.t('تبديل العرض', 'Toggle view'),
                          onTap: () => controller.updateSettings(
                            (st) => st.libraryGrid = !st.libraryGrid,
                          ),
                        ),
                        const SizedBox(width: 8),
                        PopupMenuButton<String>(
                          tooltip: s.sort,
                          onSelected: (value) {
                            controller.updateSettings(
                              (st) => st.librarySort = LibrarySort.values
                                  .firstWhere((e) => e.name == value),
                            );
                          },
                          itemBuilder: (context) => [
                            for (final (value, ar, en) in const [
                              ('title', 'العنوان', 'Title'),
                              ('lastRead', 'آخر قراءة', 'Last read'),
                              ('dateAdded', 'تاريخ الإضافة', 'Date added'),
                              (
                                'unreadCount',
                                'عدد غير المقروء',
                                'Unread count',
                              ),
                            ])
                              CheckedPopupMenuItem(
                                value: value,
                                checked: settings.librarySort.name == value,
                                child: Text(s.t(ar, en)),
                              ),
                          ],
                          child: SoftSurface(
                            radius: 999,
                            depth: 3,
                            padding: const EdgeInsets.all(14),
                            child: PacIcon(
                              PacIconName.sort,
                              size: 20,
                              color: context.soft.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        PopupMenuButton<String>(
                          tooltip: s.filter,
                          onSelected: (value) {
                            if (value == 'unreadOnly') {
                              setState(() => _unreadOnly = !_unreadOnly);
                            } else if (value == 'completedOnly') {
                              setState(() => _completedOnly = !_completedOnly);
                            } else if (value == 'downloadedOnly') {
                              controller.updateSettings(
                                (st) => st.downloadedOnly = !st.downloadedOnly,
                              );
                            }
                          },
                          itemBuilder: (context) => [
                            CheckedPopupMenuItem(
                              value: 'unreadOnly',
                              checked: _unreadOnly,
                              child: Text(
                                s.t('غير المقروء فقط', 'Unread only'),
                              ),
                            ),
                            CheckedPopupMenuItem(
                              value: 'downloadedOnly',
                              checked: settings.downloadedOnly,
                              child: Text(
                                s.t('المنزّل فقط', 'Downloaded only'),
                              ),
                            ),
                            CheckedPopupMenuItem(
                              value: 'completedOnly',
                              checked: _completedOnly,
                              child: Text(
                                s.t('المكتملة فقط', 'Completed only'),
                              ),
                            ),
                          ],
                          child: SoftSurface(
                            radius: 999,
                            depth: 3,
                            padding: const EdgeInsets.all(14),
                            child: PacIcon(
                              PacIconName.filter,
                              size: 20,
                              color:
                                  (_unreadOnly ||
                                      _completedOnly ||
                                      settings.downloadedOnly)
                                  ? context.soft.accentInk
                                  : context.soft.textPrimary,
                              filled:
                                  _unreadOnly ||
                                  _completedOnly ||
                                  settings.downloadedOnly,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                ContentTypeTabs(
                  selected: _type,
                  onChanged: (type) => setState(() => _type = type),
                  counts: {
                    ContentType.manga: controller.libraryManga.length,
                    ContentType.audiobooks: controller.savedAudioBooks.length,
                    ContentType.novels: controller.savedNovels.length,
                    ContentType.anime: controller
                        .savedVideos(VideoKind.anime)
                        .length,
                    ContentType.cartoon: controller
                        .savedVideos(VideoKind.cartoon)
                        .length,
                  },
                ),
                if (_type == ContentType.audiobooks)
                  Expanded(child: _audioLibrary(scope, s))
                else if (_type == ContentType.novels)
                  Expanded(child: _novelLibrary(scope, s))
                else if (_type == ContentType.anime)
                  const Expanded(
                    child: VideoLibrarySection(kind: VideoKind.anime),
                  )
                else if (_type == ContentType.cartoon)
                  const Expanded(
                    child: VideoLibrarySection(kind: VideoKind.cartoon),
                  )
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                    child: GlassSurface(
                      radius: 999,
                      qualityCap: 'standard',
                      child: TextField(
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: s.searchHint,
                          prefixIcon: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 16,
                              end: 8,
                            ),
                            child: PacIcon(
                              PacIconName.search,
                              size: 20,
                              color: context.soft.accentInk,
                            ),
                          ),
                          prefixIconConstraints: const BoxConstraints(),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: BorderSide(
                              color: context.soft.accentInk,
                              width: 1.6,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 42,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        _categoryChip(
                          s.all,
                          null,
                          controller.libraryManga.length,
                        ),
                        _categoryChip(
                          s.defaultCategory,
                          '',
                          controller.libraryManga
                              .where((m) => m.categoryIds.isEmpty)
                              .length,
                        ),
                        for (final cat in controller.categories)
                          _categoryChip(
                            cat.name,
                            cat.id,
                            controller.libraryManga
                                .where((m) => m.categoryIds.contains(cat.id))
                                .length,
                          ),
                        _capsule(
                          label: s.t('إدارة', 'Manage'),
                          icon: PacIconName.filter,
                          selected: false,
                          onTap: () => _manageCategories(scope, s),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (settings.showContinueCard &&
                      !selecting &&
                      _query.trim().isEmpty)
                    _continueCard(scope, s),
                  Expanded(
                    child: items.isEmpty
                        ? EmptyState(
                            icon: Icons.collections_bookmark_outlined,
                            message: controller.libraryManga.isEmpty
                                ? s.emptyLibrary
                                : s.noResults,
                          )
                        : settings.libraryGrid
                        ? MangaGrid(
                            children: [
                              for (final manga in items)
                                MangaCard(
                                  manga: manga,
                                  unread: settings.showUnreadBadge
                                      ? controller.unreadCount(manga.id)
                                      : 0,
                                  downloaded: settings.showDownloadBadge
                                      ? controller.downloadedCount(manga.id)
                                      : 0,
                                  progress: _progress(scope, manga.id),
                                  selected: _selected.contains(manga.id),
                                  onTap: selecting
                                      ? () => _toggleSelect(manga.id)
                                      : null,
                                  onLongPress: () => _toggleSelect(manga.id),
                                ),
                            ],
                          )
                        : ListView(
                            padding: EdgeInsets.only(
                              top: 2,
                              bottom: bottomBarClearance(context),
                            ),
                            children: [
                              for (final manga in items)
                                MangaListTile(
                                  manga: manga,
                                  subtitle: statusLabel(s, manga.status),
                                  unread: settings.showUnreadBadge
                                      ? controller.unreadCount(manga.id)
                                      : 0,
                                  downloaded: settings.showDownloadBadge
                                      ? controller.downloadedCount(manga.id)
                                      : 0,
                                  progress: _progress(scope, manga.id),
                                  selected: _selected.contains(manga.id),
                                  onTap: selecting
                                      ? () => _toggleSelect(manga.id)
                                      : null,
                                  onLongPress: () => _toggleSelect(manga.id),
                                ),
                            ],
                          ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// Audiobooks section of the library: continue listening first,
  /// then every saved audiobook with cover, progress and a direct
  /// play button. Tap opens details; bookmark removes from library.
  Widget _novelLibrary(AppScope scope, S s) {
    final controller = scope.controller;
    final saved = controller.savedNovels;
    final continueBooks = controller.continueReadingNovels;
    if (saved.isEmpty && continueBooks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const PacIcon(PacIconName.book, size: 52),
              const SizedBox(height: 16),
              Text(
                s.t(
                  'لا روايات محفوظة بعد. احفظ رواية من قسم الروايات وستظهر هنا.',
                  'No saved novels yet. Save one from the Novels section and it will appear here.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(height: 1.7),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
      children: [
        if (continueBooks.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              s.t('أكمل القراءة', 'Continue reading'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          for (final book in continueBooks) NovelBookTile(book: book),
          const SizedBox(height: 10),
        ],
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            s.t('الروايات المحفوظة', 'Saved novels'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
        ),
        for (final book in saved) NovelBookTile(book: book),
      ],
    );
  }

  Widget _audioLibrary(AppScope scope, S s) {
    final controller = scope.controller;
    final saved = controller.savedAudioBooks;
    final continueBooks = controller.continueListening;
    if (saved.isEmpty && continueBooks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const PacIcon(PacIconName.headphones, size: 52),
              const SizedBox(height: 16),
              Text(
                s.t(
                  'لا كتب صوتية محفوظة بعد. احفظ كتابًا من قسم الكتب الصوتية وسيظهر هنا.',
                  'No saved audiobooks yet. Save one from the Audiobooks section and it will appear here.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(height: 1.7),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AudiobooksScreen(),
                  ),
                ),
                icon: const PacIcon(PacIconName.headphones, size: 19),
                label: Text(s.audiobooks),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
      children: [
        if (continueBooks.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Text(
              s.continueListening,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          for (final book in continueBooks) _audioEntry(scope, s, book),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Text(
            s.t('الكتب الصوتية المحفوظة', 'Saved audiobooks'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
        ),
        for (final book in saved) _audioEntry(scope, s, book),
      ],
    );
  }

  Widget _audioEntry(AppScope scope, S s, AudioBook book) {
    final controller = scope.controller;
    final fraction = controller.audioBookProgressFraction(book);
    final isCurrent = scope.audio.book?.id == book.id;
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
              width: 60,
              height: 60,
              child: AudioCover(book: book, radius: 17),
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
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (book.author.isNotEmpty) book.author,
                      book.sourceLabel,
                      if (fraction > 0)
                        s.t(
                          '${(fraction * 100).round()}٪ مستمَع',
                          '${(fraction * 100).round()}% listened',
                        ),
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (fraction > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: LinearProgressIndicator(
                        value: fraction,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            // Direct play from the library (resumes saved position).
            PressScale(
              onTap: () => playAudioBookDirect(context, book),
              child: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: context.soft.accent,
                  boxShadow: context.soft.raised(3),
                ),
                child: Center(
                  child: PacIcon(
                    isCurrent && scope.audio.playing
                        ? PacIconName.volume
                        : PacIconName.play,
                    size: 23,
                    color: context.soft.onAccent,
                    filled: true,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: s.removeFromLibrary,
              icon: const PacIcon(PacIconName.bookmark, size: 21, filled: true),
              onPressed: () => controller.setAudioBookSaved(book, false),
            ),
          ],
        ),
      ),
    );
  }

  Widget _capsule({
    required String label,
    PacIconName? icon,
    int? count,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final t = context.soft;
    final fg = selected ? t.onAccent : t.textPrimary;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: PressScale(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? t.accent : t.base,
            borderRadius: BorderRadius.circular(999),
            boxShadow: selected ? const [] : t.raised(2.5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                PacIcon(icon, size: 16, color: fg),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 7),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? t.onAccent.withValues(alpha: 0.16)
                        : t.inset,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: selected ? t.onAccent : t.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _toggleSelect(String id) => setState(() {
    _selected.contains(id) ? _selected.remove(id) : _selected.add(id);
  });

  Widget _categoryChip(String label, String? id, int count) => _capsule(
    label: label,
    count: count,
    selected: _categoryId == id,
    onTap: () => setState(() => _categoryId = id),
  );

  Future<void> _assignCategories(AppScope scope, S s) async {
    final controller = scope.controller;
    if (controller.categories.isEmpty) {
      showMessage(
        context,
        s.t(
          'أنشئ تصنيفًا أولًا من «إدارة»',
          'Create a category first (Manage)',
        ),
      );
      return;
    }
    final chosen = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(s.categories),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final cat in controller.categories)
                CheckboxListTile(
                  title: Text(cat.name),
                  value: chosen.contains(cat.id),
                  onChanged: (v) => setLocal(() {
                    v == true ? chosen.add(cat.id) : chosen.remove(cat.id);
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      for (final id in _selected) {
        controller.setMangaCategories(id, chosen.toList());
      }
      setState(_selected.clear);
    }
  }

  Future<void> _manageCategories(AppScope scope, S s) async {
    final controller = scope.controller;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  s.categories,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                if (controller.categories.isEmpty)
                  Text(
                    s.t('لا تصنيفات بعد', 'No categories yet'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                Flexible(
                  child: ReorderableListView(
                    shrinkWrap: true,
                    onReorderItem: (oldIndex, newIndex) {
                      controller.moveCategory(oldIndex, newIndex);
                      setLocal(() {});
                    },
                    children: [
                      for (final cat in controller.categories)
                        ListTile(
                          key: ValueKey(cat.id),
                          leading: PacIcon(
                            PacIconName.layers,
                            size: 20,
                            color: context.soft.accentInk,
                          ),
                          title: Text(cat.name),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                tooltip: s.rename,
                                onPressed: () async {
                                  final name = await _promptName(
                                    s,
                                    initial: cat.name,
                                  );
                                  if (name != null && name.trim().isNotEmpty) {
                                    controller.renameCategory(cat.id, name);
                                    setLocal(() {});
                                  }
                                },
                              ),
                              IconButton(
                                icon: PacIcon(
                                  PacIconName.trash,
                                  size: 20,
                                  color: context.soft.textPrimary,
                                ),
                                tooltip: s.delete,
                                onPressed: () {
                                  controller.deleteCategory(cat.id);
                                  if (_categoryId == cat.id) {
                                    setState(() => _categoryId = null);
                                  }
                                  setLocal(() {});
                                },
                              ),
                              const Icon(Icons.drag_handle_rounded),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  icon: PacIcon(
                    PacIconName.plus,
                    size: 19,
                    color: context.soft.onAccent,
                  ),
                  label: Text(s.t('تصنيف جديد', 'New category')),
                  onPressed: () async {
                    final name = await _promptName(s);
                    if (name != null && name.trim().isNotEmpty) {
                      controller.addCategory(name);
                      setLocal(() {});
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<String?> _promptName(S s, {String initial = ''}) async {
    final textController = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.t('اسم التصنيف', 'Category name')),
        content: TextField(controller: textController, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, textController.text),
            child: Text(s.save),
          ),
        ],
      ),
    );
    textController.dispose();
    return result;
  }
}
