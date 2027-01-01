/// Anime + Cartoon models (v1.9.0). Pure Dart: filters, HLS variant
/// and subtitle parsing are unit-testable without platform channels.
library;

enum VideoKind { anime, cartoon }

extension VideoKindX on VideoKind {
  static VideoKind fromId(String? id) => VideoKind.values.firstWhere(
    (k) => k.name == id,
    orElse: () => VideoKind.anime,
  );
}

/// Ahmed's separation: Arabic dubbed alone, subtitled alone, original.
enum VideoAudioMode { dubbed, subtitled, original }

extension VideoAudioModeX on VideoAudioMode {
  static VideoAudioMode fromId(String? id) => VideoAudioMode.values.firstWhere(
    (m) => m.name == id,
    orElse: () => VideoAudioMode.original,
  );
}

enum VideoFilter { all, dubbedArabic, subtitled, original, arabic, english }

extension VideoFilterX on VideoFilter {
  bool accepts({required String language, required VideoAudioMode mode}) =>
      switch (this) {
        VideoFilter.all => true,
        VideoFilter.dubbedArabic =>
          language == 'ar' && mode == VideoAudioMode.dubbed,
        VideoFilter.subtitled => mode == VideoAudioMode.subtitled,
        VideoFilter.original => mode == VideoAudioMode.original,
        VideoFilter.arabic => language == 'ar',
        VideoFilter.english => language == 'en',
      };
}

/// One bundled-ready source. [working] is the dated live-health verdict:
/// only sources proven playable/catalogued from the build environment
/// ship visible; the rest are hidden but restorable (Ahmed can try them
/// on his network), exactly like dead manga sources.
class VideoSourceDef {
  const VideoSourceDef({
    required this.id,
    required this.name,
    required this.kind,
    required this.language,
    required this.mode,
    required this.working,
    this.homeUrl = '',
    this.noteAr = '',
    this.noteEn = '',
  });
  final String id;
  final String name;
  final VideoKind kind;
  final String language; // ar | en | all
  final VideoAudioMode mode;
  final bool working;
  final String homeUrl;
  final String noteAr;
  final String noteEn;
  bool get isArchive => id.startsWith('archive-');
  bool get isLocal => id.startsWith('local-');
  bool get isExternal => id.startsWith('youtube-');
}

/// Bundled registry, health-tested 2027-01-01 (docs/anime-cartoon-proof.md).
/// Pornographic/torrent/paid-DRM sources excluded outright.
const List<VideoSourceDef> videoSources = [
  // --- Anime, proven working ---
  VideoSourceDef(
    id: 'archive-anime',
    name: 'Archive.org Anime',
    kind: VideoKind.anime,
    language: 'en',
    mode: VideoAudioMode.original,
    working: true,
  ),
  VideoSourceDef(
    id: 'local-anime',
    name: 'Local files',
    kind: VideoKind.anime,
    language: 'all',
    mode: VideoAudioMode.original,
    working: true,
  ),
  // --- Cartoon, proven working ---
  VideoSourceDef(
    id: 'archive-cartoon',
    name: 'Archive.org Classic Cartoons',
    kind: VideoKind.cartoon,
    language: 'en',
    mode: VideoAudioMode.original,
    working: true,
  ),
  VideoSourceDef(
    id: 'archive-cartoon-ar',
    name: 'Archive.org كرتون عربي',
    kind: VideoKind.cartoon,
    language: 'ar',
    mode: VideoAudioMode.dubbed,
    working: true,
  ),
  VideoSourceDef(
    id: 'local-cartoon',
    name: 'Local files',
    kind: VideoKind.cartoon,
    language: 'all',
    mode: VideoAudioMode.original,
    working: true,
  ),
  VideoSourceDef(
    id: 'youtube-spacetoon',
    name: 'Spacetoon (YouTube رسمي)',
    kind: VideoKind.cartoon,
    language: 'ar',
    mode: VideoAudioMode.dubbed,
    working: true,
    homeUrl: 'https://www.youtube.com/results?search_query=spacetoon',
  ),
  VideoSourceDef(
    id: 'youtube-nick-arabia',
    name: 'Nickelodeon Arabia (YouTube رسمي)',
    kind: VideoKind.cartoon,
    language: 'ar',
    mode: VideoAudioMode.dubbed,
    working: true,
    homeUrl: 'https://www.youtube.com/results?search_query=nickelodeon+arabia',
  ),
  // --- Researched, not proven playable here: hidden, restorable ---
  VideoSourceDef(
    id: 'anime3rb',
    name: 'Anime3rb',
    kind: VideoKind.anime,
    language: 'ar',
    mode: VideoAudioMode.subtitled,
    working: false,
    homeUrl: 'https://anime3rb.com/',
    noteAr: 'محجوب في بيئة البناء (403)، جرّبه على شبكتك',
    noteEn: 'Blocked in build environment (403); try on your network',
  ),
  VideoSourceDef(
    id: 'animeslayer',
    name: 'AnimeSlayer',
    kind: VideoKind.anime,
    language: 'ar',
    mode: VideoAudioMode.subtitled,
    working: false,
    homeUrl: 'https://animeslayers.org/',
    noteAr: 'الموقع يرد، استخراج البث غير مثبت بعد',
    noteEn: 'Site responds; stream extraction not proven yet',
  ),
  VideoSourceDef(
    id: 'stardima',
    name: 'StarDima',
    kind: VideoKind.anime,
    language: 'ar',
    mode: VideoAudioMode.dubbed,
    working: false,
    homeUrl: 'https://www.stardima.com/',
    noteAr: 'لا يرد في بيئة البناء، جرّبه على شبكتك',
    noteEn: 'Unreachable in build environment; try on your network',
  ),
  VideoSourceDef(
    id: 'stardima-kids',
    name: 'StarDima Kids',
    kind: VideoKind.cartoon,
    language: 'ar',
    mode: VideoAudioMode.dubbed,
    working: false,
    homeUrl: 'https://www.stardima.com/',
    noteAr: 'لا يرد في بيئة البناء، جرّبه على شبكتك',
    noteEn: 'Unreachable in build environment; try on your network',
  ),
  VideoSourceDef(
    id: 'wco',
    name: 'WCO (WatchCartoonOnline)',
    kind: VideoKind.cartoon,
    language: 'en',
    mode: VideoAudioMode.dubbed,
    working: false,
    noteAr: 'يحتاج مضيف إضافات Aniyomi، غير مثبت بعد',
    noteEn: 'Needs the Aniyomi extension host; not proven yet',
  ),
  VideoSourceDef(
    id: 'carateen',
    name: 'Carateen',
    kind: VideoKind.cartoon,
    language: 'ar',
    mode: VideoAudioMode.dubbed,
    working: false,
    noteAr: 'مصدر Cloudstream، يحتاج مضيفه أو محللًا مباشرًا',
    noteEn: 'Cloudstream source; needs its host or a direct parser',
  ),
  VideoSourceDef(
    id: 'dimatoon',
    name: 'DimaToon',
    kind: VideoKind.cartoon,
    language: 'ar',
    mode: VideoAudioMode.dubbed,
    working: false,
    noteAr: 'مصدر Cloudstream، يحتاج مضيفه أو محللًا مباشرًا',
    noteEn: 'Cloudstream source; needs its host or a direct parser',
  ),
  VideoSourceDef(
    id: 'cartoony',
    name: 'Cartoony',
    kind: VideoKind.cartoon,
    language: 'ar',
    mode: VideoAudioMode.dubbed,
    working: false,
    noteAr: 'غير مثبت بعد',
    noteEn: 'Not proven yet',
  ),
];

List<VideoSourceDef> videoSourcesFor(VideoKind kind) =>
    videoSources.where((s) => s.kind == kind).toList();

class VideoEpisode {
  VideoEpisode({
    required this.id,
    required this.title,
    this.streamUrl = '',
    this.localPath = '',
    this.subtitleUrl = '',
    this.number = 0,
  });
  final String id;
  String title;
  String streamUrl;
  String localPath;
  String subtitleUrl;
  double number;
  bool get isDownloaded => localPath.isNotEmpty;
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'streamUrl': streamUrl,
    'localPath': localPath,
    'subtitleUrl': subtitleUrl,
    'number': number,
  };
  factory VideoEpisode.fromJson(Map<String, dynamic> j) => VideoEpisode(
    id: '${j['id'] ?? ''}',
    title: '${j['title'] ?? ''}',
    streamUrl: '${j['streamUrl'] ?? ''}',
    localPath: '${j['localPath'] ?? ''}',
    subtitleUrl: '${j['subtitleUrl'] ?? ''}',
    number: (j['number'] as num?)?.toDouble() ?? 0,
  );
}

class VideoTitle {
  VideoTitle({
    required this.id,
    required this.title,
    required this.kind,
    this.description = '',
    this.coverUrl = '',
    this.language = '',
    this.mode = VideoAudioMode.original,
    this.sourceId = '',
    this.sourceLabel = '',
    this.saved = false,
    this.dateAdded = 0,
    List<VideoEpisode>? episodes,
  }) : episodes = episodes ?? [];
  final String id;
  String title;
  VideoKind kind;
  String description;
  String coverUrl;
  String language;
  VideoAudioMode mode;
  String sourceId;
  String sourceLabel;
  bool saved;
  int dateAdded;
  List<VideoEpisode> episodes;
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'kind': kind.name,
    'description': description,
    'coverUrl': coverUrl,
    'language': language,
    'mode': mode.name,
    'sourceId': sourceId,
    'sourceLabel': sourceLabel,
    'saved': saved,
    'dateAdded': dateAdded,
    'episodes': episodes.map((e) => e.toJson()).toList(),
  };
  factory VideoTitle.fromJson(Map<String, dynamic> j) => VideoTitle(
    id: '${j['id'] ?? ''}',
    title: '${j['title'] ?? ''}',
    kind: VideoKindX.fromId(j['kind'] as String?),
    description: '${j['description'] ?? ''}',
    coverUrl: '${j['coverUrl'] ?? ''}',
    language: '${j['language'] ?? ''}',
    mode: VideoAudioModeX.fromId(j['mode'] as String?),
    sourceId: '${j['sourceId'] ?? ''}',
    sourceLabel: '${j['sourceLabel'] ?? ''}',
    saved: j['saved'] == true,
    dateAdded: (j['dateAdded'] as num?)?.toInt() ?? 0,
    episodes: [
      for (final e in (j['episodes'] as List? ?? const []))
        if (e is Map) VideoEpisode.fromJson(Map<String, dynamic>.from(e)),
    ],
  );
}

/// Resume position + watched episodes for one title.
class VideoProgress {
  VideoProgress({
    required this.titleId,
    this.episodeId = '',
    this.positionMs = 0,
    this.durationMs = 0,
    this.finished = false,
    this.updatedAt = 0,
    List<String>? watchedEpisodeIds,
  }) : watchedEpisodeIds = watchedEpisodeIds ?? [];
  final String titleId;
  String episodeId;
  int positionMs;
  int durationMs;
  bool finished;
  int updatedAt;
  List<String> watchedEpisodeIds;
  double get fraction =>
      durationMs <= 0 ? 0 : (positionMs / durationMs).clamp(0.0, 1.0);
  Map<String, dynamic> toJson() => {
    'titleId': titleId,
    'episodeId': episodeId,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'finished': finished,
    'updatedAt': updatedAt,
    'watchedEpisodeIds': watchedEpisodeIds,
  };
  factory VideoProgress.fromJson(Map<String, dynamic> j) => VideoProgress(
    titleId: '${j['titleId'] ?? ''}',
    episodeId: '${j['episodeId'] ?? ''}',
    positionMs: (j['positionMs'] as num?)?.toInt() ?? 0,
    durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
    finished: j['finished'] == true,
    updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
    watchedEpisodeIds: [
      for (final w in (j['watchedEpisodeIds'] as List? ?? const [])) '$w',
    ],
  );
}

enum VideoLibrarySort { recent, title, dateAdded }

/// Customizable video library (Ahmed: simple default, customizable).
class VideoLibraryPrefs {
  VideoLibraryPrefs({
    this.sort = VideoLibrarySort.recent,
    this.grid = true,
    this.hideFinished = false,
  });
  VideoLibrarySort sort;
  bool grid;
  bool hideFinished;
  Map<String, dynamic> toJson() => {
    'sort': sort.name,
    'grid': grid,
    'hideFinished': hideFinished,
  };
  factory VideoLibraryPrefs.fromJson(Map<String, dynamic> j) =>
      VideoLibraryPrefs(
        sort: VideoLibrarySort.values.firstWhere(
          (s) => s.name == j['sort'],
          orElse: () => VideoLibrarySort.recent,
        ),
        grid: j['grid'] != false,
        hideFinished: j['hideFinished'] == true,
      );
}

class SubtitleCue {
  const SubtitleCue(this.startMs, this.endMs, this.text);
  final int startMs;
  final int endMs;
  final String text;
  bool activeAt(int positionMs, {int offsetMs = 0}) {
    final p = positionMs + offsetMs;
    return p >= startMs && p <= endMs;
  }
}

int? _cueTimeMs(String raw) {
  final m = RegExp(r'(\d+):(\d{2}):(\d{2})[.,](\d{1,3})')
      .firstMatch(raw.trim());
  if (m == null) return null;
  return ((int.parse(m[1]!) * 60 + int.parse(m[2]!)) * 60 + int.parse(m[3]!)) *
          1000 +
      int.parse(m[4]!.padRight(3, '0'));
}

/// Parse external SRT/VTT subtitle files (embedded tracks come from
/// the stream itself; external files overlay with font size/offset).
List<SubtitleCue> parseSubtitles(String text) {
  final cues = <SubtitleCue>[];
  for (final block in text.replaceAll('\r\n', '\n').split('\n\n')) {
    final lines = block.trim().split('\n');
    final timing = lines.where((l) => l.contains('-->')).firstOrNull;
    if (timing == null) continue;
    final parts = timing.split('-->');
    final start = _cueTimeMs(parts[0]);
    final end = parts.length > 1 ? _cueTimeMs(parts[1]) : null;
    if (start == null || end == null) continue;
    final body = lines
        .skipWhile((l) => !l.contains('-->'))
        .skip(1)
        .join('\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .trim();
    if (body.isNotEmpty) cues.add(SubtitleCue(start, end, body));
  }
  cues.sort((a, b) => a.startMs.compareTo(b.startMs));
  return cues;
}

String? subtitleAt(List<SubtitleCue> cues, int positionMs, {int offsetMs = 0}) {
  for (final cue in cues) {
    if (cue.activeAt(positionMs, offsetMs: offsetMs)) return cue.text;
    if (cue.startMs > positionMs + offsetMs) break;
  }
  return null;
}

class HlsVariant {
  const HlsVariant(this.label, this.url, this.bandwidth);
  final String label;
  final String url;
  final int bandwidth;
}

/// Parse an HLS master playlist into manual-quality variants. Auto
/// quality is the master URL itself (ExoPlayer adaptive switching);
/// manual picks one variant URL at the same position.
List<HlsVariant> parseHlsVariants(String playlist, Uri base) {
  final variants = <HlsVariant>[];
  final lines = playlist.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
    final bw =
        int.tryParse(
          RegExp(r'BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '',
        ) ??
        0;
    final res = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(line)?.group(1);
    for (var j = i + 1; j < lines.length; j++) {
      final uri = lines[j].trim();
      if (uri.isEmpty || uri.startsWith('#')) continue;
      variants.add(
        HlsVariant(
          res != null ? '${res}p' : '${(bw / 1000).round()} kbps',
          base.resolve(uri).toString(),
          bw,
        ),
      );
      break;
    }
  }
  variants.sort((a, b) => a.bandwidth.compareTo(b.bandwidth));
  return variants;
}

bool isHlsUrl(String url) => url.toLowerCase().contains('.m3u8');
