/// Anime/Cartoon catalogue (v1.9.0): Archive.org direct API built-in
/// sources, proven live 2027-01-01 (docs/anime-cartoon-proof.md).
/// Episodes = playable video files in the item; subtitle files in the
/// same item become external subtitles. Local files import in UI.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/video_models.dart';

const _ua = {'User-Agent': 'nounManga/1.9 (Android)'};

String archiveVideoQuery(VideoSourceDef source, String query) {
  final base = switch (source.id) {
    'archive-cartoon' => 'collection:classic_cartoons AND mediatype:movies',
    'archive-cartoon-ar' =>
      'collection:animationandcartoons AND mediatype:movies AND language:ara',
    _ =>
      'collection:animationandcartoons AND mediatype:movies AND subject:anime',
  };
  final q = query.trim();
  return q.isEmpty ? base : '($base) AND title:(${q.replaceAll('"', '')})';
}

List<VideoTitle> parseArchiveVideoSearch(
  Map<String, dynamic> json,
  VideoSourceDef source,
) {
  final docs = (json['response'] as Map?)?['docs'] as List? ?? const [];
  return [
    for (final raw in docs)
      if (raw is Map && '${raw['identifier'] ?? ''}'.isNotEmpty)
        VideoTitle(
          id: '${source.id}:${raw['identifier']}',
          title: '${raw['title'] ?? raw['identifier']}',
          kind: source.kind,
          description: '${raw['description'] ?? ''}',
          coverUrl: 'https://archive.org/services/img/${raw['identifier']}',
          language: source.language == 'all' ? 'en' : source.language,
          mode: source.mode,
          sourceId: source.id,
          sourceLabel: source.name,
        ),
  ];
}

/// Episodes from Archive metadata: mp4/m3u8 files (prefer smaller
/// derivatives first for Ahmed's limited internet), srt/vtt attached.
List<VideoEpisode> parseArchiveEpisodes(
  Map<String, dynamic> metadata,
  String identifier,
) {
  final files = metadata['files'] as List? ?? const [];
  String? subtitle;
  final videos = <(String, int)>[];
  for (final raw in files) {
    if (raw is! Map) continue;
    final name = '${raw['name'] ?? ''}';
    final lower = name.toLowerCase();
    final size = int.tryParse('${raw['size'] ?? ''}') ?? 0;
    if (lower.endsWith('.srt') || lower.endsWith('.vtt')) {
      subtitle ??=
          'https://archive.org/download/$identifier/${Uri.encodeComponent(name)}';
    }
    if (lower.endsWith('.mp4') || lower.endsWith('.m3u8')) {
      videos.add((name, size));
    }
  }
  videos.sort((a, b) => a.$2.compareTo(b.$2));
  return [
    for (var i = 0; i < videos.length; i++)
      VideoEpisode(
        id: '$identifier:${videos[i].$1}',
        title: videos[i].$1.replaceAll(RegExp(r'\.(mp4|m3u8)$'), ''),
        streamUrl:
            'https://archive.org/download/$identifier/${Uri.encodeComponent(videos[i].$1)}',
        subtitleUrl: subtitle ?? '',
        number: i + 1,
      ),
  ];
}

class VideoCatalog {
  VideoCatalog({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  Future<List<VideoTitle>> search(
    VideoSourceDef source,
    String query, {
    int rows = 30,
  }) async {
    final uri = Uri.https('archive.org', '/advancedsearch.php', {
      'q': archiveVideoQuery(source, query),
      'fl[]': ['identifier', 'title', 'description'],
      'rows': '$rows',
      'output': 'json',
    });
    final res = await _client
        .get(uri, headers: _ua)
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw StateError('Archive.org HTTP ${res.statusCode}');
    }
    return parseArchiveVideoSearch(
      jsonDecode(res.body) as Map<String, dynamic>,
      source,
    );
  }

  Future<List<VideoEpisode>> episodes(VideoTitle title) async {
    final identifier = title.id.split(':').skip(1).join(':');
    final res = await _client
        .get(Uri.https('archive.org', '/metadata/$identifier'), headers: _ua)
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw StateError('Archive.org HTTP ${res.statusCode}');
    }
    return parseArchiveEpisodes(
      jsonDecode(res.body) as Map<String, dynamic>,
      identifier,
    );
  }
}
