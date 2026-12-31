import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import '../core/models.dart';
import '../core/source.dart';

/// Image extensions accepted as manga pages / covers.
const imageExtensions = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'avif'};

bool isImageName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return imageExtensions.contains(name.substring(dot + 1).toLowerCase());
}

/// Make a filesystem-safe directory name from a title. Keeps Arabic and
/// other letters; strips path separators and control characters.
String sanitizeDirName(String name) {
  var clean = name
      .replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^\.+|\.+$'), '')
      .trim();
  if (clean.isEmpty) clean = 'Untitled';
  if (clean.length > 80) clean = clean.substring(0, 80).trim();
  return clean;
}

String _baseName(String path) =>
    path.split(Platform.pathSeparator).last.split('/').last;

String _stem(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot > 0 ? fileName.substring(0, dot) : fileName;
}

/// Local source: manga imported from CBZ/ZIP archives or loose images.
///
/// Layout under [root]:
/// ```
/// root/local/<mangaDir>/meta.json        {title, author, description}
/// root/local/<mangaDir>/cover.<ext>      optional cover image
/// root/local/<mangaDir>/<chapterDir>/*   page images, one folder/chapter
/// root/local/<mangaDir>/*.<image>        loose images = single "Chapter 1"
/// ```
/// The manga's sourceMangaId is its (unique, sanitized) directory name.
class LocalSource implements MangaSource {
  LocalSource({required this.root});

  /// App documents root; local manga live in `root/local`.
  final Directory root;

  Directory get _localDir => Directory('${root.path}/local');

  @override
  String get id => 'local';

  @override
  String get name => 'Local source';

  @override
  String get lang => 'all';

  @override
  String get pkgName => '';

  @override
  bool get supportsLatest => false;

  @override
  bool get isOnline => false;

  Future<List<MangaItem>> _listAll() async {
    final dir = _localDir;
    if (!await dir.exists()) return const [];
    final items = <MangaItem>[];
    await for (final entity in dir.list()) {
      if (entity is Directory) items.add(await _readManga(entity));
    }
    items.sort((a, b) => naturalCompare(a.title, b.title));
    return items;
  }

  Future<MangaItem> _readManga(Directory mangaDir) async {
    final dirName = _baseName(mangaDir.path);
    var title = dirName;
    var author = '';
    var description = '';
    final metaFile = File('${mangaDir.path}/meta.json');
    if (await metaFile.exists()) {
      try {
        final decoded = jsonDecode(await metaFile.readAsString());
        if (decoded is Map) {
          title = (decoded['title'] as String?)?.trim().isNotEmpty == true
              ? decoded['title'] as String
              : title;
          author = decoded['author'] as String? ?? '';
          description = decoded['description'] as String? ?? '';
        }
      } on FormatException {
        // Broken meta.json: fall back to the directory name.
      }
    }
    return MangaItem(
      sourceId: id,
      sourceMangaId: dirName,
      title: title,
      author: author,
      description: description,
      coverPath: await _coverPath(mangaDir),
      initialized: true,
    );
  }

  /// cover.* if present, else the first page image found.
  Future<String> _coverPath(Directory mangaDir) async {
    if (!await mangaDir.exists()) return '';
    final loose = <File>[];
    final chapterDirs = <Directory>[];
    await for (final entity in mangaDir.list()) {
      if (entity is File && isImageName(_baseName(entity.path))) {
        if (_stem(_baseName(entity.path)).toLowerCase() == 'cover') {
          return entity.path;
        }
        loose.add(entity);
      } else if (entity is Directory) {
        chapterDirs.add(entity);
      }
    }
    if (loose.isNotEmpty) {
      loose.sort(
        (a, b) => naturalCompare(_baseName(a.path), _baseName(b.path)),
      );
      return loose.first.path;
    }
    chapterDirs.sort(
      (a, b) => naturalCompare(_baseName(a.path), _baseName(b.path)),
    );
    for (final chapterDir in chapterDirs) {
      final pages = await _imageFiles(chapterDir);
      if (pages.isNotEmpty) return pages.first.path;
    }
    return '';
  }

  Future<List<File>> _imageFiles(Directory dir) async {
    if (!await dir.exists()) return const [];
    final files = <File>[];
    await for (final entity in dir.list()) {
      if (entity is File && isImageName(_baseName(entity.path))) {
        files.add(entity);
      }
    }
    files.sort((a, b) => naturalCompare(_baseName(a.path), _baseName(b.path)));
    return files;
  }

  @override
  Future<SourcePage> popular(int page) async {
    final all = await _listAll();
    return SourcePage(manga: page <= 1 ? all : const [], hasNextPage: false);
  }

  @override
  Future<SourcePage> latest(int page) => popular(page);

  @override
  Future<SourcePage> search(String query, int page) async {
    final q = query.trim().toLowerCase();
    final all = await _listAll();
    final filtered = q.isEmpty
        ? all
        : all.where((m) => m.title.toLowerCase().contains(q)).toList();
    return SourcePage(
      manga: page <= 1 ? filtered : const [],
      hasNextPage: false,
    );
  }

  @override
  Future<MangaItem> details(MangaItem manga) async => manga;

  Directory _mangaDir(MangaItem manga) =>
      Directory('${_localDir.path}/${manga.sourceMangaId}');

  @override
  Future<List<ChapterItem>> chapters(MangaItem manga) async {
    final mangaDir = _mangaDir(manga);
    if (!await mangaDir.exists()) return const [];
    final chapterDirs = <Directory>[];
    var hasLooseImages = false;
    await for (final entity in mangaDir.list()) {
      if (entity is Directory) {
        chapterDirs.add(entity);
      } else if (entity is File &&
          isImageName(_baseName(entity.path)) &&
          _stem(_baseName(entity.path)).toLowerCase() != 'cover') {
        hasLooseImages = true;
      }
    }
    chapterDirs.sort(
      (a, b) => naturalCompare(_baseName(a.path), _baseName(b.path)),
    );

    final chapters = <ChapterItem>[];
    for (final dir in chapterDirs) {
      final pages = await _imageFiles(dir);
      if (pages.isEmpty) continue;
      final dirName = _baseName(dir.path);
      chapters.add(
        ChapterItem(
          mangaId: manga.id,
          sourceChapterId: dirName,
          name: dirName,
          number: parseChapterNumber(dirName),
          pagesCount: pages.length,
          downloaded: true,
        ),
      );
    }
    if (chapters.isEmpty && hasLooseImages) {
      final pages = (await _imageFiles(mangaDir))
          .where((f) => _stem(_baseName(f.path)).toLowerCase() != 'cover')
          .length;
      chapters.add(
        ChapterItem(
          mangaId: manga.id,
          sourceChapterId: '.',
          name: 'Chapter 1',
          number: 1,
          pagesCount: pages,
          downloaded: true,
        ),
      );
    }
    return chapters;
  }

  @override
  Future<List<PageItem>> pages(ChapterItem chapter) async {
    // chapter.mangaId is 'local:<dirName>'; dirName may itself contain ':'.
    final dirName = chapter.mangaId.startsWith('local:')
        ? chapter.mangaId.substring('local:'.length)
        : chapter.mangaId;
    final chapterDir = chapter.sourceChapterId == '.'
        ? Directory('${_localDir.path}/$dirName')
        : Directory('${_localDir.path}/$dirName/${chapter.sourceChapterId}');
    var files = await _imageFiles(chapterDir);
    if (chapter.sourceChapterId == '.') {
      files = files
          .where((f) => _stem(_baseName(f.path)).toLowerCase() != 'cover')
          .toList();
    }
    return [
      for (var i = 0; i < files.length; i++)
        PageItem(index: i, filePath: files[i].path),
    ];
  }
}

/// Pick a unique directory under [parent] for [title].
Future<Directory> _uniqueMangaDir(Directory parent, String title) async {
  await parent.create(recursive: true);
  final base = sanitizeDirName(title);
  var candidate = Directory('${parent.path}/$base');
  var suffix = 2;
  while (await candidate.exists()) {
    candidate = Directory('${parent.path}/$base ($suffix)');
    suffix++;
  }
  await candidate.create(recursive: true);
  return candidate;
}

Future<MangaItem> _finishImport(
  Directory mangaDir,
  String title,
  String firstPagePath,
) async {
  await File('${mangaDir.path}/meta.json').writeAsString(
    jsonEncode({'title': title, 'author': '', 'description': ''}),
  );
  // Copy the first page as cover.* when there is no explicit cover yet.
  var coverPath = '';
  await for (final entity in mangaDir.list()) {
    if (entity is File &&
        isImageName(_baseName(entity.path)) &&
        _stem(_baseName(entity.path)).toLowerCase() == 'cover') {
      coverPath = entity.path;
      break;
    }
  }
  if (coverPath.isEmpty && firstPagePath.isNotEmpty) {
    final ext = firstPagePath.split('.').last.toLowerCase();
    final cover = File('${mangaDir.path}/cover.$ext');
    await File(firstPagePath).copy(cover.path);
    coverPath = cover.path;
  }
  return MangaItem(
    sourceId: 'local',
    sourceMangaId: _baseName(mangaDir.path),
    title: title,
    coverPath: coverPath,
    initialized: true,
  );
}

/// Import a CBZ/ZIP archive into the local source.
///
/// Only image entries are extracted. Entries with `..` segments or
/// absolute paths are skipped (path-traversal guard). Subfolder structure
/// is preserved one level deep: `Chapter 1/001.jpg` becomes a chapter
/// folder, deeper nesting is flattened into that chapter folder, and
/// loose top-level images form a single chapter.
Future<MangaItem> importArchiveToLocal({
  required File archiveFile,
  required Directory root,
  String? title,
}) async {
  final effectiveTitle = (title?.trim().isNotEmpty == true)
      ? title!.trim()
      : _stem(_baseName(archiveFile.path));
  final bytes = await archiveFile.readAsBytes();
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (e) {
    throw FormatException('Not a readable CBZ/ZIP archive: $e');
  }

  // Collect safe image entries first so a bad archive creates nothing.
  final entries = <({List<String> segments, List<int> content})>[];
  for (final entry in archive.files) {
    if (!entry.isFile) continue;
    final rawName = entry.name.replaceAll('\\', '/');
    if (rawName.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(rawName)) {
      continue; // absolute path
    }
    final segments = rawName
        .split('/')
        .where((s) => s.isNotEmpty && s != '.')
        .toList();
    if (segments.isEmpty || segments.contains('..')) continue;
    if (!isImageName(segments.last)) continue;
    // Skip macOS resource-fork junk.
    if (segments.any((s) => s == '__MACOSX') ||
        segments.last.startsWith('._')) {
      continue;
    }
    entries.add((segments: segments, content: entry.content));
  }
  if (entries.isEmpty) {
    throw const FormatException(
      'Archive contains no page images (jpg/png/webp/gif/avif).',
    );
  }
  entries.sort(
    (a, b) => naturalCompare(a.segments.join('/'), b.segments.join('/')),
  );

  final localDir = Directory('${root.path}/local');
  final mangaDir = await _uniqueMangaDir(localDir, effectiveTitle);
  var firstPagePath = '';
  for (final entry in entries) {
    final segments = entry.segments;
    final String targetPath;
    if (segments.length == 1) {
      targetPath = '${mangaDir.path}/${sanitizeDirName(segments[0])}';
    } else {
      // One chapter level; deeper folders flatten into it.
      final chapterName = sanitizeDirName(segments.first);
      final fileName = sanitizeDirName(segments.last);
      targetPath = '${mangaDir.path}/$chapterName/$fileName';
    }
    final target = File(targetPath);
    await target.parent.create(recursive: true);
    await target.writeAsBytes(entry.content, flush: true);
    if (firstPagePath.isEmpty &&
        _stem(_baseName(targetPath)).toLowerCase() != 'cover') {
      firstPagePath = targetPath;
    }
  }
  return _finishImport(mangaDir, effectiveTitle, firstPagePath);
}

/// Import loose image files as a single-chapter local manga.
Future<MangaItem> importImagesToLocal({
  required List<File> images,
  required Directory root,
  required String title,
}) async {
  final imageFiles =
      images.where((f) => isImageName(_baseName(f.path))).toList()
        ..sort((a, b) => naturalCompare(_baseName(a.path), _baseName(b.path)));
  if (imageFiles.isEmpty) {
    throw const FormatException('No image files to import.');
  }
  final localDir = Directory('${root.path}/local');
  final mangaDir = await _uniqueMangaDir(localDir, title);
  var firstPagePath = '';
  for (final image in imageFiles) {
    final target = File(
      '${mangaDir.path}/${sanitizeDirName(_baseName(image.path))}',
    );
    await image.copy(target.path);
    if (firstPagePath.isEmpty) firstPagePath = target.path;
  }
  return _finishImport(mangaDir, title.trim(), firstPagePath);
}
