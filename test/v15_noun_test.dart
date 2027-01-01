import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/source.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/core/strings.dart';
import 'package:pacman_manga/core/theme.dart';
import 'package:pacman_manga/main.dart';
import 'package:pacman_manga/screens/manga_details.dart';
import 'package:pacman_manga/services/cover_palette.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/extension_bridge.dart';
import 'package:pacman_manga/services/recommendations.dart';

MangaItem item(
  String id,
  String title, {
  List<String> genres = const ['Action'],
  String author = 'A',
  bool inLibrary = false,
}) => MangaItem(
  sourceId: 'fake',
  sourceMangaId: id,
  title: title,
  author: author,
  description: 'وصف العمل التجريبي للاختبار.',
  genres: genres,
  inLibrary: inLibrary,
  initialized: true,
);

class FakeSource implements MangaSource {
  @override
  String get id => 'fake';
  @override
  String get name => 'Fake Source';
  @override
  String get lang => 'ar';
  @override
  String get pkgName => '';
  @override
  bool get supportsLatest => true;
  @override
  bool get isOnline => true;

  @override
  Future<SourcePage> popular(int page) async =>
      SourcePage(manga: [item('rec1', 'عمل موصى به')], hasNextPage: false);
  @override
  Future<SourcePage> latest(int page) => popular(page);
  @override
  Future<SourcePage> search(String query, int page) async => SourcePage(
    manga: [
      item('seed', 'العمل الأساسي'),
      item('rec1', 'عمل موصى به'),
      item('rec2', 'عمل آخر', genres: const ['Romance'], author: 'B'),
    ],
    hasNextPage: false,
  );
  @override
  Future<MangaItem> details(MangaItem manga) async => manga;
  @override
  Future<List<ChapterItem>> chapters(MangaItem manga) async => [
    ChapterItem(
      mangaId: manga.id,
      sourceChapterId: 'c1',
      name: 'الفصل 1',
      number: 1,
    ),
  ];
  @override
  Future<List<PageItem>> pages(ChapterItem chapter) async => const [];
}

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
  if (await icons.exists()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(await icons.readAsBytes())));
    await loader.load();
  }
  final dejavu = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
  if (await dejavu.exists()) {
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(await dejavu.readAsBytes())));
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  group('noun identity', () {
    test('app name exact ar/en', () {
      expect(const S(true).appName, 'ناون مانجا');
      expect(const S(false).appName, 'noun Manga');
    });

    test('noun theme first, B/W contrast >= 4.5 light and dark', () {
      expect(appThemes.first.id, 'noun');
      final noun = themeById('noun');
      for (final t in [noun.light, noun.dark]) {
        expect(contrastRatio(t.textPrimary, t.base), greaterThanOrEqualTo(4.5));
        expect(
          contrastRatio(t.textSecondary, t.base),
          greaterThanOrEqualTo(4.5),
        );
        expect(contrastRatio(t.accent, t.onAccent), greaterThanOrEqualTo(4.5));
        expect(contrastRatio(t.accentInk, t.base), greaterThanOrEqualTo(4.5));
      }
      expect(noun.dark.base, const Color(0xFF0A0A0A));
      expect(noun.light.base, const Color(0xFFFFFFFF));
      // Other themes remain selectable.
      expect(appThemes.length, 7);
    });

    test('theme migration: old default -> noun, explicit kept', () {
      expect(AppSettings.fromJson({}).themeId, 'noun');
      expect(AppSettings.fromJson({'themeId': 'pacman'}).themeId, 'noun');
      expect(AppSettings.fromJson({'themeId': 'violet'}).themeId, 'violet');
      // After migration an explicit pacman choice is respected.
      expect(
        AppSettings.fromJson({'themeId': 'pacman', 'nounThemeMigrated': true})
            .themeId,
        'pacman',
      );
      final s = AppSettings.fromJson({'themeId': 'pacman'});
      expect(s.nounThemeMigrated, isTrue);
      expect(AppSettings.fromJson(s.toJson()).themeId, 'noun');
    });

    test('tracking screen and strings removed from source', () {
      final more = File('lib/screens/more_settings.dart').readAsStringSync();
      final strings = File('lib/core/strings.dart').readAsStringSync();
      expect(more.contains('TrackingScreen'), isFalse);
      expect(more.contains('AniList'), isFalse);
      expect(strings.contains('tracking'), isFalse);
    });
  });

  group('recommendations', () {
    test('taste learning + ranking with reasons, exclusions', () {
      final seed = item('seed', 'Seed');
      final loved = item('lib', 'Loved', inLibrary: true);
      final chapters = [
        for (var i = 0; i < 10; i++)
          ChapterItem(
            mangaId: loved.id,
            sourceChapterId: 'c$i',
            name: 'Ch $i',
            number: i.toDouble(),
            read: true,
            bookmark: i == 0,
          ),
      ];
      final taste = TasteProfile.learn(
        library: [loved],
        chaptersByManga: {loved.id: chapters},
      );
      expect(taste.genreWeights['action'], greaterThan(3));
      final recs = rankRecommendations(
        seed: seed,
        candidates: [
          seed,
          loved,
          item('r1', 'Same Genre Same Author'),
          item('r2', 'Romance', genres: const ['Romance'], author: 'B'),
          item('r1', 'Same Genre Same Author'),
        ],
        taste: taste,
        excludeIds: {loved.id},
      );
      expect(recs.length, 1);
      expect(recs.first.manga.title, 'Same Genre Same Author');
      expect(recs.first.reasonsEn.join(), contains('Same genre'));
      expect(recs.first.reasonsAr.join(), contains('نفس النوع'));
    });

    test('source candidates come from same source search', () async {
      final candidates = await fetchSourceCandidates(
        FakeSource(),
        item('seed', 'Seed'),
      );
      expect(candidates.map((m) => m.sourceId).toSet(), {'fake'});
      expect(candidates.length, greaterThan(1));
    });
  });

  testWidgets('ar dark B/W: library, details tabs, browse, settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('noun-v15'),
    );
    addTearDown(() async {
      try {
        await dir!.delete(recursive: true);
      } catch (_) {}
    });
    final controller = AppController(
      store: LocalStore(File('${dir!.path}/store.json')),
      sources: {'fake': FakeSource()},
    );
    controller.settings
      ..language = 'ar'
      ..themeMode = 'dark'
      ..themeId = 'noun';
    final seed = controller.upsertManga(
      item('seed', 'العمل الأساسي', inLibrary: true),
    );
    controller.upsertChapters(seed.id, await FakeSource().chapters(seed));
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: PacManMangaApp(
          controller: controller,
          downloads: DownloadManager(controller: controller, root: dir),
          bridge: ExtensionBridge(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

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

    expect(find.text('المكتبة'), findsWidgets);
    await capture('noun-library-dark-ar');

    // Details: description first on entry (v1.8.0), then chapters.
    await tester.tap(find.text('العمل الأساسي').first);
    await tester.pumpAndSettle();
    expect(find.byType(MangaDetailsScreen), findsOneWidget);
    expect(find.text('الفصول'), findsWidgets);
    expect(find.text('الوصف'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('الفصول').first,
      300,
      scrollable: find
          .descendant(
            of: find.byType(MangaDetailsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('الفصول').first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('الفصل 1'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(MangaDetailsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await capture('noun-details-chapters-dark-ar');

    await tester.scrollUntilVisible(
      find.text('الوصف').first,
      -300,
      scrollable: find
          .descendant(
            of: find.byType(MangaDetailsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('الوصف').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('وصف العمل التجريبي'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('التوصيات'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(MangaDetailsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('عمل موصى به'), findsWidgets);
    await capture('noun-details-description-dark-ar');

    // Back, browse, settings; tracking must be gone from More.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('تصفح').last);
    await tester.pump(const Duration(milliseconds: 600));
    await capture('noun-browse-dark-ar');
    await tester.tap(find.text('المزيد').last);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('التتبع'), findsNothing);
    await capture('noun-settings-dark-ar');
    expect(tester.takeException(), isNull);
  });
}
