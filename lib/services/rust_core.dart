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

import 'dart:convert';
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

// ---------- v1.10.0 acceleration (cover/epub/search/audio/subtitle) ----------

typedef _AccelC = Int32 Function(
  Pointer<Uint8>,
  Size,
  Uint32,
  Pointer<Pointer<Uint8>>,
  Pointer<Size>,
  Pointer<Size>,
);
typedef _AccelDart = int Function(
  Pointer<Uint8>,
  int,
  int,
  Pointer<Pointer<Uint8>>,
  Pointer<Size>,
  Pointer<Size>,
);
typedef _SearchC = Int32 Function(
  Pointer<Uint8>,
  Size,
  Pointer<Uint8>,
  Size,
  Pointer<Pointer<Uint8>>,
  Pointer<Size>,
  Pointer<Size>,
);
typedef _SearchDart = int Function(
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  int,
  Pointer<Pointer<Uint8>>,
  Pointer<Size>,
  Pointer<Size>,
);
typedef _BufFreeC = Void Function(Pointer<Uint8>, Size, Size);
typedef _BufFreeDart = void Function(Pointer<Uint8>, int, int);

DynamicLibrary? _accelLib;
bool _accelTried = false;

DynamicLibrary? _lib() {
  if (_accelTried) return _accelLib;
  _accelTried = true;
  try {
    if (Platform.isAndroid || Platform.isLinux) {
      _accelLib = DynamicLibrary.open('libpacman_core.so');
    }
  } catch (_) {
    _accelLib = null;
  }
  return _accelLib;
}

Uint8List? _takeBuffer(
  Pointer<Pointer<Uint8>> outPtr,
  Pointer<Size> outLen,
  Pointer<Size> outCap,
) {
  final ptr = outPtr.value;
  final len = outLen.value;
  final cap = outCap.value;
  if (ptr == nullptr || cap == 0) return null;
  try {
    return Uint8List.fromList(ptr.asTypedList(len));
  } finally {
    _lib()!.lookupFunction<_BufFreeC, _BufFreeDart>('pm_buffer_free')(
      ptr,
      len,
      cap,
    );
  }
}

/// Generic Rust accel call. Null = run the Dart fallback.
Uint8List? rustAccel(String symbol, Uint8List data, {int arg = 0}) {
  final lib = _lib();
  if (lib == null || data.isEmpty) return null;
  final dataPtr = malloc<Uint8>(data.length);
  final outPtr = malloc<Pointer<Uint8>>();
  final outLen = malloc<Size>();
  final outCap = malloc<Size>();
  try {
    dataPtr.asTypedList(data.length).setAll(0, data);
    final fn = lib.lookupFunction<_AccelC, _AccelDart>(symbol);
    final rc = fn(dataPtr, data.length, arg, outPtr, outLen, outCap);
    if (rc != 0) return null;
    return _takeBuffer(outPtr, outLen, outCap);
  } catch (_) {
    return null;
  } finally {
    malloc.free(dataPtr);
    malloc.free(outPtr);
    malloc.free(outLen);
    malloc.free(outCap);
  }
}

/// Ranked local search indices via Rust, or null for Dart fallback.
List<int>? rustSearchTitles(List<String> titles, String query) {
  final lib = _lib();
  if (lib == null || titles.isEmpty || query.trim().isEmpty) return null;
  final titlesBytes = _utf8(titles.join('\n'));
  final queryBytes = _utf8(query);
  final tPtr = malloc<Uint8>(titlesBytes.length);
  final qPtr = malloc<Uint8>(queryBytes.length);
  final outPtr = malloc<Pointer<Uint8>>();
  final outLen = malloc<Size>();
  final outCap = malloc<Size>();
  try {
    tPtr.asTypedList(titlesBytes.length).setAll(0, titlesBytes);
    qPtr.asTypedList(queryBytes.length).setAll(0, queryBytes);
    final fn = lib.lookupFunction<_SearchC, _SearchDart>('pm_search_titles');
    final rc = fn(
      tPtr,
      titlesBytes.length,
      qPtr,
      queryBytes.length,
      outPtr,
      outLen,
      outCap,
    );
    if (rc != 0) return null;
    final packed = _takeBuffer(outPtr, outLen, outCap);
    if (packed == null) return null;
    final view = ByteData.sublistView(packed);
    return [
      for (var i = 0; i + 4 <= packed.length; i += 4)
        view.getUint32(i, Endian.little),
    ];
  } catch (_) {
    return null;
  } finally {
    malloc.free(tPtr);
    malloc.free(qPtr);
    malloc.free(outPtr);
    malloc.free(outLen);
    malloc.free(outCap);
  }
}

Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

/// Arabic/English normalized Dart fallback ranking (same rules as
/// Rust): exact, prefix, word-prefix, substring.
List<int> dartSearchTitles(List<String> titles, String query) {
  String norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[ً-ٰٟـ]'), '')
      .replaceAll(RegExp(r'[إأآٱ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll(RegExp(r'[ىئ]'), 'ي')
      .replaceAll('ؤ', 'و')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
  final q = norm(query);
  if (q.isEmpty) return const [];
  final scored = <(int, int)>[];
  for (var i = 0; i < titles.length; i++) {
    final t = norm(titles[i]);
    final rank = t == q
        ? 0
        : t.startsWith(q)
        ? 1
        : t.split(' ').any((w) => w.startsWith(q))
        ? 2
        : t.contains(q)
        ? 3
        : -1;
    if (rank >= 0) scored.add((rank, i));
  }
  scored.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return [for (final s in scored) s.$2];
}

/// Local search: Rust when available, Dart otherwise.
List<int> searchTitlesFast(List<String> titles, String query) =>
    rustSearchTitles(titles, query) ?? dartSearchTitles(titles, query);
