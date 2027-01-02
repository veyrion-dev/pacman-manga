import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/novel_models.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/epub_parser.dart';
import '../services/novel_catalog.dart';
import 'common.dart';
import 'cover_zoom.dart';
import 'lnreader_screens.dart';
import 'translation_ui.dart';
import '../services/lnreader_host.dart';

/// Novels (v1.7.0): Gutenberg (en), Safahat/Hindawi (ar), Archive.org
/// texts (ar/en) and local EPUB/TXT, in their own partitioned
/// Browse/Library section. Bottom glass bar structure is unchanged.
class NovelsScreen extends StatefulWidget {
  const NovelsScreen({super.key, this.embedded = false, this.previewBooks});

  final bool embedded;

  /// Injected catalogue rows (tests/screenshots); skips network.
  final List<NovelBook>? previewBooks;

  @override
  State<NovelsScreen> createState() => _NovelsScreenState();
}

class _NovelsScreenState extends State<NovelsScreen> {
  NovelLanguageFilter _filter = NovelLanguageFilter.all;
  NovelSourceKind? _source; // null = all sources
  String _query = '';
  Future<List<NovelBook>>? _results;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _load() {
    if (widget.previewBooks != null) {
      _results = Future.value(widget.previewBooks);
      return;
    }
    _results = _fetch();
  }

  Future<List<NovelBook>> _fetch() async {
    final q = _query.trim();
    final futures = <Future<List<NovelBook>>>[
      if ((_source == null || _source == NovelSourceKind.gutenberg) &&
          _filter != NovelLanguageFilter.ar)
        gutenbergBooks(query: q).catchError((_) => <NovelBook>[]),
      if ((_source == null || _source == NovelSourceKind.safahat) &&
          _filter != NovelLanguageFilter.en)
        safahatBooks(query: q).catchError((_) => <NovelBook>[]),
      if (_source == null || _source == NovelSourceKind.archive)
        archiveNovels(
          query: q,
          filter: _filter,
        ).catchError((_) => <NovelBook>[]),
    ];
    final lists = await Future.wait(futures);
    final books = [for (final l in lists) ...l]
        .where((b) => _filter.accepts(b.language))
        .toList();
    if (books.isEmpty && q.isEmpty && _source != NovelSourceKind.local) {
      // Surface a friendly error instead of an empty catalogue when
      // every source failed (e.g. offline / Cloudflare block).
      throw Exception('novel sources unavailable');
    }
    return books;
  }

  void _reload() => setState(_load);

  Future<void> _importLocal(S s) async {
    final scope = AppScope.of(context);
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['epub', 'txt'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || !mounted) return;
    try {
      final bytes = await File(path).readAsBytes();
      final parsed = path.toLowerCase().endsWith('.epub')
          ? parseEpub(bytes)
          : parseTxt(String.fromCharCodes(bytes));
      final name = path
          .split('/')
          .last
          .replaceAll(RegExp(r'\.(epub|txt)$'), '');
      final book = NovelBook(
        id: 'local:${DateTime.now().millisecondsSinceEpoch}',
        title: parsed.title.isNotEmpty ? parsed.title : name,
        author: parsed.author,
        language: parsed.language.startsWith('ar') ? 'ar' : 'en',
        kind: NovelSourceKind.local,
        sourceLabel: s.t('ملف محلي', 'Local file'),
        localPath: path,
        saved: true,
        dateAdded: DateTime.now().millisecondsSinceEpoch,
        chapterCount: parsed.chapters.length,
      );
      scope.controller.upsertNovel(book);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => NovelDetailsScreen(book: book)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(sourceErrorMessage(s, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    final continueBooks = scope.controller.continueReadingNovels;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
      children: [
        TextField(
          onChanged: (v) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 600), () {
              _query = v;
              _reload();
            });
          },
          decoration: InputDecoration(
            hintText: s.t('ابحث عن رواية…', 'Search novels…'),
            prefixIcon: const Padding(
              padding: EdgeInsetsDirectional.only(start: 16, end: 8),
              child: PacIcon(PacIconName.search, size: 20),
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
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (filter, label) in [
              (NovelLanguageFilter.all, s.t('الكل', 'All')),
              (NovelLanguageFilter.ar, s.t('عربي', 'Arabic')),
              (NovelLanguageFilter.en, s.t('إنجليزي', 'English')),
            ])
              _chip(context, label, _filter == filter, () {
                _filter = filter;
                _reload();
              }),
            const SizedBox(width: 8),
            for (final (kind, label) in <(NovelSourceKind?, String)>[
              (null, s.t('كل المصادر', 'All sources')),
              (NovelSourceKind.gutenberg, 'Gutenberg'),
              (NovelSourceKind.safahat, s.t('صفحات', 'Safahat')),
              (NovelSourceKind.archive, 'Archive.org'),
            ])
              _chip(context, label, _source == kind, () {
                _source = kind;
                _reload();
              }),
            _chip(
              context,
              s.t('استيراد EPUB/TXT', 'Import EPUB/TXT'),
              false,
              () => _importLocal(s),
            ),
          ],
        ),
        if (continueBooks.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            s.t('أكمل القراءة', 'Continue reading'),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 220,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: continueBooks.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) => NovelBookCard(book: continueBooks[i]),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          s.t('الروايات', 'Novels'),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        FutureBuilder<List<NovelBook>>(
          future: _results,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snap.hasError) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Text(
                      sourceErrorMessage(s, snap.error!),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: t.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    _chip(context, s.t('حاول مجددًا', 'Retry'), true, _reload),
                  ],
                ),
              );
            }
            final books = snap.data ?? const [];
            if (books.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  s.t(
                    'لا نتائج. جرّب بحثًا آخر.',
                    'No results. Try another search.',
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.textSecondary),
                ),
              );
            }
            return Column(
              children: [for (final book in books) NovelBookTile(book: book)],
            );
          },
        ),
        LnPluginsSection(filter: _filter),
      ],
    );
  }

  Widget _chip(
    BuildContext context,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    final t = context.soft;
    return PressScale(
      onTap: onTap,
      child: SoftSurface(
        radius: 999,
        depth: selected ? 2 : 4,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: selected ? t.accentInk : t.textPrimary,
          ),
        ),
      ),
    );
  }
}

class NovelCover extends StatelessWidget {
  const NovelCover({super.key, required this.book, this.width = 56});
  final NovelBook book;
  final double width;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    final height = width * 1.45;
    final fallback = Container(
      width: width,
      height: height,
      color: t.inset,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(6),
      child: Text(
        book.title,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: width * 0.16, fontWeight: FontWeight.w700),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: book.coverUrl.isEmpty
          ? fallback
          : Image.network(
              book.coverUrl,
              width: width,
              height: height,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
              loadingBuilder: (_, child, progress) =>
                  progress == null ? child : fallback,
            ),
    );
  }
}

class NovelBookTile extends StatelessWidget {
  const NovelBookTile({super.key, required this.book, this.lnMeta});
  final NovelBook book;
  final LnPluginMeta? lnMeta;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    final stored = scope.controller.novels[book.id];
    final progress = scope.controller.novelProgress[book.id];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: PressScale(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => lnMeta != null
                ? LnNovelDetailsScreen(meta: lnMeta!, book: book)
                : NovelDetailsScreen(book: book),
          ),
        ),
        child: SoftSurface(
          radius: 22,
          depth: 3,
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              NovelCover(book: book),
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
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (book.author.isNotEmpty)
                      Text(
                        book.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: t.textSecondary),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      '${book.sourceLabel} · ${book.language == 'ar' ? 'AR' : 'EN'}'
                      '${stored?.isDownloaded == true ? ' · ${s.t('منزّل', 'Downloaded')}' : ''}',
                      style: TextStyle(fontSize: 12, color: t.textSecondary),
                    ),
                    if (progress != null && book.chapterCount > 0)
                      MangaProgressBar(
                        progress: progress.fraction(book.chapterCount),
                      ),
                  ],
                ),
              ),
              PacIcon(
                PacIconName.bookmark,
                size: 20,
                filled: stored?.saved == true,
                color: stored?.saved == true ? t.accentInk : t.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NovelBookCard extends StatelessWidget {
  const NovelBookCard({super.key, required this.book});
  final NovelBook book;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => NovelDetailsScreen(book: book)),
      ),
      child: SizedBox(
        width: 110,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NovelCover(book: book, width: 110),
            const SizedBox(height: 6),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

class NovelDetailsScreen extends StatefulWidget {
  const NovelDetailsScreen({super.key, required this.book, this.previewParsed});
  final NovelBook book;

  /// Injected parsed book (tests/screenshots); skips download/parse.
  final ParsedBook? previewParsed;

  @override
  State<NovelDetailsScreen> createState() => _NovelDetailsScreenState();
}

class _NovelDetailsScreenState extends State<NovelDetailsScreen> {
  int _tab = 0; // 0 description first on entry, 1 chapters
  bool _busy = false;
  String? _error;

  NovelBook get _book =>
      AppScope.of(context).controller.novels[widget.book.id] ?? widget.book;

  Future<String> _ensureLocal(S s) async {
    final scope = AppScope.of(context);
    final book = scope.controller.upsertNovel(widget.book, notify: false);
    if (book.localPath.isNotEmpty && await File(book.localPath).exists()) {
      return book.localPath;
    }
    final dir = await getApplicationDocumentsDirectory();
    final path = await downloadNovel(book, '${dir.path}/novels');
    book.localPath = path;
    scope.controller.upsertNovel(book);
    return path;
  }

  Future<ParsedBook> _parsed(S s) async {
    if (widget.previewParsed != null) return widget.previewParsed!;
    final path = await _ensureLocal(s);
    final bytes = await File(path).readAsBytes();
    final parsed = path.toLowerCase().endsWith('.epub')
        ? parseEpub(bytes)
        : parseTxt(String.fromCharCodes(bytes), fallbackTitle: _book.title);
    final book = _book;
    if (book.chapterCount != parsed.chapters.length) {
      book.chapterCount = parsed.chapters.length;
      if (mounted) AppScope.of(context).controller.upsertNovel(book);
    }
    return parsed;
  }

  Future<void> _read(S s) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final parsed = await _parsed(s);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NovelReaderScreen(book: _book, parsed: parsed),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = sourceErrorMessage(s, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download(S s) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _parsed(s);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.t(
              'تم التنزيل للقراءة دون اتصال.',
              'Downloaded for offline reading.',
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = sourceErrorMessage(s, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    final book = _book;
    final progress = scope.controller.novelProgress[book.id];
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('رواية', 'Novel')),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
        children: [
          Center(
            child: GestureDetector(
              onTap: () => openCoverZoom(
                context,
                title: book.title,
                coverUrl: book.coverUrl,
              ),
              child: NovelCover(book: book, width: 150),
            ),
          ),
          const SizedBox(height: 16),
          CopyableTitle(
            title: book.title,
            copiedMessage: s.t('تم نسخ العنوان', 'Title copied'),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
          ),
          if (book.author.isNotEmpty)
            Text(
              book.author,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.textSecondary, fontSize: 16),
            ),
          const SizedBox(height: 6),
          Text(
            '${book.sourceLabel} · ${book.language == 'ar' ? s.t('عربي', 'Arabic') : s.t('إنجليزي', 'English')}'
            '${book.chapterCount > 0 ? ' · ${book.chapterCount} ${s.t('فصلًا', 'chapters')}' : ''}',
            textAlign: TextAlign.center,
            style: TextStyle(color: t.textSecondary),
          ),
          if (progress != null && book.chapterCount > 0) ...[
            const SizedBox(height: 10),
            MangaProgressBar(progress: progress.fraction(book.chapterCount)),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: PressScale(
                  onTap: _busy ? null : () => _read(s),
                  child: SoftSurface(
                    radius: 999,
                    depth: 3,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        PacIcon(PacIconName.book, size: 20, color: t.accentInk),
                        const SizedBox(width: 8),
                        Text(
                          progress == null
                              ? s.t('ابدأ القراءة', 'Start reading')
                              : s.t('أكمل القراءة', 'Continue reading'),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: t.accentInk,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _roundBtn(
                context,
                PacIconName.bookmark,
                filled: book.saved,
                tooltip: s.t('حفظ في المكتبة', 'Save to library'),
                onTap: () => scope.controller.setNovelSaved(book, !book.saved),
              ),
              const SizedBox(width: 10),
              _roundBtn(
                context,
                PacIconName.download,
                filled: book.isDownloaded,
                tooltip: s.t('تنزيل دون اتصال', 'Download offline'),
                onTap: _busy ? null : () => _download(s),
              ),
            ],
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: t.textSecondary),
              ),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              _detailsTab(s.t('الوصف', 'Description'), 0),
              const SizedBox(width: 10),
              _detailsTab(
                '${s.t('الفصول', 'Chapters')}${book.chapterCount > 0 ? ' (${book.chapterCount})' : ''}',
                1,
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_tab == 0)
            book.description.isEmpty
                ? Text(
                    s.t('لا وصف متاح.', 'No description available.'),
                    style: TextStyle(color: t.textSecondary),
                  )
                : BidiParagraphs(text: book.description)
          else if (widget.previewParsed != null)
            Column(
              children: [
                for (var i = 0; i < widget.previewParsed!.chapters.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SoftSurface(
                      radius: 20,
                      depth: 3,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.previewParsed!.chapters[i].title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            )
          else
            Text(
              book.chapterCount > 0
                  ? s.t(
                      '${book.chapterCount} فصلًا. اضغط ابدأ القراءة.',
                      '${book.chapterCount} chapters. Tap start reading.',
                    )
                  : s.t(
                      'تظهر الفصول بعد التنزيل أو بدء القراءة.',
                      'Chapters appear after download or starting to read.',
                    ),
              style: TextStyle(color: t.textSecondary),
            ),
        ],
      ),
    );
  }

  Widget _detailsTab(String label, int index) {
    final t = context.soft;
    final selected = _tab == index;
    return Expanded(
      child: PressScale(
        onTap: () => setState(() => _tab = index),
        child: AnimatedContainer(
          duration: Duration(milliseconds: t.reduceMotion ? 0 : 220),
          padding: const EdgeInsets.symmetric(vertical: 13),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? t.accent : t.inset,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: selected ? t.onAccent : t.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _roundBtn(
    BuildContext context,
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
            filled: filled,
            color: filled ? t.accentInk : t.textPrimary,
          ),
        ),
      ),
    );
  }
}

class NovelReaderScreen extends StatefulWidget {
  const NovelReaderScreen({
    super.key,
    required this.book,
    required this.parsed,
  });
  final NovelBook book;
  final ParsedBook parsed;

  @override
  State<NovelReaderScreen> createState() => _NovelReaderScreenState();
}

class _NovelReaderScreenState extends State<NovelReaderScreen> {
  int _chapter = 0;

  /// Translation (v2.2.0): original | both | translation.
  String _translationView = 'original';
  final Map<String, String> _translatedParagraphs = {};
  bool _translatingChapter = false;
  final _scroll = ScrollController();
  Timer? _saveDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final progress = AppScope.of(context)
          .controller
          .novelProgress[widget.book.id];
      if (progress != null && mounted) {
        setState(() {
          _chapter = progress.chapterIndex.clamp(
            0,
            widget.parsed.chapters.length - 1,
          );
        });
      }
    });
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  int get _paragraphEstimate {
    if (!_scroll.hasClients) return 0;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return 0;
    final count = widget.parsed.chapters[_chapter].paragraphs.length;
    return ((_scroll.offset / max) * count).floor().clamp(0, count - 1);
  }

  void _onScroll() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 800), () {
      if (!mounted) return;
      AppScope.of(context).controller.saveNovelProgress(
        widget.book.id,
        chapterIndex: _chapter,
        paragraphIndex: _paragraphEstimate,
        finished:
            _chapter == widget.parsed.chapters.length - 1 &&
            _scroll.hasClients &&
            _scroll.offset >= _scroll.position.maxScrollExtent - 4,
      );
    });
  }

  void _goChapter(int index) {
    setState(() {
      _chapter = index.clamp(0, widget.parsed.chapters.length - 1);
    });
    _maybeAutoTranslateChapter();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    AppScope.of(context).controller.saveNovelProgress(
      widget.book.id,
      chapterIndex: _chapter,
      paragraphIndex: 0,
    );
  }

  String _paragraphKey(int chapter, int index) => '$chapter:$index';

  void _maybeAutoTranslateChapter() {
    final settings = AppScope.of(context).controller.settings;
    if (settings.translationMode != 'auto') return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_translateChapter());
    });
  }

  Future<void> _translateParagraph(int index) async {
    final paragraph = widget.parsed.chapters[_chapter].paragraphs[index];
    final key = _paragraphKey(_chapter, index);
    if (_translatedParagraphs.containsKey(key)) {
      setState(() => _translationView = 'both');
      return;
    }
    try {
      final engine = await buildTranslationEngine(
        AppScope.of(context).controller,
      );
      final result = await engine.translate(
        paragraph,
        workId: widget.book.id,
        context: widget.parsed.chapters[_chapter].title,
      );
      if (!mounted) return;
      setState(() {
        _translatedParagraphs[key] = result.text;
        _translationView = 'both';
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _translateChapter() async {
    if (_translatingChapter) return;
    final chapterIndex = _chapter;
    final paragraphs = widget.parsed.chapters[chapterIndex].paragraphs;
    setState(() => _translatingChapter = true);
    try {
      final engine = await buildTranslationEngine(
        AppScope.of(context).controller,
      );
      for (var i = 0; i < paragraphs.length; i++) {
        final key = _paragraphKey(chapterIndex, i);
        if (_translatedParagraphs.containsKey(key)) continue;
        final result = await engine.translate(
          paragraphs[i],
          workId: widget.book.id,
          context: widget.parsed.chapters[chapterIndex].title,
        );
        if (!mounted) return;
        setState(() {
          _translatedParagraphs[key] = result.text;
          _translationView = 'both';
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _translatingChapter = false);
    }
  }

  (Color, Color) _themeColors(NovelReaderTheme theme) => switch (theme) {
    NovelReaderTheme.bwDark => (const Color(0xFF0A0A0A), Colors.white),
    NovelReaderTheme.bwLight => (Colors.white, const Color(0xFF111111)),
    NovelReaderTheme.sepia => (
      const Color(0xFFF4ECD8),
      const Color(0xFF433422),
    ),
    NovelReaderTheme.gray => (const Color(0xFF2B2B2B), const Color(0xFFE8E8E8)),
  };

  Future<void> _showToc(S s) async {
    final progress = AppScope.of(context)
        .controller
        .novelProgress[widget.book.id];
    final bookmarks = progress?.bookmarks ?? const <String>[];
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Text(
            s.t('الفصول', 'Chapters'),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
          for (var i = 0; i < widget.parsed.chapters.length; i++)
            ListTile(
              title: Text(widget.parsed.chapters[i].title),
              trailing: i == _chapter
                  ? const PacIcon(PacIconName.check, size: 18)
                  : null,
              onTap: () {
                Navigator.of(sheetContext).pop();
                _goChapter(i);
              },
            ),
          if (bookmarks.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              s.t('العلامات', 'Bookmarks'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            for (final b in bookmarks)
              ListTile(
                leading: const PacIcon(PacIconName.bookmark, size: 18),
                title: Text(
                  '${widget.parsed.chapters[int.parse(b.split(':').first)].title} · ${b.split(':').last}',
                ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _goChapter(int.parse(b.split(':').first));
                },
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _showSettings(S s) async {
    final controller = AppScope.of(context).controller;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheet) {
          final settings = controller.novelReaderSettings;
          void update(NovelReaderSettings value) {
            controller.setNovelReaderSettings(value);
            setSheet(() {});
            setState(() {});
          }

          Widget slider(
            String label,
            double value,
            double min,
            double max,
            ValueChanged<double> onChanged,
          ) => Row(
            children: [
              SizedBox(width: 110, child: Text(label)),
              Expanded(
                child: Slider(
                  value: value,
                  min: min,
                  max: max,
                  onChanged: onChanged,
                ),
              ),
              Text(value.toStringAsFixed(value < 10 ? 1 : 0)),
            ],
          );

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            shrinkWrap: true,
            children: [
              Text(
                s.t('إعدادات القراءة', 'Reading settings'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              slider(
                s.t('حجم الخط', 'Font size'),
                settings.fontSize,
                13,
                30,
                (v) => update(settings.copyWith(fontSize: v)),
              ),
              slider(
                s.t('تباعد الأسطر', 'Line spacing'),
                settings.lineSpacing,
                1.2,
                2.4,
                (v) => update(settings.copyWith(lineSpacing: v)),
              ),
              slider(
                s.t('الهوامش', 'Margins'),
                settings.margin,
                8,
                48,
                (v) => update(settings.copyWith(margin: v)),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final (id, label) in [
                    ('naskh', s.t('نسخ', 'Naskh')),
                    ('kufi', s.t('كوفي', 'Kufi')),
                    ('system', s.t('النظام', 'System')),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: settings.fontFamily == id,
                      onSelected: (_) =>
                          update(settings.copyWith(fontFamily: id)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final (theme, label) in [
                    (NovelReaderTheme.bwDark, s.t('أسود', 'Black')),
                    (NovelReaderTheme.bwLight, s.t('أبيض', 'White')),
                    (NovelReaderTheme.sepia, s.t('سيبيا', 'Sepia')),
                    (NovelReaderTheme.gray, s.t('رمادي', 'Gray')),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: settings.theme == theme,
                      onSelected: (_) =>
                          update(settings.copyWith(theme: theme)),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final settings = scope.controller.novelReaderSettings;
    final (bg, fg) = _themeColors(settings.theme);
    final chapter = widget.parsed.chapters[_chapter];
    final rtl = widget.book.isRtl;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        foregroundColor: fg,
        elevation: 0,
        title: Text(
          chapter.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: fg, fontSize: 16),
        ),
        actions: [
          if (scope.controller.settings.translationMode != 'off')
            IconButton(
              tooltip: _translatingChapter
                  ? s.t('يترجم الفصل...', 'Translating chapter...')
                  : s.t('ترجمة الفصل', 'Translate chapter'),
              icon: _translatingChapter
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: fg,
                      ),
                    )
                  : PacIcon(PacIconName.sparkles, size: 20, color: fg),
              onPressed: _translatingChapter
                  ? null
                  : () => unawaited(_translateChapter()),
            ),
          IconButton(
            tooltip: s.t('علامة', 'Bookmark'),
            icon: PacIcon(PacIconName.bookmark, size: 20, color: fg),
            onPressed: () {
              final added = scope.controller.toggleNovelBookmark(
                widget.book.id,
                _chapter,
                _paragraphEstimate,
              );
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    added
                        ? s.t('أُضيفت علامة.', 'Bookmark added.')
                        : s.t('حُذفت العلامة.', 'Bookmark removed.'),
                  ),
                ),
              );
            },
          ),
          IconButton(
            tooltip: s.t('الفصول', 'Chapters'),
            icon: PacIcon(PacIconName.list, size: 20, color: fg),
            onPressed: () => _showToc(s),
          ),
          IconButton(
            tooltip: s.t('إعدادات القراءة', 'Reading settings'),
            icon: PacIcon(PacIconName.settings, size: 20, color: fg),
            onPressed: () => _showSettings(s),
          ),
        ],
      ),
      body: Column(
        children: [
          if (scope.controller.settings.translationMode != 'off' &&
              _translatedParagraphs.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final (value, label) in [
                    ('original', s.t('الأصل', 'Original')),
                    ('both', s.t('الأصل والترجمة', 'Both')),
                    ('translation', s.t('الترجمة', 'Translation')),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _translationView == value,
                      onSelected: (_) =>
                          setState(() => _translationView = value),
                    ),
                ],
              ),
            ),
          Expanded(
            child: Directionality(
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              child: ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(
                  settings.margin,
                  12,
                  settings.margin,
                  40,
                ),
                itemCount: chapter.paragraphs.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Text(
                        chapter.title,
                        style: TextStyle(
                          color: fg,
                          fontSize: settings.fontSize + 6,
                          fontWeight: FontWeight.w800,
                          fontFamily: settings.flutterFontFamily,
                          height: settings.lineSpacing,
                        ),
                      ),
                    );
                  }
                  final paragraphIndex = i - 1;
                  final original = chapter.paragraphs[paragraphIndex];
                  final translated =
                      _translatedParagraphs[_paragraphKey(
                        _chapter,
                        paragraphIndex,
                      )];
                  final showOriginal = _translationView != 'translation';
                  final showTranslation =
                      translated != null && _translationView != 'original';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: GestureDetector(
                      onLongPress:
                          scope.controller.settings.translationMode == 'off'
                          ? null
                          : () =>
                                unawaited(_translateParagraph(paragraphIndex)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (showOriginal)
                            Text(
                              original,
                              textAlign: TextAlign.justify,
                              style: TextStyle(
                                color: fg,
                                fontSize: settings.fontSize,
                                fontFamily: settings.flutterFontFamily,
                                height: settings.lineSpacing,
                              ),
                            ),
                          if (showTranslation) ...[
                            const SizedBox(height: 6),
                            Directionality(
                              textDirection: TextDirection.rtl,
                              child: GestureDetector(
                                onTap: () async {
                                  await showCorrectionDialog(
                                    context,
                                    source: original,
                                    current: translated,
                                    workId: widget.book.id,
                                  );
                                  if (!mounted) return;
                                  setState(() {
                                    _translatedParagraphs[_paragraphKey(
                                          _chapter,
                                          paragraphIndex,
                                        )] =
                                        scope.controller.translationMemory
                                            .lookup(
                                              original,
                                              workId: widget.book.id,
                                            ) ??
                                        translated;
                                  });
                                },
                                child: Text(
                                  translated,
                                  textAlign: TextAlign.justify,
                                  style: TextStyle(
                                    color: fg.withValues(alpha: 0.92),
                                    fontSize: scope
                                        .controller
                                        .settings
                                        .translationFontSize
                                        .clamp(11, 24),
                                    fontFamily: 'NotoNaskhArabic',
                                    fontFamilyFallback: const [
                                      'NotoKufiArabic',
                                    ],
                                    height: settings.lineSpacing,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Row(
            children: [
              TextButton(
                onPressed: _chapter > 0 ? () => _goChapter(_chapter - 1) : null,
                child: Text(
                  s.t('السابق', 'Previous'),
                  style: TextStyle(color: fg),
                ),
              ),
              Expanded(
                child: Text(
                  '${_chapter + 1} / ${widget.parsed.chapters.length}',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: fg),
                ),
              ),
              TextButton(
                onPressed: _chapter < widget.parsed.chapters.length - 1
                    ? () => _goChapter(_chapter + 1)
                    : null,
                child: Text(s.t('التالي', 'Next'), style: TextStyle(color: fg)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
