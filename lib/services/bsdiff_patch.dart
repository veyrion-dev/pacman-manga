/// Whole-file bsdiff (BSDIFF40) patch application in pure Dart.
///
/// Why not ApkDiffPatch ZipDiff: its ZipPatch zeroes alignment-padding
/// extra fields, so a patch against a signed, zipaligned APK never
/// reconstructs byte-for-byte and CI rightly refused to publish it —
/// every update fell back to the full ~60 MB APK. A whole-file binary
/// diff reconstructs the exact signed bytes regardless of zip layout,
/// and measured 5.6 MB for the v1.1.0 -> v1.2.0 arm64 update (icons +
/// image cache) versus the 63 MB full APK.
///
/// Patches are generated in CI with the reference `bsdiff` tool and
/// verified there by `bspatch` + byte compare before publishing. The
/// updater additionally verifies patch SHA-256 before applying and
/// reconstructed-APK SHA-256/package/version/certificate after, so a
/// corrupt or mismatched patch is refused and falls back to full.
library;

import 'dart:typed_data';

import 'package:archive/archive.dart';

class BsdiffException implements Exception {
  const BsdiffException(this.message);
  final String message;
  @override
  String toString() => 'BsdiffException($message)';
}

/// bsdiff's offtin: little-endian sign-magnitude 64-bit.
int _offtin(Uint8List b, int offset) {
  var value = b[offset + 7] & 0x7f;
  for (var i = 6; i >= 0; i--) {
    value = value * 256 + b[offset + i];
  }
  return (b[offset + 7] & 0x80) != 0 ? -value : value;
}

Uint8List _bunzip(Uint8List data, String what) {
  try {
    return BZip2Decoder().decodeBytes(data, verify: true);
  } catch (_) {
    throw BsdiffException('corrupt $what block');
  }
}

/// Applies a BSDIFF40 [patch] to [oldBytes], returning the exact new
/// bytes. Throws [BsdiffException] on any structural corruption;
/// callers must still hash-verify the result before trusting it.
Uint8List applyBsdiff(Uint8List oldBytes, Uint8List patch) {
  if (patch.length < 32 ||
      String.fromCharCodes(patch.sublist(0, 8)) != 'BSDIFF40') {
    throw const BsdiffException('not a BSDIFF40 patch');
  }
  final ctrlLen = _offtin(patch, 8);
  final diffLen = _offtin(patch, 16);
  final newSize = _offtin(patch, 24);
  if (ctrlLen < 0 ||
      diffLen < 0 ||
      newSize < 0 ||
      32 + ctrlLen + diffLen > patch.length) {
    throw const BsdiffException('bad patch header');
  }
  final ctrl = _bunzip(
    Uint8List.sublistView(patch, 32, 32 + ctrlLen),
    'control',
  );
  final diff = _bunzip(
    Uint8List.sublistView(patch, 32 + ctrlLen, 32 + ctrlLen + diffLen),
    'diff',
  );
  final extra = _bunzip(
    Uint8List.sublistView(patch, 32 + ctrlLen + diffLen),
    'extra',
  );
  if (ctrl.length % 24 != 0) {
    throw const BsdiffException('bad control block');
  }

  final out = Uint8List(newSize);
  var oldPos = 0;
  var newPos = 0;
  var diffPos = 0;
  var extraPos = 0;
  for (var c = 0; c < ctrl.length; c += 24) {
    final x = _offtin(ctrl, c); // diff bytes to add
    final y = _offtin(ctrl, c + 8); // extra bytes to copy
    final z = _offtin(ctrl, c + 16); // old-position seek
    if (x < 0 || y < 0) throw const BsdiffException('negative length');
    if (newPos + x > newSize || diffPos + x > diff.length) {
      throw const BsdiffException('diff overrun');
    }
    for (var i = 0; i < x; i++) {
      final oldByte = (oldPos + i >= 0 && oldPos + i < oldBytes.length)
          ? oldBytes[oldPos + i]
          : 0;
      out[newPos + i] = (oldByte + diff[diffPos + i]) & 0xff;
    }
    newPos += x;
    oldPos += x;
    diffPos += x;
    if (newPos + y > newSize || extraPos + y > extra.length) {
      throw const BsdiffException('extra overrun');
    }
    out.setRange(newPos, newPos + y, extra, extraPos);
    newPos += y;
    extraPos += y;
    oldPos += z;
  }
  if (newPos != newSize) {
    throw const BsdiffException('patch does not fill new file');
  }
  return out;
}
