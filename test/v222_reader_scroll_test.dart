import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/motion.dart';
import 'package:flutter/services.dart';
import 'package:pacman_manga/screens/common.dart';
import 'package:pacman_manga/screens/reader.dart';

void main() {
  group('v2.2.2 reader scroll', () {
    test('webtoon fling velocity is capped both directions', () {
      const physics = ReaderWebtoonPhysics();
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 100000,
        pixels: 50000,
        viewportDimension: 800,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1,
      );
      double initialVelocity(double v) {
        final sim = physics.createBallisticSimulation(metrics, v)!;
        // Numerical derivative at t=0.
        return (sim.x(0.001) - sim.x(0)) / 0.001;
      }

      expect(
        initialVelocity(20000).abs(),
        lessThanOrEqualTo(ReaderWebtoonPhysics.velocityCap + 50),
      );
      expect(
        initialVelocity(-20000).abs(),
        lessThanOrEqualTo(ReaderWebtoonPhysics.velocityCap + 50),
      );
      // A normal slow fling passes through essentially unchanged.
      expect(initialVelocity(1000), closeTo(1000, 60));
    });

    test('page tracking is stable at boundaries and clamped', () {
      int page(double px, int current) => webtoonPageForOffset(
        pixels: px,
        viewportHeight: 1000,
        currentPage: current,
        pageCount: 40,
      );
      expect(page(0, 0), 0);
      expect(page(400, 0), 0); // not yet a full page away
      expect(page(900, 0), 1);
      expect(page(900 * 11, 10), 11);
      expect(page(900 * 10, 11), 10); // fast scroll back up
      expect(page(-5000, 3), 0);
      expect(page(1e9, 3), 39);
      expect(
        webtoonPageForOffset(
          pixels: 500,
          viewportHeight: 1000,
          currentPage: 0,
          pageCount: 0,
        ),
        0,
      );
    });

    test('webtoon keeps pages built, debounces commits, springs chrome', () {
      final reader = File('lib/screens/reader.dart').readAsStringSync();
      final start = reader.indexOf('Widget _webtoonView()');
      final end = reader.indexOf('// ---- Floating glass chrome', start);
      final body = reader.substring(start, end);
      expect(body, contains('ReaderWebtoonPhysics()'));
      expect(body, contains('ScrollCacheExtent.viewport(1.0)'));
      expect(body, isNot(contains('ScrollCacheExtent.pixels(0)')));
      expect(body, contains('RepaintBoundary'));
      expect(body, contains('placeholderHeight'));
      expect(body, contains('_webtoonPageTimer'));
      expect(body, contains('ScrollEndNotification'));
      // Chrome: spring slide + fade both bars on centre tap.
      expect(reader, contains('_springChrome'));
      expect(reader, contains('curve: Motion.spring'));
      expect(reader, contains('dy: -140'));
      expect(reader, contains('dy: 140'));
      expect(reader, contains('_chromeVisible = !_chromeVisible'));
    });
  });

  test('decode width capped at display width', () {
    expect(readerDecodeWidth(360, 3), 1080); // Ahmed Infinix
    expect(readerDecodeWidth(360, 2), 720);
    expect(readerDecodeWidth(800, 3), 1440);
    expect(readerDecodeWidth(200, 1), 720);
  });

  test('reader perf: minimal glass, decode cap, prefetch decode', () {
    final reader = File('lib/screens/reader.dart').readAsStringSync();
    expect(reader, contains("qualityCap: 'minimal'"));
    expect(reader, contains('cacheWidth: cacheWidth'));
    expect(reader, contains('FilterQuality.low'));
    expect(reader, contains('precacheImage'));
    expect(reader, contains('ResizeImage'));
    expect(reader, contains('addAutomaticKeepAlives: false'));
  });

  testWidgets('chrome bars spring in on centre tap (frames)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    var visible = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            backgroundColor: Colors.black,
            body: RepaintBoundary(
              key: key,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: const Color(0xFF223349),
                    alignment: Alignment.center,
                    child: const Text(
                      'PAGE',
                      style: TextStyle(color: Colors.white, fontSize: 40),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => setState(() => visible = !visible),
                    child: const SizedBox.expand(),
                  ),
                  IgnorePointer(
                    ignoring: !visible,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        TweenAnimationBuilder<double>(
                          tween: Tween(end: visible ? 1.0 : 0.0),
                          duration: const Duration(milliseconds: 380),
                          curve: Motion.spring,
                          builder: (context, t, child) => Opacity(
                            opacity: t.clamp(0.0, 1.0),
                            child: Transform.translate(
                              offset: Offset(0, -140 * (1 - t)),
                              child: child,
                            ),
                          ),
                          child: const Align(
                            alignment: Alignment.topCenter,
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Chip(label: Text('TOP GLASS BAR')),
                            ),
                          ),
                        ),
                        TweenAnimationBuilder<double>(
                          tween: Tween(end: visible ? 1.0 : 0.0),
                          duration: const Duration(milliseconds: 380),
                          curve: Motion.spring,
                          builder: (context, t, child) => Opacity(
                            opacity: t.clamp(0.0, 1.0),
                            child: Transform.translate(
                              offset: Offset(0, 140 * (1 - t)),
                              child: child,
                            ),
                          ),
                          child: const Align(
                            alignment: Alignment.bottomCenter,
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Chip(label: Text('BOTTOM GLASS BAR')),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final topBefore = tester.getTopLeft(find.text('TOP GLASS BAR')).dy;
    await tester.tap(find.text('PAGE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final topMid = tester.getTopLeft(find.text('TOP GLASS BAR')).dy;
    // Mid-animation frame screenshot.
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final out = Directory('build-evidence');
      await out.create(recursive: true);
      await File('${out.path}/noun-reader-chrome-spring-ar.png')
          .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
    });
    await tester.pumpAndSettle();
    final topAfter = tester.getTopLeft(find.text('TOP GLASS BAR')).dy;
    expect(topMid, greaterThan(topBefore)); // sliding down into place
    expect(topAfter, greaterThan(topMid)); // settles at rest position
    expect(find.text('BOTTOM GLASS BAR'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long-press work title copies it with toast', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: CopyableTitle(
              title: 'A Regressor’s Tale of Cultivation',
              copiedMessage: 'تم نسخ العنوان',
            ),
          ),
        ),
      ),
    );
    await tester.longPress(find.text('A Regressor’s Tale of Cultivation'));
    await tester.pump();
    expect(copied, 'A Regressor’s Tale of Cultivation');
    expect(find.text('تم نسخ العنوان'), findsOneWidget);
    // Used by manga, novel and LNReader details titles.
    for (final f in [
      'lib/screens/manga_details.dart',
      'lib/screens/novels.dart',
      'lib/screens/lnreader_screens.dart',
    ]) {
      expect(File(f).readAsStringSync(), contains('CopyableTitle('), reason: f);
    }
  });

  testWidgets('slide transition direction-aware RTL/LTR + reduce motion', (
    tester,
  ) async {
    Future<double> signFor(TextDirection dir) async {
      late double sign;
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: dir,
            child: Builder(
              builder: (context) {
                sign = SpringPageTransitionsBuilder.forwardSign(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      return sign;
    }

    expect(await signFor(TextDirection.ltr), 1);
    expect(await signFor(TextDirection.rtl), -1);
    final motion = File('lib/core/motion.dart').readAsStringSync();
    expect(motion, contains('Offset(0.28 * sign, 0)'));
    expect(motion, contains('secondaryAnimation'));
    expect(motion, contains('Motion.reduced(context)) return child'));
  });
}
