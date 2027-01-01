/// Audiobook / podcast models (v1.6.0). Pure Dart so parsers, store
/// persistence and player-state logic are unit-testable without any
/// platform channel.
library;

/// Where an [AudioBook] came from.
enum AudioSourceKind { archive, librivox, podcast, local }

extension AudioSourceKindX on AudioSourceKind {
  String get id => name;
  static AudioSourceKind fromId(String? id) => AudioSourceKind.values
      .firstWhere((k) => k.name == id, orElse: () => AudioSourceKind.archive);
}

/// Language filter for the audio catalogue: Arabic, English or all.
enum AudioLanguageFilter { ar, en, all }

extension AudioLanguageFilterX on AudioLanguageFilter {
  /// Archive.org language code, or null for "all".
  String? get archiveCode => switch (this) {
    AudioLanguageFilter.ar => 'ara',
    AudioLanguageFilter.en => 'eng',
    AudioLanguageFilter.all => null,
  };

  bool accepts(String bookLanguage) =>
      this == AudioLanguageFilter.all || bookLanguage == name;
}

/// Normalises archive.org / LibriVox language values to ar/en/other.
String normalizeAudioLanguage(Object? raw) {
  final v = '$raw'.trim().toLowerCase();
  if (v == 'ara' || v == 'ar' || v == 'arabic' || v.startsWith('arab')) {
    return 'ar';
  }
  if (v == 'eng' || v == 'en' || v == 'english') return 'en';
  return v.isEmpty || v == 'null' ? '' : v;
}

class AudioChapter {
  AudioChapter({
    required this.id,
    required this.title,
    required this.url,
    this.durationSeconds = 0,
    this.localPath = '',
    this.sizeBytes = 0,
  });

  /// Stable within its book (file name, section id, guid, local path).
  final String id;
  final String title;

  /// Stream URL, or a local file path for local/downloaded audio.
  final String url;
  final int durationSeconds;

  /// Downloaded copy on device (app documents); empty when streaming.
  String localPath;
  final int sizeBytes;

  bool get isLocalFile =>
      localPath.isNotEmpty ||
      (!url.startsWith('http://') && !url.startsWith('https://'));
  String get playablePath => localPath.isNotEmpty ? localPath : url;
  Duration get duration => Duration(seconds: durationSeconds);

  AudioChapter copyWith({String? localPath}) => AudioChapter(
    id: id,
    title: title,
    url: url,
    durationSeconds: durationSeconds,
    localPath: localPath ?? this.localPath,
    sizeBytes: sizeBytes,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'durationSeconds': durationSeconds,
    'localPath': localPath,
    'sizeBytes': sizeBytes,
  };

  factory AudioChapter.fromJson(Map<String, dynamic> json) => AudioChapter(
    id: '${json['id'] ?? ''}',
    title: '${json['title'] ?? ''}',
    url: '${json['url'] ?? ''}',
    durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
    localPath: '${json['localPath'] ?? ''}',
    sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
  );
}

class AudioBook {
  AudioBook({
    required this.id,
    required this.title,
    this.author = '',
    this.narrator = '',
    this.description = '',
    this.coverUrl = '',
    this.language = '',
    this.kind = AudioSourceKind.archive,
    this.sourceLabel = 'Archive.org',
    this.sourceUrl = '',
    this.chapters = const [],
    this.saved = false,
    this.dateAdded = 0,
  });

  /// Globally unique: `archive:<identifier>`, `librivox:<id>`,
  /// `podcast:<feed-hash>`, `local:<timestamp>`.
  final String id;
  String title;
  String author;
  String narrator;
  String description;
  String coverUrl;

  /// Normalised: 'ar', 'en' or '' (unknown/other).
  String language;
  final AudioSourceKind kind;
  String sourceLabel;

  /// Feed URL for podcasts, so a saved book can refetch episodes
  /// even after the feed row is removed. Empty for other kinds.
  String sourceUrl;
  List<AudioChapter> chapters;
  bool saved;
  int dateAdded;

  int get totalDurationSeconds =>
      chapters.fold(0, (sum, c) => sum + c.durationSeconds);

  /// Legacy multi-file local import aggregate ("ملفات محلية (39)"):
  /// an import bucket, not a real saved book; it must not pollute
  /// saved/continue lists.
  bool get isLocalAggregate =>
      kind == AudioSourceKind.local &&
      chapters.length > 1 &&
      (title.startsWith('ملفات محلية') || title.startsWith('Local files'));

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'narrator': narrator,
    'description': description,
    'coverUrl': coverUrl,
    'language': language,
    'kind': kind.id,
    'sourceLabel': sourceLabel,
    'sourceUrl': sourceUrl,
    'chapters': chapters.map((c) => c.toJson()).toList(),
    'saved': saved,
    'dateAdded': dateAdded,
  };

  factory AudioBook.fromJson(Map<String, dynamic> json) => AudioBook(
    id: '${json['id'] ?? ''}',
    title: '${json['title'] ?? ''}',
    author: '${json['author'] ?? ''}',
    narrator: '${json['narrator'] ?? ''}',
    description: '${json['description'] ?? ''}',
    coverUrl: '${json['coverUrl'] ?? ''}',
    language: '${json['language'] ?? ''}',
    kind: AudioSourceKindX.fromId('${json['kind'] ?? ''}'),
    sourceLabel: '${json['sourceLabel'] ?? ''}',
    sourceUrl: '${json['sourceUrl'] ?? ''}',
    chapters: [
      for (final c in (json['chapters'] as List? ?? const []))
        if (c is Map) AudioChapter.fromJson(Map<String, dynamic>.from(c)),
    ],
    saved: json['saved'] == true,
    dateAdded: (json['dateAdded'] as num?)?.toInt() ?? 0,
  );
}

/// Saved listening position for one book.
class AudioProgress {
  AudioProgress({
    required this.bookId,
    this.chapterIndex = 0,
    this.positionSeconds = 0,
    this.updatedAt = 0,
    this.finished = false,
  });

  final String bookId;
  int chapterIndex;
  int positionSeconds;
  int updatedAt;
  bool finished;

  Map<String, dynamic> toJson() => {
    'bookId': bookId,
    'chapterIndex': chapterIndex,
    'positionSeconds': positionSeconds,
    'updatedAt': updatedAt,
    'finished': finished,
  };

  factory AudioProgress.fromJson(Map<String, dynamic> json) => AudioProgress(
    bookId: '${json['bookId'] ?? ''}',
    chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
    positionSeconds: (json['positionSeconds'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    finished: json['finished'] == true,
  );
}

/// A user-added RSS podcast feed.
class PodcastFeed {
  PodcastFeed({required this.url, this.title = '', this.coverUrl = ''});

  final String url;
  String title;
  String coverUrl;

  Map<String, dynamic> toJson() => {
    'url': url,
    'title': title,
    'coverUrl': coverUrl,
  };

  factory PodcastFeed.fromJson(Map<String, dynamic> json) => PodcastFeed(
    url: '${json['url'] ?? ''}',
    title: '${json['title'] ?? ''}',
    coverUrl: '${json['coverUrl'] ?? ''}',
  );
}

// ---------------------------------------------------------------------------
// Pure player-state logic (unit-tested)
// ---------------------------------------------------------------------------

/// Playback speeds offered in the player (0.5×–2×).
const List<double> kAudioSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

/// Sleep-timer choices in minutes; 0 = off.
const List<int> kSleepTimerMinutes = [0, 5, 10, 15, 30, 45, 60];

Duration clampSeek(Duration target, Duration duration) {
  if (target < Duration.zero) return Duration.zero;
  if (duration > Duration.zero && target > duration) return duration;
  return target;
}

/// Index after [index] in a queue of [length], or null at the end
/// (no wrap-around: a book ends, it does not loop).
int? nextChapterIndex(int index, int length) =>
    index + 1 < length ? index + 1 : null;

int? previousChapterIndex(int index, int length) =>
    index - 1 >= 0 && length > 0 ? index - 1 : null;

/// Overall book progress 0..1 from chapter durations. Chapters with
/// unknown duration count as the average of the known ones (or 1s when
/// none are known) so the percentage still moves sensibly.
double audioProgressFraction(
  List<AudioChapter> chapters,
  int chapterIndex,
  Duration position,
) {
  if (chapters.isEmpty) return 0;
  final known = chapters
      .map((c) => c.durationSeconds)
      .where((d) => d > 0)
      .toList();
  final fallback = known.isEmpty
      ? 1
      : (known.fold(0, (a, b) => a + b) / known.length).round();
  int dur(AudioChapter c) =>
      c.durationSeconds > 0 ? c.durationSeconds : fallback;
  final total = chapters.fold(0, (sum, c) => sum + dur(c));
  if (total <= 0) return 0;
  final idx = chapterIndex.clamp(0, chapters.length - 1);
  var done = 0;
  for (var i = 0; i < idx; i++) {
    done += dur(chapters[i]);
  }
  done += position.inSeconds.clamp(0, dur(chapters[idx]));
  return (done / total).clamp(0.0, 1.0);
}

/// `1:02:03` / `12:34` clock label.
String formatAudioClock(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

/// Human duration for chapter rows: `1h 5m`, `12m`, `40s`.
String formatAudioDuration(int seconds, {required bool ar}) {
  if (seconds <= 0) return '';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  if (h > 0) return ar ? '$h س $m د' : '${h}h ${m}m';
  if (m > 0) return ar ? '$m دقيقة' : '$m min';
  return ar ? '$seconds ثانية' : '$seconds sec';
}

/// Parses `1234`, `12:34`, `1:02:03`, `12.5` duration values from
/// archive.org (`length`), LibriVox (`playtime`) and RSS
/// (`itunes:duration`) into whole seconds.
int parseAudioDurationSeconds(Object? raw) {
  if (raw == null) return 0;
  if (raw is num) return raw.round();
  final v = '$raw'.trim();
  if (v.isEmpty) return 0;
  if (v.contains(':')) {
    var total = 0.0;
    for (final part in v.split(':')) {
      final n = double.tryParse(part.trim());
      if (n == null) return 0;
      total = total * 60 + n;
    }
    return total.round();
  }
  return double.tryParse(v)?.round() ?? 0;
}
