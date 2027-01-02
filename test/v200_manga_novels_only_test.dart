import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/novel_models.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/screens/content_type_tabs.dart';

void main() {
  test('v2.0.0 partitions are manga and novels only', () {
    expect(ContentType.values, [ContentType.manga, ContentType.novels]);
  });

  test('removed sections, players and deps are gone from source', () {
    for (final path in [
      'lib/screens/audiobooks.dart',
      'lib/screens/video.dart',
      'lib/core/audio_models.dart',
      'lib/core/video_models.dart',
      'lib/services/audio_catalog.dart',
      'lib/services/audio_player.dart',
      'lib/services/audio_metadata.dart',
      'lib/services/video_catalog.dart',
    ]) {
      expect(File(path).existsSync(), isFalse, reason: path);
    }
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final dep in [
      'just_audio',
      'audio_service',
      'video_player',
      'flutter_secure_storage',
    ]) {
      expect(pubspec.contains(dep), isFalse, reason: dep);
    }
    expect(pubspec, contains('version: 2.1.0+19'));
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest.contains('AudioService'), isFalse);
    expect(manifest.contains('FOREGROUND_SERVICE'), isFalse);
    expect(manifest.contains('WAKE_LOCK'), isFalse);
  });

  test('legacy audio/video backup keys ignored, manga+novel kept', () async {
    final dir = await Directory.systemTemp.createTemp('noun-v200');
    addTearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });
    final controller = AppController(
      store: LocalStore(File('${dir.path}/store.json')),
      sources: const {},
    );
    final manga = controller.upsertManga(
      MangaItem(
        sourceId: 'src',
        sourceMangaId: 'm1',
        title: 'مانجا محفوظة',
        inLibrary: true,
      ),
    );
    controller.setNovelSaved(
      NovelBook(
        id: 'safahat:123',
        title: 'كليلة ودمنة',
        kind: NovelSourceKind.safahat,
        sourceLabel: 'صفحات | Safahat',
      ),
      true,
    );
    controller.saveNovelProgress(
      'safahat:123',
      chapterIndex: 1,
      paragraphIndex: 3,
    );
    // Simulate a pre-v2.0 backup carrying removed-section data,
    // including malformed rows that must not break the import.
    final legacy =
        jsonDecode(jsonEncode(controller.exportData())) as Map<String, dynamic>
          ..['audioBooks'] = [
            {'id': 'a1', 'title': 'old'},
          ]
          ..['audioProgress'] = 'not-a-list'
          ..['podcastFeeds'] = [42]
          ..['audioDownloads'] = {'a1|c1': '/tmp/a.mp3'}
          ..['videoTitles'] = [
            {'id': 'v1'},
          ]
          ..['videoProgress'] = [
            {'titleId': 'v1'},
          ]
          ..['videoHiddenSources'] = ['stardima']
          ..['videoLibraryPrefs'] = {'sort': 'title'};
    final restored = AppController(
      store: LocalStore(File('${dir.path}/store2.json')),
      sources: const {},
    );
    restored.applyData(legacy, validate: true);
    expect(restored.libraryManga.single.id, manga.id);
    expect(restored.savedNovels.single.title, 'كليلة ودمنة');
    expect(restored.novelProgress['safahat:123']!.paragraphIndex, 3);
    final exported = restored.exportData();
    for (final key in [
      'audioBooks',
      'audioProgress',
      'podcastFeeds',
      'audioDownloads',
      'videoTitles',
      'videoProgress',
      'videoHiddenSources',
      'videoLibraryPrefs',
    ]) {
      expect(exported.containsKey(key), isFalse, reason: key);
    }
  });
}
