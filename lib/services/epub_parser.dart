/// EPUB + TXT parsing into chapters of plain-text paragraphs
/// (v1.7.0). Pure Dart on top of the `archive` zip decoder already
/// in the app; no new dependency.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../core/novel_models.dart';
import 'rust_core.dart';

class ParsedBook {
  ParsedBook({
    this.title = '',
    this.author = '',
    this.language = '',
    required this.chapters,
  });
  final String title;
  final String author;
  final String language;
  final List<NovelChapter> chapters;
}

String _decode(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } catch (_) {
    return latin1.decode(bytes);
  }
}

String stripHtml(String html) {
  var text = html
      .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<head[\s\S]*?</head>', caseSensitive: false), '');
  text = text
      .replaceAll(
        RegExp(r'</(p|div|h[1-6]|li|blockquote|tr)>', caseSensitive: false),
        '\n\n',
      )
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  return decodeEntities(text);
}

String decodeEntities(String text) {
  const named = {
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': ' ',
    'mdash': '—',
    'ndash': '–',
    'hellip': '…',
    'ldquo': '“',
    'rdquo': '”',
    'lsquo': '‘',
    'rsquo': '’',
  };
  return text.replaceAllMapped(RegExp(r'&(#x?[0-9a-fA-F]+|[a-zA-Z]+);'), (m) {
    final body = m.group(1)!;
    if (body.startsWith('#x') || body.startsWith('#X')) {
      final code = int.tryParse(body.substring(2), radix: 16);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    }
    if (body.startsWith('#')) {
      final code = int.tryParse(body.substring(1));
      return code == null ? m.group(0)! : String.fromCharCode(code);
    }
    return named[body] ?? m.group(0)!;
  });
}

List<String> paragraphsOf(String text) => text
    .split(RegExp(r'\n\s*\n'))
    .map((p) => p.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
    .where((p) => p.isNotEmpty)
    .toList();

String _firstTag(String xml, String local) {
  final m = RegExp(
    '<(?:[a-zA-Z0-9_-]+:)?$local[^>]*>([\\s\\S]*?)</(?:[a-zA-Z0-9_-]+:)?$local>',
  ).firstMatch(xml);
  return m == null ? '' : decodeEntities(m.group(1)!.trim());
}

String _attr(String tag, String name) =>
    RegExp('$name\\s*=\\s*"([^"]*)"').firstMatch(tag)?.group(1) ??
    RegExp("$name\\s*=\\s*'([^']*)'").firstMatch(tag)?.group(1) ??
    '';

String _joinPath(String baseDir, String href) {
  final clean = Uri.decodeComponent(href.split('#').first);
  if (baseDir.isEmpty) return clean;
  final parts = <String>[...baseDir.split('/').where((p) => p.isNotEmpty)];
  for (final seg in clean.split('/')) {
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (seg != '.' && seg.isNotEmpty) {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

/// Parses EPUB bytes: container.xml -> OPF manifest/spine -> chapter
/// XHTML in spine order, titles from NCX/nav when available, else the
/// first heading of each chapter.
ParsedBook parseEpub(Uint8List bytes) {
  // Rust unpacks text entries only (images skipped); Dart archive
  // decoder is the fallback when the .so is unavailable.
  final rustFiles = _rustUnpack(bytes);
  final Map<String, List<int>>? dartFiles = rustFiles == null
      ? {
          for (final f in ZipDecoder().decodeBytes(bytes).files)
            if (f.isFile) f.name.replaceAll('\\', '/'): f.content as List<int>,
        }
      : null;
  final files = rustFiles ?? dartFiles!;
  String readText(String path) {
    final content = files[path];
    return content == null ? '' : _decode(content);
  }

  final container = readText('META-INF/container.xml');
  var opfPath =
      RegExp(r'full-path="([^"]+)"').firstMatch(container)?.group(1) ?? '';
  if (opfPath.isEmpty) {
    opfPath = files.keys.firstWhere(
      (k) => k.toLowerCase().endsWith('.opf'),
      orElse: () => '',
    );
  }
  if (opfPath.isEmpty) {
    throw const FormatException('EPUB: no OPF package document');
  }
  final opf = readText(opfPath);
  final baseDir = opfPath.contains('/')
      ? opfPath.substring(0, opfPath.lastIndexOf('/'))
      : '';

  final manifest = <String, String>{}; // id -> href
  final mediaTypes = <String, String>{};
  for (final m in RegExp(r'<item\b[^>]*>').allMatches(opf)) {
    final tag = m.group(0)!;
    final id = _attr(tag, 'id');
    if (id.isEmpty) continue;
    manifest[id] = _attr(tag, 'href');
    mediaTypes[id] = _attr(tag, 'media-type');
  }
  final spineIds = [
    for (final m in RegExp(r'<itemref\b[^>]*>').allMatches(opf))
      _attr(m.group(0)!, 'idref'),
  ].where((id) => id.isNotEmpty).toList();

  // Chapter titles from NCX (EPUB2) or nav (EPUB3), keyed by file path.
  final titlesByPath = <String, String>{};
  for (final entry in manifest.entries) {
    final href = _joinPath(baseDir, entry.value);
    final isNcx = entry.value.toLowerCase().endsWith('.ncx');
    final isNav =
        (mediaTypes[entry.key] ?? '').contains('xhtml') &&
        entry.value.toLowerCase().contains('nav');
    if (!isNcx && !isNav) continue;
    final doc = readText(href);
    if (isNcx) {
      for (final m in RegExp(
        r'<navPoint[\s\S]*?<text>([\s\S]*?)</text>[\s\S]*?<content[^>]*src="([^"]+)"',
      ).allMatches(doc)) {
        final path = _joinPath(
          href.contains('/') ? href.substring(0, href.lastIndexOf('/')) : '',
          m.group(2)!,
        );
        titlesByPath.putIfAbsent(
          path,
          () => decodeEntities(m.group(1)!.trim()),
        );
      }
    } else {
      for (final m in RegExp(
        r'<a[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>',
      ).allMatches(doc)) {
        final path = _joinPath(
          href.contains('/') ? href.substring(0, href.lastIndexOf('/')) : '',
          m.group(1)!,
        );
        titlesByPath.putIfAbsent(path, () => stripHtml(m.group(2)!).trim());
      }
    }
  }

  final chapters = <NovelChapter>[];
  for (final id in spineIds) {
    final href = manifest[id];
    if (href == null) continue;
    final type = mediaTypes[id] ?? '';
    if (type.isNotEmpty && !type.contains('xhtml') && !type.contains('html')) {
      continue;
    }
    final path = _joinPath(baseDir, href);
    final html = readText(path);
    if (html.isEmpty) continue;
    final paragraphs = paragraphsOf(stripHtml(html));
    if (paragraphs.isEmpty) continue;
    var title = titlesByPath[path] ?? '';
    if (title.isEmpty) {
      final heading = RegExp(
        r'<h[1-3][^>]*>([\s\S]*?)</h[1-3]>',
        caseSensitive: false,
      ).firstMatch(html);
      if (heading != null) title = stripHtml(heading.group(1)!).trim();
    }
    if (title.isEmpty) title = 'Chapter ${chapters.length + 1}';
    // Drop a duplicated title paragraph at the top.
    if (paragraphs.isNotEmpty &&
        paragraphs.first.toLowerCase() == title.toLowerCase()) {
      paragraphs.removeAt(0);
    }
    if (paragraphs.isEmpty) continue;
    chapters.add(NovelChapter(title: title, paragraphs: paragraphs));
  }
  if (chapters.isEmpty) {
    throw const FormatException('EPUB: no readable chapters');
  }
  return ParsedBook(
    title: _firstTag(opf, 'title'),
    author: _firstTag(opf, 'creator'),
    language: _firstTag(opf, 'language'),
    chapters: chapters,
  );
}

final _chapterHeading = RegExp(
  r'^(chapter|part|book|الفصل|الباب|الجزء)\s+([0-9]+|[ivxlcdm]+|الأول|الثاني|الثالث|الرابع|الخامس|السادس|السابع|الثامن|التاسع|العاشر)(?:\s|:|-|$).*$',
  caseSensitive: false,
);

/// Splits plain text into chapters on chapter headings; falls back to
/// fixed-size chunks so very long texts stay navigable. Gutenberg
/// header/footer boilerplate is trimmed when present.
ParsedBook parseTxt(String raw, {String fallbackTitle = ''}) {
  var text = raw.replaceAll('\r\n', '\n');
  final start = text.indexOf('*** START OF');
  if (start >= 0) {
    final lineEnd = text.indexOf('\n', start);
    if (lineEnd > 0) text = text.substring(lineEnd + 1);
  }
  final end = text.indexOf('*** END OF');
  if (end > 0) text = text.substring(0, end);

  final lines = text.split('\n');
  final chapters = <NovelChapter>[];
  var title = fallbackTitle.isEmpty ? 'Chapter 1' : fallbackTitle;
  var buffer = StringBuffer();
  void flush() {
    final paragraphs = paragraphsOf(buffer.toString());
    if (paragraphs.isNotEmpty) {
      chapters.add(NovelChapter(title: title, paragraphs: paragraphs));
    }
    buffer = StringBuffer();
  }

  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.length <= 80 && _chapterHeading.hasMatch(trimmed)) {
      flush();
      title = trimmed;
    } else {
      buffer.writeln(line);
    }
  }
  flush();

  if (chapters.length <= 1) {
    // No headings: chunk paragraphs into ~120-paragraph chapters.
    final all = chapters.isEmpty
        ? paragraphsOf(text)
        : chapters.first.paragraphs;
    if (all.isEmpty) throw const FormatException('TXT: empty file');
    final chunked = <NovelChapter>[];
    for (var i = 0; i < all.length; i += 120) {
      chunked.add(
        NovelChapter(
          title: 'Chapter ${chunked.length + 1}',
          paragraphs: all.sublist(
            i,
            i + 120 > all.length ? all.length : i + 120,
          ),
        ),
      );
    }
    return ParsedBook(title: fallbackTitle, chapters: chunked);
  }
  return ParsedBook(title: fallbackTitle, chapters: chapters);
}

Map<String, List<int>>? _rustUnpack(Uint8List bytes) {
  final packed = rustAccel('pm_epub_unpack', bytes);
  if (packed == null || packed.length < 4) return null;
  try {
    final view = ByteData.sublistView(packed);
    var offset = 0;
    int u32() {
      final v = view.getUint32(offset, Endian.little);
      offset += 4;
      return v;
    }

    final count = u32();
    final files = <String, List<int>>{};
    for (var i = 0; i < count; i++) {
      final nameLen = u32();
      final name = utf8.decode(packed.sublist(offset, offset + nameLen));
      offset += nameLen;
      final dataLen = u32();
      files[name] = packed.sublist(offset, offset + dataLen);
      offset += dataLen;
    }
    return files.isEmpty ? null : files;
  } catch (_) {
    return null;
  }
}
