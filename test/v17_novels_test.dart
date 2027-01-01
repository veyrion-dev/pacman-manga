import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalCupertinoLocalizations, GlobalMaterialLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/app_scope.dart';
import 'package:pacman_manga/core/audio_models.dart';
import 'package:pacman_manga/screens/common.dart';
import 'package:pacman_manga/services/audio_metadata.dart';
import 'package:pacman_manga/services/audio_player.dart';
import 'package:pacman_manga/core/novel_models.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/core/theme.dart';
import 'package:pacman_manga/screens/novels.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/epub_parser.dart';
import 'package:pacman_manga/services/extension_bridge.dart';
import 'package:pacman_manga/services/novel_catalog.dart';

Uint8List buildEpub() {
  final archive = Archive();
  void add(String name, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add(
    'META-INF/container.xml',
    '<?xml version="1.0"?><container><rootfiles>'
        '<rootfile full-path="OEBPS/content.opf"/></rootfiles></container>',
  );
  add('OEBPS/content.opf', '''<?xml version="1.0"?>
<package><metadata>
<dc:title>رواية تجريبية</dc:title><dc:creator>كاتب عربي</dc:creator>
<dc:language>ar</dc:language></metadata>
<manifest>
<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
<item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
</manifest>
<spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>''');
  add('OEBPS/toc.ncx', '''<ncx><navMap>
<navPoint><navLabel><text>الفصل الأول</text></navLabel><content src="ch1.xhtml"/></navPoint>
<navPoint><navLabel><text>الفصل الثاني</text></navLabel><content src="ch2.xhtml"/></navPoint>
</navMap></ncx>''');
  add(
    'OEBPS/ch1.xhtml',
    '<html><body><h1>الفصل الأول</h1><p>بدأت الحكاية في مدينة بعيدة.</p>'
        '<p>وكان البطل &amp; صديقه يسيران معًا.</p></body></html>',
  );
  add(
    'OEBPS/ch2.xhtml',
    '<html><body><h1>الفصل الثاني</h1><p>انتهت الرحلة أخيرًا.</p></body></html>',
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

NovelBook sampleBook() => NovelBook(
  id: 'safahat:123',
  title: 'كليلة ودمنة',
  author: 'ابن المقفع',
  description: 'حكايات على ألسنة الحيوان والطير.',
  language: 'ar',
  kind: NovelSourceKind.safahat,
  sourceLabel: 'صفحات | Safahat',
  epubUrl: 'https://downloads.hindawi.org/books/123.epub',
  chapterCount: 2,
);

void main() {
  group('novel source parsers', () {
    test('gutendex fixture', () {
      final books = parseGutendex(
        jsonEncode({
          'count': 1,
          'results': [
            {
              'id': 1342,
              'title': 'Pride and Prejudice',
              'authors': [
                {'name': 'Austen, Jane'},
              ],
              'languages': ['en'],
              'subjects': ['Love stories'],
              'formats': {
                'application/epub+zip':
                    'https://www.gutenberg.org/ebooks/1342.epub3.images',
                'text/plain; charset=utf-8':
                    'https://www.gutenberg.org/ebooks/1342.txt.utf-8',
                'image/jpeg': 'https://example.org/cover.jpg',
              },
            },
          ],
        }),
      );
      expect(books.single.id, 'gutenberg:1342');
      expect(books.single.language, 'en');
      expect(books.single.epubUrl, contains('epub'));
      expect(books.single.textUrl, contains('txt'));
    });

    test('safahat list + detail fixtures', () {
      const html = '''
<ul><li class="bookCover"><a href="/books/123/"><img alt="كتاب بعنوان كليلة ودمنة" src="/covers/123.jpg"></a></li>
<li class="bookCover"><a href='/books/456/'><img alt="كتاب بعنوان الأيام" src="https://example.org/a.jpg"></a></li></ul>''';
      final books = parseSafahatList(html);
      expect(books.length, 2);
      expect(books.first.title, 'كليلة ودمنة');
      expect(books.first.language, 'ar');
      expect(
        books.first.epubUrl,
        'https://downloads.hindawi.org/books/123.epub',
      );
      final detailed = parseSafahatDetail(
        '<h1>كليلة ودمنة</h1><a href="/authors/ibn/">ابن المقفع</a>'
        '<a id="epub" href="https://downloads.hindawi.org/books/123.epub">EPUB</a>',
        books.first,
      );
      expect(detailed.author, 'ابن المقفع');
    });

    test('archive texts fixture + language filter', () {
      final books = parseArchiveTexts(
        jsonEncode({
          'response': {
            'docs': [
              {
                'identifier': 'arabic_book',
                'title': 'رواية عربية',
                'creator': 'مؤلف',
                'language': 'ara',
              },
              {
                'identifier': 'english_book',
                'title': 'English Novel',
                'creator': ['Writer'],
                'language': 'eng',
              },
            ],
          },
        }),
      );
      expect(books.map((b) => b.language), ['ar', 'en']);
      expect(
        books.where((b) => NovelLanguageFilter.ar.accepts(b.language)).length,
        1,
      );
      expect(books.first.epubUrl, contains('archive.org/download'));
    });
  });

  group('epub/txt parsing', () {
    test('epub chapters, titles, metadata, entities', () {
      final parsed = parseEpub(buildEpub());
      expect(parsed.title, 'رواية تجريبية');
      expect(parsed.author, 'كاتب عربي');
      expect(parsed.language, 'ar');
      expect(parsed.chapters.length, 2);
      expect(parsed.chapters.first.title, 'الفصل الأول');
      expect(parsed.chapters.first.paragraphs.first, contains('بدأت الحكاية'));
      expect(parsed.chapters.first.paragraphs.last, contains('&'));
    });

    test('txt english chapters + gutenberg boilerplate trim', () {
      final parsed = parseTxt('''
Header junk
*** START OF THE PROJECT GUTENBERG EBOOK X ***
Chapter 1
It is a truth universally acknowledged.

Chapter 2
Mr. Bennet was among the earliest.
*** END OF THE PROJECT GUTENBERG EBOOK X ***
Footer junk''');
      expect(parsed.chapters.length, 2);
      expect(parsed.chapters.first.paragraphs.single, contains('truth'));
    });

    test('txt arabic chapters', () {
      final parsed = parseTxt(
        'الفصل الأول\nبدأت الحكاية.\n\nالفصل الثاني\nانتهت الحكاية.',
      );
      expect(parsed.chapters.length, 2);
      expect(parsed.chapters.last.title, 'الفصل الثاني');
    });
  });

  test('reader settings + novel persistence roundtrip', () async {
    final dir = await Directory.systemTemp.createTemp('noun-v17');
    addTearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });
    final controller = AppController(
      store: LocalStore(File('${dir.path}/store.json')),
      sources: const {},
    );
    controller.setNovelSaved(sampleBook(), true);
    controller.saveNovelProgress(
      'safahat:123',
      chapterIndex: 1,
      paragraphIndex: 3,
    );
    controller.toggleNovelBookmark('safahat:123', 1, 3);
    controller.setNovelReaderSettings(
      NovelReaderSettings(
        fontSize: 22,
        fontFamily: 'kufi',
        lineSpacing: 2.0,
        margin: 30,
        theme: NovelReaderTheme.sepia,
      ),
    );
    final data = controller.exportData();
    final restored = AppController(
      store: LocalStore(File('${dir.path}/store2.json')),
      sources: const {},
    );
    restored.applyData(data);
    expect(restored.savedNovels.single.title, 'كليلة ودمنة');
    expect(restored.novelProgress['safahat:123']!.chapterIndex, 1);
    expect(restored.novelProgress['safahat:123']!.bookmarks, ['1:3']);
    expect(restored.continueReadingNovels.single.id, 'safahat:123');
    expect(restored.novelReaderSettings.fontSize, 22);
    expect(restored.novelReaderSettings.theme, NovelReaderTheme.sepia);
    // Old backups without novel keys still load.
    restored.applyData({'schema': 1});
    expect(restored.novels, isEmpty);
    expect(restored.novelReaderSettings.fontSize, 18);
  });

  testWidgets('ar dark: novels home, details, reader screenshots', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('noun-v17-ui'),
    );
    addTearDown(() async {
      try {
        await dir!.delete(recursive: true);
      } catch (_) {}
    });
    final controller = AppController(
      store: LocalStore(File('${dir!.path}/store.json')),
      sources: const {},
    );
    controller.settings
      ..language = 'ar'
      ..themeMode = 'dark'
      ..themeId = 'noun';
    final book = sampleBook();
    controller.setNovelSaved(book, true);
    controller.saveNovelProgress(book.id, chapterIndex: 0, paragraphIndex: 0);
    final parsed = parseEpub(buildEpub());
    final key = GlobalKey();

    Widget app(Widget home) => RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: buildTheme(dark: true),
        home: AppScope(
          controller: controller,
          downloads: DownloadManager(controller: controller, root: dir),
          bridge: ExtensionBridge(),
          child: Scaffold(body: home),
        ),
      ),
    );

    Future<void> capture(String name) async {
      await tester.pump();
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final out = Directory('build-evidence');
        await out.create(recursive: true);
        await File('${out.path}/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
      });
    }

    await tester.pumpWidget(
      app(
        NovelsScreen(
          embedded: true,
          previewBooks: [
            book,
            NovelBook(
              id: 'gutenberg:1342',
              title: 'Pride and Prejudice',
              author: 'Jane Austen',
              language: 'en',
              sourceLabel: 'Project Gutenberg',
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('كليلة ودمنة'), findsWidgets);
    await capture('noun-novels-home-dark-ar');
    await tester.scrollUntilVisible(
      find.text('أكمل القراءة').first,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('أكمل القراءة'), findsWidgets);

    await tester.pumpWidget(
      app(NovelDetailsScreen(book: book, previewParsed: parsed)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('أكمل القراءة'), findsWidgets);
    await capture('noun-novels-details-dark-ar');

    await tester.pumpWidget(app(NovelReaderScreen(book: book, parsed: parsed)));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('بدأت الحكاية'), findsWidgets);
    await capture('noun-novels-reader-dark-ar');
  });

  group('v1.6.0 device-video bug fixes', () {
    test('local aggregate excluded from saved/continue', () async {
      final dir = await Directory.systemTemp.createTemp('noun-v17-bugs');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: const {},
      );
      final aggregate = AudioBook(
        id: 'local:1',
        title: 'ملفات محلية (39)',
        kind: AudioSourceKind.local,
        chapters: [
          AudioChapter(id: 'a', title: 'a', url: '/a.mp3'),
          AudioChapter(id: 'b', title: 'b', url: '/b.mp3'),
        ],
        saved: true,
      );
      final realLocal = AudioBook(
        id: 'local:2',
        title: 'كتابي المحلي',
        kind: AudioSourceKind.local,
        chapters: [AudioChapter(id: 'c', title: 'c', url: '/c.mp3')],
        saved: true,
      );
      controller.upsertAudioBook(aggregate, notify: false);
      controller.upsertAudioBook(realLocal, notify: false);
      controller.saveAudioProgress(
        aggregate.id,
        chapterIndex: 0,
        positionSeconds: 10,
      );
      controller.saveAudioProgress(
        realLocal.id,
        chapterIndex: 0,
        positionSeconds: 10,
      );
      expect(aggregate.isLocalAggregate, isTrue);
      expect(controller.savedAudioBooks.map((b) => b.id), ['local:2']);
      expect(controller.continueListening.map((b) => b.id), ['local:2']);
    });

    test('stale player error clears when playing', () {
      final player = AudioPlayerController();
      player.error = 'تعذر الاتصال';
      player.notePlaying();
      expect(player.error, isNull);
    });

    test('paragraph direction by first strong character', () {
      expect(paragraphDirection('وصف عربي English'), TextDirection.rtl);
      expect(paragraphDirection('English description عربي'), TextDirection.ltr);
      expect(paragraphDirection('123 وصف'), TextDirection.rtl);
    });
  });

  test('embedded ID3 artwork/title/artist/duration extracted', () {
    List<int> frame(String id, List<int> body) => [
      ...id.codeUnits,
      (body.length >> 24) & 0xFF,
      (body.length >> 16) & 0xFF,
      (body.length >> 8) & 0xFF,
      body.length & 0xFF,
      0,
      0,
      ...body,
    ];
    List<int> textFrame(String id, String value) =>
        frame(id, [3, ...utf8.encode(value)]);
    final jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9];
    final apic = frame('APIC', [
      3,
      ...'image/jpeg'.codeUnits,
      0,
      3,
      0,
      ...jpeg,
    ]);
    final frames = [
      ...textFrame('TIT2', 'حلقة البودكاست'),
      ...textFrame('TPE1', 'المذيع'),
      ...textFrame('TALB', 'بودكاستي'),
      ...textFrame('TLEN', '754000'),
      ...apic,
    ];
    final size = frames.length;
    final mp3 = Uint8List.fromList([
      ...'ID3'.codeUnits,
      3,
      0,
      0,
      (size >> 21) & 0x7F,
      (size >> 14) & 0x7F,
      (size >> 7) & 0x7F,
      size & 0x7F,
      ...frames,
      0xFF,
      0xFB,
    ]);
    final meta = parseAudioMetadata(mp3);
    expect(meta.title, 'حلقة البودكاست');
    expect(meta.artist, 'المذيع');
    expect(meta.album, 'بودكاستي');
    expect(meta.durationSeconds, 754);
    expect(meta.hasArtwork, isTrue);
    expect(meta.artwork, jpeg);
    expect(meta.artworkMime, 'image/jpeg');
  });
}
