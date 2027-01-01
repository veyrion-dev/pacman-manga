import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/app_scope.dart';
import 'package:pacman_manga/core/icons.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/source.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/core/theme.dart';
import 'package:pacman_manga/screens/common.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/extension_bridge.dart';
import 'package:pacman_manga/services/image_cache.dart';

/// Tolerant temp-dir cleanup: async store/download writes can still
/// land while teardown deletes, racing on CI runners (errno 39).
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

double contrast(Color a, Color b) {
  double lum(Color c) {
    double f(double v) => v <= 0.03928
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
  }

  final la = lum(a);
  final lb = lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

AppSettings roundTrip(AppSettings s) => AppSettings.fromJson(
  jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v1.4 settings', () {
    test('defaults', () {
      final s = AppSettings();
      expect(s.amoledBlack, isFalse);
      expect(s.reduceMotion, isFalse);
      expect(s.haptics, isTrue);
      expect(s.libraryColumns, 0);
      expect(s.showUnreadBadge, isTrue);
      expect(s.showDownloadBadge, isTrue);
      expect(s.showProgressBar, isTrue);
      expect(s.showContinueCard, isTrue);
      expect(s.hideCovers, isFalse);
      expect(s.readerPageFit, 'screen');
      expect(s.readerPreload, 3);
      expect(s.showPageNumber, isTrue);
      expect(s.keepScreenAwake, isFalse);
      expect(s.keepAwakeMinutes, 0);
      expect(s.volumeKeys, isFalse);
      expect(s.volumeKeysInvert, isFalse);
      expect(s.doubleTapZoom, 2.0);
      expect(s.perMangaDirection, isEmpty);
      expect(s.dataSaver, isFalse);
      expect(s.parallelDownloads, 1);
      expect(s.deleteAfterRead, isFalse);
      expect(s.checkUpdateOnLaunch, isFalse);
      // Old stored settings (no v1.4 keys) load with the same defaults.
      final old = AppSettings.fromJson({'language': 'ar'});
      expect(old.haptics, isTrue);
      expect(old.readerPreload, 3);
      expect(old.parallelDownloads, 1);
    });

    test('all 22 new fields round-trip', () {
      final s = AppSettings(
        amoledBlack: true,
        reduceMotion: true,
        haptics: false,
        libraryColumns: 4,
        showUnreadBadge: false,
        showDownloadBadge: false,
        showProgressBar: false,
        showContinueCard: false,
        hideCovers: true,
        readerPageFit: 'width',
        readerPreload: 2,
        showPageNumber: false,
        keepScreenAwake: true,
        keepAwakeMinutes: 15,
        volumeKeys: true,
        volumeKeysInvert: true,
        doubleTapZoom: 3.25,
        perMangaDirection: {'m1': 'pagerLtr', 'm2': 'webtoon'},
        dataSaver: true,
        parallelDownloads: 3,
        deleteAfterRead: true,
        checkUpdateOnLaunch: true,
      );
      final r = roundTrip(s);
      expect(r.amoledBlack, isTrue);
      expect(r.reduceMotion, isTrue);
      expect(r.haptics, isFalse);
      expect(r.libraryColumns, 4);
      expect(r.showUnreadBadge, isFalse);
      expect(r.showDownloadBadge, isFalse);
      expect(r.showProgressBar, isFalse);
      expect(r.showContinueCard, isFalse);
      expect(r.hideCovers, isTrue);
      expect(r.readerPageFit, 'width');
      expect(r.readerPreload, 2);
      expect(r.showPageNumber, isFalse);
      expect(r.keepScreenAwake, isTrue);
      expect(r.keepAwakeMinutes, 15);
      expect(r.volumeKeys, isTrue);
      expect(r.volumeKeysInvert, isTrue);
      expect(r.doubleTapZoom, 3.25);
      expect(r.perMangaDirection, {'m1': 'pagerLtr', 'm2': 'webtoon'});
      expect(r.dataSaver, isTrue);
      expect(r.parallelDownloads, 3);
      expect(r.deleteAfterRead, isTrue);
      expect(r.checkUpdateOnLaunch, isTrue);
    });

    test('clamps in constructor, fromJson and toJson', () {
      final s = AppSettings(
        libraryColumns: 99,
        readerPreload: 0,
        parallelDownloads: 9,
        doubleTapZoom: 1,
        keepAwakeMinutes: -5,
        readerPageFit: 'bogus',
      );
      expect(s.libraryColumns, 5);
      expect(s.readerPreload, 1);
      expect(s.parallelDownloads, 4);
      expect(s.doubleTapZoom, 1.5);
      expect(s.keepAwakeMinutes, 0);
      expect(s.readerPageFit, 'screen');
      expect(AppSettings(libraryColumns: 1).libraryColumns, 2);
      expect(AppSettings(libraryColumns: 0).libraryColumns, 0);
      expect(AppSettings(readerPreload: 9).readerPreload, 3);
      expect(AppSettings(parallelDownloads: 0).parallelDownloads, 1);
      expect(AppSettings(doubleTapZoom: 9).doubleTapZoom, 4);

      final fromJson = AppSettings.fromJson({
        'libraryColumns': 42,
        'readerPreload': 42,
        'parallelDownloads': 42,
        'doubleTapZoom': 42,
        'readerPageFit': 'nope',
      });
      expect(fromJson.libraryColumns, 5);
      expect(fromJson.readerPreload, 3);
      expect(fromJson.parallelDownloads, 4);
      expect(fromJson.doubleTapZoom, 4);
      expect(fromJson.readerPageFit, 'screen');

      // Direct mutation (settings UI) is clamped again on persist.
      final mutated = AppSettings()
        ..libraryColumns = 99
        ..readerPreload = 99
        ..parallelDownloads = 99
        ..doubleTapZoom = 99
        ..readerPageFit = 'nope';
      final restored = roundTrip(mutated);
      expect(restored.libraryColumns, 5);
      expect(restored.readerPreload, 3);
      expect(restored.parallelDownloads, 4);
      expect(restored.doubleTapZoom, 4);
      expect(restored.readerPageFit, 'screen');
    });

    test(
      'perMangaDirection is copied, effectivePreload honours data saver',
      () {
        final input = {'m1': 'vertical'};
        final s = AppSettings(perMangaDirection: input, readerPreload: 3);
        input['m2'] = 'webtoon';
        expect(s.perMangaDirection, {'m1': 'vertical'});
        s.perMangaDirection['m3'] = 'pagerRtl'; // mutable, not const
        expect(roundTrip(s).perMangaDirection['m3'], 'pagerRtl');

        expect(s.effectivePreload, 3);
        s.dataSaver = true;
        expect(s.effectivePreload, 1);
        s
          ..dataSaver = false
          ..readerPreload = 99;
        expect(s.effectivePreload, 3);
      },
    );
  });

  group('v1.4 theme', () {
    test('dark themes are deep and keep contrast >= 4.5', () {
      for (final def in appThemes) {
        final t = def.dark;
        expect(
          t.base.computeLuminance(),
          lessThan(0.02),
          reason: '${def.id} dark base is near-black',
        );
        for (final surface in [t.base, t.inset]) {
          expect(
            contrast(t.textPrimary, surface),
            greaterThanOrEqualTo(4.5),
            reason: '${def.id} primary',
          );
          expect(
            contrast(t.textSecondary, surface),
            greaterThanOrEqualTo(4.5),
            reason: '${def.id} secondary',
          );
        }
        expect(
          contrast(t.accentInk, t.base),
          greaterThanOrEqualTo(4.5),
          reason: '${def.id} accentInk',
        );
        expect(
          contrast(t.onAccent, t.accent),
          greaterThanOrEqualTo(4.5),
          reason: '${def.id} onAccent',
        );
      }
    });

    test('AMOLED dark base is pure black for every theme, light untouched', () {
      for (final def in appThemes) {
        final theme = buildTheme(dark: true, themeId: def.id, amoled: true);
        final t = theme.extension<SoftTokens>()!;
        expect(t.base, const Color(0xFF000000), reason: def.id);
        expect(t.inset, isNot(const Color(0xFF000000)), reason: def.id);
        expect(t.inset.computeLuminance(), lessThan(0.01), reason: def.id);
        expect(t.amoled, isTrue);
        expect(contrast(t.textPrimary, t.base), greaterThanOrEqualTo(4.5));
        expect(contrast(t.textSecondary, t.inset), greaterThanOrEqualTo(4.5));
        expect(theme.scaffoldBackgroundColor, const Color(0xFF000000));
      }
      final light = buildTheme(
        dark: false,
        amoled: true,
      ).extension<SoftTokens>()!;
      expect(light.base, isNot(const Color(0xFF000000)));
    });

    test('tokens carry reduceMotion/haptics through copyWith and lerp', () {
      final t = buildTheme(
        dark: true,
        reduceMotion: true,
        haptics: false,
      ).extension<SoftTokens>()!;
      expect(t.reduceMotion, isTrue);
      expect(t.haptics, isFalse);
      expect(t.copyWith(haptics: true).haptics, isTrue);
      final other = buildTheme(dark: false).extension<SoftTokens>()!;
      expect(t.lerp(other, 0).reduceMotion, isTrue);
      expect(t.lerp(other, 1).reduceMotion, isFalse);
      expect(t.lerp(other, 1).haptics, isTrue);
    });

    test('capsule buttons/inputs, card/dialog/sheet radii, title sizes', () {
      for (final shape in ['soft', 'pill']) {
        final theme = buildTheme(dark: false, shapeStyle: shape);
        final t = theme.extension<SoftTokens>()!;
        expect(t.buttonRadius, 999, reason: shape);
        final border = theme.inputDecorationTheme.border! as OutlineInputBorder;
        expect(border.borderRadius, BorderRadius.circular(999));
      }
      final sharp = buildTheme(
        dark: false,
        shapeStyle: 'sharp',
      ).extension<SoftTokens>()!;
      expect(sharp.buttonRadius, lessThan(20));

      expect(const SoftCard(child: SizedBox()).radius, 24);
      final theme = buildTheme(dark: false);
      expect(theme.appBarTheme.titleTextStyle!.fontSize, 28);
      expect(theme.appBarTheme.titleTextStyle!.fontWeight, FontWeight.w800);
      final dialogShape = theme.dialogTheme.shape! as RoundedRectangleBorder;
      expect(dialogShape.borderRadius, BorderRadius.circular(32));
      expect(theme.bottomSheetTheme.showDragHandle, isTrue);
      final sheetShape =
          theme.bottomSheetTheme.shape! as RoundedRectangleBorder;
      expect(
        sheetShape.borderRadius,
        const BorderRadius.vertical(top: Radius.circular(32)),
      );
    });

    testWidgets('SectionTitle is 20 w800', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(dark: false),
          home: const Scaffold(body: SectionTitle('المكتبة')),
        ),
      );
      final text = tester.widget<Text>(find.text('المكتبة'));
      expect(text.style!.fontSize, 20);
      expect(text.style!.fontWeight, FontWeight.w800);
    });

    testWidgets('PressScale: haptics toggle and reduce motion', (tester) async {
      var haptics = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'HapticFeedback.vibrate') haptics++;
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      Future<void> pump({required bool hap, required bool reduce}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(dark: false, haptics: hap, reduceMotion: reduce),
            home: Scaffold(
              body: Center(
                child: PressScale(
                  onTap: () {},
                  child: const SizedBox(
                    width: 80,
                    height: 80,
                    child: Text('x'),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await pump(hap: true, reduce: false);
      await tester.tap(find.text('x'));
      await tester.pump();
      expect(haptics, 1);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('x')),
      );
      await tester.pump();
      expect(
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        0.97,
      );
      await gesture.up();
      await tester.pump();

      await pump(hap: false, reduce: true);
      // Let the AnimatedTheme lerp finish so tokens carry the new flags.
      await tester.pump(const Duration(milliseconds: 400));
      final before = haptics;
      await tester.tap(find.text('x'));
      await tester.pump();
      expect(haptics, before, reason: 'no haptic when disabled');
      final gesture2 = await tester.startGesture(
        tester.getCenter(find.text('x')),
      );
      await tester.pump();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      await gesture2.up();
      await tester.pump();
    });
  });

  group('v1.4 icons', () {
    testWidgets('every PacIconName renders, plain and filled', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(dark: true),
          home: Scaffold(
            body: Wrap(
              children: [
                for (final name in PacIconName.values) PacIcon(name),
                for (final name in PacIconName.values)
                  PacIcon(name, size: 32, color: Colors.amber, filled: true),
              ],
            ),
          ),
        ),
      );
      expect(
        find.byType(PacIcon),
        findsNWidgets(PacIconName.values.length * 2),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('GlassCircleButton + CapsuleBadge', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(dark: false),
          home: Scaffold(
            body: Row(
              children: [
                GlassCircleButton(
                  icon: PacIconName.search,
                  tooltip: 'بحث',
                  onTap: () => taps++,
                ),
                GlassCircleButton(
                  icon: Icons.sort_rounded,
                  selected: true,
                  onTap: () => taps++,
                ),
                const CapsuleBadge(label: '12', icon: PacIconName.download),
                const CapsuleBadge(text: 'جديد'),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(GlassCircleButton), findsNWidgets(2));
      expect(find.text('12'), findsOneWidget);
      expect(find.text('جديد'), findsOneWidget);
      await tester.tap(find.byType(GlassCircleButton).first);
      await tester.tap(find.byType(GlassCircleButton).last);
      expect(taps, 2);
      expect(tester.takeException(), isNull);
    });
  });

  group('v1.4 image cache', () {
    test('cacheOnly: miss throws without network, hit returns file', () async {
      final dir = await Directory.systemTemp.createTemp('pac-cache');
      addTearDown(() => deleteTempDir(dir));
      final cache = ImageCacheService(dir: dir);
      const url = 'https://covers.invalid/cover.jpg';

      await expectLater(
        cache.fileFor(url, cacheOnly: true),
        throwsA(isA<ImageCacheMissException>()),
      );
      expect(await cache.cachedFile(url), isNull);
      expect(await cache.cacheSizeBytes(), 0);

      final key = imageCacheKey(url, imageHeadersFor(url));
      await File('${dir.path}/$key.img').writeAsBytes([1, 2, 3, 4]);
      final hit = await cache.fileFor(url, cacheOnly: true);
      expect(await hit.readAsBytes(), [1, 2, 3, 4]);
      expect(await cache.cacheSizeBytes(), 4);

      await cache.clearCache();
      expect(await cache.cacheSizeBytes(), 0);
      await expectLater(
        cache.fileFor(url, cacheOnly: true),
        throwsA(isA<ImageCacheMissException>()),
      );
    });
  });

  group('v1.4 common widgets', () {
    Future<
      ({AppController controller, DownloadManager downloads, Directory dir})
    >
    fixture(WidgetTester tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('pac-v14-common'),
      ))!;
      addTearDown(() => deleteTempDir(dir));
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: {},
      );
      final downloads = DownloadManager(controller: controller, root: dir);
      addTearDown(downloads.dispose);
      return (controller: controller, downloads: downloads, dir: dir);
    }

    Widget wrap(
      AppController controller,
      DownloadManager downloads,
      Widget child,
    ) => MaterialApp(
      theme: buildTheme(dark: false),
      home: AppScope(
        controller: controller,
        downloads: downloads,
        bridge: ExtensionBridge(),
        child: Scaffold(body: child),
      ),
    );

    testWidgets('MangaCard badges/progress/hide-covers follow settings', (
      tester,
    ) async {
      final f = await fixture(tester);
      final manga = MangaItem(
        sourceId: 's',
        sourceMangaId: 'm',
        title: 'ون بيس',
        coverUrl: 'https://covers.invalid/op.jpg',
      );
      Widget card() => SizedBox(
        width: 160,
        height: 320,
        child: MangaCard(manga: manga, unread: 3, downloaded: 2, progress: 0.5),
      );

      await tester.pumpWidget(wrap(f.controller, f.downloads, card()));
      expect(find.text('3'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      f.controller.settings
        ..showUnreadBadge = false
        ..showDownloadBadge = false
        ..showProgressBar = false
        ..hideCovers = true;
      await tester.pumpWidget(wrap(f.controller, f.downloads, card()));
      await tester.pump();
      expect(find.text('3'), findsNothing);
      expect(find.text('2'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      // Generated cover carries the title too (card title + cover title).
      expect(find.text('ون بيس'), findsNWidgets(2));
      expect(find.byType(PacMark), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('MangaGrid columns: param > setting > auto', (tester) async {
      final f = await fixture(tester);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      List<Widget> cells() => [for (var i = 0; i < 6; i++) const SizedBox()];

      await tester.pumpWidget(
        wrap(f.controller, f.downloads, MangaGrid(children: cells())),
      );
      expect(
        (tester.widget<GridView>(find.byType(GridView)).gridDelegate
                as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        3,
      );

      f.controller.settings.libraryColumns = 4;
      await tester.pumpWidget(
        wrap(f.controller, f.downloads, MangaGrid(children: cells())),
      );
      var delegate =
          tester.widget<GridView>(find.byType(GridView)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.crossAxisCount, 4);

      await tester.pumpWidget(
        wrap(
          f.controller,
          f.downloads,
          MangaGrid(columns: 2, children: cells()),
        ),
      );
      delegate =
          tester.widget<GridView>(find.byType(GridView)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.crossAxisCount, 2);
    });
  });

  group('v1.4 parallel downloads', () {
    test(
      'cap honoured, per-task pause/cancel, sizes, delete-after-read',
      () async {
        final dir = await Directory.systemTemp.createTemp('pac-v14-dl');
        addTearDown(() => deleteTempDir(dir));
        final pageFile = File('${dir.path}/page.jpg')
          ..writeAsBytesSync(List.filled(64, 7));
        final source = _BlockingSource();
        final controller = AppController(
          store: LocalStore(File('${dir.path}/store.json')),
          sources: {'fake': source},
        );
        controller.settings.parallelDownloads = 2;
        final downloads = DownloadManager(controller: controller, root: dir);
        addTearDown(downloads.dispose);

        final manga = MangaItem(
          sourceId: 'fake',
          sourceMangaId: 'm',
          title: 'M',
        );
        final chapters = [
          for (var i = 1; i <= 4; i++)
            ChapterItem(
              mangaId: manga.id,
              sourceChapterId: 'c$i',
              name: 'Chapter $i',
              number: i.toDouble(),
            ),
        ];
        for (final ch in chapters) {
          downloads.enqueue(manga, ch);
        }
        await pumpEventQueue();
        expect(source.started, ['c1', 'c2']);
        expect(downloads.activeCount, 2);
        expect(downloads.maxParallel, 2);

        Future<void> until(bool Function() cond, String what) async {
          for (var i = 0; i < 200; i++) {
            if (cond()) return;
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          fail('timed out waiting for $what');
        }

        List<PageItem> onePage() => [
          PageItem(index: 0, filePath: pageFile.path),
        ];

        // Finishing c1 frees a slot for c3; cap still 2.
        source.complete('c1', onePage());
        await until(() => source.started.length == 3, 'c3 starts');
        expect(downloads.activeCount, 2);
        expect(chapters[0].downloaded, isTrue);

        // Pausing active c2 does not disturb c3; c4 takes the slot.
        downloads.pause(chapters[1].id);
        source.complete('c2', onePage());
        await until(() => source.started.length == 4, 'c4 starts');
        expect(
          downloads.taskFor(chapters[1].id)!.status,
          DownloadStatus.paused,
        );
        expect(
          downloads.taskFor(chapters[2].id)!.status,
          DownloadStatus.downloading,
        );
        expect(downloads.activeCount, 2);

        // Cancelling active c3 removes only c3.
        await downloads.cancel(chapters[2].id);
        source.complete('c3', onePage());
        await until(
          () => downloads.taskFor(chapters[2].id) == null,
          'c3 removed',
        );
        expect(chapters[2].downloaded, isFalse);

        source.complete('c4', onePage());
        await until(() => chapters[3].downloaded, 'c4 done');
        expect(await downloads.downloadsSizeBytes(), greaterThan(0));

        // Delete-after-read entry point.
        await downloads.deleteChapterDownload(manga, chapters[3]);
        expect(chapters[3].downloaded, isFalse);
        expect(
          await downloads.chapterDir(manga, chapters[3]).exists(),
          isFalse,
        );
      },
    );
  });
}

/// Source whose pages() blocks until the test completes it, so the
/// download cap is observable.
class _BlockingSource extends MangaSource {
  final List<String> started = [];
  final Map<String, Completer<List<PageItem>>> _pending = {};

  @override
  String get id => 'fake';
  @override
  String get name => 'Fake';
  @override
  String get lang => 'en';

  void complete(String chapterSourceId, List<PageItem> pages) =>
      _pending.remove(chapterSourceId)!.complete(pages);

  @override
  Future<List<PageItem>> pages(ChapterItem chapter) {
    started.add(chapter.sourceChapterId);
    return (_pending[chapter.sourceChapterId] = Completer<List<PageItem>>())
        .future;
  }

  @override
  Future<SourcePage> popular(int page) async =>
      const SourcePage(manga: [], hasNextPage: false);
  @override
  Future<SourcePage> latest(int page) async =>
      const SourcePage(manga: [], hasNextPage: false);
  @override
  Future<SourcePage> search(String query, int page) async =>
      const SourcePage(manga: [], hasNextPage: false);
  @override
  Future<MangaItem> details(MangaItem manga) async => manga;
  @override
  Future<List<ChapterItem>> chapters(MangaItem manga) async => const [];
}
