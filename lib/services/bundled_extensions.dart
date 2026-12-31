import 'dart:convert';
import 'dart:io';

import '../core/models.dart';
import '../core/store.dart';
import 'extension_bridge.dart';

List<BundledExtension> parseBundledManifest(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! Map<String, dynamic>) return const [];
  return ((decoded['extensions'] as List?) ?? const [])
      .whereType<Map<dynamic, dynamic>>()
      .map((e) => BundledExtension.fromJson(Map<String, dynamic>.from(e)))
      .where((e) => e.pkg.isNotEmpty && e.file.isNotEmpty)
      .toList();
}

enum BundledSeedAction { install, update, skip }

/// Pure seeding plan: removed-by-user never resurrects; a newer or
/// equal already-installed copy (bundled or manual) is kept; an older
/// bundled copy updates to the shipped version.
Map<String, BundledSeedAction> planBundledSeed({
  required List<BundledExtension> manifest,
  required List<InstalledExtension> installed,
  required Set<String> removedPkgs,
}) {
  final byPkg = {for (final e in installed) e.pkgName: e};
  return {
    for (final b in manifest)
      b.pkg: removedPkgs.contains(b.pkg)
          ? BundledSeedAction.skip
          : byPkg[b.pkg] == null
          ? BundledSeedAction.install
          : byPkg[b.pkg]!.versionCode >= b.versionCode &&
                byPkg[b.pkg]!.versionCode > 0
          ? BundledSeedAction.skip
          : BundledSeedAction.update,
  };
}

/// Seed bundled extensions: create/update installed records and
/// register their sources immediately (offline, no download). The APK
/// itself is extracted from assets and loaded lazily on first use by
/// [ExtensionBridge.ensureBundledLoaded], so startup stays fast with
/// hundreds of bundled sources.
Future<int> seedBundledExtensions({
  required AppController controller,
  required ExtensionBridge bridge,
  required List<BundledExtension> manifest,
  required Directory docsDir,
}) async {
  final plan = planBundledSeed(
    manifest: manifest,
    installed: controller.installedExtensions,
    removedPkgs: controller.settings.removedBundledPkgs.toSet(),
  );
  if (manifest.length > controller.bundledManifest.length) {
    controller.bundledManifest = manifest;
  }
  var seeded = 0;
  for (final b in manifest) {
    controller.bundledNames[b.pkg] = b.name;
    final action = plan[b.pkg]!;
    final targetPath = '${docsDir.path}/bundled-exts/${b.file}';
    bridge.registerBundled(
      pkg: b.pkg,
      assetPath: b.assetPath,
      filePath: targetPath,
      sha256: b.sha256,
    );
    if (action == BundledSeedAction.skip) {
      // Keep existing record/sources registered.
      final existing = controller.installedExtensions
          .where((e) => e.pkgName == b.pkg)
          .firstOrNull;
      if (existing != null) {
        for (final source in sourcesOfExtension(bridge, existing)) {
          controller.sources[source.id] = source;
        }
      }
      continue;
    }
    if (action == BundledSeedAction.update) {
      // Drop the extracted older APK so first use re-extracts the new one.
      final old = File(targetPath);
      try {
        if (await old.exists()) {
          await old.setWritableForDelete();
          await old.delete();
        }
      } catch (_) {
        // Extraction overwrites on first use anyway.
      }
    }
    final record = InstalledExtension(
      pkgName: b.pkg,
      name: b.name,
      versionName: b.versionName,
      versionCode: b.versionCode,
      path: targetPath,
      bundled: true,
      iconUrl: b.iconUrl,
      sources: [
        for (final s in b.sources)
          {...s, 'supportsLatest': s['supportsLatest'] ?? true},
      ],
    );
    // Direct list update + one persist at the end: upserting 330
    // records one by one would queue 330 full-store saves at startup.
    controller.installedExtensions
      ..removeWhere((e) => e.pkgName == record.pkgName)
      ..add(record);
    for (final source in sourcesOfExtension(bridge, record)) {
      controller.sources[source.id] = source;
    }
    seeded++;
  }
  if (seeded > 0) controller.touch();
  return seeded;
}

extension on File {
  Future<void> setWritableForDelete() async {
    // Extracted extension APKs are made read-only by the native host
    // (Android 14+ dynamic-code rule); chmod back before deleting.
    if (Platform.isAndroid || Platform.isLinux || Platform.isMacOS) {
      await Process.run('chmod', ['u+w', path]);
    }
  }
}
