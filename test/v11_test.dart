import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/profile.dart';
import 'package:pacman_manga/core/source.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/core/theme.dart';
import 'package:pacman_manga/main.dart';
import 'package:pacman_manga/screens/more_settings.dart';
import 'package:pacman_manga/services/bundled_extensions.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/extension_bridge.dart';
import 'package:pacman_manga/services/repo_index.dart';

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

Future<void> _loadFontsGlobal() async {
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
  final dejavu = File('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf');
  if (await dejavu.exists()) {
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(await dejavu.readAsBytes())));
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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('install URL resolution', () {
    RepoExtension ext(String apkUrl, String repoUrl) => RepoExtension(
      name: 'X',
      pkgName: 'pkg.x',
      apkUrl: apkUrl,
      iconUrl: '',
      libVersion: '1.6',
      versionCode: 1,
      versionName: '1.6.0',
      contentWarning: 1,
      sources: const [],
      repoUrl: repoUrl,
      repoName: '',
      signingKey: '',
    );

    test('absolute apkUrl stays', () {
      expect(
        resolveApkUrl(
          ext(
            'https://github.com/keiyoushi/extensions/releases/download/t/a.apk',
            'https://github.com/keiyoushi/extensions/raw/repo/index.pb',
          ),
        ),
        'https://github.com/keiyoushi/extensions/releases/download/t/a.apk',
      );
    });

    test('relative apkUrl resolves against repo index', () {
      expect(
        resolveApkUrl(ext('apk/a.apk', 'https://example.com/repo/index.pb')),
        'https://example.com/repo/apk/a.apk',
      );
      expect(
        resolveApkUrl(ext('/apk/a.apk', 'https://example.com/repo/index.pb')),
        'https://example.com/apk/a.apk',
      );
    });
  });

  group('bundled manifest + seeding plan', () {
    test('real manifest parses: 330 ar/en, hashes present', () async {
      final text = await File('assets/bundled_extensions.json').readAsString();
      final manifest = parseBundledManifest(text);
      expect(manifest.length, 330);
      expect(manifest.every((e) => e.sha256.length == 64), isTrue);
      expect(
        manifest.every(
          (e) =>
              e.sources.every((s) => ['ar', 'en', 'all'].contains(s['lang'])),
        ),
        isTrue,
      );
      expect(
        manifest.where((e) => e.sources.any((s) => s['lang'] == 'ar')).length,
        greaterThan(30),
      );
    });

    test('plan: install new, update old, skip removed and newer', () {
      BundledExtension b(String pkg, int vc) => BundledExtension(
        pkg: pkg,
        name: pkg,
        versionName: '1',
        versionCode: vc,
        file: '$pkg.apk',
        sha256: 'x' * 64,
        sources: const [],
      );
      InstalledExtension i(String pkg, int vc) => InstalledExtension(
        pkgName: pkg,
        name: pkg,
        versionName: '1',
        versionCode: vc,
        path: '/tmp/$pkg.apk',
        bundled: true,
      );
      final plan = planBundledSeed(
        manifest: [
          b('new', 10),
          b('old', 10),
          b('removed', 10),
          b('newer', 10),
        ],
        installed: [i('old', 5), i('newer', 12)],
        removedPkgs: {'removed'},
      );
      expect(plan['new'], BundledSeedAction.install);
      expect(plan['old'], BundledSeedAction.update);
      expect(plan['removed'], BundledSeedAction.skip);
      expect(plan['newer'], BundledSeedAction.skip);
    });
  });

  group('themes', () {
    test('six themes, contrast >= 4.5 for text and accent pairs', () {
      expect(appThemes.length, 6);
      for (final def in appThemes) {
        for (final t in [def.light, def.dark]) {
          expect(
            contrast(t.textPrimary, t.base),
            greaterThanOrEqualTo(4.5),
            reason: '${def.id} textPrimary',
          );
          expect(
            contrast(t.textSecondary, t.base),
            greaterThanOrEqualTo(4.5),
            reason: '${def.id} textSecondary',
          );
          expect(
            contrast(t.onAccent, t.accent),
            greaterThanOrEqualTo(4.5),
            reason: '${def.id} onAccent',
          );
          expect(
            contrast(t.accentInk, t.base),
            greaterThanOrEqualTo(4.5),
            reason: '${def.id} accentInk',
          );
        }
      }
    });

    test('shape styles scale radii; theme/shape persist in settings', () {
      expect(shapeRadiusScale('soft'), 1);
      expect(shapeRadiusScale('sharp'), lessThan(1));
      expect(shapeRadiusScale('pill'), greaterThan(1));
      final settings = AppSettings(themeId: 'sakura', shapeStyle: 'pill');
      final restored = AppSettings.fromJson(
        jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
      );
      expect(restored.themeId, 'sakura');
      expect(restored.shapeStyle, 'pill');
      expect(themeById('nope').id, 'pacman');
      expect(AppSettings().liquidGlass, isTrue);
      final glassOff = AppSettings.fromJson(
        jsonDecode(jsonEncode(AppSettings(liquidGlass: false).toJson()))
            as Map<String, dynamic>,
      );
      expect(glassOff.liquidGlass, isFalse);
      expect(
        buildTheme(
          dark: true,
          liquidGlass: true,
        ).extension<SoftTokens>()!.glass,
        isTrue,
      );
    });
  });

  group('profile level + time', () {
    test('XP and level curve', () {
      expect(readingXp(chaptersRead: 10, readingSeconds: 3600), 160);
      expect(levelForXp(0), 1);
      expect(levelForXp(49), 1);
      expect(levelForXp(50), 2);
      expect(levelForXp(xpForLevel(29)), 29);
      expect(levelProgress(xpForLevel(3)), 0);
      expect(levelProgress(xpForLevel(4) - 1), greaterThan(0.9));
      expect(rankForLevel(1), 'E');
      expect(rankForLevel(29), 'B');
      expect(rankForLevel(40), 'S');
    });

    test('reading time formatting ar/en', () {
      expect(formatReadingTime(30, ar: true), 'أقل من دقيقة');
      expect(formatReadingTime(30, ar: false), 'Less than a minute');
      expect(formatReadingTime(45 * 60, ar: false), '45m');
      expect(formatReadingTime((259 * 60 + 6) * 60, ar: false), '259h 6m');
      expect(
        formatReadingTime((259 * 60 + 6) * 60, ar: true),
        '259 ساعة و6 دقيقة',
      );
    });

    test('joined relative ar/en', () {
      final now = DateTime(2026, 12, 31);
      int ms(DateTime d) => d.millisecondsSinceEpoch;
      expect(joinedRelative(ms(now), ar: true, now: now), 'انضم اليوم');
      expect(
        joinedRelative(ms(DateTime(2025, 12, 31)), ar: true, now: now),
        'انضم قبل سنة واحدة',
      );
      expect(
        joinedRelative(ms(DateTime(2026, 12, 1)), ar: false, now: now),
        'Joined a month ago',
      );
    });

    test('profile + reading time persist through store export/apply', () {
      final dir = Directory.systemTemp.createTempSync('pac-profile');
      addTearDown(() => dir.deleteSync(recursive: true));
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: {},
      );
      controller.profile = UserProfile(
        displayName: 'أحمد',
        avatarPath: '/tmp/a.png',
        joinedAt: 123456,
      );
      controller.readingSecondsByManga['m1'] = 3661;
      final restored = AppController(
        store: LocalStore(File('${dir.path}/store2.json')),
        sources: {},
      );
      restored.applyData(
        jsonDecode(jsonEncode(controller.exportData())) as Map<String, dynamic>,
        validate: true,
      );
      expect(restored.profile.displayName, 'أحمد');
      expect(restored.profile.joinedAt, 123456);
      expect(restored.totalReadingSeconds, 3661);
    });
  });

  group('v1.1 screens', () {
    setUpAll(() async {
      // Font loading must run outside the fake-async test zone.
      await _loadFontsGlobal();
    });
    Future<AppController> seeded(WidgetTester tester, Directory dir) async {
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: {},
      );
      controller.settings
        ..language = 'ar'
        ..themeMode = 'dark';
      controller.profile = UserProfile(
        displayName: 'أحمد',
        joinedAt: DateTime(2025, 12, 31).millisecondsSinceEpoch,
      );
      final titles = ['ون بيس', 'جوجوتسو كايسن', 'هجوم العمالقة', 'ناروتو'];
      for (var i = 0; i < titles.length; i++) {
        final manga = controller.upsertManga(
          MangaItem(
            sourceId: 'ext:1',
            sourceMangaId: 'm$i',
            title: titles[i],
            inLibrary: true,
            initialized: true,
          ),
        );
        controller.readingSecondsByManga[manga.id] = (4 - i) * 3600 + i * 600;
        for (var c = 0; c < 40 - i * 7; c++) {
          final ch = ChapterItem(
            mangaId: manga.id,
            sourceChapterId: 'c$c',
            name: 'الفصل ${c + 1}',
            number: c + 1,
            read: true,
          );
          controller.chapterById[ch.id] = ch;
        }
      }
      // Bundled sources populated immediately (seeded records).
      final manifest = parseBundledManifest(
        await File('assets/bundled_extensions.json').readAsString(),
      );
      await seedBundledExtensions(
        controller: controller,
        bridge: ExtensionBridge(),
        manifest: manifest,
        docsDir: dir,
      );
      return controller;
    }

    Future<void> capture(
      WidgetTester tester,
      GlobalKey key,
      String name,
    ) async {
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

    // More/Settings rows are text rows below the fold (PacIcons
    // replaced the Material icons): scroll the title into view
    // inside its own screen, then tap it.
    Future<void> tapRowIn(
      WidgetTester tester,
      Type screen,
      String title,
    ) async {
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

    testWidgets('profile header + stats donut + bundled sources (ar dark)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2460);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('pac-v11'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final controller = await tester.runAsync(() => seeded(tester, dir));
      expect(controller!.installedExtensions.length, 330);
      expect(controller.visibleSources.length, greaterThan(300));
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
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('المزيد').last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ProfileHeader), findsOneWidget);
      expect(find.text('أحمد'), findsOneWidget);
      expect(find.textContaining('المستوى'), findsOneWidget);
      expect(find.text('انضم قبل سنة واحدة'), findsOneWidget);
      // Stat card label + the mini donut's centre label.
      expect(find.text('وقت القراءة'), findsNWidgets(2));
      expect(find.text('فصل مقروء'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'profile-ar-dark');
      await tapRowIn(tester, MoreScreen, 'الإحصائيات');
      expect(find.byType(StatsScreen), findsOneWidget);
      expect(find.byType(ReadingDonut), findsOneWidget);
      expect(find.text('ون بيس'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'stats-donut-ar-dark');
    });

    testWidgets('theme picker renders every theme (ar dark)', (tester) async {
      tester.view.physicalSize = const Size(1080, 2460);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('pac-v11-theme'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: <String, MangaSource>{},
      );
      controller.settings
        ..language = 'ar'
        ..themeMode = 'dark'
        ..themeId = 'violet'
        ..shapeStyle = 'pill';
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
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('المزيد').last);
      await tester.pump(const Duration(milliseconds: 500));
      await tapRowIn(tester, MoreScreen, 'الإعدادات');
      // Theme picker lives inside the Appearance section page.
      await tapRowIn(tester, SettingsScreen, 'المظهر');
      await tester.scrollUntilVisible(find.text('ألوان الثيم'), 300);
      await tester.pumpAndSettle();
      for (final def in appThemes) {
        expect(find.text(def.nameAr), findsWidgets);
      }
      await tester.scrollUntilVisible(find.text('كبسولة'), 300);
      await tester.pumpAndSettle();
      expect(find.text('كبسولة'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'themes-ar-dark');
    });
  });
}
