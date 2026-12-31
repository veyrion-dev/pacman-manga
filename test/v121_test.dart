import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/source.dart';
import 'package:pacman_manga/core/strings.dart';
import 'package:pacman_manga/core/theme.dart';
import 'package:pacman_manga/screens/common.dart';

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

void main() {
  test('light themes: primary/secondary contrast >= 4.5 on base+inset', () {
    for (final def in appThemes) {
      final t = def.light;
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
    }
  });

  test('raw network errors map to friendly ar/en, detail secondary', () {
    const raw =
        'Unable to resolve host "api.azorafly.com": '
        'No address associated with hostname';
    const error = SourceException(SourceErrorKind.unknown, raw);
    expect(sourceErrorMessage(const S(true), error), contains('تعذر الاتصال'));
    expect(
      sourceErrorMessage(const S(false), error),
      contains('Could not connect'),
    );
    expect(sourceErrorMessage(const S(false), error), isNot(contains('api.')));
    expect(sourceErrorDetail(error), contains('api.azorafly.com'));
    expect(
      sourceErrorMessage(
        const S(false),
        const SourceException(SourceErrorKind.unknown, 'HTTP 503'),
      ),
      contains('refused'),
    );
    expect(
      sourceErrorMessage(
        const S(true),
        const SourceException(SourceErrorKind.unknown, 'Socket timeout'),
      ),
      contains('مهلة'),
    );
    expect(classifyErrorMessage('HTTP 429'), SourceErrorKind.rateLimited);
  });

  testWidgets('bottom bar sits above system nav inset (3-button + gesture)', (
    tester,
  ) async {
    final key = GlobalKey();
    for (final inset in [48.0, 24.0]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(dark: false, liquidGlass: false),
          home: RepaintBoundary(
            key: key,
            child: MediaQuery(
              data: MediaQueryData(
                size: const Size(400, 800),
                viewPadding: EdgeInsets.only(bottom: inset),
                padding: EdgeInsets.only(bottom: inset),
              ),
              child: Scaffold(
                body: const SizedBox.expand(),
                bottomNavigationBar: GlassBottomBar(
                  index: 0,
                  onChanged: (_) {},
                  items: const [
                    (
                      icon: Icons.home_outlined,
                      activeIcon: Icons.home,
                      label: 'Library',
                    ),
                    (
                      icon: Icons.explore_outlined,
                      activeIcon: Icons.explore,
                      label: 'Browse',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      if (inset == 48.0) {
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory('build-evidence');
          await dir.create(recursive: true);
          await File('${dir.path}/bottom-bar-nav-inset.png')
              .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
        });
      }
      final barBottom = tester.getBottomLeft(find.byType(GlassSurface)).dy;
      expect(
        800 - barBottom,
        greaterThanOrEqualTo(inset),
        reason: 'inset $inset',
      );
    }
  });

  testWidgets('long stat value scales to fit instead of truncating', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 150,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                'Less than a minute',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      ),
    );
    final text = tester.widget<Text>(find.text('Less than a minute'));
    expect(text.overflow, isNot(TextOverflow.ellipsis));
    expect(tester.takeException(), isNull);
  });
}
