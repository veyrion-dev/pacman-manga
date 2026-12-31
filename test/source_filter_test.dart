import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/core/source.dart';
import 'package:pacman_manga/core/source_filter.dart';
import 'package:pacman_manga/core/store.dart';
import 'package:pacman_manga/services/repo_index.dart';

RepoExtension ext(
  String name,
  String pkg,
  List<String> langs, {
  int contentWarning = 1,
}) => RepoExtension(
  name: name,
  pkgName: pkg,
  apkUrl: 'https://example.com/$pkg.apk',
  iconUrl: '',
  libVersion: '1.6',
  versionCode: 1,
  versionName: '1.6.1',
  contentWarning: contentWarning,
  sources: [
    for (var i = 0; i < langs.length; i++)
      RepoSource(id: i + 1, name: '$name ${langs[i]}', lang: langs[i]),
  ],
  repoUrl: defaultRepoUrl,
  repoName: 'Keiyoushi',
  signingKey: '',
);

class _FakeSource extends MangaSource {
  _FakeSource(this.id, this.name, this.lang, {this.pkgName = ''});

  @override
  final String id;
  @override
  final String name;
  @override
  final String lang;
  @override
  final String pkgName;

  @override
  Future<SourcePage> popular(int page) async =>
      const SourcePage(manga: [], hasNextPage: false);
  @override
  Future<SourcePage> latest(int page) => popular(page);
  @override
  Future<SourcePage> search(String query, int page) => popular(page);
  @override
  Future<MangaItem> details(MangaItem manga) async => manga;
  @override
  Future<List<ChapterItem>> chapters(MangaItem manga) async => const [];
  @override
  Future<List<PageItem>> pages(ChapterItem chapter) async => const [];
}

AppController controller() => AppController(
  store: LocalStore(File('/tmp/pacman-test-store.json')),
  sources: {},
);

void main() {
  group('language filter', () {
    test('keeps en and ar extensions, drops other languages', () {
      final result = filterRepoExtensions([
        ext('English Site', 'pkg.en', ['en']),
        ext('Arabic Site', 'pkg.ar', ['ar']),
        ext('Japanese Site', 'pkg.ja', ['ja']),
        ext('French Site', 'pkg.fr', ['fr']),
      ], SourceHealth.empty);
      expect(result.map((e) => e.pkgName), ['pkg.en', 'pkg.ar']);
    });

    test('lang=all kept only through en/ar sub-sources, others stripped', () {
      final result = filterRepoExtensions([
        ext('Multi', 'pkg.multi', ['en', 'ja', 'ar', 'ko']),
        ext('NoEnAr', 'pkg.none', ['ja', 'ko', 'zh']),
      ], SourceHealth.empty);
      expect(result, hasLength(1));
      expect(result.single.sources.map((s) => s.lang), ['en', 'ar']);
    });
  });

  group('adult and broken exclusion', () {
    test('NSFW contentWarning 3 excluded, mixed 2 kept', () {
      final result = filterRepoExtensions([
        ext('Safe', 'pkg.safe', ['en'], contentWarning: 1),
        ext('Mixed', 'pkg.mixed', ['en'], contentWarning: 2),
        ext('Adult', 'pkg.adult', ['en'], contentWarning: 3),
      ], SourceHealth.empty);
      expect(result.map((e) => e.pkgName), ['pkg.safe', 'pkg.mixed']);
    });

    test('adult-only names excluded even with safe warning', () {
      final result = filterRepoExtensions([
        ext('Some Hentai Site', 'pkg.h', ['en']),
        ext('Normal Site', 'pkg.n', ['en']),
      ], SourceHealth.empty);
      expect(result.map((e) => e.pkgName), ['pkg.n']);
    });

    test('health-check broken extensions excluded, blocked-here kept', () {
      const health = SourceHealth(
        brokenPkgs: {'pkg.dead'},
        blockedPkgs: {'pkg.cf'},
      );
      final result = filterRepoExtensions([
        ext('Dead', 'pkg.dead', ['en']),
        ext('Cloudflare', 'pkg.cf', ['en']),
        ext('Alive', 'pkg.alive', ['ar']),
      ], health);
      expect(result.map((e) => e.pkgName), ['pkg.cf', 'pkg.alive']);
      expect(extensionBlockedHere(result.first, health), isTrue);
    });

    test('verified NSFW list excludes adult names markers miss', () {
      // Real cases from the 2026-12-31 health check: mixed-warning
      // adult-only extensions whose names trip no marker.
      const health = SourceHealth(nsfwPkgs: {'pkg.oppai', 'pkg.yaoi'});
      final result = filterRepoExtensions([
        ext('Oppai Stream', 'pkg.oppai', ['en'], contentWarning: 2),
        ext('YaoiScan', 'pkg.yaoi', ['en'], contentWarning: 2),
        ext('Alive', 'pkg.alive', ['en']),
      ], health);
      expect(result.map((e) => e.pkgName), ['pkg.alive']);
      final parsed = SourceHealth.parse(
        '{"nsfwExcluded":[{"pkg":"pkg.oppai","name":"Oppai Stream"}]}',
      );
      expect(parsed.nsfwPkgs, {'pkg.oppai'});
    });

    test('blocklist JSON parses broken/blocked names', () {
      final health = SourceHealth.parse(
        '{"generated":"2026-12-31","broken":[{"pkg":"a","name":"A"}],'
        '"blockedHere":[{"pkg":"b","name":"B"}]}',
      );
      expect(health.brokenPkgs, {'a'});
      expect(health.blockedNames, {'b': 'B'});
      expect(SourceHealth.parse('not json').brokenPkgs, isEmpty);
    });
  });

  group('source visibility', () {
    test('non-en/ar, adult, broken and hidden sources are invisible', () {
      const health = SourceHealth(brokenPkgs: {'pkg.dead'});
      bool visible(MangaSource s, {Set<String> hidden = const {}}) =>
          sourceVisible(
            s,
            health: health,
            hiddenKeys: hidden,
            restoredBlockedPkgs: const {},
          );
      expect(visible(_FakeSource('ext:1', 'Site', 'en')), isTrue);
      expect(visible(_FakeSource('ext:2', 'Site', 'ar')), isTrue);
      expect(visible(_FakeSource('ext:3', 'Site', 'ja')), isFalse);
      expect(visible(_FakeSource('ext:4', 'Hentai Site', 'en')), isFalse);
      expect(
        visible(_FakeSource('ext:5', 'Dead', 'en', pkgName: 'pkg.dead')),
        isFalse,
      );
      expect(
        visible(_FakeSource('ext:6', 'Site', 'en'), hidden: {'source:ext:6'}),
        isFalse,
      );
      expect(visible(_FakeSource('local', 'Local', 'all')), isTrue);
      expect(visible(_FakeSource('mangadex', 'MangaDex', 'all')), isTrue);
    });

    test('blocked-here hidden until restored', () {
      const health = SourceHealth(blockedPkgs: {'pkg.cf'});
      final source = _FakeSource('ext:7', 'CF', 'en', pkgName: 'pkg.cf');
      expect(
        sourceVisible(
          source,
          health: health,
          hiddenKeys: const {},
          restoredBlockedPkgs: const {},
        ),
        isFalse,
      );
      expect(
        sourceVisible(
          source,
          health: health,
          hiddenKeys: const {},
          restoredBlockedPkgs: const {'pkg.cf'},
        ),
        isTrue,
      );
    });
  });

  group('hide/restore persistence', () {
    test('hidden keys survive settings JSON and backup round-trip', () {
      final c = controller();
      c.hideKey(sourceHideKey('ext:1'));
      c.hideKey(extensionHideKey('pkg.x'));
      c.restoreBlockedPkg('pkg.cf');
      final backup = c.exportData();
      final restored = controller()..applyData(backup, validate: true);
      expect(restored.settings.hiddenSourceKeys, ['source:ext:1', 'ext:pkg.x']);
      expect(restored.settings.restoredBlockedPkgs, ['pkg.cf']);
      restored.restoreKey('source:ext:1');
      expect(restored.settings.hiddenSourceKeys, ['ext:pkg.x']);
      restored.restoreAllHidden();
      expect(restored.settings.hiddenSourceKeys, isEmpty);
    });

    test('source languages clamp to en/ar on load', () {
      final settings = AppSettings.fromJson({
        'sourceLanguages': ['en', 'ja', 'ar', 'fr'],
      });
      expect(settings.sourceLanguages, ['en', 'ar']);
    });
  });

  group('default repository', () {
    test('seeded when missing, pinned against removal', () {
      final c = controller();
      c.ensureDefaultRepo();
      expect(c.extensionRepos.map((r) => r.url), [defaultRepoUrl]);
      c.removeExtensionRepo(defaultRepoUrl);
      expect(c.extensionRepos, hasLength(1));
      c.ensureDefaultRepo();
      expect(c.extensionRepos, hasLength(1));
    });

    test('legacy spelling migrates, other repos kept and removable', () {
      final c = controller();
      c.extensionRepos.addAll([
        ExtensionRepo(url: legacyDefaultRepoUrl),
        ExtensionRepo(url: 'https://example.com/index.pb'),
      ]);
      c.ensureDefaultRepo();
      expect(c.extensionRepos.map((r) => r.url), [
        defaultRepoUrl,
        'https://example.com/index.pb',
      ]);
      c.removeExtensionRepo('https://example.com/index.pb');
      expect(c.extensionRepos.map((r) => r.url), [defaultRepoUrl]);
    });
  });
}
