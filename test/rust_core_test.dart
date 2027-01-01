import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/services/bsdiff_patch.dart';
import 'package:pacman_manga/services/rust_core.dart';

/// Same reference-bsdiff fixture as bsdiff_patch_test.dart.
const _patchB64 =
    'QlNESUZGNDBLAAAAAAAAAM0AAAAAAAAA+BgDAAAAAABCWmg5MUFZJlNZvIxUKgAAFMnfeDDAAABAAgBAAEAAAADAAAQAAEAgACGSZBowhTAATSG6y8yCBSG0NP4Q6yKu/i7kinChIXkYqFRCWmg5MUFZJlNZtdbmYAAAxH//wV5mRMEQK2JAmDAE7EgTAgBdiIMgYA6xkGBEC5YyDAigAHQpRkNAABoPU0ADQ00HqaNHqB6nlD0jygyqGgZAAyAAADIwQAABoaHQAQAfTwkAAG8+JIBAIHHxK4dOs2D29sueXPmt36lnOtUVoPYFeE1fgw4Lbb+PJlxKb1OOuO6YmsTx2BjNue58nyNE6RVEhl7gXMXwY8Y9r0xTRwWQgq40wJUypUcIQBAAAA1f38XckU4UJC11uZgAQlpoOTFBWSZTWTTRBJ0AA+eBgAYhHAAgAFCGAE1UDTVIMpBlIOUg7SDtIPUgykHxdyRThQkDTRBJ0A==';

Uint8List oldBytes() => Uint8List.fromList(
  List.generate(200000, (i) => ((i * 1103515245 + 12345) >> 16) & 0xff),
);

void main() {
  // Test environment has no libpacman_core.so: every fast path must
  // fall back to Dart with identical results.
  setUp(() => debugSetRustCore(null));

  test('applyBsdiffFast falls back to Dart without native lib', () {
    final fast = applyBsdiffFast(oldBytes(), base64Decode(_patchB64));
    final dart = applyBsdiff(oldBytes(), base64Decode(_patchB64));
    expect(fast, dart);
    expect(rustCoreVersion(), isNull);
  });

  test('applyBsdiffFast refuses corrupt patch like Dart', () {
    final patch = base64Decode(_patchB64);
    patch[60] ^= 0xff;
    expect(
      () => applyBsdiffFast(oldBytes(), patch),
      throwsA(isA<BsdiffException>()),
    );
  });

  test('sha256FileFast falls back with known digest', () async {
    final dir = await Directory.systemTemp.createTemp('rust-core');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/abc.bin');
    await f.writeAsBytes(utf8.encode('abc'));
    expect(
      await sha256FileFast(f),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });
}
