import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/downloads.dart';
import '../services/image_cache.dart';
import 'common.dart';

/// Icons from lib/core/icons.dart (part A): PacIcon / GlassCircleButton
/// / CapsuleBadge.

/// Native device bridge (MainActivity): keep-awake flag + volume keys.
/// Dart -> native: `setKeepAwake(bool)`, `setVolumeKeysEnabled(bool)`.
/// Native -> Dart: `volumeKey` with argument `'up'` / `'down'`.
const MethodChannel readerDeviceChannel = MethodChannel('pacman_manga/device');

/// Page-fit setting (`screen|width|height|original`) as a [BoxFit].
BoxFit readerPageFitBoxFit(String fit) => switch (fit) {
  'width' => BoxFit.fitWidth,
  'height' => BoxFit.fitHeight,
  'original' => BoxFit.none,
  _ => BoxFit.contain,
};

/// Volume-down turns forward, volume-up back (Mihon convention);
/// [invert] swaps them.
bool volumeKeyGoesForward(String key, bool invert) {
  final forward = key == 'down';
  return invert ? !forward : forward;
}

/// Per-manga direction override (`ReaderMode.name`) or the global mode.
ReaderMode readerModeFor(AppSettings settings, String mangaId) {
  final saved = settings.perMangaDirection[mangaId];
  return ReaderMode.values.firstWhere(
    (m) => m.name == saved,
    orElse: () => settings.readerMode,
  );
}

/// Full-screen reader: black page, floating glass chrome, pager
/// (LTR/RTL/vertical) and webtoon modes, pinch/double-tap zoom, tap
/// zones, volume-key paging, keep-screen-awake, page slider, chapter
/// navigation, progress saving (skipped in incognito mode).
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
  DownloadManager? _downloads;
  final Stopwatch _readingClock = Stopwatch();
  int _flushedSeconds = 0;

  /// Effective mode: per-manga override wins over the global setting.
  ReaderMode? _mode;

  /// Reader page queue, rebuilt when the preload cap changes. Cap is
  /// `settings.effectivePreload` (1-3, data saver forces 1): never the
  /// whole chapter at once.
  PriorityQueue? _queue;
  int _queueCap = 0;

  Timer? _keepAwakeTimer;
  String _deviceSyncKey = '';

  /// Finished + downloaded chapters to delete when leaving them
  /// (delete-after-read). Deleting on exit, not on the last page, so
  /// the page on screen never loses its file underneath the reader.
  final Set<String> _pendingDeleteChapterIds = {};

  @override
  void initState() {
    super.initState();
    _chapterId = widget.chapterId;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    readerDeviceChannel.setMethodCallHandler(_onDeviceCall);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    if (_controller != scope.controller) {
      _controller?.removeListener(_syncDeviceSettings);
      _controller = scope.controller;
      _controller!.addListener(_syncDeviceSettings);
    }
    _downloads = scope.downloads;
    _mode ??= readerModeFor(scope.controller.settings, widget.mangaId);
    if (!_readingClock.isRunning) _readingClock.start();
    _syncDeviceSettings();
  }

  AppSettings get _settings => _controller!.settings;
  ReaderMode get _effectiveMode => _mode ?? _settings.readerMode;

  Duration get _animDuration => _settings.reduceMotion
      ? Duration.zero
      : const Duration(milliseconds: 300);

  // ---- Native device bridge -------------------------------------------

  Future<void> _invokeDevice(String method, Object? argument) async {
    try {
      await readerDeviceChannel.invokeMethod<void>(method, argument);
    } on MissingPluginException {
      // Desktop/tests: no native side, reader still works.
    } on PlatformException {
      // Never let a device-flag failure break reading.
    }
  }

  /// Applies keep-awake + volume-key settings to the native side.
  /// Runs on open and whenever settings change while reading.
  void _syncDeviceSettings() {
    final controller = _controller;
    if (controller == null) return;
    final settings = controller.settings;
    final key =
        '${settings.keepScreenAwake}|${settings.keepAwakeMinutes}|'
        '${settings.volumeKeys}';
    if (key == _deviceSyncKey) return;
    _deviceSyncKey = key;
    unawaited(_invokeDevice('setVolumeKeysEnabled', settings.volumeKeys));
    if (settings.keepScreenAwake) {
      _armKeepAwake();
    } else {
      _keepAwakeTimer?.cancel();
      _keepAwakeTimer = null;
      unawaited(_invokeDevice('setKeepAwake', false));
    }
  }

  /// Keep-awake on; with a timeout, it switches itself off after that
  /// many minutes without a page turn (page turns re-arm it).
  void _armKeepAwake() {
    final settings = _settings;
    if (!settings.keepScreenAwake) return;
    unawaited(_invokeDevice('setKeepAwake', true));
    _keepAwakeTimer?.cancel();
    _keepAwakeTimer = null;
    if (settings.keepAwakeMinutes > 0) {
      _keepAwakeTimer = Timer(
        Duration(minutes: settings.keepAwakeMinutes),
        () => unawaited(_invokeDevice('setKeepAwake', false)),
      );
    }
  }

  Future<Object?> _onDeviceCall(MethodCall call) async {
    if (call.method != 'volumeKey' || !mounted) return null;
    final argument = call.arguments;
    final key = argument is String
        ? argument
        : argument is Map
        ? '${argument['direction'] ?? ''}'
        : '';
    if ((key != 'up' && key != 'down') || _pages.isEmpty) return null;
    if (!_settings.volumeKeys) return null;
    _advance(volumeKeyGoesForward(key, _settings.volumeKeysInvert));
    return null;
  }

  // ---- Lifecycle --------------------------------------------------------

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
    _keepAwakeTimer?.cancel();
    unawaited(_invokeDevice('setKeepAwake', false));
    unawaited(_invokeDevice('setVolumeKeysEnabled', false));
    readerDeviceChannel.setMethodCallHandler(null);
    _controller?.removeListener(_syncDeviceSettings);
    _flushPendingDeletes();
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

  PriorityQueue _queueFor(int cap) {
    final clamped = cap.clamp(1, 3);
    if (_queue == null || _queueCap != clamped) {
      _queue = PriorityQueue(clamped);
      _queueCap = clamped;
    }
    return _queue!;
  }

  /// Warms the next [AppSettings.effectivePreload] pages through the
  /// capped queue, nearest first. The image cache dedupes in-flight
  /// requests, so the page widgets share these fetches.
  void _preloadAhead() {
    final preload = _settings.effectivePreload.clamp(1, 3);
    final queue = _queueFor(preload);
    for (var delta = 1; delta <= preload; delta++) {
      final index = _page + delta;
      if (index >= _pages.length) break;
      final page = _pages[index];
      if (page.isLocal || page.imageUrl.isEmpty) continue;
      unawaited(
        queue
            .add(
              () => appImageCache.fileFor(page.imageUrl, headers: page.headers),
              priority: delta,
            )
            .then((_) {}, onError: (_) {}),
      );
    }
  }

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
        _maybeMarkDeleteAfterRead(chapter, startPage);
        _preloadAhead();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  /// Delete-after-read: a finished (read-marked) downloaded chapter is
  /// queued for deletion when the reader leaves it. Incognito never
  /// marks read, so it never deletes.
  void _maybeMarkDeleteAfterRead(ChapterItem chapter, int page) {
    if (!_settings.deleteAfterRead || _settings.incognito) return;
    if (chapter.read && chapter.downloaded && page >= _pages.length - 1) {
      _pendingDeleteChapterIds.add(chapter.id);
    }
  }

  void _flushPendingDeletes({String? exceptChapterId}) {
    final controller = _controller;
    final downloads = _downloads;
    if (controller == null || downloads == null) return;
    final manga = controller.mangaById[widget.mangaId];
    if (manga == null) return;
    for (final id in _pendingDeleteChapterIds.toList()) {
      if (id == exceptChapterId) continue;
      _pendingDeleteChapterIds.remove(id);
      final chapter = controller.chapterById[id];
      if (chapter != null && chapter.downloaded) {
        unawaited(
          downloads
              .deleteChapterDownload(manga, chapter)
              .then((_) {}, onError: (_) {}),
        );
      }
    }
  }

  void _onPageChanged(int page) {
    _flushReadingTime();
    if (mounted) setState(() => _page = page);
    final chapter = _chapter;
    if (chapter != null) {
      _scope.controller.saveProgress(chapter, page, _pages.length);
      _maybeMarkDeleteAfterRead(chapter, page);
    }
    _armKeepAwake();
    _preloadAhead();
  }

  void _goToPage(int page) {
    if (_pages.isEmpty) return;
    final target = page.clamp(0, _pages.length - 1);
    if (_effectiveMode == ReaderMode.webtoon) {
      final height = MediaQuery.of(context).size.height;
      _scrollController?.animateTo(
        target * height * 0.9,
        duration: _animDuration,
        curve: const Cubic(0.22, 1.0, 0.36, 1),
      );
      _onPageChanged(target);
    } else {
      _pageController?.animateToPage(
        target,
        duration: _animDuration,
        curve: const Cubic(0.22, 1.0, 0.36, 1),
      );
    }
  }

  void _turnPage(int delta) {
    if (_settings.haptics) {
      unawaited(HapticFeedback.selectionClick());
    }
    if (_effectiveMode == ReaderMode.webtoon) {
      _goToPage(_page + delta);
      return;
    }
    if (delta > 0) {
      _pageController?.nextPage(
        duration: _animDuration,
        curve: const Cubic(0.22, 1.0, 0.36, 1),
      );
    } else {
      _pageController?.previousPage(
        duration: _animDuration,
        curve: const Cubic(0.22, 1.0, 0.36, 1),
      );
    }
  }

  /// One step forward/back, crossing into the sibling chapter at the
  /// ends. Shared by tap zones and volume keys.
  void _advance(bool forward) {
    if (_pages.isEmpty) return;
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

  void _openChapter(ChapterItem chapter) {
    _flushPendingDeletes(exceptChapterId: chapter.id);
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

  Color _background() => switch (_settings.readerBackground) {
    'white' => Colors.white,
    'gray' => const Color(0xFF3A3A42),
    _ => Colors.black,
  };

  /// Changing the mode in the reader saves it for this manga only;
  /// the global default in Settings is untouched.
  void _setMode(ReaderMode mode) {
    setState(() => _mode = mode);
    _scope.controller.updateSettings((st) {
      st.perMangaDirection = {
        ...st.perMangaDirection,
        widget.mangaId: mode.name,
      };
    });
    _pageController?.dispose();
    _pageController = PageController(initialPage: _page);
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final s = scope.strings(context);
    final manga = _manga;
    final chapter = _chapter;
    return ListenableBuilder(
      listenable: scope.controller,
      builder: (context, _) {
        final mode = _effectiveMode;
        final chromeDuration = _settings.reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 220);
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
                        const PacIcon(
                          PacIconName.wifi,
                          size: 52,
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
                          icon: const PacIcon(PacIconName.refresh, size: 18),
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
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: AnimatedOpacity(
                    opacity: _chromeVisible ? 1 : 0,
                    duration: chromeDuration,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _topBar(s, manga, chapter),
                        if (_pages.isNotEmpty) _bottomBar(s, mode),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _tapZone({required bool left}) {
    // In RTL pager, tapping left advances (manga direction).
    var forward = _effectiveMode == ReaderMode.pagerRtl ? left : !left;
    if (_settings.invertTapZones) forward = !forward;
    _advance(forward);
  }

  Widget _pagerView(ReaderMode mode) {
    final settings = _settings;
    return PageView.builder(
      physics: const PageScrollPhysics(parent: BouncingScrollPhysics()),
      controller: _pageController,
      reverse: mode == ReaderMode.pagerRtl,
      scrollDirection: mode == ReaderMode.vertical
          ? Axis.vertical
          : Axis.horizontal,
      itemCount: _pages.length,
      onPageChanged: _onPageChanged,
      itemBuilder: (context, index) => _ZoomablePage(
        page: _pages[index],
        priority: (index - _page).abs(),
        queue: _queueFor(settings.effectivePreload),
        fit: readerPageFitBoxFit(settings.readerPageFit),
        doubleTapZoom: settings.doubleTapZoom,
      ),
    );
  }

  Widget _webtoonView() {
    final settings = _settings;
    // Continuous scroll: width fit is the natural page width; only the
    // original-size fit changes anything here.
    final fit = settings.readerPageFit == 'original'
        ? BoxFit.none
        : BoxFit.fitWidth;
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
          fit: fit,
          priority: (index - _page).abs(),
          queue: _queueFor(settings.effectivePreload),
        ),
      ),
    );
  }

  // ---- Floating glass chrome ------------------------------------------

  Widget _glassButton(
    PacIconName icon, {
    required VoidCallback? onTap,
    required String tooltip,
    bool selected = false,
  }) => GlassCircleButton(
    icon: icon,
    onTap: onTap,
    tooltip: tooltip,
    selected: selected,
  );

  Widget _topBar(S s, MangaItem? manga, ChapterItem? chapter) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final bookmarked = chapter?.bookmark == true;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + 10,
          left: 12,
          right: 12,
        ),
        child: Row(
          children: [
            _glassButton(
              rtl ? PacIconName.chevronRight : PacIconName.chevronLeft,
              tooltip: s.t('رجوع', 'Back'),
              onTap: () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GlassSurface(
                radius: 999,
                tint: const Color(0xFF12172B),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 9,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      manga?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        height: 1.25,
                      ),
                    ),
                    Text(
                      chapter?.name ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            _glassButton(
              PacIconName.bookmark,
              tooltip: s.bookmarked,
              selected: bookmarked,
              onTap: chapter == null
                  ? null
                  : () {
                      if (_settings.haptics) {
                        unawaited(HapticFeedback.selectionClick());
                      }
                      _scope.controller.toggleBookmark(chapter);
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(S s, ReaderMode mode) {
    final settings = _settings;
    final prev = _siblingChapter(-1);
    final next = _siblingChapter(1);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final percent = _pages.isEmpty
        ? 0
        : ((_page + 1) / _pages.length * 100).round();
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlassSurface(
              radius: 30,
              tint: const Color(0xFF12172B),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      _glassButton(
                        rtl
                            ? PacIconName.chevronRight
                            : PacIconName.chevronLeft,
                        tooltip: s.previousChapter,
                        onTap: prev == null ? null : () => _openChapter(prev),
                      ),
                      Expanded(
                        child: Directionality(
                          textDirection: mode == ReaderMode.pagerRtl
                              ? TextDirection.rtl
                              : TextDirection.ltr,
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: context.soft.accent,
                              thumbColor: context.soft.accent,
                              inactiveTrackColor: Colors.white24,
                              overlayColor: context.soft.accent.withValues(
                                alpha: 0.18,
                              ),
                            ),
                            child: Slider(
                              value: _page.toDouble(),
                              min: 0,
                              max: (_pages.length - 1).toDouble().clamp(1, 1e9),
                              divisions: _pages.length > 1
                                  ? _pages.length - 1
                                  : null,
                              onChanged: (v) {
                                if (v.round() != _page) _goToPage(v.round());
                              },
                            ),
                          ),
                        ),
                      ),
                      _glassButton(
                        rtl
                            ? PacIconName.chevronLeft
                            : PacIconName.chevronRight,
                        tooltip: s.nextChapter,
                        onTap: next == null ? null : () => _openChapter(next),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (settings.showPageNumber) ...[
                        CapsuleBadge(
                          label: s.t(
                            'صفحة ${_page + 1} من ${_pages.length}',
                            'Page ${_page + 1} of ${_pages.length}',
                          ),
                          icon: PacIconName.book,
                        ),
                        const SizedBox(width: 8),
                      ],
                      CapsuleBadge(label: '$percent%', icon: PacIconName.chart),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // Second capsule toolbar: chapters / go-to-page / settings.
            GlassSurface(
              radius: 999,
              tint: const Color(0xFF12172B),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _toolbarButton(
                    PacIconName.list,
                    s.chapters,
                    () => _chaptersSheet(s),
                  ),
                  _toolbarButton(
                    PacIconName.search,
                    s.search,
                    () => _goToPageDialog(s),
                  ),
                  _toolbarButton(
                    PacIconName.settings,
                    s.settings,
                    () => _readerSettings(s),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbarButton(PacIconName icon, String label, VoidCallback onTap) {
    return PressScale(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PacIcon(icon, size: 21, color: Colors.white),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _chaptersSheet(S s) async {
    final chapters = _orderedChapters;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.72,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
                child: Text(
                  s.chapters,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: chapters.length,
                  itemBuilder: (context, index) {
                    final chapter = chapters[index];
                    final current = chapter.id == _chapterId;
                    return ListTile(
                      selected: current,
                      leading: PacIcon(
                        current ? PacIconName.play : PacIconName.book,
                        size: 20,
                        color: current
                            ? context.soft.accentInk
                            : context.soft.textSecondary,
                      ),
                      title: Text(
                        chapter.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: current
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                      subtitle: chapter.read
                          ? Text(s.read)
                          : chapter.lastPageRead > 0
                          ? Text(
                              s.t(
                                'صفحة ${chapter.lastPageRead + 1}',
                                'Page ${chapter.lastPageRead + 1}',
                              ),
                            )
                          : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (chapter.bookmark)
                            PacIcon(
                              PacIconName.bookmark,
                              size: 17,
                              color: context.soft.accentInk,
                            ),
                          if (chapter.downloaded) ...[
                            const SizedBox(width: 6),
                            PacIcon(
                              PacIconName.download,
                              size: 17,
                              color: context.soft.textSecondary,
                            ),
                          ],
                          if (chapter.read) ...[
                            const SizedBox(width: 6),
                            PacIcon(
                              PacIconName.check,
                              size: 17,
                              color: context.soft.textSecondary,
                            ),
                          ],
                        ],
                      ),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        if (!current) _openChapter(chapter);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _goToPageDialog(S s) async {
    final textController = TextEditingController(text: '${_page + 1}');
    final target = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(s.t('الذهاب إلى صفحة', 'Go to page')),
        content: TextField(
          controller: textController,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: InputDecoration(
            labelText: s.t(
              'رقم الصفحة (1–${_pages.length})',
              'Page number (1–${_pages.length})',
            ),
            prefixIcon: const Padding(
              padding: EdgeInsets.all(12),
              child: PacIcon(PacIconName.search, size: 20),
            ),
          ),
          onSubmitted: (value) =>
              Navigator.of(dialogContext).pop(int.tryParse(value.trim())),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext)
                    .pop(int.tryParse(textController.text.trim())),
            child: Text(s.t('اذهب', 'Go')),
          ),
        ],
      ),
    );
    textController.dispose();
    if (target != null && mounted) _goToPage(target - 1);
  }

  Future<void> _readerSettings(S s) async {
    final controller = _scope.controller;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setLocal) {
          final settings = controller.settings;
          void update(void Function(AppSettings st) fn) {
            controller.updateSettings(fn);
            setLocal(() {});
          }

          Widget label(String text) => Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 8),
            child: Text(
              text,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          );
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.reader,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  label(s.t('وضع القراءة لهذا العمل', 'Mode for this title')),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (mode, text) in [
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
                          label: Text(text),
                          selected: _effectiveMode == mode,
                          onSelected: (_) {
                            _setMode(mode);
                            setLocal(() {});
                          },
                        ),
                    ],
                  ),
                  label(s.t('ملاءمة الصفحة', 'Page fit')),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (value, text) in [
                        ('screen', s.t('الشاشة', 'Screen')),
                        ('width', s.t('العرض', 'Width')),
                        ('height', s.t('الارتفاع', 'Height')),
                        ('original', s.t('الحجم الأصلي', 'Original')),
                      ])
                        ChoiceChip(
                          label: Text(text),
                          selected: settings.readerPageFit == value,
                          onSelected: (_) =>
                              update((st) => st.readerPageFit = value),
                        ),
                    ],
                  ),
                  label(s.t('خلفية القارئ', 'Reader background')),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (value, text) in [
                        ('black', s.t('أسود', 'Black')),
                        ('gray', s.t('رمادي', 'Gray')),
                        ('white', s.t('أبيض', 'White')),
                      ])
                        ChoiceChip(
                          label: Text(text),
                          selected: settings.readerBackground == value,
                          onSelected: (_) =>
                              update((st) => st.readerBackground = value),
                        ),
                    ],
                  ),
                  label(s.t('التحميل المسبق للصفحات', 'Preload pages ahead')),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final value in [1, 2, 3])
                        ChoiceChip(
                          label: Text('$value'),
                          selected: settings.readerPreload == value,
                          onSelected: (_) =>
                              update((st) => st.readerPreload = value),
                        ),
                    ],
                  ),
                  if (settings.dataSaver)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        s.t(
                          'توفير البيانات مفعّل: التحميل المسبق صفحة واحدة.',
                          'Data saver is on: preloading 1 page.',
                        ),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: sheetContext.soft.textSecondary,
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.t('إظهار رقم الصفحة', 'Show page number')),
                    value: settings.showPageNumber,
                    onChanged: (v) => update((st) => st.showPageNumber = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.t('إبقاء الشاشة مضيئة', 'Keep screen awake')),
                    value: settings.keepScreenAwake,
                    onChanged: (v) => update((st) => st.keepScreenAwake = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      s.t(
                        'تقليب الصفحات بأزرار الصوت',
                        'Volume keys turn pages',
                      ),
                    ),
                    value: settings.volumeKeys,
                    onChanged: (v) => update((st) => st.volumeKeys = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.t('عكس مناطق اللمس', 'Invert tap zones')),
                    value: settings.invertTapZones,
                    onChanged: (v) => update((st) => st.invertTapZones = v),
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
                    onChanged: (v) => update((st) => st.incognito = v),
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
    required this.queue,
    this.fit = BoxFit.contain,
    this.priority = 0,
  });
  final PageItem page;
  final BoxFit fit;

  /// Capped queue (effectivePreload, max 3 parallel): nearer pages
  /// load first, never the whole chapter at once.
  final PriorityQueue queue;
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
      _future = widget.queue.add(() async {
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
          PacIcon(PacIconName.eyeOff, size: 42, color: Colors.white54),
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

/// Pinch zoom + double-tap zoom (factor from settings) for pager
/// pages. Tap zones live in the parent overlay, so this only handles
/// scale gestures.
class _ZoomablePage extends StatefulWidget {
  const _ZoomablePage({
    required this.page,
    required this.queue,
    required this.fit,
    required this.doubleTapZoom,
    this.priority = 0,
  });

  final PageItem page;
  final PriorityQueue queue;
  final BoxFit fit;
  final double doubleTapZoom;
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
    final factor = widget.doubleTapZoom.clamp(1.5, 4.0);
    final image = _PageImage(
      page: widget.page,
      fit: widget.fit,
      priority: widget.priority,
      queue: widget.queue,
    );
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
            ..scaleByDouble(factor, factor, factor, 1);
        }
      },
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: factor > 5 ? factor : 5,
        // Original-size pages can be larger than the viewport and
        // need unconstrained panning.
        constrained: widget.fit != BoxFit.none,
        child: widget.fit == BoxFit.none ? image : Center(child: image),
      ),
    );
  }
}
