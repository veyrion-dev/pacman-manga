/// Domain models for noun Manga: original Dart models for manga,
/// chapter, category, history, downloads and extension repositories.
library;

enum MangaStatus { unknown, ongoing, completed, hiatus, cancelled }

MangaStatus mangaStatusFromName(String? name) => MangaStatus.values.firstWhere(
  (s) => s.name == name,
  orElse: () => MangaStatus.unknown,
);

class MangaItem {
  MangaItem({
    required this.sourceId,
    required this.sourceMangaId,
    required this.title,
    this.author = '',
    this.artist = '',
    this.description = '',
    this.genres = const [],
    this.status = MangaStatus.unknown,
    this.coverUrl = '',
    this.coverPath = '',
    this.url = '',
    this.inLibrary = false,
    this.categoryIds = const [],
    this.dateAdded = 0,
    this.lastUpdateCheck = 0,
    this.initialized = false,
  });

  final String sourceId;
  final String sourceMangaId;
  String title;
  String author;
  String artist;
  String description;
  List<String> genres;
  MangaStatus status;
  String coverUrl;

  /// Local cover file (local source imports).
  String coverPath;
  String url;
  bool inLibrary;
  List<String> categoryIds;
  int dateAdded;
  int lastUpdateCheck;
  bool initialized;

  String get id => '$sourceId:$sourceMangaId';

  MangaItem copy() => MangaItem.fromJson(toJson());

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'sourceMangaId': sourceMangaId,
    'title': title,
    'author': author,
    'artist': artist,
    'description': description,
    'genres': genres,
    'status': status.name,
    'coverUrl': coverUrl,
    'coverPath': coverPath,
    'url': url,
    'inLibrary': inLibrary,
    'categoryIds': categoryIds,
    'dateAdded': dateAdded,
    'lastUpdateCheck': lastUpdateCheck,
    'initialized': initialized,
  };

  factory MangaItem.fromJson(Map<String, dynamic> j) => MangaItem(
    sourceId: j['sourceId'] as String? ?? '',
    sourceMangaId: j['sourceMangaId'] as String? ?? '',
    title: j['title'] as String? ?? '',
    author: j['author'] as String? ?? '',
    artist: j['artist'] as String? ?? '',
    description: j['description'] as String? ?? '',
    genres: ((j['genres'] as List?) ?? const []).map((e) => '$e').toList(),
    status: mangaStatusFromName(j['status'] as String?),
    coverUrl: j['coverUrl'] as String? ?? '',
    coverPath: j['coverPath'] as String? ?? '',
    url: j['url'] as String? ?? '',
    inLibrary: j['inLibrary'] as bool? ?? false,
    categoryIds: ((j['categoryIds'] as List?) ?? const [])
        .map((e) => '$e')
        .toList(),
    dateAdded: (j['dateAdded'] as num?)?.toInt() ?? 0,
    lastUpdateCheck: (j['lastUpdateCheck'] as num?)?.toInt() ?? 0,
    initialized: j['initialized'] as bool? ?? false,
  );

  /// Merge fresh source details into the stored copy, keeping user state.
  void mergeDetails(MangaItem fresh) {
    title = fresh.title.isNotEmpty ? fresh.title : title;
    author = fresh.author.isNotEmpty ? fresh.author : author;
    artist = fresh.artist.isNotEmpty ? fresh.artist : artist;
    description = fresh.description.isNotEmpty
        ? fresh.description
        : description;
    if (fresh.genres.isNotEmpty) genres = fresh.genres;
    if (fresh.status != MangaStatus.unknown) status = fresh.status;
    coverUrl = fresh.coverUrl.isNotEmpty ? fresh.coverUrl : coverUrl;
    coverPath = fresh.coverPath.isNotEmpty ? fresh.coverPath : coverPath;
    url = fresh.url.isNotEmpty ? fresh.url : url;
    initialized = true;
  }
}

class ChapterItem {
  ChapterItem({
    required this.mangaId,
    required this.sourceChapterId,
    required this.name,
    this.number = -1,
    this.scanlator = '',
    this.language = '',
    this.dateUpload = 0,
    this.read = false,
    this.bookmark = false,
    this.lastPageRead = 0,
    this.pagesCount = 0,
    this.downloaded = false,
    this.url = '',
  });

  final String mangaId;
  final String sourceChapterId;
  String name;
  double number;
  String scanlator;
  String language;
  int dateUpload;
  bool read;
  bool bookmark;
  int lastPageRead;
  int pagesCount;
  bool downloaded;
  String url;

  String get id => '$mangaId|$sourceChapterId';

  Map<String, dynamic> toJson() => {
    'mangaId': mangaId,
    'sourceChapterId': sourceChapterId,
    'name': name,
    'number': number,
    'scanlator': scanlator,
    'language': language,
    'dateUpload': dateUpload,
    'read': read,
    'bookmark': bookmark,
    'lastPageRead': lastPageRead,
    'pagesCount': pagesCount,
    'downloaded': downloaded,
    'url': url,
  };

  factory ChapterItem.fromJson(Map<String, dynamic> j) => ChapterItem(
    mangaId: j['mangaId'] as String? ?? '',
    sourceChapterId: j['sourceChapterId'] as String? ?? '',
    name: j['name'] as String? ?? '',
    number: (j['number'] as num?)?.toDouble() ?? -1,
    scanlator: j['scanlator'] as String? ?? '',
    language: j['language'] as String? ?? '',
    dateUpload: (j['dateUpload'] as num?)?.toInt() ?? 0,
    read: j['read'] as bool? ?? false,
    bookmark: j['bookmark'] as bool? ?? false,
    lastPageRead: (j['lastPageRead'] as num?)?.toInt() ?? 0,
    pagesCount: (j['pagesCount'] as num?)?.toInt() ?? 0,
    downloaded: j['downloaded'] as bool? ?? false,
    url: j['url'] as String? ?? '',
  );
}

/// One readable page: either a remote image URL or a local file.
class PageItem {
  const PageItem({
    required this.index,
    this.imageUrl = '',
    this.filePath = '',
    this.headers = const {},
  });

  final int index;
  final String imageUrl;
  final String filePath;
  final Map<String, String> headers;

  bool get isLocal => filePath.isNotEmpty;
}

class CategoryItem {
  CategoryItem({required this.id, required this.name, this.order = 0});

  final String id;
  String name;
  int order;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'order': order};

  factory CategoryItem.fromJson(Map<String, dynamic> j) => CategoryItem(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    order: (j['order'] as num?)?.toInt() ?? 0,
  );
}

class HistoryEntry {
  HistoryEntry({
    required this.mangaId,
    required this.chapterId,
    required this.readAt,
    this.page = 0,
  });

  final String mangaId;
  final String chapterId;
  int readAt;
  int page;

  Map<String, dynamic> toJson() => {
    'mangaId': mangaId,
    'chapterId': chapterId,
    'readAt': readAt,
    'page': page,
  };

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
    mangaId: j['mangaId'] as String? ?? '',
    chapterId: j['chapterId'] as String? ?? '',
    readAt: (j['readAt'] as num?)?.toInt() ?? 0,
    page: (j['page'] as num?)?.toInt() ?? 0,
  );
}

/// A new chapter discovered by a library update check.
class UpdateEntry {
  UpdateEntry({
    required this.mangaId,
    required this.chapterId,
    required this.foundAt,
  });

  final String mangaId;
  final String chapterId;
  final int foundAt;

  Map<String, dynamic> toJson() => {
    'mangaId': mangaId,
    'chapterId': chapterId,
    'foundAt': foundAt,
  };

  factory UpdateEntry.fromJson(Map<String, dynamic> j) => UpdateEntry(
    mangaId: j['mangaId'] as String? ?? '',
    chapterId: j['chapterId'] as String? ?? '',
    foundAt: (j['foundAt'] as num?)?.toInt() ?? 0,
  );
}

/// An extension repository (index.pb URL). Extensions install through
/// the Kotlin bridge (see docs/EXTENSIONS.md).
class ExtensionRepo {
  ExtensionRepo({required this.url, this.name = ''});

  final String url;
  String name;

  Map<String, dynamic> toJson() => {'url': url, 'name': name};

  factory ExtensionRepo.fromJson(Map<String, dynamic> j) => ExtensionRepo(
    url: j['url'] as String? ?? '',
    name: j['name'] as String? ?? '',
  );
}

/// An extension APK installed from a repository and hosted by the Kotlin
/// bridge. Persisted so its sources reload on app start.
class InstalledExtension {
  InstalledExtension({
    required this.pkgName,
    required this.name,
    required this.versionName,
    required this.path,
    this.repoUrl = '',
    this.signingFingerprint = '',
    this.sources = const [],
    this.versionCode = 0,
    this.bundled = false,
    this.iconUrl = '',
  });

  final String pkgName;
  String name;
  String versionName;
  String path;
  String repoUrl;
  String signingFingerprint;

  /// Each: {id: int, name: String, lang: String, supportsLatest: bool}
  List<Map<String, dynamic>> sources;
  int versionCode;

  /// Ships inside the app (assets/bundled) and seeds on first launch.
  bool bundled;
  String iconUrl;

  Map<String, dynamic> toJson() => {
    'pkgName': pkgName,
    'name': name,
    'versionName': versionName,
    'path': path,
    'repoUrl': repoUrl,
    'signingFingerprint': signingFingerprint,
    'sources': sources,
    'versionCode': versionCode,
    'bundled': bundled,
    'iconUrl': iconUrl,
  };

  factory InstalledExtension.fromJson(Map<String, dynamic> j) =>
      InstalledExtension(
        pkgName: j['pkgName'] as String? ?? '',
        name: j['name'] as String? ?? '',
        versionName: j['versionName'] as String? ?? '',
        path: j['path'] as String? ?? '',
        repoUrl: j['repoUrl'] as String? ?? '',
        signingFingerprint: j['signingFingerprint'] as String? ?? '',
        sources: ((j['sources'] as List?) ?? const [])
            .whereType<Map<dynamic, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        versionCode: (j['versionCode'] as num?)?.toInt() ?? 0,
        bundled: j['bundled'] as bool? ?? false,
        iconUrl: j['iconUrl'] as String? ?? '',
      );
}

/// One extension APK bundled inside the app (assets/bundled/, fetched
/// and hash-verified in CI from the committed manifest — see
/// tools/fetch_bundled_extensions.py). Ahmed's order: sources come
/// installed by default, embedded in the app, no manual install.
class BundledExtension {
  const BundledExtension({
    required this.pkg,
    required this.name,
    required this.versionName,
    required this.versionCode,
    required this.file,
    required this.sha256,
    required this.sources,
    this.iconUrl = '',
  });

  final String pkg;
  final String name;
  final String versionName;
  final int versionCode;

  /// Asset file name under assets/bundled/.
  final String file;
  final String sha256;

  /// Arabic/English sub-sources only: {id, name, lang}.
  final List<Map<String, dynamic>> sources;

  final String iconUrl;
  String get assetPath => 'assets/bundled/$file';
  String get iconAssetPath => 'assets/bundled-icons/$pkg.png';

  factory BundledExtension.fromJson(Map<String, dynamic> j) => BundledExtension(
    pkg: j['pkg'] as String? ?? '',
    name: j['name'] as String? ?? '',
    versionName: j['versionName'] as String? ?? '',
    versionCode: (j['versionCode'] as num?)?.toInt() ?? 0,
    file: j['file'] as String? ?? '',
    sha256: j['sha256'] as String? ?? '',
    iconUrl: j['iconUrl'] as String? ?? '',
    sources: ((j['sources'] as List?) ?? const [])
        .whereType<Map<dynamic, dynamic>>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList(),
  );
}

enum ReaderMode { pagerLtr, pagerRtl, vertical, webtoon }

enum LibrarySort { title, lastRead, dateAdded, unreadCount }

enum ChapterSort { numberDesc, numberAsc, dateDesc, dateAsc }

class AppSettings {
  AppSettings({
    this.language = 'auto',
    this.themeMode = 'system',
    this.accentIndex = 0,
    this.libraryGrid = true,
    this.librarySort = LibrarySort.title,
    this.readerMode = ReaderMode.pagerRtl,
    this.readerBackground = 'black',
    this.invertTapZones = false,
    this.incognito = false,
    this.chapterSort = ChapterSort.numberDesc,
    this.downloadedOnly = false,
    this.pinnedSourceIds = const [],
    this.sourceLanguages = const ['en', 'ar'],
    this.hiddenSourceKeys = const [],
    this.restoredBlockedPkgs = const [],
    this.themeId = 'noun',
    this.nounThemeMigrated = false,
    this.shapeStyle = 'soft',
    this.removedBundledPkgs = const [],
    this.liquidGlass = true,
    this.glassQuality = 'auto',
    this.amoledBlack = false,
    this.reduceMotion = false,
    this.haptics = true,
    int libraryColumns = 0,
    this.showUnreadBadge = true,
    this.showDownloadBadge = true,
    this.showProgressBar = true,
    this.showContinueCard = true,
    this.hideCovers = false,
    String readerPageFit = 'screen',
    int readerPreload = 3,
    this.showPageNumber = true,
    this.keepScreenAwake = false,
    int keepAwakeMinutes = 0,
    this.volumeKeys = false,
    this.volumeKeysInvert = false,
    double doubleTapZoom = 2.0,
    Map<String, String>? perMangaDirection,
    this.dataSaver = false,
    int parallelDownloads = 1,
    this.deleteAfterRead = false,
    this.checkUpdateOnLaunch = false,
    this.dynamicCoverColors = true,
    String translationMode = 'ondemand',
    double translationFontSize = 14,
    this.aiApiEnabled = false,
    this.aiApiEndpoint = 'https://api.openai.com/v1',
    this.aiApiModel = '',
    this.aiApiConsented = false,
  }) : libraryColumns = libraryColumns == 0 ? 0 : libraryColumns.clamp(2, 5),
       readerPageFit =
           const {
             'screen',
             'width',
             'height',
             'original',
           }.contains(readerPageFit)
           ? readerPageFit
           : 'screen',
       readerPreload = readerPreload.clamp(1, 3),
       keepAwakeMinutes = keepAwakeMinutes.clamp(0, 240),
       doubleTapZoom = doubleTapZoom.clamp(1.5, 4.0),
       perMangaDirection = Map<String, String>.of(
         perMangaDirection ?? const {},
       ),
       parallelDownloads = parallelDownloads.clamp(1, 4),
       translationMode =
           const {'off', 'ondemand', 'auto'}.contains(translationMode)
           ? translationMode
           : 'ondemand',
       translationFontSize = translationFontSize.clamp(11, 24);

  /// auto | ar | en
  String language;

  /// system | light | dark
  String themeMode;
  int accentIndex;
  bool libraryGrid;
  LibrarySort librarySort;
  ReaderMode readerMode;

  /// black | white | gray
  String readerBackground;
  bool invertTapZones;
  bool incognito;
  ChapterSort chapterSort;

  /// Library filter: show only manga with downloaded chapters.
  bool downloadedOnly;
  List<String> pinnedSourceIds;

  /// Preferred chapter languages; only English/Arabic are ever kept.
  List<String> sourceLanguages;

  /// User-hidden sources/extensions ('source:ID' / 'ext:PKG').
  List<String> hiddenSourceKeys;

  /// Health-check blocked-here extensions the user restored.
  List<String> restoredBlockedPkgs;

  /// Colour theme id (see appThemes in theme.dart).
  String themeId;

  /// True once the noun B/W default migration ran or the user picked
  /// a theme explicitly; explicit choices are never overridden.
  bool nounThemeMigrated;

  /// Shape style: soft | sharp | pill.
  String shapeStyle;

  /// Bundled extensions the user removed; seeding never resurrects them.
  List<String> removedBundledPkgs;

  /// iPhone-style Liquid Glass surfaces (default on; can disable).
  bool liquidGlass;

  /// auto | premium | standard | minimal
  String glassQuality;

  /// Pure-black (#000000) base in dark mode.
  bool amoledBlack;

  /// Disable press-scale / decorative motion app-wide.
  bool reduceMotion;

  /// Light haptic feedback on taps.
  bool haptics;

  /// Library grid columns: 0 = auto (responsive), else 2–5.
  int libraryColumns;
  bool showUnreadBadge;
  bool showDownloadBadge;

  /// Reading-progress bar under manga titles in the library.
  bool showProgressBar;

  /// "Continue reading" card on the library screen.
  bool showContinueCard;

  /// Replace every cover with a generated title cover.
  bool hideCovers;

  /// Reader page fit: screen | width | height | original.
  String readerPageFit;

  /// Reader pages preloaded ahead (1–3).
  int readerPreload;
  bool showPageNumber;
  bool keepScreenAwake;

  /// Auto-release keep-awake after this many minutes (0 = until exit).
  int keepAwakeMinutes;

  /// Volume keys turn reader pages.
  bool volumeKeys;
  bool volumeKeysInvert;

  /// Double-tap zoom target scale (1.5–4).
  double doubleTapZoom;

  /// Per-manga reader direction override: mangaId -> ReaderMode name.
  Map<String, String> perMangaDirection;

  /// Data saver: covers are cache-only (no cover network fetches) and
  /// reader preload drops to 1. There is no connectivity plugin, so
  /// this applies whenever the toggle is on, on any connection.
  bool dataSaver;

  /// Chapters downloading at once (1–4).
  int parallelDownloads;

  /// Delete a chapter's download after it is read.
  bool deleteAfterRead;

  /// Check the update manifest once after launch (notify only,
  /// never auto-install).
  bool checkUpdateOnLaunch;

  /// Tint details/continue surfaces from the manga cover colour.
  bool dynamicCoverColors;

  /// Translation (v2.2.0): off | ondemand | auto.
  String translationMode;

  /// Arabic overlay/paragraph font size (11-24).
  double translationFontSize;

  /// Optional user-linked AI API (OpenAI-compatible). The key itself
  /// lives only in secure storage, never here or in backups.
  bool aiApiEnabled;
  String aiApiEndpoint;
  String aiApiModel;

  /// Explicit consent to send hard/new text to the user's API.
  bool aiApiConsented;

  /// Pages actually preloaded: data saver pins it to 1.
  int get effectivePreload => dataSaver ? 1 : readerPreload.clamp(1, 3);

  Map<String, dynamic> toJson() => {
    'language': language,
    'themeMode': themeMode,
    'accentIndex': accentIndex,
    'libraryGrid': libraryGrid,
    'librarySort': librarySort.name,
    'readerMode': readerMode.name,
    'readerBackground': readerBackground,
    'invertTapZones': invertTapZones,
    'incognito': incognito,
    'chapterSort': chapterSort.name,
    'downloadedOnly': downloadedOnly,
    'pinnedSourceIds': pinnedSourceIds,
    'sourceLanguages': sourceLanguages,
    'hiddenSourceKeys': hiddenSourceKeys,
    'restoredBlockedPkgs': restoredBlockedPkgs,
    'themeId': themeId,
    'nounThemeMigrated': nounThemeMigrated,
    'shapeStyle': shapeStyle,
    'removedBundledPkgs': removedBundledPkgs,
    'liquidGlass': liquidGlass,
    'glassQuality': glassQuality,
    'amoledBlack': amoledBlack,
    'reduceMotion': reduceMotion,
    'haptics': haptics,
    // Clamped on the way out too: fields are mutated directly by the
    // settings UI, so an out-of-range value must never persist.
    'libraryColumns': libraryColumns == 0 ? 0 : libraryColumns.clamp(2, 5),
    'showUnreadBadge': showUnreadBadge,
    'showDownloadBadge': showDownloadBadge,
    'showProgressBar': showProgressBar,
    'showContinueCard': showContinueCard,
    'hideCovers': hideCovers,
    'readerPageFit':
        const {'screen', 'width', 'height', 'original'}.contains(readerPageFit)
        ? readerPageFit
        : 'screen',
    'readerPreload': readerPreload.clamp(1, 3),
    'showPageNumber': showPageNumber,
    'keepScreenAwake': keepScreenAwake,
    'keepAwakeMinutes': keepAwakeMinutes.clamp(0, 240),
    'volumeKeys': volumeKeys,
    'volumeKeysInvert': volumeKeysInvert,
    'doubleTapZoom': doubleTapZoom.clamp(1.5, 4.0),
    'perMangaDirection': Map<String, String>.of(perMangaDirection),
    'dataSaver': dataSaver,
    'parallelDownloads': parallelDownloads.clamp(1, 4),
    'deleteAfterRead': deleteAfterRead,
    'checkUpdateOnLaunch': checkUpdateOnLaunch,
    'dynamicCoverColors': dynamicCoverColors,
    'translationMode':
        const {'off', 'ondemand', 'auto'}.contains(translationMode)
        ? translationMode
        : 'ondemand',
    'translationFontSize': translationFontSize.clamp(11, 24),
    'aiApiEnabled': aiApiEnabled,
    'aiApiEndpoint': aiApiEndpoint,
    'aiApiModel': aiApiModel,
    'aiApiConsented': aiApiConsented,
  };

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
    language: j['language'] as String? ?? 'auto',
    themeMode: j['themeMode'] as String? ?? 'system',
    accentIndex: (j['accentIndex'] as num?)?.toInt() ?? 0,
    libraryGrid: j['libraryGrid'] as bool? ?? true,
    librarySort: LibrarySort.values.firstWhere(
      (e) => e.name == j['librarySort'],
      orElse: () => LibrarySort.title,
    ),
    readerMode: ReaderMode.values.firstWhere(
      (e) => e.name == j['readerMode'],
      orElse: () => ReaderMode.pagerRtl,
    ),
    readerBackground: j['readerBackground'] as String? ?? 'black',
    invertTapZones: j['invertTapZones'] as bool? ?? false,
    incognito: j['incognito'] as bool? ?? false,
    chapterSort: ChapterSort.values.firstWhere(
      (e) => e.name == j['chapterSort'],
      orElse: () => ChapterSort.numberDesc,
    ),
    downloadedOnly: j['downloadedOnly'] as bool? ?? false,
    pinnedSourceIds: ((j['pinnedSourceIds'] as List?) ?? const [])
        .map((e) => '$e')
        .toList(),
    sourceLanguages: ((j['sourceLanguages'] as List?) ?? const ['en', 'ar'])
        .map((e) => '$e')
        .where((e) => e == 'en' || e == 'ar')
        .toList(),
    hiddenSourceKeys: ((j['hiddenSourceKeys'] as List?) ?? const [])
        .map((e) => '$e')
        .toList(),
    restoredBlockedPkgs: ((j['restoredBlockedPkgs'] as List?) ?? const [])
        .map((e) => '$e')
        .toList(),
    // noun migration: old default 'pacman' (or missing) becomes the
    // white/black noun theme once; any other stored theme was an
    // explicit user choice and is respected.
    themeId: (j['nounThemeMigrated'] as bool? ?? false)
        ? (j['themeId'] as String? ?? 'noun')
        : ((j['themeId'] as String?) == null ||
                  (j['themeId'] as String?) == 'pacman'
              ? 'noun'
              : j['themeId'] as String),
    nounThemeMigrated: true,
    shapeStyle: j['shapeStyle'] as String? ?? 'soft',
    removedBundledPkgs: ((j['removedBundledPkgs'] as List?) ?? const [])
        .map((e) => '$e')
        .toList(),
    liquidGlass: j['liquidGlass'] as bool? ?? true,
    glassQuality: j['glassQuality'] as String? ?? 'auto',
    amoledBlack: j['amoledBlack'] as bool? ?? false,
    reduceMotion: j['reduceMotion'] as bool? ?? false,
    haptics: j['haptics'] as bool? ?? true,
    libraryColumns: (j['libraryColumns'] as num?)?.toInt() ?? 0,
    showUnreadBadge: j['showUnreadBadge'] as bool? ?? true,
    showDownloadBadge: j['showDownloadBadge'] as bool? ?? true,
    showProgressBar: j['showProgressBar'] as bool? ?? true,
    showContinueCard: j['showContinueCard'] as bool? ?? true,
    hideCovers: j['hideCovers'] as bool? ?? false,
    readerPageFit: j['readerPageFit'] as String? ?? 'screen',
    readerPreload: (j['readerPreload'] as num?)?.toInt() ?? 3,
    showPageNumber: j['showPageNumber'] as bool? ?? true,
    keepScreenAwake: j['keepScreenAwake'] as bool? ?? false,
    keepAwakeMinutes: (j['keepAwakeMinutes'] as num?)?.toInt() ?? 0,
    volumeKeys: j['volumeKeys'] as bool? ?? false,
    volumeKeysInvert: j['volumeKeysInvert'] as bool? ?? false,
    doubleTapZoom: (j['doubleTapZoom'] as num?)?.toDouble() ?? 2.0,
    perMangaDirection: j['perMangaDirection'] is Map
        ? {
            for (final e in (j['perMangaDirection'] as Map).entries)
              '${e.key}': '${e.value}',
          }
        : const {},
    dataSaver: j['dataSaver'] as bool? ?? false,
    parallelDownloads: (j['parallelDownloads'] as num?)?.toInt() ?? 1,
    deleteAfterRead: j['deleteAfterRead'] as bool? ?? false,
    checkUpdateOnLaunch: j['checkUpdateOnLaunch'] as bool? ?? false,
    dynamicCoverColors: j['dynamicCoverColors'] as bool? ?? true,
    translationMode: j['translationMode'] as String? ?? 'ondemand',
    translationFontSize: (j['translationFontSize'] as num?)?.toDouble() ?? 14,
    aiApiEnabled: j['aiApiEnabled'] as bool? ?? false,
    aiApiEndpoint: j['aiApiEndpoint'] as String? ?? 'https://api.openai.com/v1',
    aiApiModel: j['aiApiModel'] as String? ?? '',
    aiApiConsented: j['aiApiConsented'] as bool? ?? false,
  );
}

/// Natural sort for file names with embedded numbers (page_2 < page_10).
int naturalCompare(String a, String b) {
  final re = RegExp(r'(\d+)|(\D+)');
  final pa = re.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final pb = re.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  for (var i = 0; i < pa.length && i < pb.length; i++) {
    final na = int.tryParse(pa[i]);
    final nb = int.tryParse(pb[i]);
    if (na != null && nb != null) {
      if (na != nb) return na.compareTo(nb);
    } else {
      final c = pa[i].compareTo(pb[i]);
      if (c != 0) return c;
    }
  }
  return pa.length.compareTo(pb.length);
}

/// Extract a chapter number from a chapter title like "Chapter 12.5".
double parseChapterNumber(String name) {
  final m = RegExp(
    r'(?:chapter|ch\.?|episode|ep\.?|الفصل|فصل)\s*(\d+(?:\.\d+)?)',
    caseSensitive: false,
  ).firstMatch(name);
  if (m != null) return double.tryParse(m.group(1)!) ?? -1;
  final any = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(name);
  return any == null ? -1 : (double.tryParse(any.group(1)!) ?? -1);
}

List<ChapterItem> sortChapters(List<ChapterItem> chapters, ChapterSort sort) {
  final list = [...chapters];
  int byNumber(ChapterItem a, ChapterItem b) {
    final na = a.number >= 0 ? a.number : double.maxFinite;
    final nb = b.number >= 0 ? b.number : double.maxFinite;
    final c = na.compareTo(nb);
    return c != 0 ? c : a.dateUpload.compareTo(b.dateUpload);
  }

  switch (sort) {
    case ChapterSort.numberAsc:
      list.sort(byNumber);
    case ChapterSort.numberDesc:
      list.sort((a, b) => byNumber(b, a));
    case ChapterSort.dateAsc:
      list.sort((a, b) => a.dateUpload.compareTo(b.dateUpload));
    case ChapterSort.dateDesc:
      list.sort((a, b) => b.dateUpload.compareTo(a.dateUpload));
  }
  return list;
}
