import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/main.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/extension_bridge.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/services/tachibk_import.dart';

// Minimal protobuf encoder mirroring Mihon's backup field numbers, so
// fixtures are synthetic .tachibk bytes (gzip + bare) without a
// protobuf dependency.
List<int> _varint(int value) {
  var v = value;
  final out = <int>[];
  while (true) {
    final byte = v & 0x7f;
    v = v >>> 7;
    if (v == 0) {
      out.add(byte);
      return out;
    }
    out.add(byte | 0x80);
  }
}

List<int> _tag(int field, int wire) => _varint((field << 3) | wire);
List<int> _intField(int field, int value) => [
  ..._tag(field, 0),
  ..._varint(value),
];
List<int> _boolField(int field, bool value) => _intField(field, value ? 1 : 0);
List<int> _bytesField(int field, List<int> bytes) => [
  ..._tag(field, 2),
  ..._varint(bytes.length),
  ...bytes,
];
List<int> _stringField(int field, String value) =>
    _bytesField(field, utf8.encode(value));
List<int> _floatField(int field, double value) {
  final data = ByteData(4)..setFloat32(0, value, Endian.little);
  return [..._tag(field, 5), ...data.buffer.asUint8List()];
}

List<int> _chapter({
  required String url,
  String name = 'Chapter 1',
  bool read = false,
  bool bookmark = false,
  int lastPageRead = 0,
  double number = 1,
}) => [
  ..._stringField(1, url),
  ..._stringField(2, name),
  ..._stringField(3, 'Scan Team'),
  ..._boolField(4, read),
  ..._boolField(5, bookmark),
  ..._intField(6, lastPageRead),
  ..._intField(8, 1700000000000),
  ..._floatField(9, number),
];

List<int> _manga({
  required int source,
  required String url,
  String title = 'عمل تجريبي',
  bool? favorite,
  List<List<int>> chapters = const [],
  List<int> categories = const [],
  List<List<int>> history = const [],
}) => [
  ..._intField(1, source),
  ..._stringField(2, url),
  ..._stringField(3, title),
  ..._stringField(4, 'Artist'),
  ..._stringField(5, 'Author'),
  ..._stringField(6, 'وصف'),
  ..._stringField(7, 'Action'),
  ..._intField(8, 1),
  ..._stringField(9, 'https://example.com/cover.jpg'),
  ..._intField(13, 1690000000000),
  for (final c in chapters) ..._bytesField(16, c),
  for (final ref in categories) ..._intField(17, ref),
  if (favorite != null) ..._boolField(100, favorite),
  for (final h in history) ..._bytesField(104, h),
  ..._boolField(111, true),
];

List<int> _backupBytes() {
  final manga1 = _manga(
    source: 111,
    url: '/manga/one',
    chapters: [
      _chapter(url: '/ch/1', read: true, bookmark: true, lastPageRead: 12),
      _chapter(url: '/ch/2', name: 'Chapter 2', number: 2, lastPageRead: 3),
    ],
    categories: [1],
    history: [
      [
        ..._stringField(1, '/ch/2'),
        ..._intField(2, 1710000000000),
        ..._intField(3, 60000),
      ],
    ],
  );
  // Same work duplicated in the backup: must dedupe and union chapters.
  final manga1dup = _manga(
    source: 111,
    url: '/manga/one',
    chapters: [_chapter(url: '/ch/3', name: 'Chapter 3', number: 3)],
  );
  // Matched by name only (different numeric id in the backup).
  final manga2 = _manga(
    source: 999,
    url: '/manga/two',
    title: 'Second',
    favorite: false,
  );
  // Unmatched source: skipped and reported.
  final manga3 = _manga(source: 424242, url: '/manga/three', title: 'Third');
  return [
    ..._bytesField(1, manga1),
    ..._bytesField(1, manga1dup),
    ..._bytesField(1, manga2),
    ..._bytesField(1, manga3),
    ..._bytesField(2, [..._stringField(1, 'Default'), ..._intField(2, 0)]),
    ..._bytesField(2, [..._stringField(1, 'مفضلة'), ..._intField(2, 1)]),
    ..._bytesField(101, [..._stringField(1, 'Team X'), ..._intField(2, 111)]),
    ..._bytesField(101, [
      ..._stringField(1, 'MangaSource (EN)'),
      ..._intField(2, 999),
    ]),
    ..._bytesField(101, [
      ..._stringField(1, 'Gone Source'),
      ..._intField(2, 424242),
    ]),
    // Unknown future field: must be skipped, not fatal.
    ..._stringField(900, 'future'),
  ];
}

const _candidates = [
  TachibkSourceCandidate(
    appSourceId: 'ext:111',
    numericId: 111,
    name: 'Team X',
    lang: 'ar',
  ),
  TachibkSourceCandidate(
    appSourceId: 'ext:222',
    numericId: 222,
    name: 'MangaSource',
    lang: 'en',
  ),
  TachibkSourceCandidate(
    appSourceId: 'ext:333',
    numericId: 333,
    name: 'MangaSource',
    lang: 'ar',
  ),
];

AppController _controller() => AppController(
  store: LocalStore(File('/tmp/noun-tachibk-test.json')),
  sources: {},
);

void main() {
  group('v2.1.0 tachibk parser', () {
    test('parses gzipped backup with all mapped fields', () {
      final backup = parseTachibk(GZipCodec().encode(_backupBytes()));
      expect(backup.manga.length, 4);
      expect(backup.categories.length, 2);
      expect(backup.sources.length, 3);
      final first = backup.manga.first;
      expect(first.sourceId, 111);
      expect(first.title, 'عمل تجريبي');
      expect(first.favorite, isTrue); // proto default when absent
      expect(first.chapters.length, 2);
      expect(first.chapters.first.read, isTrue);
      expect(first.chapters.first.bookmark, isTrue);
      expect(first.chapters.first.lastPageRead, 12);
      expect(first.chapters.first.number, 1);
      expect(first.categoryRefs, [1]);
      expect(first.history.single.readDurationMs, 60000);
      expect(backup.manga[2].favorite, isFalse);
    });

    test('parses bare (uncompressed) protobuf too', () {
      final backup = parseTachibk(_backupBytes());
      expect(backup.manga.length, 4);
    });

    test('malformed files throw TachibkException, never crash', () {
      expect(() => parseTachibk(const []), throwsA(isA<TachibkException>()));
      expect(
        () => parseTachibk(utf8.encode('{"not":"tachibk"}')),
        throwsA(isA<TachibkException>()),
      );
      expect(
        () => parseTachibk([0x1f, 0x8b, 1, 2, 3]),
        throwsA(isA<TachibkException>()),
      );
      // Truncated length-delimited field.
      expect(
        () => parseTachibk([0x0a, 0x7f, 0x01]),
        throwsA(isA<TachibkException>()),
      );
    });
  });

  group('v2.1.0 tachibk plan + merge', () {
    test('preview counts, dedupe, unmatched report', () {
      final controller = _controller();
      final plan = planTachibkImport(
        controller,
        parseTachibk(GZipCodec().encode(_backupBytes())),
        candidates: _candidates,
      );
      expect(plan.matchedManga, 2); // duplicate merged
      expect(plan.newManga, 2);
      expect(plan.existingManga, 0);
      expect(plan.chapterCount, 3); // union of duplicate chapters
      expect(plan.readChapterCount, 1);
      expect(plan.historyCount, 1);
      expect(plan.categoryCount, 1); // Default excluded
      expect(plan.skippedManga, 1);
      expect(plan.unmatched.single.name, 'Gone Source');
    });

    test('apply merges without wiping existing state', () {
      final controller = _controller();
      // Pre-existing copy with local state that must survive.
      final existing = MangaItem(
        sourceId: 'ext:111',
        sourceMangaId: '/manga/one',
        title: 'Existing Title',
        inLibrary: true,
      );
      controller.mangaById[existing.id] = existing;
      final existingChapter = ChapterItem(
        mangaId: existing.id,
        sourceChapterId: '/ch/2',
        name: 'Chapter 2',
        read: true,
        downloaded: true,
        lastPageRead: 9,
      );
      controller.chapterById[existingChapter.id] = existingChapter;
      controller.chapterIdsByManga[existing.id] = [existingChapter.id];

      final plan = planTachibkImport(
        controller,
        parseTachibk(GZipCodec().encode(_backupBytes())),
        candidates: _candidates,
      );
      expect(plan.existingManga, 1);
      final result = applyTachibkImport(controller, plan);

      expect(result.importedManga, 1);
      expect(result.updatedManga, 1);
      expect(result.skippedManga, 1);
      final merged = controller.mangaById['ext:111:/manga/one']!;
      expect(merged.inLibrary, isTrue);
      expect(merged.author, 'Author');
      expect(merged.categoryIds.length, 1);
      expect(controller.categories.single.name, 'مفضلة');
      final chapters = controller.chaptersFor(merged.id);
      expect(chapters.length, 3);
      final ch2 = chapters.firstWhere((c) => c.sourceChapterId == '/ch/2');
      expect(ch2.read, isTrue); // local read not downgraded
      expect(ch2.downloaded, isTrue); // download preserved
      expect(ch2.lastPageRead, 9); // furthest progress wins
      final ch1 = chapters.firstWhere((c) => c.sourceChapterId == '/ch/1');
      expect(ch1.read, isTrue);
      expect(ch1.bookmark, isTrue);
      expect(controller.history.single.chapterId, ch2.id);
      expect(controller.readingSecondsByManga[merged.id], 60);
      // Non-favorite matched manga imports outside the library.
      final second = controller.mangaById['ext:222:/manga/two']!;
      expect(second.inLibrary, isFalse);
      // Unmatched manga never appears.
      expect(
        controller.mangaById.values.any((m) => m.title == 'Third'),
        isFalse,
      );

      // Re-import is idempotent for counts of new manga/chapters.
      final again = applyTachibkImport(
        controller,
        planTachibkImport(
          controller,
          parseTachibk(GZipCodec().encode(_backupBytes())),
          candidates: _candidates,
        ),
      );
      expect(again.importedManga, 0);
      expect(again.importedChapters, 0);
      expect(controller.categories.length, 1);
    });

    test('source resolution: id first, name+lang, ambiguity refused', () {
      expect(
        resolveTachibkSource(111, 'Whatever', _candidates)?.appSourceId,
        'ext:111',
      );
      expect(
        resolveTachibkSource(999, 'MangaSource (EN)', _candidates)?.appSourceId,
        'ext:222',
      );
      expect(
        resolveTachibkSource(999, 'MangaSource', _candidates),
        isNull, // two languages, no hint: never guess
      );
      expect(resolveTachibkSource(1, 'Nope', _candidates), isNull);
    });

    test('status mapping follows Mihon SManga values', () {
      expect(tachibkStatus(1), MangaStatus.ongoing);
      expect(tachibkStatus(2), MangaStatus.completed);
      expect(tachibkStatus(4), MangaStatus.completed);
      expect(tachibkStatus(5), MangaStatus.cancelled);
      expect(tachibkStatus(6), MangaStatus.hiatus);
      expect(tachibkStatus(0), MangaStatus.unknown);
    });
  });

  testWidgets('backup screen shows tachibk import entry (ar dark)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('noun-v210'),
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
    await tester.tap(find.text('المزيد').last);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.scrollUntilVisible(
      find.text('النسخ الاحتياطي'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('النسخ الاحتياطي').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('النسخ الاحتياطي').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('استيراد نسخة تاتشيومي/ميهون'), findsOneWidget);
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final out = Directory('build-evidence');
      await out.create(recursive: true);
      await File('${out.path}/noun-backup-tachibk-dark-ar.png')
          .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
    });
    expect(tester.takeException(), isNull);
  });
}
