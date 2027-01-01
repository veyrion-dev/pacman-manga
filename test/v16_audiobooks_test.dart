import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalCupertinoLocalizations, GlobalMaterialLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/app_scope.dart';
import 'package:pacman_manga/core/audio_models.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/core/theme.dart';
import 'package:pacman_manga/screens/audiobooks.dart';
import 'package:pacman_manga/screens/browse.dart';
import 'package:pacman_manga/screens/library.dart';
import 'package:pacman_manga/services/audio_catalog.dart';
import 'package:pacman_manga/services/audio_player.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/extension_bridge.dart';

const archiveSearchFixture = {
  'response': {
    'numFound': 2,
    'docs': [
      {
        'identifier': 'kalilawadimna_2608_librivox',
        'title': 'كليلة ودمنة',
        'creator': 'ابن المقفع',
        'description': '<p>حكايات على ألسنة الحيوان</p>',
        'language': 'ara',
        'downloads': 1234,
      },
      {
        'identifier': 'pride_and_prejudice_librivox',
        'title': 'Pride and Prejudice',
        'creator': ['Jane Austen'],
        'description': 'A novel.',
        'language': ['eng'],
        'downloads': 99999,
      },
    ],
  },
};

const archiveMetadataFixture = {
  'metadata': {
    'title': 'كليلة ودمنة',
    'creator': 'ابن المقفع',
    'language': 'ara',
  },
  'files': [
    {
      'name': 'kalila_10_64kb.mp3',
      'length': '600',
      'size': '4800000',
      'title': 'الباب العاشر',
    },
    {'name': 'kalila_10.mp3', 'length': '600', 'size': '9600000'},
    {'name': 'kalila_02_128kb.mp3', 'length': '12:30', 'size': '12000000'},
    {
      'name': 'kalila_02_64kb.mp3',
      'length': '12:30',
      'size': '6000000',
      'title': 'الباب الثاني',
    },
    {'name': 'kalila_01_64kb.mp3', 'length': '300.5', 'size': '2400000'},
    {'name': 'cover.jpg', 'length': '0', 'size': '1000'},
    {'name': 'kalila_text.txt', 'size': '2000'},
  ],
};

const librivoxFixture = {
  'books': [
    {
      'id': '1234',
      'title': 'The Time Machine',
      'authors': [
        {'first_name': 'H. G.', 'last_name': 'Wells'},
      ],
      'description': '<p>Science fiction.</p>',
      'language': 'English',
      'sections': [
        {
          'id': '11',
          'section_number': '1',
          'title': 'Chapter 1',
          'listen_url': 'https://archive.org/download/tm/tm_01_64kb.mp3',
          'playtime': '900',
        },
        {
          'id': '12',
          'section_number': '2',
          'title': 'Chapter 2',
          'listen_url': 'https://archive.org/download/tm/tm_02_64kb.mp3',
          'playtime_secs': 1020,
        },
      ],
    },
  ],
};

const rssFixture = '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
<channel>
  <title><![CDATA[بودكاست الحكايات]]></title>
  <description>حكايات &amp; قصص</description>
  <language>ar-eg</language>
  <itunes:image href="https://example.com/cover.jpg"/>
  <item>
    <title>الحلقة الثانية</title>
    <guid>ep-2</guid>
    <enclosure url="https://example.com/ep2.mp3" length="8000000" type="audio/mpeg"/>
    <itunes:duration>1:02:03</itunes:duration>
  </item>
  <item>
    <title>إعلان فيديو</title>
    <enclosure url="https://example.com/ad.mp4" type="video/mp4"/>
  </item>
  <item>
    <title>الحلقة الأولى</title>
    <guid>ep-1</guid>
    <enclosure url="https://example.com/ep1.mp3?a=1&amp;b=2" type="audio/mpeg"/>
    <itunes:duration>25:10</itunes:duration>
  </item>
</channel>
</rss>
''';

AudioBook sampleBook() => AudioBook(
  id: 'archive:kalilawadimna_2608_librivox',
  title: 'كليلة ودمنة',
  author: 'ابن المقفع',
  description: 'حكايات على ألسنة الحيوان تحمل الحكمة والموعظة.',
  language: 'ar',
  chapters: [
    AudioChapter(
      id: 'c1',
      title: 'الباب الأول: الأسد والثور',
      url: 'https://archive.org/download/x/c1_64kb.mp3',
      durationSeconds: 1800,
    ),
    AudioChapter(
      id: 'c2',
      title: 'الباب الثاني: الحمامة المطوقة',
      url: 'https://archive.org/download/x/c2_64kb.mp3',
      durationSeconds: 1500,
    ),
    AudioChapter(
      id: 'c3',
      title: 'الباب الثالث: البوم والغربان',
      url: 'https://archive.org/download/x/c3_64kb.mp3',
      durationSeconds: 1200,
    ),
  ],
);

Future<void> loadFonts() async {
  for (final (family, assets) in [
    (
      'NotoKufiArabic',
      [
        'assets/fonts/NotoKufiArabic-Regular.ttf',
        'assets/fonts/NotoKufiArabic-Bold.ttf',
      ],
    ),
    (
      'NotoNaskhArabic',
      [
        'assets/fonts/NotoNaskhArabic-Regular.ttf',
        'assets/fonts/NotoNaskhArabic-Bold.ttf',
      ],
    ),
  ]) {
    final loader = FontLoader(family);
    for (final a in assets) {
      loader.addFont(rootBundle.load(a));
    }
    await loader.load();
  }
  final icons = File(
    '${Platform.environment['HOME']}/workspace/tools/flutter/bin/cache/'
    'artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  final dejavu = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
  if (await dejavu.exists()) {
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(await dejavu.readAsBytes())));
    await loader.load();
  }
  if (await icons.exists()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(await icons.readAsBytes())));
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  group('archive.org catalogue', () {
    test('language filter builds ara/eng/all queries', () {
      final ar = AudioCatalog.archiveSearchUri(
        filter: AudioLanguageFilter.ar,
        query: 'كليلة',
      );
      expect(Uri.decodeQueryComponent(ar.query), contains('language:ara'));
      expect(
        Uri.decodeQueryComponent(ar.query),
        contains('collection:librivoxaudio'),
      );
      expect(
        Uri.decodeQueryComponent(ar.query),
        contains('collection:audio_bookspoetry'),
      );
      final en = AudioCatalog.archiveSearchUri(filter: AudioLanguageFilter.en);
      expect(Uri.decodeQueryComponent(en.query), contains('language:eng'));
      final all = AudioCatalog.archiveSearchUri(
        filter: AudioLanguageFilter.all,
      );
      expect(Uri.decodeQueryComponent(all.query), isNot(contains('language:')));
      expect(AudioLanguageFilter.ar.accepts('ar'), isTrue);
      expect(AudioLanguageFilter.ar.accepts('en'), isFalse);
      expect(AudioLanguageFilter.all.accepts('en'), isTrue);
      expect(normalizeAudioLanguage('ara'), 'ar');
      expect(normalizeAudioLanguage('English'), 'en');
    });

    test('search fixture parses books with covers and languages', () {
      final books = AudioCatalog.parseArchiveSearch(archiveSearchFixture);
      expect(books.length, 2);
      expect(books.first.title, 'كليلة ودمنة');
      expect(books.first.language, 'ar');
      expect(
        books.first.coverUrl,
        'https://archive.org/services/img/kalilawadimna_2608_librivox',
      );
      expect(books.first.description, 'حكايات على ألسنة الحيوان');
      expect(books.last.author, 'Jane Austen');
      expect(books.last.language, 'en');
    });

    test('metadata chapters dedupe by section, prefer 64kb, natural sort', () {
      final chapters = AudioCatalog.parseArchiveChapters(
        'kalilawadimna_2608_librivox',
        archiveMetadataFixture,
      );
      expect(chapters.map((c) => c.id), [
        'kalila_01',
        'kalila_02',
        'kalila_10',
      ]);
      expect(chapters[1].url, endsWith('kalila_02_64kb.mp3'));
      expect(chapters[1].title, 'الباب الثاني');
      expect(chapters[1].durationSeconds, 750);
      expect(chapters[2].url, endsWith('kalila_10_64kb.mp3'));
      expect(chapters.first.durationSeconds, 301);
    });
  });

  group('librivox + rss parsers', () {
    test('librivox fixture: labelled source, sections with listen_url', () {
      final books = AudioCatalog.parseLibrivoxSearch(librivoxFixture);
      expect(books.single.sourceLabel, 'LibriVox');
      expect(books.single.author, 'H. G. Wells');
      expect(books.single.language, 'en');
      expect(books.single.chapters.length, 2);
      expect(books.single.chapters.first.durationSeconds, 900);
      expect(books.single.chapters.last.durationSeconds, 1020);
      expect(books.single.chapters.first.url, contains('archive.org/download'));
    });

    test('rss fixture: channel, audio enclosures only, durations', () {
      final book = AudioCatalog.parseRssPodcast(
        'https://example.com/feed.xml',
        rssFixture,
      );
      expect(book.title, 'بودكاست الحكايات');
      expect(book.coverUrl, 'https://example.com/cover.jpg');
      expect(book.language, 'ar');
      expect(book.chapters.length, 2);
      expect(book.chapters.first.title, 'الحلقة الثانية');
      expect(book.chapters.first.durationSeconds, 3723);
      expect(book.chapters.last.url, 'https://example.com/ep1.mp3?a=1&b=2');
      expect(book.chapters.last.durationSeconds, 1510);
      expect(
        AudioCatalog.podcastBookId('https://example.com/feed.xml'),
        book.id,
      );
    });
  });

  group('player state logic', () {
    test('seek clamp, next/previous, clock, progress fraction', () {
      expect(
        clampSeek(const Duration(seconds: -5), const Duration(minutes: 10)),
        Duration.zero,
      );
      expect(
        clampSeek(const Duration(minutes: 20), const Duration(minutes: 10)),
        const Duration(minutes: 10),
      );
      expect(nextChapterIndex(0, 3), 1);
      expect(nextChapterIndex(2, 3), isNull);
      expect(previousChapterIndex(0, 3), isNull);
      expect(previousChapterIndex(2, 3), 1);
      expect(formatAudioClock(const Duration(seconds: 3723)), '1:02:03');
      expect(formatAudioClock(const Duration(seconds: 754)), '12:34');
      final book = sampleBook();
      // Chapter 2 (index 1) halfway: (1800 + 750) / 4500.
      expect(
        audioProgressFraction(book.chapters, 1, const Duration(seconds: 750)),
        closeTo(2550 / 4500, 0.001),
      );
      expect(parseAudioDurationSeconds('1:02:03'), 3723);
      expect(parseAudioDurationSeconds('12:30'), 750);
      expect(parseAudioDurationSeconds(42), 42);
    });

    test('controller preview state, speed clamp, sleep timer', () async {
      final audio = AudioPlayerController();
      final book = sampleBook();
      audio.previewQueue(
        book,
        book.chapters,
        startIndex: 1,
        startPosition: const Duration(seconds: 750),
        isPlaying: true,
      );
      expect(audio.hasBook, isTrue);
      expect(audio.chapter!.title, contains('الحمامة'));
      expect(audio.hasNext, isTrue);
      expect(audio.hasPrevious, isTrue);
      expect(audio.bookProgress, closeTo(2550 / 4500, 0.001));
      await audio.setSpeed(3);
      expect(audio.speed, 2.0);
      await audio.setSpeed(0.1);
      expect(audio.speed, 0.5);
      audio.setSleepTimer(15);
      expect(audio.sleepRemaining, isNotNull);
      expect(audio.sleepRemaining!.inMinutes, greaterThanOrEqualTo(14));
      audio.setSleepTimer(null);
      expect(audio.sleepRemaining, isNull);
      audio.dispose();
    });
  });

  group('position persistence', () {
    test('save/continue/progress survive store export + reload', () async {
      final dir = await Directory.systemTemp.createTemp('noun-v16');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/store.json');
      final controller = AppController(store: LocalStore(file), sources: {});
      final book = sampleBook();
      controller.setAudioBookSaved(book, true);
      controller.saveAudioProgress(
        book.id,
        chapterIndex: 1,
        positionSeconds: 750,
      );
      controller.addPodcastFeed(
        PodcastFeed(url: 'https://example.com/feed.xml', title: 'بودكاست'),
      );
      controller.setAudioDownload(
        book,
        book.chapters.first,
        '/docs/audio_downloads/x/c1.mp3',
      );
      // Persist is chained async; wait for the LAST save to land.
      for (var i = 0; i < 250; i++) {
        if (await file.exists() &&
            (await file.readAsString()).contains('audio_downloads')) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final reloaded = AppController(store: LocalStore(file), sources: {});
      await reloaded.load();
      expect(reloaded.loadError, isNull);
      expect(reloaded.savedAudioBooks.single.title, 'كليلة ودمنة');
      expect(reloaded.continueListening.single.id, book.id);
      final progress = reloaded.audioProgress[book.id]!;
      expect(progress.chapterIndex, 1);
      expect(progress.positionSeconds, 750);
      expect(
        reloaded.audioBookProgressFraction(reloaded.audioBooks[book.id]!),
        closeTo(2550 / 4500, 0.001),
      );
      expect(reloaded.podcastFeeds.single.title, 'بودكاست');
      expect(
        reloaded.audioBooks[book.id]!.chapters.first.localPath,
        '/docs/audio_downloads/x/c1.mp3',
      );
      // Backup round-trip keeps audio data; credentials never in export.
      final exported = jsonEncode(reloaded.exportData());
      expect(exported, contains('audioBooks'));
      expect(exported.toLowerCase(), isNot(contains('password')));
    });
  });

  group('account sources', () {
    test('arabcast credential window + DRM platforms listed', () {
      final arabcast = kAccountSources.firstWhere((s) => s.id == 'arabcast');
      expect(arabcast.url, 'https://arabcast.org');
      expect(arabcast.hasCredentialWindow, isTrue);
      expect(
        kAccountSources.map((s) => s.id),
        containsAll(['storytel', 'audible', 'iqraaly']),
      );
      for (final source in kAccountSources) {
        expect(source.url, startsWith('https://'));
      }
    });
  });

  testWidgets('ar dark B/W: audio home, details, player screenshots', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('noun-v16-shots'),
    );
    addTearDown(() async {
      try {
        await dir!.delete(recursive: true);
      } catch (_) {}
    });
    final controller = AppController(
      store: LocalStore(File('${dir!.path}/store.json')),
      sources: {},
    );
    controller.settings
      ..language = 'ar'
      ..themeMode = 'dark'
      ..themeId = 'noun';
    final book = sampleBook();
    controller.setAudioBookSaved(book, true);
    controller.saveAudioProgress(
      book.id,
      chapterIndex: 1,
      positionSeconds: 750,
    );
    final english = AudioBook(
      id: 'archive:pride_and_prejudice_librivox',
      title: 'Pride and Prejudice',
      author: 'Jane Austen',
      language: 'en',
    );
    final audio = AudioPlayerController()
      ..previewQueue(
        book,
        book.chapters,
        startIndex: 1,
        startPosition: const Duration(seconds: 750),
        isPlaying: true,
      );
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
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
          darkTheme: buildTheme(dark: true),
          themeMode: ThemeMode.dark,
          builder: (context, child) => AppScope(
            controller: controller,
            downloads: DownloadManager(controller: controller, root: dir),
            bridge: ExtensionBridge(),
            audio: audio,
            child: child ?? const SizedBox.shrink(),
          ),
          home: AudiobooksScreen(
            previewArabic: [book],
            previewEnglish: [english],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));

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

    expect(find.text('الكتب الصوتية'), findsWidgets);
    expect(find.text('أكمل الاستماع'), findsOneWidget);
    expect(find.text('اختيارات عربية'), findsOneWidget);
    await capture('noun-audio-home-dark-ar');

    // Details via the Arabic pick card.
    await tester.tap(find.byType(AudioBookCard).first);
    await tester.pumpAndSettle();
    expect(find.byType(AudioBookDetailsScreen), findsOneWidget);
    expect(find.text('أكمل الاستماع'), findsWidgets);
    expect(find.textContaining('الباب الثاني'), findsWidgets);
    await capture('noun-audio-details-dark-ar');

    // Player (preview queue state).
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(builder: (_) => const AudioPlayerScreen()),
        );
    await tester.pumpAndSettle();
    expect(find.byType(AudioPlayerScreen), findsOneWidget);
    expect(find.textContaining('الفصل 2 من 3'), findsOneWidget);
    expect(find.text('12:30'), findsWidgets);
    await capture('noun-audio-player-dark-ar');

    // Browse partitioned by content type: Manga | Audiobooks | Novels.
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildTheme(dark: true),
          darkTheme: buildTheme(dark: true),
          themeMode: ThemeMode.dark,
          builder: (context, child) => AppScope(
            controller: controller,
            downloads: DownloadManager(controller: controller, root: dir),
            bridge: ExtensionBridge(),
            audio: audio,
            child: child ?? const SizedBox.shrink(),
          ),
          home: BrowseScreen(
            previewArabicAudio: [book],
            previewEnglishAudio: [english],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    // Manga tab: manga sources/extensions/hidden only.
    expect(find.text('مانجا'), findsOneWidget);
    expect(find.text('روايات'), findsOneWidget);
    expect(find.text('المصادر'), findsWidgets);
    expect(find.text('اختيارات عربية'), findsNothing);
    await tester.tap(find.text('الكتب الصوتية').first);
    await tester.pumpAndSettle();
    // Audiobooks tab: audio sources only, no manga tabs.
    expect(find.text('اختيارات عربية'), findsOneWidget);
    expect(find.text('المصادر'), findsNothing);
    await capture('noun-browse-partitioned-dark-ar');
    // Novels section (v1.7.0): real partitioned novels catalogue.
    await tester.tap(find.text('روايات'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('ابحث عن رواية'), findsOneWidget);

    // Library partitioned: manga and saved audiobooks never mix.
    controller.upsertManga(
      MangaItem(
        sourceId: 'fake',
        sourceMangaId: 'm1',
        title: 'مانجا محفوظة',
        inLibrary: true,
        initialized: true,
      ),
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildTheme(dark: true),
          darkTheme: buildTheme(dark: true),
          themeMode: ThemeMode.dark,
          builder: (context, child) => AppScope(
            controller: controller,
            downloads: DownloadManager(controller: controller, root: dir),
            bridge: ExtensionBridge(),
            audio: audio,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const LibraryScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    // Manga section: manga only, counts on type tabs.
    expect(find.text('مانجا 1'), findsOneWidget);
    expect(find.text('الكتب الصوتية 1'), findsOneWidget);
    expect(find.text('مانجا محفوظة'), findsWidgets);
    expect(find.text('كليلة ودمنة'), findsNothing);
    await tester.tap(find.text('الكتب الصوتية 1'));
    await tester.pumpAndSettle();
    // Audio section: continue listening + saved, direct play, no manga.
    expect(find.text('أكمل الاستماع'), findsOneWidget);
    expect(find.text('الكتب الصوتية المحفوظة'), findsOneWidget);
    expect(find.text('كليلة ودمنة'), findsWidgets);
    expect(find.textContaining('57٪'), findsWidgets);
    expect(find.text('مانجا محفوظة'), findsNothing);
    await capture('noun-library-partitioned-dark-ar');
    expect(tester.takeException(), isNull);
  });
}
