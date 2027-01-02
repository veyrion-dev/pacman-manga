import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/motion.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/downloads.dart';
import '../services/image_cache.dart';
import '../services/reader_page_loader.dart';
import '../services/translation.dart';
import 'common.dart';
import 'translation_ui.dart';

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

/// Decode width cap for reader pages (Helio G100 frame budget):
/// decode at display width, never the source's full resolution
/// (webtoon pages are often 2000px+ wide). Clamped so low-DPI
/// screens still get a sharp page and high-DPI ones stay bounded.
int readerDecodeWidth(double viewportWidth, double devicePixelRatio) =>
    (viewportWidth * devicePixelRatio).round().clamp(720, 1440);

/// Webtoon fling physics (v2.2.2): a hard flick used to carry the
/// list many pages before friction stopped it, especially upward
/// where tall pages were still being built. Cap the ballistic
/// velocity so one flick travels a readable distance, while normal
/// drags and slow scrolls are untouched.
class ReaderWebtoonPhysics extends BouncingScrollPhysics {
  const ReaderWebtoonPhysics({super.parent});

  static const double velocityCap = 3200;

  @override
  double get maxFlingVelocity => velocityCap;

  @override
  ReaderWebtoonPhysics applyTo(ScrollPhysics? ancestor) =>
      ReaderWebtoonPhysics(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final capped = velocity.clamp(-velocityCap, velocityCap);
    return super.createBallisticSimulation(position, capped.toDouble());
  }
}

/// Stable webtoon page estimate from scroll offset. Page heights
/// vary, so the raw estimate is only accepted once it moves a full
/// page away from the committed page (hysteresis), which stops the
/// current-page state flapping — and rebuilding the whole reader —
/// on every scroll tick near a boundary.
int webtoonPageForOffset({
  required double pixels,
  required double viewportHeight,
  required int currentPage,
  required int pageCount,
}) {
  if (pageCount <= 0 || viewportHeight <= 0) return 0;
  final estimate = (pixels / (viewportHeight * 0.9)).round().clamp(
    0,
    pageCount - 1,
  );
  if ((estimate - currentPage).abs() < 1) return currentPage;
  return estimate;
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

  /// Reader page loading window (v2.1.0): at most 3 pages load in
  /// parallel — current first, then the next pages — and only that
  /// window is ever scheduled. Far pending pages are cancelled when
  /// the reader moves; decoded pages stay alive for instant back
  /// navigation. Cap follows `settings.effectivePreload` (1-3, data
  /// saver forces 1).
  final ReaderPageLoader _pageLoader = ReaderPageLoader();
  final DecodedPageCache _decodedPages = DecodedPageCache();
  final Map<int, File> _pageFiles = {};
  final Map<int, Object> _pageErrors = {};

  /// Translation overlay (v2.2.0): OCR bubbles per page index.
  final Map<int, List<OcrBubble>> _bubbles = {};
  final Map<int, Size> _pageSizes = {};
  bool _showTranslation = false;
  bool _translating = false;

  Timer? _keepAwakeTimer;
  Timer? _webtoonPageTimer;
  int? _pendingWebtoonPage;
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
    _webtoonPageTimer?.cancel();
    unawaited(_invokeDevice('setKeepAwake', false));
    unawaited(_invokeDevice('setVolumeKeysEnabled', false));
    readerDeviceChannel.setMethodCallHandler(null);
    _controller?.removeListener(_syncDeviceSettings);
    _flushPendingDeletes();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _pageLoader.cancelAllPending();
    _decodedPages.clear();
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

  String _pageKey(int index) => '$_chapterId#$index';

  /// Schedules only the visible window: current page, then the next
  /// pages, at most 3 in parallel. Pending pages outside the window
  /// are cancelled, so a 4th page never starts until a current load
  /// completes and the window moves. Already-loaded pages render from
  /// [_pageFiles] + the decoded cache with no reload or spinner.
  void _scheduleWindow() {
    if (_pages.isEmpty) return;
    final cap = _settings.effectivePreload.clamp(1, 3);
    _pageLoader.maxConcurrent = cap;
    final window = readerWindowIndices(_page, _pages.length, cap);
    _pageLoader.cancelPendingExcept({
      for (final index in window) _pageKey(index),
    });
    for (var delta = 0; delta < window.length; delta++) {
      final index = window[delta];
      final page = _pages[index];
      if (page.isLocal) {
        _retainDecoded(index, File(page.filePath));
        continue;
      }
      if (page.imageUrl.isEmpty) continue;
      final loaded = _pageFiles[index];
      if (loaded != null) {
        _retainDecoded(index, loaded);
        continue;
      }
      if (_pageErrors.containsKey(index)) continue;
      unawaited(
        _pageLoader
            .schedule(_pageKey(index), delta, () async {
              final file = await appImageCache.fileFor(
                page.imageUrl,
                headers: page.headers,
              );
              if (mounted) {
                setState(() {
                  _pageFiles[index] = file;
                  _pageErrors.remove(index);
                });
                _retainDecoded(index, file);
              }
              return file;
            })
            .then(
              (_) {},
              onError: (Object e) {
                if (e is ReaderPageCancelled) return;
                if (mounted) setState(() => _pageErrors[index] = e);
              },
            ),
      );
    }
  }

  /// Retains + prefetches the decoded page at display width, so the
  /// next page is already decoded when it scrolls in and back
  /// navigation never re-decodes.
  void _retainDecoded(int index, File file) {
    final mq = MediaQuery.of(context);
    final provider = ResizeImage(
      FileImage(file),
      width: readerDecodeWidth(mq.size.width, mq.devicePixelRatio),
    );
    _decodedPages.retain(_pageKey(index), provider);
    unawaited(precacheImage(provider, context).then((_) {}, onError: (_) {}));
  }

  void _retryPage(int index) {
    setState(() => _pageErrors.remove(index));
    _scheduleWindow();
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
      _pageLoader.cancelAllPending();
      _decodedPages.clear();
      setState(() {
        _pages = pages!;
        _page = startPage;
        _loading = false;
        _pageFiles.clear();
        _pageErrors.clear();
        _bubbles.clear();
        _pageSizes.clear();
      });
      _pageController?.dispose();
      _pageController = PageController(initialPage: startPage);
      _scrollController?.dispose();
      _scrollController = ScrollController();
      if (pages.isNotEmpty) {
        _scope.controller.saveProgress(chapter, startPage, pages.length);
        _maybeMarkDeleteAfterRead(chapter, startPage);
        _scheduleWindow();
        _maybeAutoTranslate();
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
    _scheduleWindow();
    _maybeAutoTranslate();
  }

  void _maybeAutoTranslate() {
    if (_settings.translationMode != 'auto') return;
    if (_bubbles.containsKey(_page) || _translating) return;
    // Wait briefly for the page file to land in the window.
    Future<void>.delayed(const Duration(milliseconds: 600), () {
      if (mounted && _settings.translationMode == 'auto') {
        unawaited(_translatePage(_page, silent: true));
      }
    });
  }

  Future<void> _toggleTranslation() async {
    if (_settings.translationMode == 'off') return;
    if (_showTranslation) {
      setState(() => _showTranslation = false);
      return;
    }
    await _translatePage(_page);
  }

  Future<void> _translatePage(int index, {bool silent = false}) async {
    if (index < 0 || index >= _pages.length || _translating) return;
    if (_bubbles.containsKey(index)) {
      if (mounted) setState(() => _showTranslation = true);
      return;
    }
    final page = _pages[index];
    final file = page.isLocal ? File(page.filePath) : _pageFiles[index];
    if (file == null || !await file.exists()) {
      if (!silent && mounted) {
        final s = _scope.strings(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.t('انتظر تحميل الصفحة أولًا', 'Wait for the page to load'),
            ),
          ),
        );
      }
      return;
    }
    setState(() => _translating = true);
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final size = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      codec.dispose();
      final bubbles = await sharedMangaOcr.recognize(file, size);
      final engine = await buildTranslationEngine(_scope.controller);
      final translated = <OcrBubble>[];
      for (final bubble in bubbles) {
        final result = await engine.translate(
          bubble.text,
          workId: widget.mangaId,
          context: _chapter?.name ?? '',
        );
        translated.add(bubble.withTranslation(result.text));
      }
      if (!mounted) return;
      setState(() {
        _bubbles[index] = translated;
        _pageSizes[index] = size;
        _showTranslation = true;
      });
      if (translated.isEmpty && !silent) {
        final s = _scope.strings(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.t('لا نص إنجليزي في الصفحة', 'No English text on this page'),
            ),
          ),
        );
      }
    } catch (e) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  Widget _withOverlay(int index, Widget child) {
    final bubbles = _bubbles[index];
    final size = _pageSizes[index];
    // Always keep the same Stack around the page image. Returning the
    // bare child before translation and a Stack afterwards recreated
    // the image element (black flash), and StackFit.expand inside the
    // webtoon ListView's unbounded height could collapse the tall
    // page to black once bubbles landed. Loose fit lets the image
    // size the stack in both pager and webtoon; the overlay itself
    // is fully transparent except for the bubbles.
    return Stack(
      fit: StackFit.loose,
      clipBehavior: Clip.none,
      children: [
        child,
        if (_showTranslation && bubbles != null && size != null)
          Positioned.fill(
            child: BubbleOverlay(
              bubbles: bubbles,
              imageSize: size,
              fontSize: _settings.translationFontSize,
              onTapBubble: (bubble) async {
                await showCorrectionDialog(
                  context,
                  source: bubble.text,
                  current: bubble.translation,
                  workId: widget.mangaId,
                );
                // Refresh this page from memory after a correction.
                if (!mounted) return;
                setState(() {
                  _bubbles[index] = [
                    for (final b in _bubbles[index]!)
                      b.text == bubble.text
                          ? b.withTranslation(
                              _scope.controller.translationMemory.lookup(
                                    b.text,
                                    workId: widget.mangaId,
                                  ) ??
                                  b.translation,
                            )
                          : b,
                  ];
                });
              },
            ),
          ),
        // Non-blocking: a small pill only; the page stays visible and
        // scrollable while OCR/translation runs.
        if (_translating && index == _page)
          Positioned(
            top: 12,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _scope.strings(context).t('يترجم...', 'Translating...'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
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
            : const Duration(milliseconds: 380);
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
              // Centre tap: glass bars spring in/out — top slides
              // down, bottom slides up, both fading — instead of a
              // plain opacity cut. Pixel translation (not
              // AnimatedSlide, whose offset is relative to the
              // full-screen child). Reduce-motion collapses this
              // to an instant toggle via chromeDuration == 0.
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _springChrome(
                        dy: -140,
                        duration: chromeDuration,
                        child: _topBar(s, manga, chapter),
                      ),
                      if (_pages.isNotEmpty)
                        _springChrome(
                          dy: 140,
                          duration: chromeDuration,
                          child: _bottomBar(s, mode),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Spring slide+fade for one chrome bar: [dy] is its hidden
  /// pixel offset (negative above, positive below).
  Widget _springChrome({
    required double dy,
    required Duration duration,
    required Widget child,
  }) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _chromeVisible ? 1.0 : 0.0),
      duration: duration,
      curve: Motion.spring,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, dy * (1 - t)),
          child: child,
        ),
      ),
      child: Stack(fit: StackFit.expand, children: [child]),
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
      itemBuilder: (context, index) => _withOverlay(
        index,
        _ZoomablePage(
          page: _pages[index],
          file: _pageFiles[index],
          error: _pageErrors[index],
          // One loading circle only: the visible page. Neighbours load
          // silently in the window or wait unbuilt.
          showSpinner: index == _page,
          onRetry: () => _retryPage(index),
          fit: readerPageFitBoxFit(settings.readerPageFit),
          doubleTapZoom: settings.doubleTapZoom,
          cacheWidth: readerDecodeWidth(
            MediaQuery.of(context).size.width,
            MediaQuery.of(context).devicePixelRatio,
          ),
        ),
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
    final viewportHeight = MediaQuery.of(context).size.height;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (_pages.isEmpty) return false;
        final candidate = webtoonPageForOffset(
          pixels: notification.metrics.pixels,
          viewportHeight: viewportHeight,
          currentPage: _pendingWebtoonPage ?? _page,
          pageCount: _pages.length,
        );
        if (notification is ScrollEndNotification) {
          _webtoonPageTimer?.cancel();
          _pendingWebtoonPage = null;
          if (candidate != _page) _onPageChanged(candidate);
        } else if (candidate != _page && candidate != _pendingWebtoonPage) {
          // Debounce: committing a page rebuilds the reader, saves
          // progress and reschedules loads. Doing that on every
          // scroll tick was the downward stutter; commit at most
          // once per settle window instead.
          _pendingWebtoonPage = candidate;
          _webtoonPageTimer?.cancel();
          _webtoonPageTimer = Timer(const Duration(milliseconds: 140), () {
            final pending = _pendingWebtoonPage;
            _pendingWebtoonPage = null;
            if (mounted && pending != null && pending != _page) {
              _onPageChanged(pending);
            }
          });
        }
        return false;
      },
      child: ListView.builder(
        controller: _scrollController,
        physics: const ReaderWebtoonPhysics(),
        // Keep roughly a screen and a half of pages built on each
        // side. Zero cache forced build/decode/dispose of every
        // page as it crossed the edge (stutter down, skipped pages
        // on a fast scroll back up). Built pages still cannot
        // enqueue loads — the window loader owns that — so this
        // does not revive the many-loading-circles bug.
        scrollCacheExtent: ScrollCacheExtent.viewport(1.0),
        addAutomaticKeepAlives: false,
        addRepaintBoundaries: false,
        addSemanticIndexes: false,
        itemCount: _pages.length,
        itemBuilder: (context, index) => RepaintBoundary(
          child: _withOverlay(
            index,
            _PageImage(
              page: _pages[index],
              file: _pageFiles[index],
              error: _pageErrors[index],
              showSpinner: index == _page,
              onRetry: () => _retryPage(index),
              fit: fit,
              placeholderHeight: viewportHeight * 1.35,
              cacheWidth: readerDecodeWidth(
                MediaQuery.of(context).size.width,
                MediaQuery.of(context).devicePixelRatio,
              ),
            ),
          ),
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
                qualityCap: 'minimal',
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
              qualityCap: 'minimal',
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
              qualityCap: 'minimal',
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
                  if (_settings.translationMode != 'off')
                    _toolbarButton(
                      PacIconName.sparkles,
                      _translating
                          ? s.t('يترجم...', 'Translating...')
                          : s.t('ترجمة', 'Translate'),
                      () => unawaited(_toggleTranslation()),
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

/// One reader page. Loading is owned by the reader's window loader,
/// never by this widget: far pages cannot enqueue themselves or show
/// loading circles. Only the visible page ([showSpinner]) shows the
/// single loading circle; loaded pages render instantly from the
/// file + decoded cache, including on back navigation.
class _PageImage extends StatelessWidget {
  const _PageImage({
    required this.page,
    this.file,
    this.error,
    this.showSpinner = false,
    this.onRetry,
    this.fit = BoxFit.contain,
    this.placeholderHeight,
    this.cacheWidth,
  });
  final PageItem page;
  final File? file;
  final Object? error;
  final bool showSpinner;
  final VoidCallback? onRetry;
  final BoxFit fit;

  /// Reserved extent while a webtoon page loads, so the list does
  /// not jump when the tall image lands (extent stability).
  final double? placeholderHeight;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    Widget errorBox() => GestureDetector(
      onTap: onRetry,
      child: Container(
        color: Colors.black,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PacIcon(PacIconName.eyeOff, size: 42, color: Colors.white54),
            SizedBox(height: 10),
            Text(
              'Page failed to load — tap to retry',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      ),
    );
    if (page.isLocal) {
      return Image.file(
        File(page.filePath),
        fit: fit,
        cacheWidth: cacheWidth,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => errorBox(),
      );
    }
    final loaded = file;
    if (loaded != null) {
      return Image.file(
        loaded,
        fit: fit,
        cacheWidth: cacheWidth,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => errorBox(),
      );
    }
    if (error != null) {
      return SizedBox(height: placeholderHeight, child: errorBox());
    }
    return Container(
      height: placeholderHeight,
      color: Colors.black,
      alignment: Alignment.center,
      // Exactly one spaced loading circle, on the visible page only.
      child: showSpinner
          ? const Padding(
              padding: EdgeInsets.all(48),
              child: CircularProgressIndicator(),
            )
          : const SizedBox.shrink(),
    );
  }
}

/// Pinch zoom + double-tap zoom (factor from settings) for pager
/// pages. Tap zones live in the parent overlay, so this only handles
/// scale gestures.
class _ZoomablePage extends StatefulWidget {
  const _ZoomablePage({
    required this.page,
    this.file,
    this.error,
    this.showSpinner = false,
    this.onRetry,
    required this.fit,
    required this.doubleTapZoom,
    this.cacheWidth,
  });

  final PageItem page;
  final File? file;
  final Object? error;
  final bool showSpinner;
  final VoidCallback? onRetry;
  final BoxFit fit;
  final double doubleTapZoom;
  final int? cacheWidth;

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
      file: widget.file,
      error: widget.error,
      showSpinner: widget.showSpinner,
      onRetry: widget.onRetry,
      fit: widget.fit,
      cacheWidth: widget.cacheWidth,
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
