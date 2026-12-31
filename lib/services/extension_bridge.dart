import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/source.dart';
import '../core/source_filter.dart';
import 'repo_index.dart';

/// Dart side of the Kotlin extension host
/// (android/.../ExtensionBridge.kt, channel
/// `dev.ahmed.pacmanmanga/extensions`).
///
/// Proven by the spike (spike/RESULTS.md): a real Keiyoushi extension
/// loads through this bridge and returns live popular/details/chapters/
/// pages/search data. On non-Android platforms every call throws a
/// [SourceException] with a clear message instead of crashing.
class ExtensionBridge {
  ExtensionBridge({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('dev.ahmed.pacmanmanga/extensions');

  final MethodChannel _channel;

  Future<Object?> _invoke(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, args);
    } on MissingPluginException {
      throw const SourceException(
        SourceErrorKind.unknown,
        'Extension hosting needs the Android build of the app.',
      );
    } on PlatformException catch (e) {
      throw SourceException(
        SourceErrorKind.unknown,
        e.message ?? 'Extension error',
      );
    }
  }

  static Map<String, dynamic> _asMap(Object? value) =>
      value is Map<dynamic, dynamic>
      ? Map<String, dynamic>.from(value)
      : const {};

  static List<Map<String, dynamic>> _asMapList(Object? value) => value is List
      ? value
            .whereType<Map<dynamic, dynamic>>()
            .map(Map<String, dynamic>.from)
            .toList()
      : const [];

  /// Download an extension APK into private storage. Returns its path.
  Future<String> downloadExtension(String url) async {
    final result = _asMap(await _invoke('downloadExtension', {'url': url}));
    final path = result['path'] as String? ?? '';
    if (path.isEmpty) {
      throw const SourceException(
        SourceErrorKind.parse,
        'Extension download returned no path',
      );
    }
    return path;
  }

  /// Load an extension APK and register its sources in the host.
  Future<InstalledExtension> loadExtension(
    String path, {
    String repoUrl = '',
  }) async {
    final result = _asMap(await _invoke('loadExtension', {'path': path}));
    return InstalledExtension(
      pkgName: result['pkg'] as String? ?? '',
      name: result['name'] as String? ?? '',
      versionName: result['versionName'] as String? ?? '',
      path: path,
      repoUrl: repoUrl,
      signingFingerprint:
          (result['signingFingerprint'] ?? result['fingerprint'] ?? '')
              as String,
      // Only English/Arabic sub-sources ever enter the app.
      sources: _asMapList(result['sources'])
          .where((s) => isAllowedLanguage('${s['lang'] ?? ''}'))
          .where((s) => !looksAdultOnly('${s['name'] ?? ''}'))
          .toList(),
    );
  }

  /// Install from a repository listing: download, verify the signing
  /// fingerprint against the repo's declared key when both are known,
  /// then load. A fingerprint mismatch refuses the install.
  Future<InstalledExtension> installFromRepo(RepoExtension ext) async {
    final path = await downloadExtension(ext.apkUrl);
    final installed = await loadExtension(path, repoUrl: ext.repoUrl);
    final expected = ext.signingKey.replaceAll(':', '').toLowerCase();
    final actual = installed.signingFingerprint
        .replaceAll(':', '')
        .toLowerCase();
    if (expected.isNotEmpty && actual.isNotEmpty && expected != actual) {
      await uninstallExtension(installed.pkgName).catchError((_) {});
      throw const SourceException(
        SourceErrorKind.unknown,
        'Extension signing key does not match the repository key; '
        'install refused.',
      );
    }
    if (installed.name.isEmpty) installed.name = ext.name;
    return installed;
  }

  Future<List<InstalledExtension>> listInstalled() async {
    final result = await _invoke('listInstalled');
    return _asMapList(result)
        .map(
          (m) => InstalledExtension(
            pkgName: m['pkg'] as String? ?? m['pkgName'] as String? ?? '',
            name: m['name'] as String? ?? '',
            versionName: m['versionName'] as String? ?? '',
            path: m['path'] as String? ?? '',
            signingFingerprint:
                (m['signingFingerprint'] ?? m['fingerprint'] ?? '') as String,
            sources: _asMapList(m['sources']),
          ),
        )
        .where((e) => e.pkgName.isNotEmpty)
        .toList();
  }

  Future<void> uninstallExtension(String pkgName) async {
    await _invoke('uninstallExtension', {'pkg': pkgName});
  }

  /// Preference descriptors for a ConfigurableSource (may be empty).
  Future<List<Map<String, dynamic>>> sourcePreferences(int sourceId) async {
    final result = await _invoke('sourcePreferences', {'sourceId': sourceId});
    if (result is Map) return _asMapList(result['preferences']);
    return _asMapList(result);
  }

  /// Mixed-content sources stay, but adult content ratings are forced off:
  /// any content-rating preference holding pornographic/erotica values is
  /// reset to its safe option (Ahmed's no-pornographic rule).
  Future<void> enforceSafeContentRating(int sourceId) async {
    final prefs = await sourcePreferences(sourceId);
    bool adult(String v) {
      final lower = v.toLowerCase();
      return lower.contains('pornographic') ||
          lower.contains('erotica') ||
          lower.contains('hentai');
    }

    for (final pref in prefs) {
      final key = '${pref['key'] ?? ''}';
      final title = '${pref['title'] ?? ''}'.toLowerCase();
      final entries = ((pref['entries'] as List?) ?? const [])
          .map((e) => '$e')
          .toList();
      final values = ((pref['entryValues'] as List?) ?? const [])
          .map((e) => '$e')
          .toList();
      final ratingPref =
          title.contains('content') &&
              (title.contains('rating') || title.contains('filter')) ||
          entries.any(adult) ||
          values.any(adult);
      if (!ratingPref || key.isEmpty) continue;
      final value = pref['value'] ?? pref['defaultValue'];
      if (value is List) {
        final kept = value.map((e) => '$e').where((e) => !adult(e)).toList();
        if (kept.length != value.length) {
          await setSourcePreference(sourceId, key, kept);
        }
      } else if (value != null && adult('$value')) {
        final safeIndex = values.indexWhere(
          (v) => v.toLowerCase().contains('safe'),
        );
        if (safeIndex >= 0) {
          await setSourcePreference(sourceId, key, values[safeIndex]);
        }
      }
    }
  }

  Future<void> setSourcePreference(
    int sourceId,
    String key,
    Object? value,
  ) async {
    await _invoke('setSourcePreference', {
      'sourceId': sourceId,
      'key': key,
      'value': value,
    });
  }

  // ---- Source calls -------------------------------------------------------

  Future<SourcePage> _page(
    String method,
    ExtensionSource source,
    Map<String, Object?> args,
  ) async {
    final result = _asMap(await _invoke(method, args));
    final manga = _asMapList(result['mangas'])
        .map((m) => source.mangaFromBridge(m))
        .toList();
    return SourcePage(
      manga: manga,
      hasNextPage: result['hasNextPage'] as bool? ?? false,
    );
  }

  Future<SourcePage> popular(ExtensionSource source, int page) =>
      _page('popular', source, {'sourceId': source.numericId, 'page': page});

  Future<SourcePage> latest(ExtensionSource source, int page) =>
      _page('latest', source, {'sourceId': source.numericId, 'page': page});

  Future<SourcePage> search(ExtensionSource source, String query, int page) =>
      _page('search', source, {
        'sourceId': source.numericId,
        'query': query,
        'page': page,
      });

  /// Details + chapters in one bridge call (upstream getMangaUpdate).
  Future<({MangaItem manga, List<ChapterItem> chapters})> mangaUpdate(
    ExtensionSource source,
    MangaItem manga,
  ) async {
    final result = _asMap(
      await _invoke('mangaUpdate', {
        'sourceId': source.numericId,
        'mangaUrl': manga.sourceMangaId,
        'title': manga.title,
      }),
    );
    final details = source.mangaFromBridge(_asMap(result['manga']));
    final chapters = _asMapList(result['chapters'])
        .map((c) => source.chapterFromBridge(manga.id, c))
        .toList();
    return (manga: details, chapters: chapters);
  }

  Future<List<PageItem>> pages(
    ExtensionSource source,
    ChapterItem chapter,
  ) async {
    final result = await _invoke('pages', {
      'sourceId': source.numericId,
      'chapterUrl': chapter.sourceChapterId,
      'name': chapter.name,
    });
    final rows = _asMapList(result);
    return [
      for (var i = 0; i < rows.length; i++)
        PageItem(
          index: i,
          imageUrl: (rows[i]['imageUrl'] as String?)?.isNotEmpty == true
              ? rows[i]['imageUrl'] as String
              : rows[i]['url'] as String? ?? '',
        ),
    ];
  }
}

/// A [MangaSource] backed by a real extension in the Kotlin host.
/// Dart id is `ext:<numericId>`; manga/chapter ids are the extension's
/// own URLs, exactly as upstream stores them.
class ExtensionSource implements MangaSource {
  ExtensionSource({
    required this.bridge,
    required this.numericId,
    required this.name,
    required this.lang,
    this.supportsLatest = true,
    this.pkgName = '',
  });

  final ExtensionBridge bridge;
  final int numericId;
  @override
  final String name;
  @override
  final String lang;
  @override
  final bool supportsLatest;
  @override
  final String pkgName;

  @override
  String get id => 'ext:$numericId';

  @override
  bool get isOnline => true;

  MangaItem mangaFromBridge(Map<String, dynamic> m) {
    final genre = m['genre'] as String? ?? '';
    return MangaItem(
      sourceId: id,
      sourceMangaId: m['url'] as String? ?? '',
      title: m['title'] as String? ?? '',
      author: m['author'] as String? ?? '',
      artist: m['artist'] as String? ?? '',
      description: m['description'] as String? ?? '',
      genres: genre
          .split(',')
          .map((g) => g.trim())
          .where((g) => g.isNotEmpty)
          .toList(),
      status: switch ((m['status'] as num?)?.toInt() ?? 0) {
        1 => MangaStatus.ongoing,
        2 => MangaStatus.completed,
        4 => MangaStatus.hiatus,
        5 => MangaStatus.cancelled,
        _ => MangaStatus.unknown,
      },
      coverUrl: m['thumbnailUrl'] as String? ?? '',
      url: m['url'] as String? ?? '',
      initialized: m['initialized'] as bool? ?? false,
    );
  }

  ChapterItem chapterFromBridge(String mangaId, Map<String, dynamic> c) {
    final name = c['name'] as String? ?? '';
    final number = (c['number'] as num?)?.toDouble() ?? -1;
    return ChapterItem(
      mangaId: mangaId,
      sourceChapterId: c['url'] as String? ?? '',
      name: name,
      number: number >= 0 ? number : parseChapterNumber(name),
      scanlator: c['scanlator'] as String? ?? '',
      language: c['language'] as String? ?? lang,
      dateUpload: (c['dateUpload'] as num?)?.toInt() ?? 0,
      url: c['url'] as String? ?? '',
    );
  }

  @override
  Future<SourcePage> popular(int page) => bridge.popular(this, page);

  @override
  Future<SourcePage> latest(int page) => bridge.latest(this, page);

  @override
  Future<SourcePage> search(String query, int page) =>
      bridge.search(this, query, page);

  @override
  Future<MangaItem> details(MangaItem manga) async =>
      (await bridge.mangaUpdate(this, manga)).manga;

  @override
  Future<List<ChapterItem>> chapters(MangaItem manga) async =>
      (await bridge.mangaUpdate(this, manga)).chapters;

  @override
  Future<List<PageItem>> pages(ChapterItem chapter) =>
      bridge.pages(this, chapter);
}

/// Build Dart sources for an installed extension's English/Arabic
/// sub-sources only (Ahmed's language rule).
List<ExtensionSource> sourcesOfExtension(
  ExtensionBridge bridge,
  InstalledExtension ext,
) {
  return [
    for (final s in ext.sources)
      if ((s['id'] as num?) != null &&
          isAllowedLanguage('${s['lang'] ?? ''}') &&
          !looksAdultOnly('${s['name'] ?? ''}'))
        ExtensionSource(
          bridge: bridge,
          numericId: (s['id'] as num).toInt(),
          name: s['name'] as String? ?? ext.name,
          lang: s['lang'] as String? ?? 'all',
          supportsLatest: s['supportsLatest'] as bool? ?? true,
          pkgName: ext.pkgName,
        ),
  ];
}
