/// Novel / ebook models (v1.7.0). Pure Dart so parsers, store
/// persistence and reader-settings logic are unit-testable without
/// any platform channel.
library;

enum NovelSourceKind { gutenberg, safahat, archive, local, lnreader }

extension NovelSourceKindX on NovelSourceKind {
  String get id => name;
  static NovelSourceKind fromId(String? id) => NovelSourceKind.values
      .firstWhere((k) => k.name == id, orElse: () => NovelSourceKind.archive);
}

/// Language filter for the novels catalogue: Arabic, English or all.
enum NovelLanguageFilter { ar, en, all }

extension NovelLanguageFilterX on NovelLanguageFilter {
  bool accepts(String bookLanguage) =>
      this == NovelLanguageFilter.all || bookLanguage == name;
}

class NovelBook {
  NovelBook({
    required this.id,
    required this.title,
    this.author = '',
    this.description = '',
    this.coverUrl = '',
    this.language = '',
    this.kind = NovelSourceKind.gutenberg,
    this.sourceLabel = 'Project Gutenberg',
    this.epubUrl = '',
    this.textUrl = '',
    this.localPath = '',
    this.saved = false,
    this.dateAdded = 0,
    this.chapterCount = 0,
    this.pluginId = '',
    this.pluginPath = '',
  });

  /// Globally unique: `gutenberg:<id>`, `safahat:<id>`,
  /// `archive:<identifier>`, `local:<timestamp>`.
  final String id;
  String title;
  String author;
  String description;
  String coverUrl;
  String language;
  NovelSourceKind kind;
  String sourceLabel;

  /// Remote EPUB / plain-text URLs (empty for local books).
  String epubUrl;
  String textUrl;

  /// Downloaded/imported copy on device; empty when not downloaded.
  String localPath;
  bool saved;
  int dateAdded;

  /// Known chapter count after parsing; 0 = unknown yet.
  int chapterCount;

  /// LNReader plugin identity (kind == lnreader).
  String pluginId;
  String pluginPath;

  bool get isDownloaded => localPath.isNotEmpty;
  bool get isRtl => language == 'ar';

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'description': description,
    'coverUrl': coverUrl,
    'language': language,
    'kind': kind.id,
    'sourceLabel': sourceLabel,
    'epubUrl': epubUrl,
    'textUrl': textUrl,
    'localPath': localPath,
    'saved': saved,
    'dateAdded': dateAdded,
    'chapterCount': chapterCount,
    'pluginId': pluginId,
    'pluginPath': pluginPath,
  };

  factory NovelBook.fromJson(Map<String, dynamic> json) => NovelBook(
    id: '${json['id'] ?? ''}',
    title: '${json['title'] ?? ''}',
    author: '${json['author'] ?? ''}',
    description: '${json['description'] ?? ''}',
    coverUrl: '${json['coverUrl'] ?? ''}',
    language: '${json['language'] ?? ''}',
    kind: NovelSourceKindX.fromId(json['kind'] as String?),
    sourceLabel: '${json['sourceLabel'] ?? ''}',
    epubUrl: '${json['epubUrl'] ?? ''}',
    textUrl: '${json['textUrl'] ?? ''}',
    localPath: '${json['localPath'] ?? ''}',
    saved: json['saved'] == true,
    dateAdded: (json['dateAdded'] as num?)?.toInt() ?? 0,
    chapterCount: (json['chapterCount'] as num?)?.toInt() ?? 0,
    pluginId: '${json['pluginId'] ?? ''}',
    pluginPath: '${json['pluginPath'] ?? ''}',
  );
}

/// One parsed chapter: title + plain-text paragraphs.
class NovelChapter {
  NovelChapter({required this.title, required this.paragraphs});
  final String title;
  final List<String> paragraphs;
  int get charCount => paragraphs.fold(0, (a, p) => a + p.length);
}

/// Saved reading position + bookmarks for one novel.
class NovelProgress {
  NovelProgress({
    required this.bookId,
    this.chapterIndex = 0,
    this.paragraphIndex = 0,
    this.finished = false,
    this.updatedAt = 0,
    List<String>? bookmarks,
  }) : bookmarks = bookmarks ?? [];

  final String bookId;
  int chapterIndex;
  int paragraphIndex;
  bool finished;
  int updatedAt;

  /// Bookmarks as `<chapterIndex>:<paragraphIndex>`.
  List<String> bookmarks;

  double fraction(int chapterCount) {
    if (finished) return 1;
    if (chapterCount <= 0) return 0;
    return (chapterIndex / chapterCount).clamp(0.0, 1.0);
  }

  Map<String, dynamic> toJson() => {
    'bookId': bookId,
    'chapterIndex': chapterIndex,
    'paragraphIndex': paragraphIndex,
    'finished': finished,
    'updatedAt': updatedAt,
    'bookmarks': bookmarks,
  };

  factory NovelProgress.fromJson(Map<String, dynamic> json) => NovelProgress(
    bookId: '${json['bookId'] ?? ''}',
    chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
    paragraphIndex: (json['paragraphIndex'] as num?)?.toInt() ?? 0,
    finished: json['finished'] == true,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    bookmarks: [for (final b in (json['bookmarks'] as List? ?? const [])) '$b'],
  );
}

enum NovelReaderTheme { bwDark, bwLight, sepia, gray }

extension NovelReaderThemeX on NovelReaderTheme {
  static NovelReaderTheme fromId(String? id) => NovelReaderTheme.values
      .firstWhere((t) => t.name == id, orElse: () => NovelReaderTheme.bwDark);
}

/// Persisted novel-reader typography settings.
class NovelReaderSettings {
  NovelReaderSettings({
    this.fontSize = 18,
    this.fontFamily = 'naskh',
    this.lineSpacing = 1.7,
    this.margin = 22,
    this.theme = NovelReaderTheme.bwDark,
  });

  double fontSize;

  /// 'naskh' | 'kufi' | 'system'
  String fontFamily;
  double lineSpacing;
  double margin;
  NovelReaderTheme theme;

  String? get flutterFontFamily => switch (fontFamily) {
    'naskh' => 'NotoNaskhArabic',
    'kufi' => 'NotoKufiArabic',
    _ => null,
  };

  NovelReaderSettings copyWith({
    double? fontSize,
    String? fontFamily,
    double? lineSpacing,
    double? margin,
    NovelReaderTheme? theme,
  }) => NovelReaderSettings(
    fontSize: (fontSize ?? this.fontSize).clamp(13, 30),
    fontFamily: fontFamily ?? this.fontFamily,
    lineSpacing: (lineSpacing ?? this.lineSpacing).clamp(1.2, 2.4),
    margin: (margin ?? this.margin).clamp(8, 48),
    theme: theme ?? this.theme,
  );

  Map<String, dynamic> toJson() => {
    'fontSize': fontSize,
    'fontFamily': fontFamily,
    'lineSpacing': lineSpacing,
    'margin': margin,
    'theme': theme.name,
  };

  factory NovelReaderSettings.fromJson(Map<String, dynamic> json) =>
      NovelReaderSettings(
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 18,
        fontFamily: '${json['fontFamily'] ?? 'naskh'}',
        lineSpacing: (json['lineSpacing'] as num?)?.toDouble() ?? 1.7,
        margin: (json['margin'] as num?)?.toDouble() ?? 22,
        theme: NovelReaderThemeX.fromId(json['theme'] as String?),
      );
}
