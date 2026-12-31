import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/models.dart';
import '../core/source.dart';
import '../core/store.dart';
import 'local_source.dart' show sanitizeDirName;

enum DownloadStatus { queued, downloading, paused, failed, done }

class DownloadTask {
  DownloadTask({required this.manga, required this.chapter});

  final MangaItem manga;
  final ChapterItem chapter;
  DownloadStatus status = DownloadStatus.queued;
  int pagesDone = 0;
  int pagesTotal = 0;
  String error = '';

  String get id => chapter.id;
  double get progress =>
      pagesTotal == 0 ? 0 : (pagesDone / pagesTotal).clamp(0, 1);
}

/// Chapter download queue with pause/resume/cancel/retry.
///
/// Pages land in `root/downloads/<manga>/<chapter>/NNN.<ext>` with a
/// meta.json; partial downloads keep finished pages so resume continues
/// where it stopped. One chapter downloads at a time (upstream default
/// behaviour for a single source), the rest wait in the queue.
class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required this.controller,
    required this.root,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final AppController controller;
  final Directory root;
  final http.Client _client;

  final List<DownloadTask> tasks = [];
  DownloadTask? _active;
  bool _pauseRequested = false;
  bool _cancelRequested = false;

  Directory get _downloadsDir => Directory('${root.path}/downloads');

  Directory chapterDir(MangaItem manga, ChapterItem chapter) => Directory(
    '${_downloadsDir.path}/${sanitizeDirName(manga.title)}'
    '/${sanitizeDirName(chapter.name)}',
  );

  bool isQueued(String chapterId) => tasks.any((t) => t.id == chapterId);

  DownloadTask? taskFor(String chapterId) {
    for (final t in tasks) {
      if (t.id == chapterId) return t;
    }
    return null;
  }

  void enqueue(MangaItem manga, ChapterItem chapter) {
    if (chapter.downloaded || isQueued(chapter.id)) return;
    tasks.add(DownloadTask(manga: manga, chapter: chapter));
    notifyListeners();
    unawaited(_pump());
  }

  void pause(String chapterId) {
    final task = taskFor(chapterId);
    if (task == null) return;
    if (identical(task, _active)) {
      _pauseRequested = true;
    } else {
      task.status = DownloadStatus.paused;
      notifyListeners();
    }
  }

  void resume(String chapterId) {
    final task = taskFor(chapterId);
    if (task == null) return;
    if (task.status == DownloadStatus.paused ||
        task.status == DownloadStatus.failed) {
      task.status = DownloadStatus.queued;
      task.error = '';
      notifyListeners();
      unawaited(_pump());
    }
  }

  void retry(String chapterId) => resume(chapterId);

  Future<void> cancel(String chapterId) async {
    final task = taskFor(chapterId);
    if (task == null) return;
    if (identical(task, _active)) {
      _cancelRequested = true;
      return;
    }
    tasks.remove(task);
    await _deletePartial(task);
    notifyListeners();
  }

  Future<void> _deletePartial(DownloadTask task) async {
    final dir = chapterDir(task.manga, task.chapter);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> _pump() async {
    if (_active != null) return;
    DownloadTask? next;
    for (final t in tasks) {
      if (t.status == DownloadStatus.queued) {
        next = t;
        break;
      }
    }
    if (next == null) return;
    _active = next;
    _pauseRequested = false;
    _cancelRequested = false;
    next.status = DownloadStatus.downloading;
    next.error = '';
    notifyListeners();
    try {
      await _download(next);
    } catch (e) {
      if (_cancelRequested) {
        tasks.remove(next);
        await _deletePartial(next);
      } else if (_pauseRequested) {
        next.status = DownloadStatus.paused;
      } else {
        next.status = DownloadStatus.failed;
        next.error = e is SourceException ? e.detail : '$e';
      }
    } finally {
      _active = null;
      notifyListeners();
      unawaited(_pump());
    }
  }

  Future<void> _download(DownloadTask task) async {
    final source = controller.sources[task.manga.sourceId];
    if (source == null) {
      throw SourceException(
        SourceErrorKind.notFound,
        'Source ${task.manga.sourceId} is not installed',
      );
    }
    final pages = await source.pages(task.chapter);
    if (pages.isEmpty) {
      throw const SourceException(
        SourceErrorKind.parse,
        'Chapter has no pages',
      );
    }
    task.pagesTotal = pages.length;
    final dir = chapterDir(task.manga, task.chapter);
    await dir.create(recursive: true);
    await File('${dir.path}/meta.json').writeAsString(
      jsonEncode({
        'mangaId': task.manga.id,
        'chapterId': task.chapter.id,
        'title': task.manga.title,
        'chapter': task.chapter.name,
        'pages': pages.length,
      }),
    );
    task.pagesDone = 0;
    for (final page in pages) {
      if (_pauseRequested || _cancelRequested) {
        throw const SourceException(SourceErrorKind.unknown, 'interrupted');
      }
      final ext = _extensionFor(page);
      final target = File(
        '${dir.path}/${(page.index + 1).toString().padLeft(3, '0')}.$ext',
      );
      if (!await target.exists() || await target.length() == 0) {
        if (page.isLocal) {
          await File(page.filePath).copy(target.path);
        } else {
          await _downloadPage(page, target);
        }
      }
      task.pagesDone++;
      notifyListeners();
    }
    task.chapter.downloaded = true;
    task.chapter.pagesCount = pages.length;
    task.status = DownloadStatus.done;
    tasks.remove(task);
    controller.touch();
  }

  Future<void> _downloadPage(PageItem page, File target) async {
    final http.Response response;
    try {
      response = await _client
          .get(
            Uri.parse(page.imageUrl),
            headers: {'User-Agent': 'PacManManga/1.0', ...page.headers},
          )
          .timeout(const Duration(seconds: 60));
    } on SocketException catch (e) {
      throw SourceException(SourceErrorKind.network, e.message);
    } on http.ClientException catch (e) {
      throw SourceException(SourceErrorKind.network, e.message);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SourceException(
        SourceErrorKind.http,
        'Page HTTP ${response.statusCode}',
      );
    }
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(response.bodyBytes, flush: true);
    await tmp.rename(target.path);
  }

  String _extensionFor(PageItem page) {
    final raw = page.isLocal ? page.filePath : page.imageUrl;
    final clean = raw.split('?').first;
    final dot = clean.lastIndexOf('.');
    if (dot > 0) {
      final ext = clean.substring(dot + 1).toLowerCase();
      if (ext.length <= 5 && RegExp(r'^[a-z0-9]+$').hasMatch(ext)) {
        return ext;
      }
    }
    return 'jpg';
  }

  /// Local pages for a downloaded chapter, or null when not downloaded.
  Future<List<PageItem>?> downloadedPages(
    MangaItem manga,
    ChapterItem chapter,
  ) async {
    final dir = chapterDir(manga, chapter);
    if (!await dir.exists()) return null;
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File && !entity.path.endsWith('meta.json')) {
        files.add(entity);
      }
    }
    if (files.isEmpty) return null;
    files.sort((a, b) => naturalCompare(a.path, b.path));
    return [
      for (var i = 0; i < files.length; i++)
        PageItem(index: i, filePath: files[i].path),
    ];
  }

  Future<void> deleteDownload(MangaItem manga, ChapterItem chapter) async {
    final dir = chapterDir(manga, chapter);
    if (await dir.exists()) await dir.delete(recursive: true);
    chapter.downloaded = false;
    controller.touch();
    notifyListeners();
  }

  /// Total bytes used by downloads + local imports.
  Future<int> storageUsageBytes() async {
    var total = 0;
    for (final name in ['downloads', 'local']) {
      final dir = Directory('${root.path}/$name');
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File) total += await entity.length();
      }
    }
    return total;
  }
}
