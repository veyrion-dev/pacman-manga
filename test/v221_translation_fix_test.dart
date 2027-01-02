import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/screens/translation_ui.dart';
import 'package:pacman_manga/services/translation.dart';

void main() {
  test('provider presets fill endpoint and model', () {
    expect(aiProviderPresets.map((p) => p.name).toList(), [
      'Gemini',
      'Groq',
      'OpenRouter',
      'OpenAI',
    ]);
    final byName = {for (final p in aiProviderPresets) p.name: p};
    expect(
      byName['Gemini']!.endpoint,
      'https://generativelanguage.googleapis.com/v1beta/openai',
    );
    expect(byName['Gemini']!.model, 'gemini-2.5-flash');
    expect(byName['Groq']!.endpoint, 'https://api.groq.com/openai/v1');
    expect(byName['Groq']!.model, 'llama-3.3-70b-versatile');
    expect(byName['OpenRouter']!.endpoint, 'https://openrouter.ai/api/v1');
    expect(byName['OpenAI']!.endpoint, 'https://api.openai.com/v1');
    expect(byName['OpenAI']!.model, 'gpt-4o-mini');
    for (final preset in aiProviderPresets) {
      expect(preset.model, isNotEmpty);
    }
  });

  test('reader overlay keeps image-sized loose stack, non-blocking', () {
    final reader = File('lib/screens/reader.dart').readAsStringSync();
    final start = reader.indexOf('Widget _withOverlay');
    final end = reader.indexOf('void _goToPage', start);
    final body = reader.substring(start, end);
    expect(body, contains('fit: StackFit.loose'));
    expect(body, isNot(contains('fit: StackFit.expand')));
    expect(body, contains('IgnorePointer'));
    expect(body, contains('_translating && index == _page'));
    // The page child is always in the same stack (no bare-child swap
    // that recreates the image element when bubbles land).
    expect(body, isNot(contains('return child')));
  });

  testWidgets('transparent overlay: tall webtoon page stays visible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    // Mirror the reader: loose stack sized by a tall page inside a
    // ListView (unbounded height), transparent bubble overlay on top.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: RepaintBoundary(
            key: key,
            child: ListView(
              children: [
                Stack(
                  fit: StackFit.loose,
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      height: 1400,
                      color: const Color(0xFF336699),
                      alignment: Alignment.center,
                      child: const Text(
                        'PAGE VISIBLE',
                        style: TextStyle(color: Colors.white, fontSize: 32),
                      ),
                    ),
                    const Positioned.fill(
                      child: BubbleOverlay(
                        imageSize: Size(800, 3200),
                        fontSize: 15,
                        bubbles: [
                          OcrBubble(
                            text: 'Run now!',
                            translation: 'اهرب الآن!',
                            rect: Rect.fromLTWH(0.2, 0.08, 0.5, 0.05),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('PAGE VISIBLE'), findsOneWidget);
    expect(find.text('اهرب الآن!'), findsOneWidget);
    // Page kept its tall height (not collapsed to black).
    final pageSize = tester.getSize(find.text('PAGE VISIBLE'));
    expect(pageSize.height, greaterThan(0));
    final stackSize = tester.getSize(find.byType(Stack).first);
    expect(stackSize.height, 1400);

    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final out = Directory('build-evidence');
      await out.create(recursive: true);
      await File('${out.path}/noun-translation-overlay-transparent-ar.png')
          .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
      // Corner pixel is the page colour, proving no opaque overlay.
      final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final px = raw!.buffer.asUint8List();
      final i = (20 * image.width + 20) * 4;
      expect(px[i], 0x33);
      expect(px[i + 1], 0x66);
      expect(px[i + 2], 0x99);
    });
  });
}
