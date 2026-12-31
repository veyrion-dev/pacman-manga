import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_scope.dart';
import '../core/models.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/extension_bridge.dart';
import 'common.dart';
import 'reader.dart';

class MangaDetailsScreen extends StatefulWidget {
  const MangaDetailsScreen({super.key, required this.mangaId});

  final String mangaId;

  @override
  State<MangaDetailsScreen> createState() => _MangaDetailsScreenState();
}

class _MangaDetailsScreenState extends State<MangaDetailsScreen> {
  bool _loading = true;
  Object? _error;
  bool _showDescription = false;
  bool _unreadOnly = false;
  bool _downloadedOnly = false;
  bool _bookmarkedOnly = false;
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  AppScope get _scope => AppScope.of(context);
  MangaItem? get _manga => _scope.controller.mangaById[widget.mangaId];

  Future<void> _refresh() async {
    final manga = _manga;
    if (manga == null) {
      setState(() {
        _loading = false;
        _error = StateError('missing');
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final controller = _scope.controller;
    final source = controller.sources[manga.sourceId];
    if (source == null) {
      setState(() {
        _loading = false;
        _error = StateError('source-not-installed');
      });
      return;
    }
    try {
      if (source is ExtensionSource) {
        // One bridge call returns details + chapters together.
        final update = await source.bridge.mangaUpdate(source, manga);
        manga.mergeDetails(update.manga);
        controller.upsertChapters(manga.id, update.chapters, notify: false);
      } else {
        final details = await source.details(manga);
        manga.mergeDetails(details);
        final chapters = await source.chapters(manga);
        controller.upsertChapters(manga.id, chapters, notify: false);
      }
      controller.touch();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  List<ChapterItem> _visibleChapters(AppScope scope) {
    var chapters = sortChapters(
      scope.controller.chaptersFor(widget.mangaId),
      scope.controller.settings.chapterSort,
    );
    if (_unreadOnly) chapters = chapters.where((c) => !c.read).toList();
    if (_downloadedOnly) {
      chapters = chapters.where((c) => c.downloaded).toList();
    }
    if (_bookmarkedOnly) {
      chapters = chapters.where((c) => c.bookmark).toList();
    }
    return chapters;
  }

  ChapterItem? _continueChapter(AppScope scope) {
    final ordered = sortChapters(
      scope.controller.chaptersFor(widget.mangaId),
      ChapterSort.numberAsc,
    );
    for (final ch in ordered) {
      if (!ch.read) return ch;
    }
    return ordered.isEmpty ? null : ordered.last;
  }

  void _openReader(ChapterItem chapter) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            ReaderScreen(mangaId: widget.mangaId, chapterId: chapter.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final s = scope.strings(context);
    final controller = scope.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, scope.downloads]),
      builder: (context, _) {
        final manga = _manga;
        if (manga == null) {
          return Scaffold(
            appBar: AppBar(),
            body: EmptyState(
              icon: Icons.search_off_rounded,
              message: s.errorNotFound,
            ),
          );
        }
        final chapters = _visibleChapters(scope);
        final allChapters = controller.chaptersFor(manga.id);
        final continueChapter = _continueChapter(scope);
        final selecting = _selected.isNotEmpty;
        return Scaffold(
          body: CustomScrollView(
            slivers: [
              SliverAppBar(
                expandedHeight: 300,
                pinned: true,
                backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                flexibleSpace: FlexibleSpaceBar(
                  background: Stack(
                    fit: StackFit.expand,
                    children: [
                      CoverImage(manga: manga, radius: 0),
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.35),
                              Colors.transparent,
                              Theme.of(context).scaffoldBackgroundColor,
                            ],
                            stops: const [0, 0.45, 1],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  if (manga.url.startsWith('http'))
                    IconButton(
                      icon: const Icon(Icons.open_in_browser_rounded),
                      tooltip: s.t('فتح في المتصفح', 'Open in browser'),
                      onPressed: () => launchUrl(
                        Uri.parse(manga.url),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded),
                    tooltip: s.retry,
                    onPressed: _refresh,
                  ),
                ],
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        manga.title,
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        children: [
                          if (manga.author.isNotEmpty)
                            _meta(Icons.person_outline_rounded, manga.author),
                          if (manga.artist.isNotEmpty &&
                              manga.artist != manga.author)
                            _meta(Icons.brush_outlined, manga.artist),
                          _meta(
                            Icons.info_outline_rounded,
                            statusLabel(s, manga.status),
                          ),
                          _meta(
                            Icons.source_outlined,
                            controller.sources[manga.sourceId]?.name ??
                                manga.sourceId,
                          ),
                        ],
                      ),
                      if (manga.genres.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            for (final genre in manga.genres)
                              Chip(
                                label: Text(
                                  genre,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                          ],
                        ),
                      ],
                      if (manga.description.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          manga.description,
                          maxLines: _showDescription ? null : 4,
                          overflow: _showDescription
                              ? null
                              : TextOverflow.ellipsis,
                          style: TextStyle(
                            height: 1.6,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                        TextButton(
                          onPressed: () => setState(
                            () => _showDescription = !_showDescription,
                          ),
                          child: Text(
                            _showDescription
                                ? s.t('إخفاء', 'Show less')
                                : s.t('المزيد', 'Show more'),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                backgroundColor: context.soft.inset,
                                foregroundColor: context.soft.textPrimary,
                              ),
                              onPressed: () => controller.setInLibrary(
                                manga,
                                !manga.inLibrary,
                              ),
                              icon: Icon(
                                manga.inLibrary
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                              ),
                              label: Text(
                                manga.inLibrary ? s.inLibrary : s.addToLibrary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: continueChapter == null
                                  ? null
                                  : () => _openReader(continueChapter),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text(
                                allChapters.any((c) => c.read)
                                    ? s.continueReading
                                    : s.startReading,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (manga.inLibrary &&
                          controller.categories.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        TextButton.icon(
                          onPressed: () => _assignCategories(scope, s, manga),
                          icon: const Icon(Icons.label_outline_rounded),
                          label: Text(s.categories),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          selecting
                              ? s.t(
                                  '${_selected.length} محدد',
                                  '${_selected.length} selected',
                                )
                              : '${allChapters.length} ${s.chapters}',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (selecting) ...[
                        IconButton(
                          icon: const Icon(Icons.done_all_rounded),
                          tooltip: s.markRead,
                          onPressed: () => _bulk(scope, read: true),
                        ),
                        IconButton(
                          icon: const Icon(Icons.remove_done_rounded),
                          tooltip: s.markUnread,
                          onPressed: () => _bulk(scope, read: false),
                        ),
                        IconButton(
                          icon: const Icon(Icons.download_rounded),
                          tooltip: s.download,
                          onPressed: () => _bulkDownload(scope, manga),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(_selected.clear),
                        ),
                      ] else ...[
                        IconButton(
                          icon: const Icon(Icons.filter_list_rounded),
                          tooltip: s.filter,
                          onPressed: () => _chapterFilters(s),
                        ),
                        PopupMenuButton<ChapterSort>(
                          icon: const Icon(Icons.sort_rounded),
                          tooltip: s.sort,
                          initialValue: controller.settings.chapterSort,
                          onSelected: (v) => controller.updateSettings(
                            (st) => st.chapterSort = v,
                          ),
                          itemBuilder: (context) => [
                            CheckedPopupMenuItem(
                              value: ChapterSort.numberDesc,
                              checked:
                                  controller.settings.chapterSort ==
                                  ChapterSort.numberDesc,
                              child: Text(
                                s.t(
                                  'الرقم: الأحدث أولًا',
                                  'Number: newest first',
                                ),
                              ),
                            ),
                            CheckedPopupMenuItem(
                              value: ChapterSort.numberAsc,
                              checked:
                                  controller.settings.chapterSort ==
                                  ChapterSort.numberAsc,
                              child: Text(
                                s.t(
                                  'الرقم: الأقدم أولًا',
                                  'Number: oldest first',
                                ),
                              ),
                            ),
                            CheckedPopupMenuItem(
                              value: ChapterSort.dateDesc,
                              checked:
                                  controller.settings.chapterSort ==
                                  ChapterSort.dateDesc,
                              child: Text(
                                s.t(
                                  'التاريخ: الأحدث أولًا',
                                  'Date: newest first',
                                ),
                              ),
                            ),
                            CheckedPopupMenuItem(
                              value: ChapterSort.dateAsc,
                              checked:
                                  controller.settings.chapterSort ==
                                  ChapterSort.dateAsc,
                              child: Text(
                                s.t(
                                  'التاريخ: الأقدم أولًا',
                                  'Date: oldest first',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_loading && allChapters.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else if (_error != null && allChapters.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: ErrorState(
                      s: s,
                      message: sourceErrorMessage(s, _error!),
                      detail: sourceErrorDetail(_error!),
                      onRetry: _refresh,
                    ),
                  ),
                )
              else if (chapters.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: EmptyState(
                      icon: Icons.menu_book_outlined,
                      message: s.t('لا فصول مطابقة', 'No matching chapters'),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: chapters.length,
                  itemBuilder: (context, index) =>
                      _chapterTile(scope, s, manga, chapters[index]),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 48)),
            ],
          ),
        );
      },
    );
  }

  Widget _meta(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 16,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 5),
        Text(
          text,
          style: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _chapterTile(
    AppScope scope,
    S s,
    MangaItem manga,
    ChapterItem chapter,
  ) {
    final controller = scope.controller;
    final task = scope.downloads.taskFor(chapter.id);
    final selected = _selected.contains(chapter.id);
    final scheme = Theme.of(context).colorScheme;
    final subtitleParts = [
      if (chapter.dateUpload > 0) formatDate(chapter.dateUpload, s),
      if (chapter.scanlator.isNotEmpty) chapter.scanlator,
      if (chapter.language.isNotEmpty) chapter.language.toUpperCase(),
      if (!chapter.read && chapter.lastPageRead > 0)
        s.t(
          'توقفت عند صفحة ${chapter.lastPageRead + 1}',
          'Stopped at page ${chapter.lastPageRead + 1}',
        ),
    ];
    return PressScale(
      onTap: _selected.isNotEmpty
          ? () => _toggleSelect(chapter.id)
          : () => _openReader(chapter),
      onLongPress: () => _toggleSelect(chapter.id),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.14)
              : cardColor(context),
          borderRadius: BorderRadius.circular(18),
          boxShadow: softShadow(context, 4),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (chapter.bookmark) ...[
                        Icon(
                          Icons.bookmark_rounded,
                          size: 16,
                          color: context.soft.accentInk,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Expanded(
                        child: Text(
                          chapter.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: chapter.read
                                ? FontWeight.w400
                                : FontWeight.w700,
                            color: chapter.read
                                ? scheme.onSurfaceVariant
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (subtitleParts.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitleParts.join(' • '),
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (task != null) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: task.pagesTotal == 0 ? null : task.progress,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${task.pagesDone}/${task.pagesTotal}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (chapter.downloaded)
              IconButton(
                icon: const Icon(Icons.download_done_rounded),
                tooltip: s.t('حذف التنزيل', 'Delete download'),
                onPressed: () => scope.downloads.deleteDownload(manga, chapter),
              )
            else if (task != null)
              IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: s.cancel,
                onPressed: () => scope.downloads.cancel(chapter.id),
              )
            else
              IconButton(
                icon: const Icon(Icons.download_outlined),
                tooltip: s.download,
                onPressed: () => scope.downloads.enqueue(manga, chapter),
              ),
            PopupMenuButton<String>(
              onSelected: (value) {
                switch (value) {
                  case 'read':
                    controller.markChapterRead(chapter, true);
                  case 'unread':
                    controller.markChapterRead(chapter, false);
                  case 'bookmark':
                    controller.toggleBookmark(chapter);
                  case 'previousRead':
                    _markPreviousRead(scope, chapter);
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: chapter.read ? 'unread' : 'read',
                  child: Text(chapter.read ? s.markUnread : s.markRead),
                ),
                PopupMenuItem(
                  value: 'previousRead',
                  child: Text(
                    s.t('تعليم السابق كمقروء', 'Mark previous as read'),
                  ),
                ),
                PopupMenuItem(
                  value: 'bookmark',
                  child: Text(
                    chapter.bookmark
                        ? s.t('إلغاء الحفظ', 'Remove bookmark')
                        : s.t('حفظ الفصل', 'Bookmark chapter'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _toggleSelect(String id) => setState(() {
    _selected.contains(id) ? _selected.remove(id) : _selected.add(id);
  });

  void _bulk(AppScope scope, {required bool read}) {
    for (final id in _selected) {
      final chapter = scope.controller.chapterById[id];
      if (chapter != null) scope.controller.markChapterRead(chapter, read);
    }
    setState(_selected.clear);
  }

  void _bulkDownload(AppScope scope, MangaItem manga) {
    for (final id in _selected) {
      final chapter = scope.controller.chapterById[id];
      if (chapter != null) scope.downloads.enqueue(manga, chapter);
    }
    setState(_selected.clear);
  }

  void _markPreviousRead(AppScope scope, ChapterItem chapter) {
    final ordered = sortChapters(
      scope.controller.chaptersFor(widget.mangaId),
      ChapterSort.numberAsc,
    );
    for (final ch in ordered) {
      if (ch.id == chapter.id) break;
      ch.read = true;
    }
    scope.controller.touch();
  }

  Future<void> _chapterFilters(S s) async {
    await showModalBottomSheet<void>(
      context: context,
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
                  s.filter,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.t('غير المقروء فقط', 'Unread only')),
                  value: _unreadOnly,
                  onChanged: (v) {
                    setState(() => _unreadOnly = v);
                    setLocal(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.t('المنزّل فقط', 'Downloaded only')),
                  value: _downloadedOnly,
                  onChanged: (v) {
                    setState(() => _downloadedOnly = v);
                    setLocal(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.t('المحفوظة فقط', 'Bookmarked only')),
                  value: _bookmarkedOnly,
                  onChanged: (v) {
                    setState(() => _bookmarkedOnly = v);
                    setLocal(() {});
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _assignCategories(AppScope scope, S s, MangaItem manga) async {
    final controller = scope.controller;
    final chosen = {...manga.categoryIds};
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
    if (ok == true) controller.setMangaCategories(manga.id, chosen.toList());
  }
}
