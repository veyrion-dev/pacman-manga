import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/services/app_update.dart';

Future<void> deleteTempDir(Directory dir) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

String hashOf(List<int> bytes) => sha256.convert(bytes).toString();

UpdateManifest manifest({
  int versionCode = 2002,
  int? patchFrom = 2001,
  bool withPatch = true,
  int minSupported = 0,
}) {
  return UpdateManifest.fromJson({
    'versionName': '1.1.0',
    'package': 'dev.ahmed.pacmanmanga',
    'minSupportedVersionCode': minSupported,
    'releaseNotes': {'ar': 'جديد', 'en': 'New'},
    'abis': {
      'arm64-v8a': {
        'versionCode': versionCode,
        'fullApk': {
          'url': 'https://example.com/app-arm64.apk',
          'size': 100,
          'sha256': 'a' * 64,
        },
        if (withPatch)
          'patch': {
            'url': 'https://example.com/app-arm64.patch',
            'size': 10,
            'sha256': 'b' * 64,
          },
        'patchFromVersionCode': ?patchFrom,
      },
    },
  });
}

class FakePlatform implements UpdatePlatformApi {
  FakePlatform({
    this.patchCode = 0,
    this.cert = 'cert1',
    this.pkg = 'dev.ahmed.pacmanmanga',
    this.versionCode = 2002,
  });

  int patchCode;
  String cert;
  String pkg;
  int versionCode;
  bool patchThrows = false;

  @override
  Future<InstalledInfo> installedInfo() async => const InstalledInfo(
    packageName: 'dev.ahmed.pacmanmanga',
    versionCode: 2001,
    abis: ['arm64-v8a'],
    sourceDir: '/installed/base.apk',
    certSha256: 'cert1',
  );

  @override
  Future<int> patchApk({
    required String oldApkPath,
    required String patchPath,
    required String outPath,
  }) async {
    if (patchThrows) {
      throw PlatformException(code: 'patch-unavailable');
    }
    await File(outPath).writeAsBytes(utf8.encode('new-apk-bytes'));
    return patchCode;
  }

  @override
  Future<InstalledInfo> inspectApk(String path) async => InstalledInfo(
    packageName: pkg,
    versionCode: versionCode,
    abis: const ['arm64-v8a'],
    sourceDir: path,
    certSha256: cert,
  );

  @override
  Future<bool> canInstall() async => true;

  @override
  Future<void> openInstallSettings() async {}

  @override
  Future<void> installApk(String path) async {}

  @override
  Future<int> freeBytes() async => 1 << 30;
}

void main() {
  group('manifest parsing', () {
    test('parses the published contract', () {
      final m = manifest();
      expect(m.versionName, '1.1.0');
      expect(m.packageName, 'dev.ahmed.pacmanmanga');
      expect(m.abis['arm64-v8a']!.patchFromVersionCode, 2001);
      expect(m.notesAr, 'جديد');
    });

    test('rejects corrupt manifests', () {
      expect(() => UpdateManifest.parse('not json'), throwsFormatException);
      expect(
        () => UpdateManifest.parse('{"versionName":"1.1.0","abis":{}}'),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson({
          'versionName': '1.1.0',
          'abis': {
            'arm64-v8a': {
              'versionCode': 2002,
              'fullApk': {
                'url': 'http://insecure.example.com/a.apk',
                'size': 10,
                'sha256': 'a' * 64,
              },
            },
          },
        }),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson({
          'versionName': '1.1.0',
          'abis': {
            'arm64-v8a': {
              'versionCode': 2002,
              'fullApk': {
                'url': 'https://example.com/a.apk',
                'size': 10,
                'sha256': 'not-a-hash',
              },
            },
          },
        }),
        throwsFormatException,
      );
    });
  });

  group('plan selection', () {
    test('patch only on exact versionCode and ABI match', () {
      final plan = planUpdate(
        manifest(),
        installedVersionCode: 2001,
        deviceAbis: ['arm64-v8a'],
      );
      expect(plan.kind, UpdatePlanKind.patch);
    });

    test('version mismatch falls back to full', () {
      final plan = planUpdate(
        manifest(),
        installedVersionCode: 2000,
        deviceAbis: ['arm64-v8a'],
      );
      expect(plan.kind, UpdatePlanKind.full);
      expect(plan.reason, 'patch-version-mismatch');
    });

    test('no patch, below-min-supported and up-to-date', () {
      expect(
        planUpdate(
          manifest(withPatch: false, patchFrom: null),
          installedVersionCode: 2001,
          deviceAbis: ['arm64-v8a'],
        ).kind,
        UpdatePlanKind.full,
      );
      expect(
        planUpdate(
          manifest(minSupported: 2001),
          installedVersionCode: 2000,
          deviceAbis: ['arm64-v8a'],
        ).reason,
        'below-min-supported',
      );
      expect(
        planUpdate(
          manifest(),
          installedVersionCode: 2002,
          deviceAbis: ['arm64-v8a'],
        ).kind,
        UpdatePlanKind.upToDate,
      );
      expect(
        planUpdate(
          manifest(),
          installedVersionCode: 2001,
          deviceAbis: ['x86_64'],
        ).reason,
        'no-matching-abi',
      );
    });
  });

  group('prepare pipeline', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('upd'));
    tearDown(() => deleteTempDir(dir));

    UpdateManifest realManifest() {
      final apkBytes = utf8.encode('new-apk-bytes');
      final patchBytes = utf8.encode('patch!');
      return UpdateManifest.fromJson({
        'versionName': '1.1.0',
        'package': 'dev.ahmed.pacmanmanga',
        'abis': {
          'arm64-v8a': {
            'versionCode': 2002,
            'fullApk': {
              'url': 'https://example.com/app.apk',
              'size': apkBytes.length,
              'sha256': hashOf(apkBytes),
            },
            'patch': {
              'url': 'https://example.com/app.patch',
              'size': patchBytes.length,
              'sha256': hashOf(patchBytes),
            },
            'patchFromVersionCode': 2001,
          },
        },
      });
    }

    Future<File> fakeDownload(
      UpdateArtifact artifact,
      File file, {
      void Function(int received, int total)? onProgress,
    }) async {
      await file.parent.create(recursive: true);
      await file.writeAsBytes(
        utf8.encode(
          artifact.url.endsWith('.patch') ? 'patch!' : 'new-apk-bytes',
        ),
      );
      onProgress?.call(artifact.sizeBytes, artifact.sizeBytes);
      return file;
    }

    const installed = InstalledInfo(
      packageName: 'dev.ahmed.pacmanmanga',
      versionCode: 2001,
      abis: ['arm64-v8a'],
      sourceDir: '/installed/base.apk',
      certSha256: 'cert1',
    );

    test('patch path verifies and returns reconstructed APK', () async {
      final m = realManifest();
      final plan = planUpdate(
        m,
        installedVersionCode: 2001,
        deviceAbis: ['arm64-v8a'],
      );
      final apk = await prepareUpdateApk(
        plan,
        installed,
        platform: FakePlatform(),
        directory: dir,
        downloader: fakeDownload,
        expectedPackage: m.packageName,
      );
      expect(await apk.readAsString(), 'new-apk-bytes');
    });

    test('native patch unavailable falls back to full APK', () async {
      final m = realManifest();
      final plan = planUpdate(
        m,
        installedVersionCode: 2001,
        deviceAbis: ['arm64-v8a'],
      );
      String? fallback;
      final apk = await prepareUpdateApk(
        plan,
        installed,
        platform: FakePlatform()..patchThrows = true,
        directory: dir,
        downloader: fakeDownload,
        onFallback: (code) => fallback = code,
      );
      expect(fallback, 'patch-unavailable');
      expect(await apk.readAsString(), 'new-apk-bytes');
    });

    test('signature mismatch never installs (throws)', () async {
      final m = realManifest();
      final plan = planUpdate(
        m,
        installedVersionCode: 2001,
        deviceAbis: ['arm64-v8a'],
      );
      await expectLater(
        prepareUpdateApk(
          plan,
          installed,
          platform: FakePlatform(cert: 'other-cert'),
          directory: dir,
          downloader: fakeDownload,
        ),
        throwsA(
          isA<UpdateFailure>().having(
            (e) => e.code,
            'code',
            'signature-mismatch',
          ),
        ),
      );
    });

    test('package and version mismatch rejected in verification', () async {
      final m = realManifest();
      final entry = m.abis['arm64-v8a']!;
      final file = File('${dir.path}/candidate.apk')
        ..writeAsBytesSync(utf8.encode('new-apk-bytes'));
      await expectLater(
        verifyCandidateApk(
          file,
          entry,
          installed,
          platform: FakePlatform(pkg: 'dev.other.app'),
        ),
        throwsA(
          isA<UpdateFailure>().having(
            (e) => e.code,
            'code',
            'package-mismatch',
          ),
        ),
      );
      await expectLater(
        verifyCandidateApk(
          file,
          entry,
          installed,
          platform: FakePlatform(versionCode: 9999),
        ),
        throwsA(
          isA<UpdateFailure>().having(
            (e) => e.code,
            'code',
            'version-mismatch',
          ),
        ),
      );
    });
  });

  test('embedded manifest URL is the proposed repo channel', () {
    expect(
      kUpdateManifestUrl,
      'https://github.com/veyrion-dev/pacman-manga/releases/latest/download/update.json',
    );
  });
}
