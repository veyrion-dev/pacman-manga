import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'rust_core.dart';

/// Browser-like UA: several source CDNs throttle/block unknown app UAs,
/// which made covers crawl compared with Mihon (OkHttp + source headers).
const kBrowserUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36';

/// Headers for a source image: browser UA + Referer (source home when
/// known, else the image origin) + any source-provided headers.
Map<String, String> imageHeadersFor(
  String url, [
  Map<String, String> extra = const {},
]) {
  final uri = Uri.tryParse(url);
  return {
    'User-Agent': kBrowserUserAgent,
    if (uri != null && uri.hasScheme) 'Referer': '${uri.scheme}://${uri.host}/',
    ...extra,
  };
}

/// Cache key includes URL + headers (Mihon/Coil key on the request).
String imageCacheKey(String url, Map<String, String> headers) {
  final sorted = headers.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  return sha256
      .convert(
        utf8.encode(
          '$url\n${sorted.map((e) => '${e.key}:${e.value}').join('\n')}',
        ),
      )
      .toString();
}

/// Bounded-concurrency task queue with priority: lower [priority] runs
/// first. Used by covers (cap 6) and reader pages (cap 3, in order).
class PriorityQueue {
  PriorityQueue(this.maxConcurrent);
  final int maxConcurrent;
  int _running = 0;
  final List<({int priority, int seq, Future<void> Function() run})> _pending =
      [];
  int _seq = 0;

  int get running => _running;
  int get pendingCount => _pending.length;

  Future<T> add<T>(Future<T> Function() task, {int priority = 0}) {
    final completer = Completer<T>();
    _pending.add((
      priority: priority,
      seq: _seq++,
      run: () async {
        try {
          completer.complete(await task());
        } catch (e, st) {
          completer.completeError(e, st);
        }
      },
    ));
    _pump();
    return completer.future;
  }

  void _pump() {
    while (_running < maxConcurrent && _pending.isNotEmpty) {
      _pending.sort((a, b) {
        final p = a.priority.compareTo(b.priority);
        return p != 0 ? p : a.seq.compareTo(b.seq);
      });
      final next = _pending.removeAt(0);
      _running++;
      unawaited(
        next.run().whenComplete(() {
          _running--;
          _pump();
        }),
      );
    }
  }
}

/// Thrown by [ImageCacheService.fileFor] in cache-only mode when the
/// image is not already on disk. Callers show a placeholder; no
/// network request was made.
class ImageCacheMissException implements Exception {
  const ImageCacheMissException(this.url);
  final String url;
  @override
  String toString() => 'ImageCacheMissException($url)';
}

/// Disk + in-flight image cache. Covers/pages survive scrolling and
/// app restarts (previously Image.network memory-only, refetched all).
class ImageCacheService {
  ImageCacheService({this.dir, this.maxConcurrent = 6});

  /// Injected cache directory (tests); null uses the app cache dir.
  final Directory? dir;
  final int maxConcurrent;
  Directory? _resolvedDir;
  late final PriorityQueue _queue = PriorityQueue(maxConcurrent);
  final Map<String, Future<File>> _inFlight = {};

  Future<Directory> _cacheDir() async {
    if (dir != null) {
      await dir!.create(recursive: true);
      return dir!;
    }
    if (_resolvedDir != null) return _resolvedDir!;
    final base = await getApplicationCacheDirectory();
    _resolvedDir = Directory('${base.path}/image-cache');
    await _resolvedDir!.create(recursive: true);
    return _resolvedDir!;
  }

  /// The cached file for [url], or null when it is not on disk.
  /// Never touches the network.
  Future<File?> cachedFile(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final dir = await _cacheDir();
    final key = imageCacheKey(url, imageHeadersFor(url, headers));
    final file = File('${dir.path}/$key.img');
    return await file.exists() && await file.length() > 0 ? file : null;
  }

  /// Cached-or-fetched image file. With [cacheOnly] (data saver) a
  /// cache miss throws [ImageCacheMissException] immediately and no
  /// network request is made; the caller shows a placeholder.
  Future<File> fileFor(
    String url, {
    Map<String, String> headers = const {},
    int priority = 0,
    bool cacheOnly = false,
    int thumbnailWidth = 0,
  }) async {
    if (cacheOnly) {
      final cached = await cachedFile(url, headers: headers);
      if (cached != null) {
        return thumbnailWidth > 0 ? _thumbnail(cached, thumbnailWidth) : cached;
      }
      throw ImageCacheMissException(url);
    }
    final merged = imageHeadersFor(url, headers);
    final key = imageCacheKey(url, merged);
    final file = await _inFlight.putIfAbsent(
      key,
      () =>
          _queue.add(() => _fetch(url, merged, key), priority: priority)
            ..whenComplete(() => _inFlight.remove(key)),
    );
    return thumbnailWidth > 0 ? _thumbnail(file, thumbnailWidth) : file;
  }

  /// Rust-decoded/resized cover thumbnail cached beside the original;
  /// any failure (WebP, no .so) returns the original file and the
  /// Flutter codec + cacheWidth handles it as before.
  Future<File> _thumbnail(File original, int width) async {
    try {
      final thumb = File('${original.path}.thumb$width.jpg');
      if (await thumb.exists() && await thumb.length() > 0) return thumb;
      final bytes = await original.readAsBytes();
      if (bytes.length < 512 * 1024) return original;
      final out = rustAccel('pm_cover_thumbnail', bytes, arg: width);
      if (out == null || out.isEmpty) return original;
      await thumb.writeAsBytes(out, flush: true);
      return thumb;
    } catch (_) {
      return original;
    }
  }

  /// Total bytes currently held in the image cache.
  Future<int> cacheSizeBytes() async {
    final dir = await _cacheDir();
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) total += await entity.length();
    }
    return total;
  }

  /// Deletes every cached image (the cache directory itself stays).
  Future<void> clearCache() async {
    final dir = await _cacheDir();
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      await entity.delete(recursive: true);
    }
  }

  Future<File> _fetch(
    String url,
    Map<String, String> headers,
    String key,
  ) async {
    final dir = await _cacheDir();
    final file = File('${dir.path}/$key.img');
    if (await file.exists() && await file.length() > 0) return file;
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 15);
        try {
          final request = await client.getUrl(Uri.parse(url));
          headers.forEach(request.headers.set);
          final response = await request.close().timeout(
            const Duration(seconds: 30),
          );
          if (response.statusCode != 200) {
            throw HttpException(
              'HTTP ${response.statusCode}',
              uri: Uri.parse(url),
            );
          }
          final tmp = File('${file.path}.part');
          await response.pipe(tmp.openWrite());
          if (await tmp.length() == 0) throw const HttpException('empty image');
          await tmp.rename(file.path);
          return file;
        } finally {
          client.close(force: true);
        }
      } catch (e) {
        lastError = e;
        if (attempt < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 400 * (attempt + 1)),
          );
        }
      }
    }
    throw lastError ?? const HttpException('image fetch failed');
  }
}

final appImageCache = ImageCacheService();

/// Reader page queue: strictly max 3 parallel, nearest current page first.
final readerPageQueue = PriorityQueue(3);
