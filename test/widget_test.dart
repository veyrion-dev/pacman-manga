import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/source.dart';
import 'package:pacman_manga/core/source_filter.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/main.dart';
import 'package:pacman_manga/screens/browse.dart';
import 'package:pacman_manga/screens/common.dart';
import 'package:pacman_manga/screens/manga_details.dart';
import 'package:pacman_manga/screens/more_settings.dart';
import 'package:pacman_manga/screens/reader.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/extension_bridge.dart';

Future<void> deleteTempDir(Directory dir) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

class FakeSource implements MangaSource {
  FakeSource(this.pageFile, {this.id = 'fake', this.name = 'Fake Source'});

  final String pageFile;

  @override
  final String id;
  @override
  final String name;
  @override
  String get lang => 'en';
  @override
  String get pkgName => '';
  @override
  bool get supportsLatest => true;
  @override
  bool get isOnline => true;

  MangaItem _manga(String id, String title) => MangaItem(
    sourceId: id == 'seed' ? 'fake' : 'fake',
    sourceMangaId: id,
    title: title,
    author: 'Test Author',
    description: 'A test manga used for screenshots and widget tests.',
    genres: const ['Action', 'Adventure'],
    status: MangaStatus.ongoing,
    initialized: true,
  );

  @override
  Future<SourcePage> popular(int page) async => SourcePage(
    manga: [_manga('seed', 'Seed Manga'), _manga('two', 'Second Title')],
    hasNextPage: false,
  );

  @override
  Future<SourcePage> latest(int page) => popular(page);

  @override
  Future<SourcePage> search(String query, int page) async =>
      SourcePage(manga: [_manga('seed', 'Seed Manga')], hasNextPage: false);

  @override
  Future<MangaItem> details(MangaItem manga) async => manga;

  @override
  Future<List<ChapterItem>> chapters(MangaItem manga) async => [
    for (var i = 3; i >= 1; i--)
      ChapterItem(
        mangaId: manga.id,
        sourceChapterId: 'ch$i',
        name: 'Chapter $i',
        number: i.toDouble(),
        scanlator: 'Test Group',
        dateUpload: DateTime.now().millisecondsSinceEpoch,
      ),
  ];

  @override
  Future<List<PageItem>> pages(ChapterItem chapter) async => [
    for (var i = 0; i < 5; i++) PageItem(index: i, filePath: pageFile),
  ];
}

Future<void> loadRealFonts() async {
  Future<void> load(String family, List<String> assets) async {
    final loader = FontLoader(family);
    for (final asset in assets) {
      loader.addFont(rootBundle.load(asset));
    }
    await loader.load();
  }

  await load('NotoKufiArabic', [
    'assets/fonts/NotoKufiArabic-Regular.ttf',
    'assets/fonts/NotoKufiArabic-Bold.ttf',
  ]);
  await load('NotoNaskhArabic', [
    'assets/fonts/NotoNaskhArabic-Regular.ttf',
    'assets/fonts/NotoNaskhArabic-Bold.ttf',
  ]);
  // Latin fallback (Roboto on device; DejaVu stands in for screenshots).
  final dejavu = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
  final dejavuBold = File(
    '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
  );
  if (await dejavu.exists()) {
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(await dejavu.readAsBytes())));
    if (await dejavuBold.exists()) {
      loader.addFont(
        Future.value(ByteData.sublistView(await dejavuBold.readAsBytes())),
      );
    }
    await loader.load();
  }
  final icons = File(
    '${Platform.environment['HOME']}/workspace/tools/flutter/bin/cache/'
    'artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (await icons.exists()) {
    final bytes = await icons.readAsBytes();
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late File pageFile;

  setUpAll(() async {
    await loadRealFonts();
    tmp = await Directory.systemTemp.createTemp('mihon-widget-test');
    // 1x1 transparent PNG.
    pageFile = File('${tmp.path}/page.png');
    await pageFile.writeAsBytes([
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
      0x00,
      0x00,
      0x00,
      0x0d,
      0x49,
      0x48,
      0x44,
      0x52,
      0x00,
      0x00,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00,
      0x01,
      0x08,
      0x06,
      0x00,
      0x00,
      0x00,
      0x1f,
      0x15,
      0xc4,
      0x89,
      0x00,
      0x00,
      0x00,
      0x0a,
      0x49,
      0x44,
      0x41,
      0x54,
      0x78,
      0x9c,
      0x63,
      0x00,
      0x01,
      0x00,
      0x00,
      0x05,
      0x00,
      0x01,
      0x0d,
      0x0a,
      0x2d,
      0xb4,
      0x00,
      0x00,
      0x00,
      0x00,
      0x49,
      0x45,
      0x4e,
      0x44,
      0xae,
      0x42,
      0x60,
      0x82,
    ]);
  });

  tearDownAll(() => deleteTempDir(tmp));

  Future<({AppController controller, DownloadManager downloads})> makeApp(
    WidgetTester tester, {
    required String language,
  }) async {
    final dir = await Directory.systemTemp.createTemp('mihon-app-test');
    addTearDown(() => deleteTempDir(dir));
    final source = FakeSource(pageFile.path);
    final controller = AppController(
      store: LocalStore(File('${dir.path}/store.json')),
      sources: {'fake': source},
    );
    controller.settings.language = language;
    final seed = controller.upsertManga(
      MangaItem(
        sourceId: 'fake',
        sourceMangaId: 'seed',
        title: language == 'ar' ? 'مانجا تجريبية' : 'Seed Manga',
        author: 'Test Author',
        description: 'A test manga used for screenshots and widget tests.',
        genres: const ['Action', 'Adventure'],
        status: MangaStatus.ongoing,
        inLibrary: true,
        initialized: true,
      ),
    );
    controller.upsertChapters(seed.id, await source.chapters(seed));
    final chapters = controller.chaptersFor(seed.id);
    if (chapters.isNotEmpty) {
      controller.history.add(
        HistoryEntry(
          mangaId: seed.id,
          chapterId: chapters.first.id,
          readAt: DateTime.now().millisecondsSinceEpoch,
          page: 2,
        ),
      );
      controller.updates.add(
        UpdateEntry(
          mangaId: seed.id,
          chapterId: chapters.last.id,
          foundAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    controller.sources['hiddenfake'] = FakeSource(
      pageFile.path,
      id: 'hiddenfake',
      name: 'Hidden Source',
    );
    controller.settings.hiddenSourceKeys = ['source:hiddenfake'];
    controller.sourceHealth = const SourceHealth(
      blockedPkgs: {'pkg.blocked'},
      blockedNames: {'pkg.blocked': 'Blocked Example'},
    );
    controller.ensureDefaultRepo();
    final downloads = DownloadManager(controller: controller, root: dir);
    return (controller: controller, downloads: downloads);
  }

  Future<void> pumpApp(
    WidgetTester tester, {
    required String language,
    GlobalKey? boundaryKey,
    String themeMode = 'light',
  }) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final app = await tester.runAsync(
      () => makeApp(tester, language: language),
    );
    app!.controller.settings.themeMode = themeMode;
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: PacManMangaApp(
          controller: app.controller,
          downloads: app.downloads,
          bridge: ExtensionBridge(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
    await tester.pump();
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = Directory('build-evidence');
      await dir.create(recursive: true);
      await File('${dir.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
    });
  }

  // More/Settings rows are text rows (PacIcons replaced the Material
  // icons) and sit below the fold in a lazy ListView: scroll the row
  // into view inside its own screen, then tap its title.
  Future<void> tapRowIn(WidgetTester tester, Type screen, String title) async {
    final finder = find.descendant(
      of: find.byType(screen),
      matching: find.text(title),
    );
    await tester.scrollUntilVisible(
      finder,
      300,
      scrollable: find
          .descendant(
            of: find.byType(screen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  for (final language in ['ar', 'en']) {
    testWidgets('library renders in $language', (tester) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      expect(find.text(language == 'ar' ? 'المكتبة' : 'Library'), findsWidgets);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'library-$language');
    });

    testWidgets('browse sources render in $language', (tester) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      await tester.tap(find.text(language == 'ar' ? 'تصفح' : 'Browse').last);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Fake Source'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'browse-$language');
      // Whole source row opens the source (not only an arrow).
      await tester.tap(find.byKey(const ValueKey('source-row-fake')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(SourceBrowseScreen), findsOneWidget);
    });

    testWidgets('manga details render in $language', (tester) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      await tester.tap(find.byType(MangaCard).first);
      await tester.pumpAndSettle();
      expect(find.byType(MangaDetailsScreen), findsOneWidget);
      // Description is first on entry (v1.8.0); open chapters tab.
      await tester.scrollUntilVisible(
        find.text(language == 'ar' ? 'الفصول' : 'Chapters').first,
        300,
        scrollable: find
            .descendant(
              of: find.byType(MangaDetailsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(
        find.text(language == 'ar' ? 'الفصول' : 'Chapters').first,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(language == 'ar' ? 'الفصول' : 'Chapters').first,
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      // Chapter list sits below the fold; scroll it into the viewport.
      await tester.scrollUntilVisible(
        find.text('Chapter 3'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(MangaDetailsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Chapter 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'details-$language');
    });

    testWidgets('reader renders in $language', (tester) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      await tester.tap(find.byType(MangaCard).first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.textContaining(
          language == 'ar' ? 'ابدأ القراءة' : 'Start reading',
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ReaderScreen), findsOneWidget);
      // Reader load does real file I/O (downloaded-pages check).
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ReaderScreen), findsOneWidget);
      expect(
        find.text(language == 'ar' ? 'صفحة 1 من 5' : 'Page 1 of 5'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'reader-$language');
    });

    testWidgets('settings render in $language', (tester) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      await tester.tap(find.text(language == 'ar' ? 'المزيد' : 'More').last);
      await tester.pump(const Duration(milliseconds: 500));
      await tapRowIn(
        tester,
        MoreScreen,
        language == 'ar' ? 'الإعدادات' : 'Settings',
      );
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'settings-$language');
      // Check-for-updates lives inside the Updates section page.
      await tapRowIn(
        tester,
        SettingsScreen,
        language == 'ar' ? 'التحديثات' : 'Updates',
      );
      await tester.scrollUntilVisible(
        find.text(
          language == 'ar' ? 'التحقق من التحديثات' : 'Check for updates',
        ),
        300,
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'settings-updates-$language');
    });

    testWidgets('updates and history render in $language', (tester) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      await tester.tap(
        find.text(language == 'ar' ? 'التحديثات' : 'Updates').last,
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'updates-$language');
      await tester.tap(find.text(language == 'ar' ? 'السجل' : 'History').last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'history-$language');
    });

    testWidgets('more downloads stats about render in $language', (
      tester,
    ) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      await tester.tap(find.text(language == 'ar' ? 'المزيد' : 'More').last);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ProfileHeader), findsOneWidget);
      await capture(tester, key, 'more-$language');
      await tapRowIn(
        tester,
        MoreScreen,
        language == 'ar' ? 'التنزيلات' : 'Downloads',
      );
      expect(find.byType(DownloadsScreen), findsOneWidget);
      await capture(tester, key, 'downloads-$language');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tapRowIn(
        tester,
        MoreScreen,
        language == 'ar' ? 'الإحصائيات' : 'Statistics',
      );
      expect(find.byType(StatsScreen), findsOneWidget);
      await capture(tester, key, 'stats-$language');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tapRowIn(
        tester,
        MoreScreen,
        language == 'ar' ? 'حول التطبيق' : 'About',
      );
      expect(find.byType(AboutScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'about-$language');
    });

    testWidgets('hidden tab renders in $language', (tester) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      await tester.tap(find.text(language == 'ar' ? 'تصفح' : 'Browse').last);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text(language == 'ar' ? 'المخفية' : 'Hidden'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Hidden Source'), findsOneWidget);
      expect(find.text('Blocked Example'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'hidden-$language');
    });

    testWidgets('extensions tab renders in $language', (tester) async {
      final key = GlobalKey();
      await pumpApp(tester, language: language, boundaryKey: key);
      await tester.tap(find.text(language == 'ar' ? 'تصفح' : 'Browse').last);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text(language == 'ar' ? 'الإضافات' : 'Extensions'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        find.text(
          language == 'ar' ? 'ابحث في الإضافات...' : 'Search extensions...',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'extensions-$language');
    });
  }

  testWidgets('dark library browse settings render in ar', (tester) async {
    final key = GlobalKey();
    await pumpApp(tester, language: 'ar', boundaryKey: key, themeMode: 'dark');
    await capture(tester, key, 'library-dark-ar');
    await tester.tap(find.text('تصفح').last);
    await tester.pump(const Duration(milliseconds: 500));
    await capture(tester, key, 'browse-dark-ar');
    await tester.tap(find.text('المزيد').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tapRowIn(tester, MoreScreen, 'الإعدادات');
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await capture(tester, key, 'settings-dark-ar');
  });

  testWidgets('library meets tap target and label guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, language: 'en');
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });
}
