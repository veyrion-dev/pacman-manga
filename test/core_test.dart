import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/services/extension_bridge.dart';
import 'package:pacman_manga/services/local_source.dart';
import 'package:pacman_manga/services/mangadex.dart';
import 'package:pacman_manga/services/repo_index.dart';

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

MangaItem manga(String id, {bool inLibrary = false}) => MangaItem(
  sourceId: 'mangadex',
  sourceMangaId: id,
  title: 'Title $id',
  inLibrary: inLibrary,
);

ChapterItem chapter(String mangaId, String id, double number) => ChapterItem(
  mangaId: mangaId,
  sourceChapterId: id,
  name: 'Chapter ${number == number.roundToDouble() ? number.toInt() : number}',
  number: number,
);

void main() {
  group('models', () {
    test('naturalCompare orders embedded numbers', () {
      final names = ['page_10.jpg', 'page_2.jpg', 'page_1.jpg']
        ..sort(naturalCompare);
      expect(names, ['page_1.jpg', 'page_2.jpg', 'page_10.jpg']);
    });

    test('parseChapterNumber handles English and Arabic titles', () {
      expect(parseChapterNumber('Chapter 12.5'), 12.5);
      expect(parseChapterNumber('الفصل 7'), 7);
      expect(parseChapterNumber('Prologue'), -1);
    });

    test('sortChapters by number both ways, unknown last ascending', () {
      final chapters = [
        chapter('m', 'a', 3),
        chapter('m', 'b', -1),
        chapter('m', 'c', 1),
      ];
      expect(
        sortChapters(
          chapters,
          ChapterSort.numberAsc,
        ).map((c) => c.sourceChapterId),
        ['c', 'a', 'b'],
      );
      expect(
        sortChapters(
          chapters,
          ChapterSort.numberDesc,
        ).map((c) => c.sourceChapterId),
        ['b', 'a', 'c'],
      );
    });

    test('manga JSON round-trip keeps user state', () {
      final original = manga('x', inLibrary: true)
        ..categoryIds = ['cat-1']
        ..genres = ['Action'];
      final restored = MangaItem.fromJson(original.toJson());
      expect(restored.id, original.id);
      expect(restored.inLibrary, isTrue);
      expect(restored.categoryIds, ['cat-1']);
      expect(restored.genres, ['Action']);
    });
  });

  group('store', () {
    late Directory tmp;
    late AppController controller;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mihon-store-test');
      controller = AppController(
        store: LocalStore(File('${tmp.path}/store.json')),
        sources: const {},
      );
    });

    tearDown(() => deleteTempDir(tmp));

    test('backup export/import round-trip', () async {
      final m = controller.upsertManga(manga('a', inLibrary: true));
      controller.upsertChapters(m.id, [chapter(m.id, 'c1', 1)]);
      controller.addCategory('Favorites');
      controller.settings.language = 'ar';
      final exported = controller.exportData();

      final restored = AppController(
        store: LocalStore(File('${tmp.path}/other.json')),
        sources: const {},
      );
      restored.applyData(
        jsonDecode(jsonEncode(exported)) as Map<String, dynamic>,
        validate: true,
      );
      expect(restored.libraryManga.single.title, 'Title a');
      expect(restored.chaptersFor(m.id).single.name, 'Chapter 1');
      expect(restored.categories.single.name, 'Favorites');
      expect(restored.settings.language, 'ar');
    });

    test('invalid backup is refused without mutating state', () {
      controller.upsertManga(manga('keep', inLibrary: true));
      expect(
        () => controller.applyData({'manga': 'not-a-list'}, validate: true),
        throwsA(isA<StoreCorruptException>()),
      );
      expect(controller.libraryManga.single.sourceMangaId, 'keep');
    });

    test('corrupt store fails closed and is never overwritten', () async {
      final file = File('${tmp.path}/store.json');
      await file.writeAsString('{broken json');
      await controller.load();
      expect(controller.loadError, isNotNull);
      controller.upsertManga(manga('a', inLibrary: true));
      controller.touch();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await file.readAsString(), '{broken json');
    });

    test('chapter upsert preserves read/bookmark/progress', () {
      final m = controller.upsertManga(manga('a'));
      controller.upsertChapters(m.id, [chapter(m.id, 'c1', 1)]);
      final stored = controller.chaptersFor(m.id).single;
      stored.read = true;
      stored.bookmark = true;
      stored.lastPageRead = 5;
      final added = controller.upsertChapters(m.id, [
        chapter(m.id, 'c1', 1),
        chapter(m.id, 'c2', 2),
      ]);
      expect(added.map((c) => c.sourceChapterId), ['c2']);
      final after = controller.chapterById[stored.id]!;
      expect(after.read, isTrue);
      expect(after.bookmark, isTrue);
      expect(after.lastPageRead, 5);
    });

    test('reader progress marks read at last page and records history', () {
      final m = controller.upsertManga(manga('a'));
      controller.upsertChapters(m.id, [chapter(m.id, 'c1', 1)]);
      final ch = controller.chaptersFor(m.id).single;
      controller.saveProgress(ch, 3, 10);
      expect(ch.read, isFalse);
      expect(controller.history.single.page, 3);
      controller.saveProgress(ch, 9, 10);
      expect(ch.read, isTrue);
    });

    test('incognito writes no progress or history', () {
      final m = controller.upsertManga(manga('a'));
      controller.upsertChapters(m.id, [chapter(m.id, 'c1', 1)]);
      final ch = controller.chaptersFor(m.id).single;
      controller.settings.incognito = true;
      controller.saveProgress(ch, 9, 10);
      expect(ch.read, isFalse);
      expect(ch.lastPageRead, 0);
      expect(controller.history, isEmpty);
    });

    test('categories delete unassigns manga', () {
      final m = controller.upsertManga(manga('a', inLibrary: true));
      final cat = controller.addCategory('Reading');
      controller.setMangaCategories(m.id, [cat.id]);
      controller.deleteCategory(cat.id);
      expect(controller.mangaById[m.id]!.categoryIds, isEmpty);
      expect(controller.categories, isEmpty);
    });
  });

  group('mangadex parsers', () {
    test('parseMangaList extracts title, cover, author, genres', () {
      final items = MangaDexSource.parseMangaList({
        'data': [
          {
            'id': 'abc',
            'attributes': {
              'title': {'en': 'One Piece'},
              'description': {'en': 'Pirates'},
              'status': 'ongoing',
              'tags': [
                {
                  'attributes': {
                    'group': 'genre',
                    'name': {'en': 'Action'},
                  },
                },
                {
                  'attributes': {
                    'group': 'format',
                    'name': {'en': 'Long Strip'},
                  },
                },
              ],
            },
            'relationships': [
              {
                'type': 'author',
                'attributes': {'name': 'Eiichiro Oda'},
              },
              {
                'type': 'cover_art',
                'attributes': {'fileName': 'cover.jpg'},
              },
            ],
          },
        ],
      });
      expect(items.single.title, 'One Piece');
      expect(items.single.author, 'Eiichiro Oda');
      expect(items.single.genres, ['Action']);
      expect(items.single.coverUrl, contains('/covers/abc/cover.jpg.256.jpg'));
      expect(items.single.status, MangaStatus.ongoing);
    });

    test('parseChapterFeed skips external chapters', () {
      final chapters = MangaDexSource.parseChapterFeed({
        'data': [
          {
            'id': 'c1',
            'attributes': {
              'chapter': '10.5',
              'title': 'Storm',
              'translatedLanguage': 'en',
              'pages': 18,
              'publishAt': '2026-01-01T00:00:00Z',
            },
            'relationships': <dynamic>[],
          },
          {
            'id': 'c2',
            'attributes': {
              'chapter': '11',
              'externalUrl': 'https://example.com',
            },
            'relationships': <dynamic>[],
          },
        ],
      }, 'mangadex:abc');
      expect(chapters.single.name, 'Chapter 10.5: Storm');
      expect(chapters.single.number, 10.5);
      expect(chapters.single.pagesCount, 18);
    });

    test('parseAtHome builds page URLs', () {
      final pages = MangaDexSource.parseAtHome({
        'baseUrl': 'https://node.example',
        'chapter': {
          'hash': 'hash1',
          'data': ['1.jpg', '2.jpg'],
        },
      });
      expect(pages.map((p) => p.imageUrl), [
        'https://node.example/data/hash1/1.jpg',
        'https://node.example/data/hash1/2.jpg',
      ]);
    });
  });

  group('repo index', () {
    // Minimal protobuf writer for fixtures (mirrors the wire format).
    List<int> varint(int value) {
      final out = <int>[];
      var v = value;
      while (v > 0x7f) {
        out.add((v & 0x7f) | 0x80);
        v >>= 7;
      }
      out.add(v);
      return out;
    }

    List<int> bytesField(int number, List<int> payload) => [
      ...varint((number << 3) | 2),
      ...varint(payload.length),
      ...payload,
    ];
    List<int> stringField(int number, String value) =>
        bytesField(number, utf8.encode(value));
    List<int> intField(int number, int value) => [
      ...varint(number << 3),
      ...varint(value),
    ];

    Uint8List buildIndex() {
      final source = [
        ...intField(1, 4242),
        ...stringField(2, 'MangaDex'),
        ...stringField(3, 'en'),
        ...stringField(4, 'https://mangadex.org'),
      ];
      final resources = [
        ...stringField(1, 'https://example.com/mangadex.apk'),
        ...stringField(2, 'https://example.com/icon.png'),
      ];
      final extension = [
        ...stringField(1, 'MangaDex'),
        ...stringField(2, 'eu.kanade.tachiyomi.extension.all.mangadex'),
        ...bytesField(3, resources),
        ...stringField(4, '1.6'),
        ...intField(5, 69),
        ...stringField(6, '1.6.9'),
        ...intField(7, 2),
        ...bytesField(8, source),
      ];
      final extensionList = bytesField(1, extension);
      final contact = [
        ...stringField(1, 'https://keiyoushi.github.io'),
        ...stringField(2, 'https://discord.gg/example'),
      ];
      return Uint8List.fromList([
        ...stringField(1, 'Keiyoushi'),
        ...stringField(2, 'KEI'),
        ...stringField(3, 'aabbcc'),
        ...bytesField(4, contact),
        ...bytesField(101, extensionList),
      ]);
    }

    test('parseRepoIndexProto reads store and extensions', () {
      final index = parseRepoIndexProto(
        buildIndex(),
        repoUrl: 'https://example.com/index.pb',
      );
      expect(index.name, 'Keiyoushi');
      expect(index.signingKey, 'aabbcc');
      final ext = index.extensions.single;
      expect(ext.name, 'MangaDex');
      expect(ext.versionName, '1.6.9');
      expect(ext.versionCode, 69);
      expect(ext.contentWarning, 2);
      expect(ext.apkUrl, 'https://example.com/mangadex.apk');
      expect(ext.sources.single.id, 4242);
      expect(ext.sources.single.lang, 'en');
      expect(ext.signingKey, 'aabbcc');
    });

    test('gzip index bodies are unwrapped', () {
      final gz = Uint8List.fromList(gzip.encode(buildIndex()));
      final index = parseRepoIndexProto(
        maybeGunzip(gz),
        repoUrl: 'https://example.com/index.pb',
      );
      expect(index.extensions.single.name, 'MangaDex');
    });

    test('normalizeRepoUrl maps bases and legacy json', () {
      expect(
        normalizeRepoUrl('https://example.com/repo'),
        'https://example.com/repo/index.pb',
      );
      expect(
        normalizeRepoUrl('https://example.com/repo/index.min.json'),
        'https://example.com/repo/index.pb',
      );
      expect(
        normalizeRepoUrl('example.com/index.pb'),
        'https://example.com/index.pb',
      );
    });

    test('legacy JSON index parses', () {
      final index = parseLegacyRepoJson(
        jsonEncode([
          {
            'name': 'MangaDex',
            'pkg': 'eu.kanade.tachiyomi.extension.all.mangadex',
            'apk': 'apk/mangadex.apk',
            'icon': 'icon/mangadex.png',
            'lib': 1.6,
            'code': 69,
            'version': '1.6.9',
            'nsfw': 0,
            'sources': [
              {'id': '4242', 'name': 'MangaDex', 'lang': 'en'},
            ],
          },
        ]),
        repoUrl: 'https://example.com/repo/index.min.json',
      );
      expect(
        index.extensions.single.apkUrl,
        'https://example.com/repo/apk/mangadex.apk',
      );
      expect(index.extensions.single.sources.single.id, 4242);
    });
  });

  group('extension bridge mapping', () {
    test('bridge maps become manga/chapters with upstream status codes', () {
      final source = ExtensionSource(
        bridge: ExtensionBridge(),
        numericId: 4242,
        name: 'MangaDex',
        lang: 'en',
      );
      final item = source.mangaFromBridge({
        'title': 'One Piece',
        'url': '/title/abc',
        'thumbnailUrl': 'https://example.com/c.jpg',
        'genre': 'Action, Adventure',
        'status': 1,
        'initialized': true,
      });
      expect(item.sourceId, 'ext:4242');
      expect(item.genres, ['Action', 'Adventure']);
      expect(item.status, MangaStatus.ongoing);
      final ch = source.chapterFromBridge(item.id, {
        'name': 'Chapter 12',
        'url': '/chapter/xyz',
        'number': -1,
        'scanlator': 'Group',
        'dateUpload': 123,
      });
      expect(ch.number, 12);
      expect(ch.scanlator, 'Group');
    });
  });

  group('local source import', () {
    test('CBZ import extracts chapters and guards traversal', () async {
      final tmp = await Directory.systemTemp.createTemp('mihon-local-test');
      addTearDown(() => deleteTempDir(tmp));
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('Chapter 1/002.jpg', [1, 2, 3]))
        ..addFile(ArchiveFile.bytes('Chapter 1/001.jpg', [4, 5, 6]))
        ..addFile(ArchiveFile.bytes('../evil.jpg', [9]))
        ..addFile(ArchiveFile.bytes('readme.txt', [9]));
      final cbz = File('${tmp.path}/My Manga.cbz');
      await cbz.writeAsBytes(ZipEncoder().encode(archive));
      final imported = await importArchiveToLocal(archiveFile: cbz, root: tmp);
      expect(imported.title, 'My Manga');
      final source = LocalSource(root: tmp);
      final chapters = await source.chapters(imported);
      expect(chapters.single.name, 'Chapter 1');
      expect(chapters.single.pagesCount, 2);
      final pages = await source.pages(chapters.single);
      expect(pages.length, 2);
      expect(pages.first.filePath, endsWith('001.jpg'));
      expect(await File('${tmp.path}/evil.jpg').exists(), isFalse);
    });

    test('archive without images is refused', () async {
      final tmp = await Directory.systemTemp.createTemp('mihon-local-test');
      addTearDown(() => deleteTempDir(tmp));
      final archive = Archive()..addFile(ArchiveFile.bytes('readme.txt', [1]));
      final cbz = File('${tmp.path}/empty.cbz');
      await cbz.writeAsBytes(ZipEncoder().encode(archive));
      expect(
        () => importArchiveToLocal(archiveFile: cbz, root: tmp),
        throwsFormatException,
      );
    });
  });
}
