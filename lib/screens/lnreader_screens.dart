/// LNReader plugin UI (v1.8.0): bundled ar/en novel plugins ready
/// in the Novels partition, hide/restore, popular/search, details
/// with Description tab first, chapters, reader and chapter
/// downloads. Plugin execution: services/lnreader_host.dart.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/novel_models.dart';
import '../core/theme.dart';
import '../services/epub_parser.dart';
import '../services/lnreader_host.dart';
import 'common.dart';
import 'cover_zoom.dart';
import 'novels.dart';

final _host = LnReaderHost();

/// Bundled plugin rows with hide/restore, filtered by language.
class LnPluginsSection extends StatefulWidget {
  const LnPluginsSection({super.key, required this.filter});
  final NovelLanguageFilter filter;

  @override
  State<LnPluginsSection> createState() => _LnPluginsSectionState();
}

class _LnPluginsSectionState extends State<LnPluginsSection> {
  late final Future<List<LnPluginMeta>> _plugins = _host.bundledPlugins();
  bool _showHidden = false;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    return FutureBuilder<List<LnPluginMeta>>(
      future: _plugins,
      builder: (context, snap) {
        final all = (snap.data ?? const <LnPluginMeta>[])
            .where(
              (p) =>
                  widget.filter == NovelLanguageFilter.all ||
                  p.lang == widget.filter.name,
            )
            .toList();
        if (all.isEmpty) return const SizedBox.shrink();
        final hidden = scope.controller.lnHiddenPlugins;
        final visible = all.where((p) => !hidden.contains(p.id)).toList();
        final hiddenList = all.where((p) => hidden.contains(p.id)).toList();
        Widget row(LnPluginMeta p, {required bool isHidden}) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: PressScale(
            onTap: isHidden
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => LnPluginScreen(meta: p),
                    ),
                  ),
            child: SoftSurface(
              radius: 22,
              depth: 3,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  PacIcon(PacIconName.layers, size: 20, color: t.accentInk),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(
                    p.lang == 'ar' ? 'AR' : 'EN',
                    style: TextStyle(color: t.textSecondary, fontSize: 12),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: isHidden
                        ? s.t('استعادة', 'Restore')
                        : s.t('إخفاء', 'Hide'),
                    icon: Icon(
                      isHidden
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                      size: 20,
                    ),
                    onPressed: () =>
                        scope.controller.setLnPluginHidden(p.id, !isHidden),
                  ),
                ],
              ),
            ),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 20),
            Text(
              s.t(
                'مصادر LNReader الجاهزة (${visible.length})',
                'Ready LNReader sources (${visible.length})',
              ),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            for (final p in visible) row(p, isHidden: false),
            if (hiddenList.isNotEmpty) ...[
              TextButton(
                onPressed: () => setState(() => _showHidden = !_showHidden),
                child: Text(
                  s.t(
                    'المخفية (${hiddenList.length})',
                    'Hidden (${hiddenList.length})',
                  ),
                ),
              ),
              if (_showHidden)
                for (final p in hiddenList) row(p, isHidden: true),
            ],
          ],
        );
      },
    );
  }
}

class LnPluginScreen extends StatefulWidget {
  const LnPluginScreen({super.key, required this.meta});
  final LnPluginMeta meta;

  @override
  State<LnPluginScreen> createState() => _LnPluginScreenState();
}

class _LnPluginScreenState extends State<LnPluginScreen> {
  Future<List<NovelBook>>? _results;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _results = _host.popular(widget.meta);
  }

  void _search() {
    setState(() {
      _results = _query.trim().isEmpty
          ? _host.popular(widget.meta)
          : _host.search(widget.meta, _query.trim());
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    final t = context.soft;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.meta.name),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: [
          GlassSurface(
            radius: 999,
            qualityCap: 'standard',
            child: TextField(
              onChanged: (v) => _query = v,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: s.t('ابحث في المصدر…', 'Search this source…'),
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
          ),
          const SizedBox(height: 16),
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
                      ExpansionTile(
                        title: Text(
                          s.t('تفاصيل الخطأ', 'Error details'),
                          style: TextStyle(color: t.textSecondary),
                        ),
                        children: [
                          SelectableText(
                            '${snap.error}',
                            style: TextStyle(color: t.textSecondary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: _search,
                        child: Text(s.t('حاول مجددًا', 'Retry')),
                      ),
                    ],
                  ),
                );
              }
              final books = snap.data ?? const [];
              if (books.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    s.t('لا نتائج.', 'No results.'),
                    textAlign: TextAlign.center,
                  ),
                );
              }
              return Column(
                children: [
                  for (final book in books)
                    NovelBookTile(book: book, lnMeta: widget.meta),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// LNReader novel details: Description tab first (Ahmed), then
/// Chapters. Save to partitioned library, read, download chapters.
class LnNovelDetailsScreen extends StatefulWidget {
  const LnNovelDetailsScreen({
    super.key,
    required this.meta,
    required this.book,
    this.previewChapters,
  });
  final LnPluginMeta meta;
  final NovelBook book;
  final List<LnChapterRef>? previewChapters;

  @override
  State<LnNovelDetailsScreen> createState() => _LnNovelDetailsScreenState();
}

class _LnNovelDetailsScreenState extends State<LnNovelDetailsScreen> {
  int _tab = 0; // 0 description (first on entry), 1 chapters
  Future<({NovelBook book, List<LnChapterRef> chapters})>? _details;

  @override
  void initState() {
    super.initState();
    _details = widget.previewChapters != null
        ? Future.value((book: widget.book, chapters: widget.previewChapters!))
        : _host.details(widget.meta, widget.book).then((result) {
            if (mounted) {
              AppScope.of(context).controller.upsertNovel(result.book);
            }
            return result;
          });
  }

  Future<void> _openChapter(
    NovelBook book,
    List<LnChapterRef> chapters,
    int index,
  ) async {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final chapter = chapters[index];
    try {
      List<String> paragraphs;
      final downloaded =
          scope.controller.lnChapterDownloads['${book.id}|${chapter.path}'];
      if (downloaded != null && await File(downloaded).exists()) {
        paragraphs = (await File(downloaded).readAsString()).split('\n\n');
      } else {
        paragraphs = await _host.chapterParagraphs(widget.meta, chapter.path);
      }
      if (!mounted) return;
      scope.controller.saveNovelProgress(
        book.id,
        chapterIndex: index,
        paragraphIndex: 0,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NovelReaderScreen(
            book: book,
            parsed: ParsedBook(
              title: book.title,
              chapters: [
                NovelChapter(title: chapter.name, paragraphs: paragraphs),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(sourceErrorMessage(s, e))));
      }
    }
  }

  Future<void> _downloadChapter(NovelBook book, LnChapterRef chapter) async {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    try {
      final paragraphs = await _host.chapterParagraphs(
        widget.meta,
        chapter.path,
      );
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/lnreader');
      await folder.create(recursive: true);
      final file = File(
        '${folder.path}/${book.id.hashCode}_${chapter.path.hashCode}.txt',
      );
      await file.writeAsString(paragraphs.join('\n\n'), flush: true);
      scope.controller.recordLnChapterDownload(
        book.id,
        chapter.path,
        file.path,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.t('تم تنزيل الفصل.', 'Chapter downloaded.')),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(sourceErrorMessage(s, e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.meta.name),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: FutureBuilder<({NovelBook book, List<LnChapterRef> chapters})>(
        future: _details,
        builder: (context, snap) {
          final book =
              scope.controller.novels[widget.book.id] ??
              snap.data?.book ??
              widget.book;
          final chapters = snap.data?.chapters ?? const <LnChapterRef>[];
          return ListView(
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
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (book.author.isNotEmpty)
                Text(
                  book.author,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.textSecondary, fontSize: 16),
                ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  PressScale(
                    onTap: () =>
                        scope.controller.setNovelSaved(book, !book.saved),
                    child: SoftSurface(
                      radius: 999,
                      depth: 3,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PacIcon(
                            PacIconName.bookmark,
                            size: 18,
                            filled: book.saved,
                            color: t.accentInk,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            book.saved
                                ? s.t('في المكتبة', 'In library')
                                : s.t('حفظ في المكتبة', 'Save to library'),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  _tabButton(s.t('الوصف', 'Description'), 0),
                  const SizedBox(width: 10),
                  _tabButton(
                    '${s.t('الفصول', 'Chapters')} (${chapters.length})',
                    1,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (snap.connectionState != ConnectionState.done)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (snap.hasError)
                Text(
                  sourceErrorMessage(s, snap.error!),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.textSecondary),
                )
              else if (_tab == 0)
                book.description.isEmpty
                    ? Text(
                        s.t('لا وصف متاح.', 'No description available.'),
                        style: TextStyle(color: t.textSecondary),
                      )
                    : BidiParagraphs(text: book.description)
              else
                Column(
                  children: [
                    for (var i = 0; i < chapters.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SoftSurface(
                          radius: 20,
                          depth: 3,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  onTap: () => _openChapter(book, chapters, i),
                                  child: Text(
                                    chapters[i].name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: s.t('تنزيل الفصل', 'Download chapter'),
                                icon: Icon(
                                  scope.controller.lnChapterDownloads
                                          .containsKey(
                                            '${book.id}|${chapters[i].path}',
                                          )
                                      ? Icons.download_done_rounded
                                      : Icons.download_rounded,
                                  size: 20,
                                ),
                                onPressed: () =>
                                    _downloadChapter(book, chapters[i]),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _tabButton(String label, int index) {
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
}
