import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/novel_models.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/main.dart';
import 'package:pacman_manga/screens/novels.dart';
import 'package:pacman_manga/screens/translation_ui.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/epub_parser.dart';
import 'package:pacman_manga/services/extension_bridge.dart';
import 'package:pacman_manga/services/translation.dart';

class FakeLocal implements RawTranslator {
  int calls = 0;
  @override
  Future<String> translate(String english) async {
    calls++;
    return english
        .replaceAll('I will protect you', 'سأحميك')
        .replaceAll('Run', 'اهرب')
        .replaceAll('now', 'الآن')
        .replaceAll('The sword', 'السيف')
        .replaceAll('is mine', 'لي')
        .replaceAll('Hello', 'مرحبًا');
  }
}

class FakeApi implements RawTranslator {
  int calls = 0;
  @override
  Future<String> translate(String english) async {
    calls++;
    return 'ترجمة ذكية: $english';
  }
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String name) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final out = Directory('build-evidence');
    await out.create(recursive: true);
    await File('${out.path}/$name')
        .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  });
}

void main() {
  group('v2.2 translation memory', () {
    test('correction overrides machine and per-work beats global', () {
      final memory = TranslationMemory();
      memory.learn('Run now!', 'اهرب الآن');
      memory.learn('Run now!', 'اجري دلوقتي', workId: 'manga-1');
      expect(memory.lookup('run now', workId: 'manga-1'), 'اجري دلوقتي');
      expect(memory.lookup('Run now!'), 'اهرب الآن');
      memory.correct('Run now!', 'اهرب فورًا', workId: 'manga-1');
      memory.learn('Run now!', 'ترجمة آلية', workId: 'manga-1');
      expect(memory.lookup('Run now!', workId: 'manga-1'), 'اهرب فورًا');
    });

    test('export/import merges and corrections win', () {
      final a = TranslationMemory()
        ..learn('Hello', 'مرحبًا')
        ..correct('The sword is mine', 'هذا سيفي', workId: 'w1');
      final b = TranslationMemory()..learn('The sword is mine', 'السيف لي');
      final changed = b.importText(a.exportText());
      expect(changed, greaterThan(0));
      expect(b.lookup('Hello'), 'مرحبًا');
      expect(b.lookup('The sword is mine', workId: 'w1'), 'هذا سيفي');
      expect(() => b.importText('{"nope":1}'), throwsFormatException);
    });

    test(
      'engine: memory hit skips engines, glossary protected, learns',
      () async {
        final memory = TranslationMemory()
          ..learn('Seo Eun-hyun', 'سيو أون هيون', kind: TmKind.name);
        final local = FakeLocal();
        final engine = TranslationEngine(memory: memory, local: local);
        final first = await engine.translate(
          'Seo Eun-hyun, I will protect you.',
          workId: 'm1',
        );
        expect(first.text, contains('سيو أون هيون'));
        expect(first.text, contains('سأحميك'));
        expect(local.calls, 1);
        final second = await engine.translate(
          'Seo Eun-hyun, I will protect you.',
          workId: 'm1',
        );
        expect(second.fromMemory, isTrue);
        expect(local.calls, 1, reason: 'API/local only for misses');
      },
    );

    test('API only hard/new with consent', () async {
      final local = FakeLocal();
      final api = FakeApi();
      final noConsent = TranslationEngine(
        memory: TranslationMemory(),
        local: local,
        api: api,
      );
      final hard = List.filled(60, 'word').join(' ');
      await noConsent.translate(hard);
      expect(api.calls, 0);
      final consented = TranslationEngine(
        memory: TranslationMemory(),
        local: local,
        api: api,
        apiConsented: true,
      );
      await consented.translate('Hello.');
      expect(api.calls, 0, reason: 'short plain stays local');
      final result = await consented.translate(hard);
      expect(api.calls, 1);
      expect(result.origin, 'api');
    });

    test('OpenAI-compatible API request and parse', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'مرحبًا بالعالم'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final api = AiApiTranslator(
        endpoint: 'https://example.test/v1/',
        model: 'test-model',
        apiKey: 'secret-key',
        client: client,
      );
      expect(await api.translate('Hello world'), 'مرحبًا بالعالم');
      expect(seen.url.toString(), 'https://example.test/v1/chat/completions');
      expect(seen.headers['Authorization'], 'Bearer secret-key');
      expect(jsonDecode(seen.body)['model'], 'test-model');
    });

    test('OCR bubble filtering, order and Arabic ordering', () {
      expect(isSpeechText('12'), isFalse);
      expect(isSpeechText('!!'), isFalse);
      expect(isSpeechText('Run now!'), isTrue);
      final sorted = sortBubbles([
        const OcrBubble(text: 'b', rect: Rect.fromLTWH(0.1, 0.5, 0.2, 0.1)),
        const OcrBubble(text: 'a', rect: Rect.fromLTWH(0.6, 0.05, 0.2, 0.1)),
        const OcrBubble(text: 'c', rect: Rect.fromLTWH(0.1, 0.05, 0.2, 0.1)),
      ]);
      expect(sorted.map((b) => b.text).toList(), ['a', 'c', 'b']);
      expect(orderArabicSentence('اهرب الآن ?'), 'اهرب الآن؟');
    });

    test('settings round-trip, key never in settings json', () {
      final settings = AppSettings(
        translationMode: 'auto',
        translationFontSize: 30,
        aiApiEnabled: true,
        aiApiModel: 'm',
        aiApiConsented: true,
      );
      final json = settings.toJson();
      expect(json['translationMode'], 'auto');
      expect(json['translationFontSize'], 24);
      expect(json.toString(), isNot(contains('apiKey')));
      final back = AppSettings.fromJson(json);
      expect(back.translationMode, 'auto');
      expect(back.aiApiConsented, isTrue);
    });

    test('store persists translation memory in backup data', () async {
      final dir = await Directory.systemTemp.createTemp('noun-v220');
      addTearDown(() => dir.delete(recursive: true));
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: const {},
      );
      controller.translationMemory.correct('Hello', 'أهلًا', workId: 'w');
      final restored = AppController(
        store: LocalStore(File('${dir.path}/other.json')),
        sources: const {},
      )..applyData(controller.exportData());
      expect(restored.translationMemory.lookup('Hello', workId: 'w'), 'أهلًا');
    });
  });

  testWidgets('manga bubble overlay + novel translation + settings (ar dark)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('noun-v220-ui'),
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
    controller.translationMemory
      ..learn('I will protect you.', 'سأحميك مهما حدث.', workId: 'm1')
      ..learn('Run now!', 'اهرب الآن!', workId: 'm1');

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                Container(color: const Color(0xFF1A1A22)),
                BubbleOverlay(
                  imageSize: const Size(800, 1200),
                  fontSize: 15,
                  bubbles: const [
                    OcrBubble(
                      text: 'I will protect you.',
                      translation: 'سأحميك مهما حدث.',
                      rect: Rect.fromLTWH(0.12, 0.1, 0.5, 0.09),
                    ),
                    OcrBubble(
                      text: 'Run now!',
                      translation: 'اهرب الآن!',
                      rect: Rect.fromLTWH(0.45, 0.42, 0.42, 0.08),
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
    expect(find.text('سأحميك مهما حدث.'), findsOneWidget);
    await _shot(tester, key, 'noun-translation-manga-overlay-ar.png');

    // Novel reader with a pre-learned paragraph translation view.
    final book = NovelBook(
      id: 'novel-1',
      title: 'Test Novel',
      author: 'Author',
      description: '',
      coverUrl: '',
      language: 'en',
    );
    final parsed = ParsedBook(
      title: 'Test Novel',
      author: 'Author',
      chapters: [
        NovelChapter(
          title: 'Chapter 1',
          paragraphs: const ['I will protect you.', 'Run now!'],
        ),
      ],
    );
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
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => NovelReaderScreen(book: book, parsed: parsed),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('I will protect you.'), findsOneWidget);
    await _shot(tester, key, 'noun-translation-novel-ar.png');

    nav.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('المزيد').last);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.scrollUntilVisible(
      find.text('الإعدادات'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('الإعدادات').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('الإعدادات').first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('الترجمة'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('الترجمة').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('الترجمة').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('ملف الترجمة'), findsWidgets);
    await _shot(tester, key, 'noun-translation-settings-ar.png');
    expect(tester.takeException(), isNull);
  });
}
