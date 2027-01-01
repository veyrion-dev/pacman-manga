import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/core/novel_models.dart';
import 'package:pacman_manga/screens/cover_zoom.dart';
import 'package:pacman_manga/services/lnreader_host.dart';

void main() {
  lnContractTests();
  group('LNReader index', () {
    test('parses ar/en plugins', () {
      final plugins = parseLnIndex('''
        [{"id":"mknov","name":"مملكه الروايات","site":"https://mknov.com",
          "lang":"‎العربية","version":"1.0.0","url":"https://x/m.js"},
         {"id":"wuxiaworld","name":"WuxiaWorld","site":"https://wuxiaworld.com",
          "lang":"English","version":"1.0.0","url":"https://x/w.js"}]
      ''');
      expect(plugins, hasLength(2));
      expect(plugins.first.lang, 'ar');
      expect(plugins.last.lang, 'en');
      expect(plugins.first.name, 'مملكه الروايات');
      expect(plugins.first.site, 'https://mknov.com');
    });

    test('pornographic-by-name excluded', () {
      expect(lnPluginExcluded('Hentai Novels', 'hentai'), isTrue);
      expect(lnPluginExcluded('WuxiaWorld', 'wuxiaworld'), isFalse);
    });

    test('bundled assets: 35 plugins, 10 ar + 25 en, host bundle', () {
      final index = File('assets/lnreader/index.json').readAsStringSync();
      final plugins = parseLnIndex(index);
      expect(plugins, hasLength(35));
      expect(plugins.where((p) => p.lang == 'ar'), hasLength(10));
      expect(plugins.where((p) => p.lang == 'en'), hasLength(25));
      for (final p in plugins) {
        expect(
          File('assets/lnreader/plugins/${p.id}.js').existsSync(),
          isTrue,
          reason: p.id,
        );
      }
      expect(
        File('assets/lnreader/ln-host.js').lengthSync(),
        greaterThan(100000),
      );
    });
  });

  group('chapter HTML', () {
    test('strips tags/scripts into paragraphs', () {
      final paragraphs = lnHtmlToParagraphs(
        '<script>evil()</script><p>First &amp; foremost</p>'
        '<p>Second<br>line</p><div>Third</div>',
      );
      expect(paragraphs, ['First & foremost', 'Second line', 'Third']);
    });
  });

  group('cover save', () {
    test('file name sanitized with extension', () {
      expect(
        coverFileName('A/B: Test?', 'https://x/cover.png?w=1'),
        'AB-Test.png',
      );
      expect(coverFileName('', 'https://x/y'), 'cover.jpg');
    });

    test('saves bytes to downloads dir', () async {
      final dir = await Directory.systemTemp.createTemp('cover_test');
      addTearDown(() => dir.delete(recursive: true));
      final path = await saveCoverBytes(
        [1, 2, 3],
        'cover.jpg',
        downloadsDir: dir,
      );
      expect(path, isNotNull);
      expect(await File(path!).readAsBytes(), [1, 2, 3]);
    });
  });

  group('novel model', () {
    test('lnreader kind + plugin fields round-trip', () {
      final book = NovelBook(
        id: 'lnreader:mknov:path',
        title: 'T',
        kind: NovelSourceKind.lnreader,
        pluginId: 'mknov',
        pluginPath: 'path',
      );
      final restored = NovelBook.fromJson(book.toJson());
      expect(restored.kind, NovelSourceKind.lnreader);
      expect(restored.pluginId, 'mknov');
      expect(restored.pluginPath, 'path');
    });
  });

  group('tab order (source check)', () {
    test('manga description tab first and default', () {
      final source = File('lib/screens/manga_details.dart').readAsStringSync();
      expect(source, contains('int _tab = 1; // description first'));
      expect(
        source.indexOf('_tabButton(s.description'),
        lessThan(source.indexOf('_tabButton(s.chapters')),
      );
    });

    test('novel + LN details description first', () {
      final novels = File('lib/screens/novels.dart').readAsStringSync();
      expect(novels, contains('int _tab = 0; // 0 description first'));
      final ln = File('lib/screens/lnreader_screens.dart').readAsStringSync();
      expect(ln, contains('int _tab = 0; // 0 description'));
    });

    test('top glass tabs standard quality + reduce motion', () {
      final tabs = File('lib/screens/content_type_tabs.dart')
          .readAsStringSync();
      expect(tabs, contains('GlassSurface'));
      expect(tabs, contains("qualityCap: 'standard'"));
      expect(tabs, contains('t.reduceMotion ? 0 : 240'));
    });
  });
}

void lnContractTests() {
  group('v1.9.1 host contract', () {
    test('uses handlePromise not evaluateAsync', () {
      final src = File('lib/services/lnreader_host.dart').readAsStringSync();
      expect(src, contains('.handlePromise('));
      expect(src, isNot(contains('.evaluateAsync(')));
      expect(src, contains('args is Map'));
    });
    test('prelude fetch bridge resolves', () {
      expect(lnPrelude, contains('__lnResolve'));
      expect(lnPrelude, contains("sendMessage('lnfetch'"));
    });
  });
}
