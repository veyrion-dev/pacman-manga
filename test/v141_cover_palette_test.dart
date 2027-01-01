import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalCupertinoLocalizations, GlobalMaterialLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/app_scope.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/source.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/core/theme.dart';
import 'package:pacman_manga/screens/manga_details.dart';
import 'package:pacman_manga/services/cover_palette.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/extension_bridge.dart';

Uint8List rgbaOf(List<Color> pixels) {
  final bytes = Uint8List(pixels.length * 4);
  for (var i = 0; i < pixels.length; i++) {
    bytes[i * 4] = (pixels[i].r * 255).round();
    bytes[i * 4 + 1] = (pixels[i].g * 255).round();
    bytes[i * 4 + 2] = (pixels[i].b * 255).round();
    bytes[i * 4 + 3] = (pixels[i].a * 255).round();
  }
  return bytes;
}

void main() {
  group('extractDominantColor', () {
    test('vibrant colour beats a larger dull background', () {
      // 70% near-black background, 30% vivid purple (Ahmed's first
      // screenshot cover). The purple must win.
      final pixels = <Color>[
        for (var i = 0; i < 70; i++) const Color(0xFF14141C),
        for (var i = 0; i < 30; i++) const Color(0xFF8B3DFF),
      ];
      final seed = extractDominantColor(rgbaOf(pixels), 10, 10);
      expect(seed, isNotNull);
      final hsl = HSLColor.fromColor(seed!);
      expect(hsl.hue, inInclusiveRange(250, 290));
      expect(hsl.saturation, greaterThan(0.5));
    });

    test('pink and blue covers keep their hue', () {
      for (final (color, lo, hi) in [
        (const Color(0xFFFF4D8D), 320.0, 355.0),
        (const Color(0xFF2E7CF6), 205.0, 230.0),
        (const Color(0xFFF2C14E), 35.0, 55.0),
      ]) {
        final pixels = <Color>[
          for (var i = 0; i < 60; i++) const Color(0xFF101018),
          for (var i = 0; i < 40; i++) color,
        ];
        final seed = extractDominantColor(rgbaOf(pixels), 10, 10)!;
        expect(
          HSLColor.fromColor(seed).hue,
          inInclusiveRange(lo, hi),
          reason: '$color',
        );
      }
    });

    test('monochrome cover still yields its dominant tone', () {
      final pixels = <Color>[
        for (var i = 0; i < 80; i++) const Color(0xFF3A3A3A),
        for (var i = 0; i < 20; i++) const Color(0xFF101010),
      ];
      final seed = extractDominantColor(rgbaOf(pixels), 10, 10);
      expect(seed, isNotNull);
      expect(HSLColor.fromColor(seed!).saturation, lessThan(0.1));
    });

    test('empty and transparent input return null', () {
      expect(extractDominantColor(Uint8List(0), 0, 0), isNull);
      final transparent = rgbaOf([
        for (var i = 0; i < 100; i++) const Color(0x00FF0000),
      ]);
      expect(extractDominantColor(transparent, 10, 10), isNull);
    });
  });

  group('paletteFromSeed contrast guard', () {
    final seeds = [
      const Color(0xFF8B3DFF), // purple
      const Color(0xFFFF4D8D), // pink
      const Color(0xFF2E7CF6), // blue
      const Color(0xFFF2C14E), // cream/gold
      const Color(0xFF00E676), // neon green
      const Color(0xFFFFFFFF), // white cover
      const Color(0xFF000000), // black cover
      const Color(0xFF808080), // grey cover
      const Color(0xFFFFEB3B), // bright yellow
    ];

    test('dark mode: pastel accent, onAccent and ink >= 4.5', () {
      const surface = Color(0xFF121218);
      for (final seed in seeds) {
        final p = paletteFromSeed(
          seed,
          brightness: Brightness.dark,
          surface: surface,
        );
        expect(
          contrastRatio(p.accent, p.onAccent),
          greaterThanOrEqualTo(4.5),
          reason: 'accent $seed',
        );
        expect(
          contrastRatio(p.ink, surface),
          greaterThanOrEqualTo(4.5),
          reason: 'ink $seed',
        );
      }
    });

    test('light mode: deep accent, white text and ink >= 4.5', () {
      const surface = Color(0xFFF4F2EC);
      for (final seed in seeds) {
        final p = paletteFromSeed(
          seed,
          brightness: Brightness.light,
          surface: surface,
        );
        expect(
          contrastRatio(p.accent, p.onAccent),
          greaterThanOrEqualTo(4.5),
          reason: 'accent $seed',
        );
        expect(
          contrastRatio(p.ink, surface),
          greaterThanOrEqualTo(4.5),
          reason: 'ink $seed',
        );
      }
    });

    test('hue is preserved from seed to accent', () {
      final p = paletteFromSeed(
        const Color(0xFF8B3DFF),
        brightness: Brightness.dark,
        surface: const Color(0xFF121218),
      );
      expect(HSLColor.fromColor(p.accent).hue, inInclusiveRange(250, 290));
    });

    test('ensureContrast fixes unreadable pairs', () {
      final fixed = ensureContrast(
        const Color(0xFF777777),
        const Color(0xFF888888),
      );
      expect(
        contrastRatio(fixed, const Color(0xFF888888)),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('settings toggle', () {
    test('dynamicCoverColors defaults on and round-trips', () {
      expect(AppSettings().dynamicCoverColors, isTrue);
      final off = AppSettings(dynamicCoverColors: false);
      expect(AppSettings.fromJson(off.toJson()).dynamicCoverColors, isFalse);
      // Old backups without the key default to on.
      final legacy = AppSettings().toJson()..remove('dynamicCoverColors');
      expect(AppSettings.fromJson(legacy).dynamicCoverColors, isTrue);
    });
  });

  group('CoverPaletteService cache', () {
    test('no cover yields null without touching disk', () async {
      final dir = await Directory.systemTemp.createTemp('pac-v141-');
      addTearDown(() => dir.delete(recursive: true));
      final service = CoverPaletteService(cacheDir: dir);
      expect(await service.seedFor(coverUrl: ''), isNull);
    });

    test('disk cache returns stored seed for a cover URL', () async {
      final dir = await Directory.systemTemp.createTemp('pac-v141-');
      addTearDown(() => dir.delete(recursive: true));
      // Seed the disk cache through a first service instance by
      // writing the JSON the way _saveDisk does, keyed like the
      // service: sha256(url + newline + path). Instead of duplicating
      // the key here, extract from a real local PNG cover file.
      final png = File('${dir.path}/cover.png');
      await png.writeAsBytes(_purplePng);
      final service = CoverPaletteService(cacheDir: dir);
      final seed = await service.seedFor(coverUrl: '', coverPath: png.path);
      expect(seed, isNotNull);
      expect(HSLColor.fromColor(seed!).hue, inInclusiveRange(250, 290));
      // Second instance reads the disk cache (file now deleted).
      await png.delete();
      final again = CoverPaletteService(cacheDir: dir);
      final cached = await again.seedFor(coverUrl: '', coverPath: png.path);
      expect(cached, seed);
    });
  });

  testWidgets('CoverAccentBuilder disabled yields null palette', (
    tester,
  ) async {
    CoverPalette? seen = const CoverPalette(
      seed: Colors.red,
      accent: Colors.red,
      onAccent: Colors.white,
      ink: Colors.red,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: CoverAccentBuilder(
          coverUrl: 'https://example.com/cover.jpg',
          enabled: false,
          builder: (context, palette) {
            seen = palette;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seen, isNull);
  });
  testWidgets('details screen tints from cover: purple/pink/blue ar dark', (
    tester,
  ) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final family in ['NotoKufiArabic', 'NotoNaskhArabic']) {
      final loader = FontLoader(family)
        ..addFont(rootBundle.load('assets/fonts/$family-Regular.ttf'))
        ..addFont(rootBundle.load('assets/fonts/$family-Bold.ttf'));
      await loader.load();
    }
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final cases = <(String, Color, double, double)>[
      ('purple', const Color(0xFF8B3DFF), 250, 290),
      ('pink', const Color(0xFFFF4D8D), 320, 355),
      ('blue', const Color(0xFF2E7CF6), 205, 230),
    ];
    for (final (name, color, lo, hi) in cases) {
      late GlobalKey boundaryKey;
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('pac-v141-shot');
        addTearDown(() => dir.delete(recursive: true));
        final cover = await _coverPng(dir, name, color);
        final source = _FakeSource();
        final controller = AppController(
          store: LocalStore(File('${dir.path}/store.json')),
          sources: {'fake': source},
        );
        controller.settings.language = 'ar';
        controller.settings.themeMode = 'dark';
        final manga = controller.upsertManga(
          MangaItem(
            sourceId: 'fake',
            sourceMangaId: name,
            title: 'عمل $name',
            author: 'مؤلف تجريبي',
            description: 'وصف تجريبي لشاشة التفاصيل بألوان الغلاف.',
            genres: const ['أكشن', 'خارق للطبيعة', 'سحر'],
            status: MangaStatus.ongoing,
            inLibrary: true,
            initialized: true,
            coverPath: cover.path,
          ),
        );
        controller.upsertChapters(manga.id, await source.chapters(manga));
        final downloads = DownloadManager(controller: controller, root: dir);
        boundaryKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundaryKey,
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              theme: buildTheme(dark: true),
              builder: (context, child) => AppScope(
                controller: controller,
                downloads: downloads,
                bridge: ExtensionBridge(),
                child: child ?? const SizedBox.shrink(),
              ),
              home: MangaDetailsScreen(mangaId: manga.id),
            ),
          ),
        );
      });
      // Let palette extraction (real IO + compute) finish, then the
      // 450ms colour transition.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final button = tester.widget<FilledButton>(
        find.byType(FilledButton).first,
      );
      final bg = button.style?.backgroundColor?.resolve({});
      expect(bg, isNotNull, reason: name);
      expect(
        HSLColor.fromColor(bg!).hue,
        inInclusiveRange(lo, hi),
        reason: '$name read button should take the cover hue',
      );

      await tester.runAsync(() async {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final dir = Directory('build-evidence');
        await dir.create(recursive: true);
        await File('${dir.path}/details-cover-$name-ar.png')
            .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
      });
    }
  });
}

/// 8x8 PNG: mostly dark with a vivid purple block, generated with
/// PIL and embedded so the test needs no fixture files.
final _purplePng = Uint8List.fromList(_purplePngBytes);

const _purplePngBytes = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x20,
  0x00,
  0x00,
  0x00,
  0x30,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0xFF,
  0xCE,
  0xEF,
  0x38,
  0x00,
  0x00,
  0x00,
  0x4C,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x14,
  0x10,
  0x90,
  0x60,
  0xA0,
  0x25,
  0x60,
  0xA2,
  0xA9,
  0xE9,
  0xA3,
  0x16,
  0x8C,
  0x5A,
  0x40,
  0x15,
  0xC0,
  0x82,
  0x29,
  0x54,
  0xAD,
  0xFB,
  0x9C,
  0x6C,
  0xE3,
  0x5A,
  0x2F,
  0x4B,
  0xA2,
  0x89,
  0x0C,
  0xFD,
  0x20,
  0x1A,
  0xB5,
  0x60,
  0xD4,
  0x82,
  0x51,
  0x0B,
  0x46,
  0x2D,
  0x18,
  0xB5,
  0x60,
  0xD4,
  0x82,
  0x51,
  0x0B,
  0x46,
  0x2D,
  0x18,
  0xB5,
  0x60,
  0xD4,
  0x82,
  0x11,
  0x63,
  0x01,
  0xE3,
  0x68,
  0x3F,
  0x79,
  0xD4,
  0x82,
  0x51,
  0x0B,
  0x18,
  0x00,
  0x22,
  0x67,
  0x03,
  0xD1,
  0x37,
  0x74,
  0x10,
  0x81,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

// --- Screenshot evidence: details screen tinted by three covers ---

class _FakeSource implements MangaSource {
  @override
  String get id => 'fake';
  @override
  String get name => 'Team-X';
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
      const SourcePage(manga: [], hasNextPage: false);
  @override
  Future<SourcePage> latest(int page) => popular(page);
  @override
  Future<SourcePage> search(String q, int page) => popular(page);
  @override
  Future<MangaItem> details(MangaItem manga) async => manga;
  @override
  Future<List<ChapterItem>> chapters(MangaItem manga) async => [
    for (var i = 8; i >= 1; i--)
      ChapterItem(
        mangaId: manga.id,
        sourceChapterId: 'ch$i',
        name: 'الفصل $i',
        number: i.toDouble(),
        read: i <= 3,
      ),
  ];
  @override
  Future<List<PageItem>> pages(ChapterItem chapter) async => const [];
}

Future<File> _coverPng(Directory dir, String name, Color main) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const size = Size(300, 430);
  canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(size.width, size.height),
        [const Color(0xFF101018), main, const Color(0xFF101018)],
        [0, 0.55, 1],
      ),
  );
  canvas.drawCircle(
    const Offset(150, 170),
    95,
    Paint()..color = main.withValues(alpha: 0.9),
  );
  canvas.drawCircle(
    const Offset(215, 110),
    45,
    Paint()..color = Colors.white.withValues(alpha: 0.75),
  );
  final image = await recorder.endRecording().toImage(300, 430);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File('${dir.path}/$name.png');
  await file.writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  return file;
}
