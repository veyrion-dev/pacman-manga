import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/app_scope.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../core/strings.dart';
import '../services/image_cache.dart';
import 'common.dart';

/// Full-screen reader: pager (LTR/RTL/vertical) and webtoon modes,
/// pinch/double-tap zoom, tap zones, page slider, chapter navigation,
/// progress saving (skipped in incognito mode).
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.mangaId,
    required this.chapterId,
  });

  final String mangaId;
  final String chapterId;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  List<PageItem> _pages = const [];
  Object? _error;
  bool _loading = true;
  bool _chromeVisible = true;
  int _page = 0;
  PageController? _pageController;
  ScrollController? _scrollController;
  late String _chapterId;
  AppController? _controller;
  final Stopwatch _readingClock = Stopwatch();
  int _flushedSeconds = 0;

  @override
  void initState() {
    super.initState();
    _chapterId = widget.chapterId;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller = AppScope.of(context).controller;
    if (!_readingClock.isRunning) _readingClock.start();
  }

  void _flushReadingTime() {
    final total = _readingClock.elapsed.inSeconds;
    final delta = total - _flushedSeconds;
    if (delta > 0) {
      _flushedSeconds = total;
      _controller?.addReadingTime(widget.mangaId, delta);
    }
  }

  @override
  void dispose() {
    _flushReadingTime();
    _readingClock.stop();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _pageController?.dispose();
    _scrollController?.dispose();
    super.dispose();
  }

  AppScope get _scope => AppScope.of(context);
  MangaItem? get _manga => _scope.controller.mangaById[widget.mangaId];
  ChapterItem? get _chapter => _scope.controller.chapterById[_chapterId];

  /// Chapters in reading order (ascending), for prev/next navigation.
  List<ChapterItem> get _orderedChapters => sortChapters(
    _scope.controller.chaptersFor(widget.mangaId),
    ChapterSort.numberAsc,
  );

  Future<void> _load() async {
    final manga = _manga;
    final chapter = _chapter;
    if (manga == null || chapter == null) {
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
    try {
      var pages = await _scope.downloads.downloadedPages(manga, chapter);
      if (pages == null) {
        final source = _scope.controller.sources[manga.sourceId];
        if (source == null) {
          throw StateError('source-not-installed');
        }
        pages = await source.pages(chapter);
      }
      if (!mounted) return;
      final startPage = chapter.read
          ? 0
          : chapter.lastPageRead.clamp(0, pages.isEmpty ? 0 : pages.length - 1);
      setState(() {
        _pages = pages!;
        _page = startPage;
        _loading = false;
      });
      _pageController?.dispose();
      _pageController = PageController(initialPage: startPage);
      _scrollController?.dispose();
      _scrollController = ScrollController();
      if (pages.isNotEmpty) {
        _scope.controller.saveProgress(chapter, startPage, pages.length);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  void _onPageChanged(int page) {
    _flushReadingTime();
    setState(() => _page = page);
    final chapter = _chapter;
    if (chapter != null) {
      _scope.controller.saveProgress(chapter, page, _pages.length);
    }
  }

  void _goToPage(int page) {
    final target = page.clamp(0, _pages.length - 1);
    final mode = _scope.controller.settings.readerMode;
    if (mode == ReaderMode.webtoon) {
      final height = MediaQuery.of(context).size.height;
      _scrollController?.animateTo(
        target * height * 0.9,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      );
      _onPageChanged(target);
    } else {
      _pageController?.animateToPage(
        target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOut,
      );
    }
  }

  void _turnPage(int delta) {
    final mode = _scope.controller.settings.readerMode;
    if (mode == ReaderMode.webtoon) {
      _goToPage(_page + delta);
      return;
    }
    if (delta > 0) {
      _pageController?.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    } else {
      _pageController?.previousPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  void _openChapter(ChapterItem chapter) {
    setState(() => _chapterId = chapter.id);
    _load();
  }

  ChapterItem? _siblingChapter(int delta) {
    final ordered = _orderedChapters;
    final index = ordered.indexWhere((c) => c.id == _chapterId);
    if (index < 0) return null;
    final target = index + delta;
    if (target < 0 || target >= ordered.length) return null;
    return ordered[target];
  }

  Color _background() => switch (_scope.controller.settings.readerBackground) {
    'white' => Colors.white,
    'gray' => const Color(0xFF3A3A42),
    _ => Colors.black,
  };

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final s = scope.strings(context);
    final manga = _manga;
    final chapter = _chapter;
    return ListenableBuilder(
      listenable: scope.controller,
      builder: (context, _) {
        final mode = scope.controller.settings.readerMode;
        return Scaffold(
          backgroundColor: _background(),
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (_loading)
                const Center(child: CircularProgressIndicator())
              else if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.cloud_off_rounded,
                          size: 56,
                          color: Colors.white54,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          sourceErrorMessage(s, _error!),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(s.retry),
                        ),
                      ],
                    ),
                  ),
                )
              else if (mode == ReaderMode.webtoon)
                _webtoonView()
              else
                _pagerView(mode),
              // Tap zones: sides turn pages, centre toggles chrome.
              if (!_loading && _error == null)
                Positioned.fill(
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () => _tapZone(left: true),
                        ),
                      ),
                      Expanded(
                        flex: 4,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () =>
                              setState(() => _chromeVisible = !_chromeVisible),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () => _tapZone(left: false),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_chromeVisible) _topBar(s, manga, chapter),
              if (_chromeVisible && _pages.isNotEmpty) _bottomBar(s, mode),
            ],
          ),
        );
      },
    );
  }

  void _tapZone({required bool left}) {
    final settings = _scope.controller.settings;
    // In RTL pager, tapping left advances (manga direction).
    var forward = settings.readerMode == ReaderMode.pagerRtl ? left : !left;
    if (settings.invertTapZones) forward = !forward;
    if (forward && _page >= _pages.length - 1) {
      final next = _siblingChapter(1);
      if (next != null) _openChapter(next);
      return;
    }
    if (!forward && _page <= 0) {
      final prev = _siblingChapter(-1);
      if (prev != null) _openChapter(prev);
      return;
    }
    _turnPage(forward ? 1 : -1);
  }

  Widget _pagerView(ReaderMode mode) {
    return PageView.builder(
      controller: _pageController,
      reverse: mode == ReaderMode.pagerRtl,
      scrollDirection: mode == ReaderMode.vertical
          ? Axis.vertical
          : Axis.horizontal,
      itemCount: _pages.length,
      onPageChanged: _onPageChanged,
      itemBuilder: (context, index) =>
          _ZoomablePage(page: _pages[index], priority: (index - _page).abs()),
    );
  }

  Widget _webtoonView() {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        final height = MediaQuery.of(context).size.height;
        final approx = (notification.metrics.pixels / (height * 0.9))
            .round()
            .clamp(0, _pages.length - 1);
        if (approx != _page) _onPageChanged(approx);
        return false;
      },
      child: ListView.builder(
        controller: _scrollController,
        itemCount: _pages.length,
        itemBuilder: (context, index) => _PageImage(
          page: _pages[index],
          fit: BoxFit.fitWidth,
          priority: (index - _page).abs(),
        ),
      ),
    );
  }

  Widget _topBar(S s, MangaItem? manga, ChapterItem? chapter) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + 8,
          left: 12,
          right: 12,
        ),
        child: GlassSurface(
          radius: 26,
          tint: const Color(0xFF12172B),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                onPressed: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      manga?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      chapter?.name ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(
                  chapter?.bookmark == true
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  color: Colors.white,
                ),
                onPressed: chapter == null
                    ? null
                    : () => _scope.controller.toggleBookmark(chapter),
              ),
              IconButton(
                icon: const Icon(Icons.tune_rounded, color: Colors.white),
                tooltip: s.reader,
                onPressed: () => _readerSettings(s),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(S s, ReaderMode mode) {
    final prev = _siblingChapter(-1);
    final next = _siblingChapter(1);
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Padding(
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          bottom: MediaQuery.of(context).padding.bottom + 12,
        ),
        child: GlassSurface(
          radius: 26,
          tint: const Color(0xFF12172B),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.skip_previous_rounded,
                      color: Colors.white,
                    ),
                    tooltip: s.previousChapter,
                    onPressed: prev == null ? null : () => _openChapter(prev),
                  ),
                  Text(
                    '${_page + 1} / ${_pages.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Expanded(
                    child: Directionality(
                      textDirection: mode == ReaderMode.pagerRtl
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      child: Slider(
                        value: _page.toDouble(),
                        min: 0,
                        max: (_pages.length - 1).toDouble().clamp(1, 1e9),
                        divisions: _pages.length > 1 ? _pages.length - 1 : null,
                        onChanged: (v) => _goToPage(v.round()),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_next_rounded,
                      color: Colors.white,
                    ),
                    tooltip: s.nextChapter,
                    onPressed: next == null ? null : () => _openChapter(next),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _readerSettings(S s) async {
    final controller = _scope.controller;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          final settings = controller.settings;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.reader,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (mode, label) in [
                        (
                          ReaderMode.pagerRtl,
                          s.t('صفحات يمين لليسار', 'Pager RTL'),
                        ),
                        (
                          ReaderMode.pagerLtr,
                          s.t('صفحات يسار لليمين', 'Pager LTR'),
                        ),
                        (
                          ReaderMode.vertical,
                          s.t('صفحات عمودية', 'Vertical pager'),
                        ),
                        (ReaderMode.webtoon, s.t('ويبتون', 'Webtoon')),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: settings.readerMode == mode,
                          onSelected: (_) {
                            controller.updateSettings(
                              (st) => st.readerMode = mode,
                            );
                            setLocal(() {});
                            // Rebuild pager around the current page.
                            _pageController?.dispose();
                            _pageController = PageController(
                              initialPage: _page,
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    s.t('خلفية القارئ', 'Reader background'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (value, label) in [
                        ('black', s.t('أسود', 'Black')),
                        ('gray', s.t('رمادي', 'Gray')),
                        ('white', s.t('أبيض', 'White')),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: settings.readerBackground == value,
                          onSelected: (_) {
                            controller.updateSettings(
                              (st) => st.readerBackground = value,
                            );
                            setLocal(() {});
                          },
                        ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.t('عكس مناطق اللمس', 'Invert tap zones')),
                    value: settings.invertTapZones,
                    onChanged: (v) {
                      controller.updateSettings((st) => st.invertTapZones = v);
                      setLocal(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.incognito),
                    subtitle: Text(
                      s.t(
                        'لا يُحفظ التقدم ولا السجل',
                        'Progress and history are not saved',
                      ),
                    ),
                    value: settings.incognito,
                    onChanged: (v) {
                      controller.updateSettings((st) => st.incognito = v);
                      setLocal(() {});
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PageImage extends StatefulWidget {
  const _PageImage({
    required this.page,
    this.fit = BoxFit.contain,
    this.priority = 0,
  });
  final PageItem page;
  final BoxFit fit;

  /// Distance from current page: nearer pages load first, max 3 parallel
  /// (Ahmed's order — never the whole chapter at once).
  final int priority;
  @override
  State<_PageImage> createState() => _PageImageState();
}

class _PageImageState extends State<_PageImage> {
  Future<File>? _future;
  bool _cancelled = false;
  @override
  void initState() {
    super.initState();
    final page = widget.page;
    if (!page.isLocal && page.imageUrl.isNotEmpty) {
      _future = readerPageQueue.add(() async {
        if (_cancelled) throw StateError('page disposed before load');
        return appImageCache.fileFor(page.imageUrl, headers: page.headers);
      }, priority: widget.priority);
    }
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget error() => Container(
      color: Colors.black,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, color: Colors.white54, size: 44),
          SizedBox(height: 10),
          Text('Page failed to load', style: TextStyle(color: Colors.white70)),
        ],
      ),
    );
    if (widget.page.isLocal) {
      return Image.file(
        File(widget.page.filePath),
        fit: widget.fit,
        errorBuilder: (_, _, _) => error(),
      );
    }
    return FutureBuilder<File>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return error();
        if (!snap.hasData) {
          return Container(
            color: Colors.black,
            alignment: Alignment.center,
            child: const CircularProgressIndicator(),
          );
        }
        return Image.file(
          snap.data!,
          fit: widget.fit,
          errorBuilder: (_, _, _) => error(),
        );
      },
    );
  }
}

/// Pinch zoom + double-tap zoom for pager pages. Tap zones live in the
/// parent overlay, so this only handles scale gestures.
class _ZoomablePage extends StatefulWidget {
  const _ZoomablePage({required this.page, this.priority = 0});

  final PageItem page;
  final int priority;

  @override
  State<_ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<_ZoomablePage> {
  final _transform = TransformationController();
  TapDownDetails? _doubleTapDetails;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _doubleTapDetails = d,
      onDoubleTap: () {
        final current = _transform.value.getMaxScaleOnAxis();
        if (current > 1.05) {
          _transform.value = Matrix4.identity();
        } else {
          final pos = _doubleTapDetails?.localPosition ?? Offset.zero;
          _transform.value = Matrix4.identity()
            ..translateByDouble(-pos.dx, -pos.dy, 0, 1)
            ..scaleByDouble(2.2, 2.2, 2.2, 1);
        }
      },
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 5,
        child: Center(
          child: _PageImage(page: widget.page, priority: widget.priority),
        ),
      ),
    );
  }
}
