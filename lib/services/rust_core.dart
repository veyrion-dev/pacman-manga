/// Rust core (rust/pacman_core) via dart:ffi — CPU-bound hot paths
/// only: BSDIFF40 patch apply and SHA-256. Chosen over
/// flutter_rust_bridge: the ABI is four functions, so direct FFI
/// avoids a codegen dependency and generated-code drift.
///
/// Every entry point falls back to the pure-Dart implementation when
/// the native library is missing (tests, desktop, a build without
/// the Rust step) or returns an error, so behaviour never depends
/// on the .so being present. Callers still hash-verify results.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:ffi/ffi.dart';

import 'bsdiff_patch.dart';

typedef _VersionC = Pointer<Utf8> Function();
typedef _ApplyC = Int64 Function(
  Pointer<Uint8>,
  Size,
  Pointer<Uint8>,
  Size,
  Pointer<Uint8>,
  Size,
);
typedef _ApplyDart = int Function(
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  int,
);
typedef _ShaNewC = Pointer<Void> Function();
typedef _ShaUpdateC = Void Function(Pointer<Void>, Pointer<Uint8>, Size);
typedef _ShaUpdateDart = void Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _ShaFinalC = Void Function(Pointer<Void>, Pointer<Uint8>);
typedef _ShaFinalDart = void Function(Pointer<Void>, Pointer<Uint8>);
typedef _ShaFreeC = Void Function(Pointer<Void>);
typedef _ShaFreeDart = void Function(Pointer<Void>);

class RustCore {
  RustCore._(DynamicLibrary lib)
    : _version = lib.lookupFunction<_VersionC, _VersionC>('pm_core_version'),
      _apply = lib.lookupFunction<_ApplyC, _ApplyDart>('pm_bsdiff_apply'),
      _shaNew = lib.lookupFunction<_ShaNewC, _ShaNewC>('pm_sha256_new'),
      _shaUpdate = lib.lookupFunction<_ShaUpdateC, _ShaUpdateDart>(
        'pm_sha256_update',
      ),
      _shaFinal = lib.lookupFunction<_ShaFinalC, _ShaFinalDart>(
        'pm_sha256_final',
      ),
      _shaFree = lib.lookupFunction<_ShaFreeC, _ShaFreeDart>('pm_sha256_free');

  final _VersionC _version;
  final _ApplyDart _apply;
  final _ShaNewC _shaNew;
  final _ShaUpdateDart _shaUpdate;
  final _ShaFinalDart _shaFinal;
  final _ShaFreeDart _shaFree;

  String get version => _version().toDartString();

  /// Returns reconstructed bytes, or null on any native failure.
  Uint8List? bsdiffApply(Uint8List oldBytes, Uint8List patch) {
    if (patch.length < 32) return null;
    // newSize lives in the BSDIFF40 header (offtin at offset 24).
    var newSize = patch[31] & 0x7f;
    for (var i = 30; i >= 24; i--) {
      newSize = newSize * 256 + patch[i];
    }
    if (patch[31] & 0x80 != 0 || newSize <= 0) return null;
    final oldPtr = malloc<Uint8>(oldBytes.length);
    final patchPtr = malloc<Uint8>(patch.length);
    final outPtr = malloc<Uint8>(newSize);
    try {
      oldPtr.asTypedList(oldBytes.length).setAll(0, oldBytes);
      patchPtr.asTypedList(patch.length).setAll(0, patch);
      final written = _apply(
        oldPtr,
        oldBytes.length,
        patchPtr,
        patch.length,
        outPtr,
        newSize,
      );
      if (written != newSize) return null;
      return Uint8List.fromList(outPtr.asTypedList(newSize));
    } finally {
      malloc.free(oldPtr);
      malloc.free(patchPtr);
      malloc.free(outPtr);
    }
  }

  /// Streaming SHA-256 hex of [file], or null on native failure.
  Future<String?> sha256File(File file) async {
    final ctx = _shaNew();
    if (ctx == nullptr) return null;
    var finalized = false;
    try {
      await for (final chunk in file.openRead()) {
        final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
        final ptr = malloc<Uint8>(bytes.length);
        try {
          ptr.asTypedList(bytes.length).setAll(0, bytes);
          _shaUpdate(ctx, ptr, bytes.length);
        } finally {
          malloc.free(ptr);
        }
      }
      final out = malloc<Uint8>(32);
      try {
        _shaFinal(ctx, out);
        finalized = true;
        return out
            .asTypedList(32)
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
      } finally {
        malloc.free(out);
      }
    } catch (_) {
      return null;
    } finally {
      if (!finalized) _shaFree(ctx);
    }
  }
}

RustCore? _core;
bool _triedLoad = false;

/// Test seam: inject a core (or null) without touching the loader.
void debugSetRustCore(RustCore? core) {
  _core = core;
  _triedLoad = true;
}

/// The loaded Rust core, or null when unavailable (always safe).
RustCore? rustCore() {
  if (_triedLoad) return _core;
  _triedLoad = true;
  try {
    final lib = Platform.isAndroid || Platform.isLinux
        ? DynamicLibrary.open('libpacman_core.so')
        : null;
    if (lib != null) _core = RustCore._(lib);
  } catch (_) {
    _core = null;
  }
  return _core;
}

String? rustCoreVersion() => rustCore()?.version;

/// BSDIFF40 apply: Rust when available, pure Dart otherwise. Throws
/// [BsdiffException] exactly like [applyBsdiff] on corrupt patches.
Uint8List applyBsdiffFast(Uint8List oldBytes, Uint8List patch) {
  final core = rustCore();
  if (core != null) {
    final rebuilt = core.bsdiffApply(oldBytes, patch);
    if (rebuilt != null) return rebuilt;
    // Native refused: let Dart be the judge (same verdict expected,
    // and its exception type is what callers already handle).
  }
  return applyBsdiff(oldBytes, patch);
}

/// SHA-256 hex of [file]: Rust streaming when available, Dart crypto
/// otherwise. Identical digest either way.
Future<String> sha256FileFast(File file) async {
  final core = rustCore();
  if (core != null) {
    final digest = await core.sha256File(file);
    if (digest != null) return digest;
  }
  return (await crypto.sha256.bind(file.openRead()).first).toString();
}
