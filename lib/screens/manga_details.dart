import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/models.dart';
import '../core/motion.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/cover_palette.dart';
import '../services/extension_bridge.dart';
import '../services/recommendations.dart';
import 'common.dart';
import 'cover_zoom.dart';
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
  int _tab = 1; // description first on entry (Ahmed v1.8.0); 0 chapters
  Future<List<Recommendation>>? _recommendations;
  bool _unreadOnly = false;
  bool _downloadedOnly = false;
  bool _bookmarkedOnly = false;
  final Set<String> _selected = {};

  /// Cover-derived palette for this build (null = theme accent).
  /// Set by CoverAccentBuilder before the scaffold builds.
  CoverPalette? _dyn;

  Color _accent(BuildContext context) => _dyn?.accent ?? context.soft.accent;
  Color _onAccent(BuildContext context) =>
      _dyn?.onAccent ?? context.soft.onAccent;
  Color _ink(BuildContext context) => _dyn?.ink ?? context.soft.accentInk;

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
        final soft = context.soft;
        return CoverAccentBuilder(
          coverUrl: manga.coverUrl,
          coverPath: manga.coverPath,
          enabled:
              controller.settings.dynamicCoverColors &&
              !controller.settings.hideCovers,
          cacheOnly: controller.settings.dataSaver,
          fallback: CoverPalette(
            seed: soft.accent,
            accent: soft.accent,
            onAccent: soft.onAccent,
            ink: soft.accentInk,
          ),
          builder: (context, palette) {
            _dyn = palette;
            return Scaffold(
              body: CustomScrollView(
                slivers: [
                  SliverAppBar(
                    expandedHeight: 360,
                    pinned: true,
                    elevation: 0,
                    scrolledUnderElevation: 0,
                    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                    leading: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 12),
                      child: Center(
                        child: _glassBtn(
                          Directionality.of(context) == TextDirection.rtl
                              ? PacIconName.chevronRight
                              : PacIconName.chevronLeft,
                          tooltip: s.t('رجوع', 'Back'),
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                    ),
                    flexibleSpace: FlexibleSpaceBar(
                      background: Stack(
                        fit: StackFit.expand,
                        children: [
                          CoverImage(manga: manga, radius: 0),
                          BackdropFilter(
                            filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                            child: Container(
                              color: Theme.of(context).scaffoldBackgroundColor
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                          Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  (_dyn?.seed ?? Colors.black).withValues(
                                    alpha: _dyn == null ? 0.30 : 0.55,
                                  ),
                                  (_dyn?.seed ?? Colors.transparent).withValues(
                                    alpha: _dyn == null ? 0.0 : 0.22,
                                  ),
                                  Theme.of(context).scaffoldBackgroundColor,
                                ],
                                stops: const [0, 0.5, 1],
                              ),
                            ),
                          ),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(22),
                                  boxShadow: softShadow(context, 7),
                                ),
                                child: SizedBox(
                                  width: 148,
                                  height: 212,
                                  child: GestureDetector(
                                    onTap: () => openCoverZoom(
                                      context,
                                      title: manga.title,
                                      coverUrl: manga.coverUrl,
                                    ),
                                    child: HeroCover(
                                      tag: manga.id,
                                      child: CoverImage(
                                        manga: manga,
                                        radius: 22,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    actions: [
                      if (manga.url.startsWith('http')) ...[
                        _glassBtn(
                          PacIconName.globe,
                          tooltip: s.t('فتح في المتصفح', 'Open in browser'),
                          onTap: () => launchUrl(
                            Uri.parse(manga.url),
                            mode: LaunchMode.externalApplication,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      _glassBtn(
                        PacIconName.refresh,
                        tooltip: s.retry,
                        onTap: _refresh,
                      ),
                      const SizedBox(width: 12),
                    ],
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          CopyableTitle(
                            title: manga.title,
                            copiedMessage: s.t(
                              'تم نسخ العنوان',
                              'Title copied',
                            ),
                            style: const TextStyle(
                              fontSize: 27,
                              fontWeight: FontWeight.w800,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (manga.author.isNotEmpty)
                                _capsule(manga.author, icon: PacIconName.book),
                              if (manga.artist.isNotEmpty &&
                                  manga.artist != manga.author)
                                _capsule(
                                  manga.artist,
                                  icon: PacIconName.palette,
                                ),
                              _capsule(
                                statusLabel(s, manga.status),
                                icon: PacIconName.flame,
                              ),
                              _capsule(
                                controller.sources[manga.sourceId]?.name ??
                                    manga.sourceId,
                                icon: PacIconName.globe,
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: _accent(context),
                              foregroundColor: _onAccent(context),
                              minimumSize: const Size.fromHeight(56),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                              textStyle: const TextStyle(
                                fontFamily: 'NotoKufiArabic',
                                fontFamilyFallback: [
                                  'NotoNaskhArabic',
                                  'Roboto',
                                ],
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            onPressed: continueChapter == null
                                ? null
                                : () => _openReader(continueChapter),
                            icon: PacIcon(
                              PacIconName.play,
                              size: 20,
                              color: _onAccent(context),
                              filled: true,
                            ),
                            label: Text(
                              continueChapter == null
                                  ? s.startReading
                                  : '${allChapters.any((c) => c.read) ? s.continueReading : s.startReading}'
                                        ' — ${continueChapter.number > 0 ? '${s.chapter} ${_fmtNumber(continueChapter.number)}' : continueChapter.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (allChapters.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    s.t(
                                      'قرأت ${allChapters.where((c) => c.read).length} من ${allChapters.length} فصلًا',
                                      'Read ${allChapters.where((c) => c.read).length} of ${allChapters.length} chapters',
                                    ),
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: context.soft.textSecondary,
                                    ),
                                  ),
                                ),
                                if (controller.settings.showProgressBar)
                                  Text(
                                    '${(allChapters.where((c) => c.read).length / allChapters.length * 100).round()}%',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: _ink(context),
                                    ),
                                  ),
                              ],
                            ),
                            if (controller.settings.showProgressBar) ...[
                              const SizedBox(height: 7),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value:
                                      allChapters.where((c) => c.read).length /
                                      allChapters.length,
                                  minHeight: 6,
                                  backgroundColor: context.soft.inset,
                                  color: _accent(context),
                                ),
                              ),
                            ],
                          ],
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: PressScale(
                                  onTap: () => controller.setInLibrary(
                                    manga,
                                    !manga.inLibrary,
                                  ),
                                  child: SoftSurface(
                                    radius: 999,
                                    depth: 3,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 13,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        PacIcon(
                                          PacIconName.bookmark,
                                          size: 19,
                                          color: manga.inLibrary
                                              ? _ink(context)
                                              : context.soft.textPrimary,
                                          filled: manga.inLibrary,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            manga.inLibrary
                                                ? s.inLibrary
                                                : s.addToLibrary,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (manga.inLibrary &&
                                  controller.categories.isNotEmpty) ...[
                                const SizedBox(width: 10),
                                Expanded(
                                  child: PressScale(
                                    onTap: () =>
                                        _assignCategories(scope, s, manga),
                                    child: SoftSurface(
                                      radius: 999,
                                      depth: 3,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 13,
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          PacIcon(
                                            PacIconName.layers,
                                            size: 19,
                                            color: context.soft.textPrimary,
                                          ),
                                          const SizedBox(width: 8),
                                          Flexible(
                                            child: Text(
                                              s.categories,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 18),
                          _directionRow(scope, s, manga),
                        ],
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
                      child: Row(
                        children: [
                          _tabButton(s.description, 1, PacIconName.book),
                          const SizedBox(width: 10),
                          _tabButton(s.chapters, 0, PacIconName.list),
                        ],
                      ),
                    ),
                  ),
                  if (_tab == 1)
                    SliverToBoxAdapter(child: _descriptionTab(scope, s, manga))
                  else ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 22, 16, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                selecting
                                    ? s.t(
                                        '${_selected.length} محدد',
                                        '${_selected.length} selected',
                                      )
                                    : s.chapters,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (!selecting) ...[
                              _capsule('${allChapters.length}', accent: true),
                              const SizedBox(width: 8),
                            ],
                            if (selecting) ...[
                              _glassBtn(
                                PacIconName.check,
                                tooltip: s.markRead,
                                filled: true,
                                onTap: () => _bulk(scope, read: true),
                              ),
                              const SizedBox(width: 8),
                              _glassBtn(
                                PacIconName.eyeOff,
                                tooltip: s.markUnread,
                                onTap: () => _bulk(scope, read: false),
                              ),
                              const SizedBox(width: 8),
                              _glassBtn(
                                PacIconName.download,
                                tooltip: s.download,
                                onTap: () => _bulkDownload(scope, manga),
                              ),
                              const SizedBox(width: 8),
                              _glassBtn(
                                PacIconName.close,
                                tooltip: s.cancel,
                                onTap: () => setState(_selected.clear),
                              ),
                            ] else ...[
                              _glassBtn(
                                PacIconName.filter,
                                tooltip: s.filter,
                                filled:
                                    _unreadOnly ||
                                    _downloadedOnly ||
                                    _bookmarkedOnly,
                                onTap: () => _chapterFilters(s),
                              ),
                              const SizedBox(width: 8),
                              PopupMenuButton<ChapterSort>(
                                tooltip: s.sort,
                                initialValue: controller.settings.chapterSort,
                                onSelected: (v) => controller.updateSettings(
                                  (st) => st.chapterSort = v,
                                ),
                                child: SoftSurface(
                                  radius: 999,
                                  depth: 3,
                                  padding: const EdgeInsets.all(10),
                                  child: PacIcon(
                                    PacIconName.sort,
                                    size: 20,
                                    color: context.soft.textPrimary,
                                  ),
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
                            message: s.t(
                              'لا فصول مطابقة',
                              'No matching chapters',
                            ),
                          ),
                        ),
                      )
                    else
                      SliverList.builder(
                        itemCount: chapters.length,
                        itemBuilder: (context, index) =>
                            _chapterTile(scope, s, manga, chapters[index]),
                      ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 48)),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _tabButton(String label, int index, PacIconName icon) {
    final selected = _tab == index;
    final t = context.soft;
    return Expanded(
      child: PressScale(
        onTap: () => setState(() {
          _tab = index;
          if (index == 1) _recommendations ??= _loadRecommendations();
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13),
          decoration: BoxDecoration(
            color: selected ? _accent(context) : t.base,
            borderRadius: BorderRadius.circular(999),
            boxShadow: selected ? const [] : t.raised(3),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              PacIcon(
                icon,
                size: 18,
                color: selected ? _onAccent(context) : t.textPrimary,
                filled: selected,
              ),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: selected ? _onAccent(context) : t.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<List<Recommendation>> _loadRecommendations() async {
    final scope = _scope;
    final manga = _manga;
    if (manga == null) return const [];
    final controller = scope.controller;
    final source = controller.sources[manga.sourceId];
    final candidates = source == null
        ? <MangaItem>[]
        : await fetchSourceCandidates(source, manga);
    // Local library titles also feed the taste ranking pool.
    candidates.addAll(controller.libraryManga);
    final taste = TasteProfile.learn(
      library: controller.libraryManga,
      chaptersByManga: {
        for (final m in controller.libraryManga)
          m.id: controller.chaptersFor(m.id),
      },
    );
    return rankRecommendations(
      seed: manga,
      candidates: candidates,
      taste: taste,
      excludeIds: controller.libraryManga.map((m) => m.id).toSet(),
    );
  }

  Widget _descriptionTab(AppScope scope, S s, MangaItem manga) {
    final t = context.soft;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (manga.genres.isNotEmpty) ...[
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final genre in manga.genres) _capsule(genre, tinted: true),
              ],
            ),
            const SizedBox(height: 16),
          ],
          Text(
            manga.description.isEmpty
                ? s.t('لا وصف متاح لهذا العمل.', 'No description available.')
                : manga.description,
            style: TextStyle(height: 1.7, fontSize: 15, color: t.textPrimary),
          ),
          const SizedBox(height: 26),
          Row(
            children: [
              PacIcon(
                PacIconName.sparkles,
                size: 20,
                color: _ink(context),
                filled: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  s.t('التوصيات', 'Recommendations'),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            s.t(
              'من نفس المصدر، ومرتبة حسب ذوقك المتعلم على جهازك فقط.',
              'From the same source, ranked by taste learned on your device only.',
            ),
            style: TextStyle(fontSize: 12.5, color: t.textSecondary),
          ),
          const SizedBox(height: 14),
          FutureBuilder<List<Recommendation>>(
            future: _recommendations ??= _loadRecommendations(),
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final recs = snap.data ?? const <Recommendation>[];
              if (recs.isEmpty) {
                return EmptyState(
                  icon: Icons.auto_awesome_outlined,
                  message: s.t(
                    'لا توصيات بعد. اقرأ أكثر وستتعلم الخوارزمية ذوقك.',
                    'No recommendations yet. Read more and the algorithm will learn your taste.',
                  ),
                );
              }
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.52,
                ),
                itemCount: recs.length,
                itemBuilder: (context, i) {
                  final rec = recs[i];
                  final reasons = s.ar ? rec.reasonsAr : rec.reasonsEn;
                  return PressScale(
                    onTap: () {
                      scope.controller.upsertManga(rec.manga);
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              MangaDetailsScreen(mangaId: rec.manga.id),
                        ),
                      );
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: CoverImage(manga: rec.manga, radius: 18),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          rec.manga.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            height: 1.3,
                          ),
                        ),
                        if (reasons.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          _capsule(reasons.first, tinted: true),
                        ],
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }

  String _fmtNumber(double n) => n == n.roundToDouble() ? '${n.toInt()}' : '$n';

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
          padding: const EdgeInsets.all(10),
          child: PacIcon(
            icon,
            size: 20,
            color: filled ? _ink(context) : t.textPrimary,
            filled: filled,
          ),
        ),
      ),
    );
  }

  Widget _capsule(
    String label, {
    PacIconName? icon,
    bool accent = false,
    bool tinted = false,
  }) {
    final t = context.soft;
    final fg = accent
        ? _onAccent(context)
        : tinted && _dyn != null
        ? _ink(context)
        : t.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: accent
            ? _accent(context)
            : tinted && _dyn != null
            ? _dyn!.seed.withValues(alpha: 0.18)
            : t.inset.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(999),
        border: tinted && _dyn != null
            ? Border.all(color: _dyn!.seed.withValues(alpha: 0.45))
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            PacIcon(icon, size: 14, color: fg, filled: accent),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _directionRow(AppScope scope, S s, MangaItem manga) {
    final controller = scope.controller;
    final current = controller.settings.perMangaDirection[manga.id];
    final options = <(String?, String)>[
      (null, s.t('تلقائي', 'Auto')),
      (ReaderMode.pagerLtr.name, 'LTR'),
      (ReaderMode.pagerRtl.name, 'RTL'),
      (ReaderMode.vertical.name, s.t('عمودي', 'Vertical')),
      (ReaderMode.webtoon.name, s.t('ويبتون', 'Webtoon')),
    ];
    final t = context.soft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.t('اتجاه القراءة لهذا العمل', 'Reading direction for this title'),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: t.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (value, label) in options)
              PressScale(
                onTap: () => controller.updateSettings((st) {
                  final map = {...st.perMangaDirection};
                  if (value == null) {
                    map.remove(manga.id);
                  } else {
                    map[manga.id] = value;
                  }
                  st.perMangaDirection = map;
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: current == value ? _accent(context) : t.base,
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: current == value ? const [] : t.raised(2.5),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: current == value
                          ? _onAccent(context)
                          : t.textPrimary,
                    ),
                  ),
                ),
              ),
          ],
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
        padding: const EdgeInsets.fromLTRB(16, 13, 8, 13),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.14)
              : cardColor(context),
          borderRadius: BorderRadius.circular(22),
          boxShadow: softShadow(context, 2.5),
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
                        PacIcon(
                          PacIconName.bookmark,
                          size: 16,
                          color: _ink(context),
                          filled: true,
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
                  if (chapter.read ||
                      chapter.bookmark ||
                      chapter.downloaded) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (chapter.read)
                          _capsule(s.read, icon: PacIconName.check),
                        if (chapter.bookmark)
                          _capsule(
                            s.t('محفوظ', 'Bookmarked'),
                            icon: PacIconName.bookmark,
                          ),
                        if (chapter.downloaded)
                          _capsule(
                            s.downloaded,
                            icon: PacIconName.download,
                            accent: true,
                          ),
                      ],
                    ),
                  ],
                  if (task != null) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: task.pagesTotal == 0 ? null : task.progress,
                      borderRadius: BorderRadius.circular(99),
                      color: _accent(context),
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
              _glassBtn(
                PacIconName.trash,
                tooltip: s.t('حذف التنزيل', 'Delete download'),
                onTap: () => scope.downloads.deleteDownload(manga, chapter),
              )
            else if (task != null)
              _glassBtn(
                PacIconName.close,
                tooltip: s.cancel,
                onTap: () => scope.downloads.cancel(chapter.id),
              )
            else
              _glassBtn(
                PacIconName.download,
                tooltip: s.download,
                onTap: () => scope.downloads.enqueue(manga, chapter),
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
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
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
