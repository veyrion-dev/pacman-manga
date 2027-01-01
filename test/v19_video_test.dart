import 'dart:io';
import 'dart:ui' as ui;

import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalCupertinoLocalizations, GlobalMaterialLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/app_scope.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/core/theme.dart';
import 'package:pacman_manga/core/video_models.dart';
import 'package:pacman_manga/screens/content_type_tabs.dart';
import 'package:pacman_manga/screens/video.dart';
import 'package:pacman_manga/services/downloads.dart';
import 'package:pacman_manga/services/extension_bridge.dart';
import 'package:pacman_manga/services/video_catalog.dart';

VideoTitle sampleAnime() => VideoTitle(
  id: 'archive-anime:demo',
  title: 'حكاية المتراجع',
  kind: VideoKind.anime,
  description: 'وصف العمل يظهر أولًا عند الدخول.',
  language: 'ar',
  mode: VideoAudioMode.subtitled,
  sourceId: 'archive-anime',
  sourceLabel: 'Archive.org Anime',
  episodes: [
    VideoEpisode(
      id: 'demo:1',
      title: 'الحلقة 1',
      streamUrl: 'https://example.org/ep1.m3u8',
      number: 1,
    ),
    VideoEpisode(
      id: 'demo:2',
      title: 'الحلقة 2',
      streamUrl: 'https://example.org/ep2.mp4',
      number: 2,
    ),
  ],
);

void main() {
  group('v1.9 sources registry', () {
    test('exact working/hidden counts per partition', () {
      final anime = videoSourcesFor(VideoKind.anime);
      final cartoon = videoSourcesFor(VideoKind.cartoon);
      expect(anime.where((s) => s.working).length, 2);
      expect(anime.where((s) => !s.working).length, 3);
      expect(cartoon.where((s) => s.working).length, 5);
      expect(cartoon.where((s) => !s.working).length, 5);
      // Arabic dubbed separate from subtitled/original.
      expect(
        cartoon
            .where(
              (s) =>
                  s.working &&
                  s.language == 'ar' &&
                  s.mode == VideoAudioMode.dubbed,
            )
            .length,
        3,
      );
    });

    test('filters separate dubbed arabic / subtitled / original', () {
      expect(
        VideoFilter.dubbedArabic.accepts(
          language: 'ar',
          mode: VideoAudioMode.dubbed,
        ),
        isTrue,
      );
      expect(
        VideoFilter.dubbedArabic.accepts(
          language: 'ar',
          mode: VideoAudioMode.subtitled,
        ),
        isFalse,
      );
      expect(
        VideoFilter.subtitled.accepts(
          language: 'en',
          mode: VideoAudioMode.subtitled,
        ),
        isTrue,
      );
      expect(
        VideoFilter.original.accepts(
          language: 'en',
          mode: VideoAudioMode.original,
        ),
        isTrue,
      );
    });

    test('five partitions exist', () {
      expect(ContentType.values.length, 5);
      expect(ContentType.values, contains(ContentType.anime));
      expect(ContentType.values, contains(ContentType.cartoon));
    });
  });

  group('v1.9 parsers', () {
    test('archive search + episodes fixtures, smallest first', () {
      final source = videoSources.firstWhere((s) => s.id == 'archive-cartoon');
      final titles = parseArchiveVideoSearch({
        'response': {
          'docs': [
            {'identifier': 'popeye', 'title': 'Popeye', 'description': 'x'},
          ],
        },
      }, source);
      expect(titles.single.id, 'archive-cartoon:popeye');
      expect(titles.single.coverUrl, contains('services/img/popeye'));
      final episodes = parseArchiveEpisodes({
        'files': [
          {'name': 'big.mp4', 'size': '900000'},
          {'name': 'small_512kb.mp4', 'size': '100000'},
          {'name': 'subs.srt', 'size': '1000'},
          {'name': 'thumb.jpg', 'size': '10'},
        ],
      }, 'popeye');
      expect(episodes.length, 2);
      expect(episodes.first.title, contains('small'));
      expect(episodes.first.subtitleUrl, contains('subs.srt'));
    });

    test('HLS master variants for manual quality', () {
      const playlist = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
360/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720
720/index.m3u8
''';
      final variants = parseHlsVariants(
        playlist,
        Uri.parse('https://cdn.example.org/master.m3u8'),
      );
      expect(variants.map((v) => v.label), ['360p', '720p']);
      expect(variants.last.url, 'https://cdn.example.org/720/index.m3u8');
      expect(isHlsUrl('https://x/y.m3u8?token=1'), isTrue);
    });

    test('SRT/VTT external subtitles with offset', () {
      final cues = parseSubtitles('''
1
00:00:01,000 --> 00:00:03,000
مرحبًا <i>بالعالم</i>

00:00:04.000 --> 00:00:06.000
Second line
''');
      expect(cues.length, 2);
      expect(subtitleAt(cues, 2000), 'مرحبًا بالعالم');
      expect(subtitleAt(cues, 3500, offsetMs: 1000), 'Second line');
      expect(subtitleAt(cues, 9000), isNull);
    });
  });

  group('v1.9 store', () {
    test('partitioned save/continue/watched/prefs round-trip', () async {
      final dir = await Directory.systemTemp.createTemp('noun-v19');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final controller = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: const {},
      );
      final anime = sampleAnime();
      final cartoon = VideoTitle(
        id: 'archive-cartoon-ar:demo',
        title: 'كرتون مدبلج',
        kind: VideoKind.cartoon,
        language: 'ar',
        mode: VideoAudioMode.dubbed,
      );
      controller.setVideoSaved(anime, true);
      controller.setVideoSaved(cartoon, true);
      controller.saveVideoProgress(
        anime.id,
        episodeId: 'demo:1',
        positionMs: 60000,
        durationMs: 120000,
        episodeWatched: true,
      );
      controller.setVideoLibraryPrefs(
        (p) => p
          ..grid = false
          ..hideFinished = true
          ..sort = VideoLibrarySort.title,
      );
      controller.setVideoSourceHidden('anime3rb', true);
      expect(controller.savedVideos(VideoKind.anime).single.id, anime.id);
      expect(controller.savedVideos(VideoKind.cartoon).single.id, cartoon.id);
      expect(controller.continueWatching(VideoKind.anime).single.id, anime.id);
      expect(controller.continueWatching(VideoKind.cartoon), isEmpty);
      expect(
        controller.videoProgress[anime.id]!.watchedEpisodeIds,
        contains('demo:1'),
      );
      final restored = AppController(
        store: LocalStore(File('${dir.path}/store.json')),
        sources: const {},
      );
      restored.applyData(controller.exportData());
      expect(restored.savedVideos(VideoKind.anime).single.episodes.length, 2);
      expect(restored.videoLibraryPrefs.grid, isFalse);
      expect(restored.videoHiddenSources, contains('anime3rb'));
    });
  });

  testWidgets('ar dark: anime, cartoon, details, player screenshots', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2460);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('noun-v19-ui'),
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
    final anime = sampleAnime();
    controller.setVideoSaved(anime, true);
    final key = GlobalKey();

    Widget app(Widget home) => RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: buildTheme(dark: true),
        home: AppScope(
          controller: controller,
          downloads: DownloadManager(controller: controller, root: dir),
          bridge: ExtensionBridge(),
          child: Scaffold(body: home),
        ),
      ),
    );

    Future<void> capture(String name) async {
      await tester.pump();
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final out = Directory('build-evidence');
        await out.create(recursive: true);
        await File('${out.path}/$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
      });
    }

    await tester.pumpWidget(
      app(
        Column(
          children: [
            ContentTypeTabs(
              selected: ContentType.anime,
              onChanged: (_) {},
              counts: const {ContentType.anime: 1},
            ),
            Expanded(
              child: VideoSectionScreen(
                kind: VideoKind.anime,
                previewTitles: [anime],
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('مدبلج عربي'), findsWidgets);
    expect(find.text('المصادر الجاهزة'), findsWidgets);
    await capture('noun-anime-home-dark-ar');

    await tester.pumpWidget(
      app(
        VideoSectionScreen(
          kind: VideoKind.cartoon,
          previewTitles: [
            VideoTitle(
              id: 'archive-cartoon-ar:demo',
              title: 'كرتون مدبلج عربي',
              kind: VideoKind.cartoon,
              language: 'ar',
              mode: VideoAudioMode.dubbed,
              sourceLabel: 'Archive.org كرتون عربي',
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('كرتون'), findsWidgets);
    await capture('noun-cartoon-home-dark-ar');

    await tester.pumpWidget(app(VideoDetailsScreen(title: anime)));
    await tester.pump(const Duration(milliseconds: 500));
    // Description first on entry, Episodes second.
    expect(find.text('وصف العمل يظهر أولًا عند الدخول.'), findsWidgets);
    await capture('noun-anime-details-dark-ar');

    await tester.pumpWidget(
      app(VideoPlayerScreen(title: anime, episodeIndex: 0, previewMode: true)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('تخطي المقدمة'), findsWidgets);
    expect(find.text('الحلقة التالية'), findsWidgets);
    await capture('noun-video-player-dark-ar');
  });
}
