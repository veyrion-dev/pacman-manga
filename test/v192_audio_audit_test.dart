import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/core/audio_models.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/screens/audiobooks.dart';
import 'package:pacman_manga/services/audio_catalog.dart';
import 'package:pacman_manga/services/audio_metadata.dart';

void main() {
  group('v1.9.2 audiobooks audit fixes', () {
    test('archive search escapes Lucene specials in the query', () {
      final uri = AudioCatalog.archiveSearchUri(
        filter: AudioLanguageFilter.ar,
        query: 'كتاب (الجزء 1): "نص"',
      );
      final q = uri.queryParameters['q']!;
      expect(q, contains(r'title:(كتاب \(الجزء 1\)\: \"نص\")'));
      expect(q, contains('language:ara'));
    });

    test('archive chapters keep non-mp3 books and encode subdirs', () {
      final chapters = AudioCatalog.parseArchiveChapters('book1', {
        'files': [
          {'name': 'part 1/ch01.ogg', 'size': '100', 'length': '60'},
          {'name': 'part 1/ch01.mp3', 'size': '200', 'length': '60'},
          {'name': 'ch02.m4a', 'size': '150', 'length': '70'},
          {'name': 'cover.jpg', 'size': '10'},
        ],
      });
      expect(chapters.length, 2);
      // mp3 preferred over ogg for the same section; slash kept as
      // a path separator, space encoded.
      expect(
        chapters.map((c) => c.url),
        containsAll([
          'https://archive.org/download/book1/part%201/ch01.mp3',
          'https://archive.org/download/book1/ch02.m4a',
        ]),
      );
    });

    test('librivox sections dedupe and sort numerically', () {
      final chapters = AudioCatalog.parseLibrivoxSections([
        {'id': '10', 'title': 'Ten', 'listen_url': 'https://x/10.mp3'},
        {'id': '2', 'title': 'Two', 'listen_url': 'https://x/2.mp3'},
        {'id': '2', 'title': 'Two dup', 'listen_url': 'https://x/2.mp3'},
      ]);
      expect(chapters.map((c) => c.id), ['2', '10']);
    });

    test('rss single-quote attrs, media:content, dedupe, sourceUrl', () {
      const xml = '''
<rss><channel><title>بودكاست</title><language>ar</language>
<itunes:image href='https://x/cover.jpg'/>
<item><title>حلقة 1</title><guid>g1</guid>
<enclosure url='https://x/1.m4a' type='audio/x-m4a' length='1234'/></item>
<item><title>حلقة 1 مكررة</title><guid>g1</guid>
<enclosure url="https://x/1b.mp3" type="audio/mpeg"/></item>
<item><title>حلقة 2</title><guid>g2</guid>
<media:content url="https://x/2.mp3" type="audio/mpeg"/></item>
</channel></rss>''';
      final book = AudioCatalog.parseRssPodcast('https://x/feed.xml', xml);
      expect(book.coverUrl, 'https://x/cover.jpg');
      expect(book.sourceUrl, 'https://x/feed.xml');
      expect(book.chapters.length, 2);
      expect(book.chapters.first.sizeBytes, 1234);
      expect(book.chapters.last.url, 'https://x/2.mp3');
      // sourceUrl survives persistence round-trip.
      final restored = AudioBook.fromJson(book.toJson());
      expect(restored.sourceUrl, 'https://x/feed.xml');
    });

    test('ogg vorbis comment + picture artwork parse', () {
      // Build a minimal OggS header + vorbis comment packet.
      final picture = BytesBuilder()
        ..add([0, 0, 0, 3]) // picture type
        ..add([0, 0, 0, 10])
        ..add('image/jpeg'.codeUnits)
        ..add([0, 0, 0, 0]) // desc len
        ..add(List.filled(16, 0)) // dims
        ..add([0, 0, 0, 4])
        ..add([0xFF, 0xD8, 0xFF, 0xE0]);
      final entries = [
        'TITLE=حلقة تجريبية',
        'ARTIST=المذيع',
        'ALBUM=برنامجي',
        'METADATA_BLOCK_PICTURE=${base64.encode(picture.toBytes())}',
      ];
      final packet = BytesBuilder()
        ..add([3])
        ..add('vorbis'.codeUnits);
      void le32(int v) =>
          packet.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, v >> 24]);
      le32(0); // vendor
      le32(entries.length);
      for (final e in entries) {
        final bytes = utf8.encode(e);
        le32(bytes.length);
        packet.add(bytes);
      }
      final bytes = Uint8List.fromList([
        ...'OggS'.codeUnits,
        ...List.filled(23, 0),
        ...packet.toBytes(),
      ]);
      final meta = parseAudioMetadata(bytes);
      expect(meta.title, 'حلقة تجريبية');
      expect(meta.artist, 'المذيع');
      expect(meta.album, 'برنامجي');
      expect(meta.hasArtwork, isTrue);
      expect(meta.artwork!.length, 4);
    });

    test('natural name order: episode2 before episode10', () {
      final names = ['ep10.mp3', 'ep2.mp3', 'ep1.mp3']
        ..sort(naturalNameCompare);
      expect(names, ['ep1.mp3', 'ep2.mp3', 'ep10.mp3']);
    });

    test('explicit save converts local aggregate; zero progress '
        'does not pollute continue listening', () async {
      final dir = await Directory.systemTemp.createTemp('noun-v192');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: const {},
      );
      final aggregate = AudioBook(
        id: 'local:9',
        title: 'ملفات محلية (3)',
        kind: AudioSourceKind.local,
        chapters: [
          AudioChapter(id: 'a', title: 'الحلقة الأولى', url: '/a.mp3'),
          AudioChapter(id: 'b', title: 'الحلقة الثانية', url: '/b.mp3'),
        ],
      );
      controller.upsertAudioBook(aggregate, notify: false);
      expect(controller.savedAudioBooks, isEmpty);
      controller.setAudioBookSaved(aggregate, true);
      expect(aggregate.title, 'الحلقة الأولى');
      expect(controller.savedAudioBooks.map((b) => b.id), ['local:9']);

      controller.saveAudioProgress(
        aggregate.id,
        chapterIndex: 0,
        positionSeconds: 0,
      );
      expect(controller.continueListening, isEmpty);
      controller.saveAudioProgress(
        aggregate.id,
        chapterIndex: 0,
        positionSeconds: 42,
      );
      expect(controller.continueListening.map((b) => b.id), ['local:9']);
    });

    test('stale downloaded file falls back to streaming', () async {
      final dir = await Directory.systemTemp.createTemp('noun-v192-stale');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: const {},
      );
      final chapter = AudioChapter(
        id: 'c1',
        title: 'c1',
        url: 'https://x/c1.mp3',
        localPath: '${dir.path}/gone.mp3',
      );
      final book = AudioBook(
        id: 'archive:b1',
        title: 'b1',
        chapters: [chapter],
      );
      controller.upsertAudioBook(book, notify: false);
      controller.setAudioDownload(book, chapter, chapter.localPath);
      await clearStaleAudioDownloads(controller, book);
      expect(chapter.localPath, isEmpty);
      expect(chapter.playablePath, 'https://x/c1.mp3');
      expect(controller.isAudioChapterDownloaded(book, chapter), isFalse);
    });
  });
}
