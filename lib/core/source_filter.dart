import 'dart:convert';

import '../services/repo_index.dart';
import 'source.dart';

/// Ahmed's source rules (2026-12-31), applied everywhere sources appear:
/// only English and Arabic, no pornographic sources, no non-working
/// sources (dated health check in docs/source-health-2026-12-31.md),
/// Keiyoushi repo seeded by default, unwanted sources hideable/restorable.

/// Default extension repository, seeded with the app and pinned.
const defaultRepoUrl =
    'https://github.com/keiyoushi/extensions/raw/repo/index.pb';

/// Older seeded spelling of the same repository; migrated on load.
const legacyDefaultRepoUrl =
    'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.pb';

const allowedSourceLanguages = {'en', 'ar'};

bool isAllowedLanguage(String lang) =>
    allowedSourceLanguages.contains(lang.toLowerCase());

/// Content warning values in the repo index protobuf:
/// 0 unspecified, 1 safe, 2 mixed, 3 NSFW. NSFW is excluded entirely;
/// mixed stays with safe content-rating defaults in source preferences.
const contentWarningNsfw = 3;
const contentWarningMixed = 2;

/// Adult-only markers checked against extension/source names even when the
/// declared content warning is lower than NSFW.
const _adultMarkers = [
  'hentai',
  'porn',
  'xxx',
  'erotic',
  'adult',
  'nsfw',
  'lewd',
  'ecchi',
  'doujinshi',
  'nhentai',
  'rule34',
  'e-hentai',
  'exhentai',
];

bool looksAdultOnly(String name) {
  final lower = name.toLowerCase();
  return _adultMarkers.any(lower.contains);
}

/// Dated source-health verdicts bundled as assets/source_blocklist.json.
/// [broken] extensions are removed entirely; [blockedHere] (Cloudflare /
/// geo / host-gap in the test harness, may work on device) are hidden by
/// default and restorable by the user.
class SourceHealth {
  const SourceHealth({
    this.brokenPkgs = const {},
    this.blockedPkgs = const {},
    this.nsfwPkgs = const {},
    this.brokenNames = const {},
    this.blockedNames = const {},
    this.generated = '',
  });

  final Set<String> brokenPkgs;
  final Set<String> blockedPkgs;

  /// Packages excluded as pornographic by the dated health check
  /// (contentWarning NSFW plus adult-only by name/metadata). The name
  /// markers alone miss some of these, so the verified list wins.
  final Set<String> nsfwPkgs;
  final Map<String, String> brokenNames;
  final Map<String, String> blockedNames;
  final String generated;

  static const empty = SourceHealth();

  factory SourceHealth.fromJson(Map<String, dynamic> j) {
    Map<String, String> names(String key) => {
      for (final row in (j[key] as List? ?? const []))
        if (row is Map && row['pkg'] != null)
          '${row['pkg']}': '${row['name'] ?? row['pkg']}',
    };
    final broken = names('broken');
    final blocked = names('blockedHere');
    return SourceHealth(
      brokenPkgs: broken.keys.toSet(),
      blockedPkgs: blocked.keys.toSet(),
      nsfwPkgs: names('nsfwExcluded').keys.toSet(),
      brokenNames: broken,
      blockedNames: blocked,
      generated: '${j['generated'] ?? ''}',
    );
  }

  static SourceHealth parse(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        return SourceHealth.fromJson(decoded);
      }
    } on FormatException {
      // A corrupt bundled asset must not take browsing down with it.
    }
    return empty;
  }
}

/// Whether a repository extension may be shown/installed at all.
/// Language: at least one English/Arabic sub-source (lang=all extensions
/// qualify only through their en/ar sub-sources). NSFW and adult-only and
/// health-check-broken extensions never appear.
bool extensionAllowed(RepoExtension ext, SourceHealth health) {
  if (ext.contentWarning >= contentWarningNsfw) return false;
  if (looksAdultOnly(ext.name)) return false;
  if (health.brokenPkgs.contains(ext.pkgName)) return false;
  if (health.nsfwPkgs.contains(ext.pkgName)) return false;
  return ext.sources.any((s) => isAllowedLanguage(s.lang));
}

/// Blocked-here extensions are allowed but hidden until restored.
bool extensionBlockedHere(RepoExtension ext, SourceHealth health) =>
    health.blockedPkgs.contains(ext.pkgName);

/// Filter a repo index down to Ahmed's rules, keeping only en/ar
/// sub-sources inside each surviving extension.
List<RepoExtension> filterRepoExtensions(
  List<RepoExtension> extensions,
  SourceHealth health,
) => [
  for (final ext in extensions)
    if (extensionAllowed(ext, health))
      RepoExtension(
        name: ext.name,
        pkgName: ext.pkgName,
        apkUrl: ext.apkUrl,
        iconUrl: ext.iconUrl,
        libVersion: ext.libVersion,
        versionCode: ext.versionCode,
        versionName: ext.versionName,
        contentWarning: ext.contentWarning,
        sources: [
          for (final s in ext.sources)
            if (isAllowedLanguage(s.lang)) s,
        ],
        repoUrl: ext.repoUrl,
        repoName: ext.repoName,
        signingKey: ext.signingKey,
      ),
];

/// Hide/restore keys persisted in settings and backups.
String sourceHideKey(String sourceId) => 'source:$sourceId';
String extensionHideKey(String pkgName) => 'ext:$pkgName';

/// Whether a registered source is visible in Browse/global search.
/// Built-in MangaDex (en/ar) and the local source always qualify on
/// language; extension sources must be en/ar, not adult-named, not from a
/// broken/blocked-unrestored extension, and not user-hidden.
bool sourceVisible(
  MangaSource source, {
  required SourceHealth health,
  required Set<String> hiddenKeys,
  required Set<String> restoredBlockedPkgs,
}) {
  if (hiddenKeys.contains(sourceHideKey(source.id))) return false;
  final pkg = source.pkgName;
  if (pkg.isNotEmpty) {
    if (hiddenKeys.contains(extensionHideKey(pkg))) return false;
    if (health.brokenPkgs.contains(pkg)) return false;
    if (health.nsfwPkgs.contains(pkg)) return false;
    if (health.blockedPkgs.contains(pkg) &&
        !restoredBlockedPkgs.contains(pkg)) {
      return false;
    }
  }
  if (source.id == 'local' || source.id == 'mangadex') return true;
  if (!isAllowedLanguage(source.lang)) return false;
  if (looksAdultOnly(source.name)) return false;
  return true;
}
