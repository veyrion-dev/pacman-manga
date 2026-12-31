import 'models.dart';

/// Typed source errors. UI maps [kind] to a localized, recoverable message;
/// raw exceptions never reach the screen.
enum SourceErrorKind { network, http, rateLimited, parse, notFound, unknown }

class SourceException implements Exception {
  const SourceException(this.kind, [this.detail = '']);

  final SourceErrorKind kind;
  final String detail;

  @override
  String toString() => 'SourceException($kind, $detail)';
}

class SourcePage {
  const SourcePage({required this.manga, required this.hasNextPage});

  final List<MangaItem> manga;
  final bool hasNextPage;
}

/// The Dart source contract every catalogue source implements.
///
/// Built-in implementations: MangaDex (public API) and the local source
/// (imported CBZ/ZIP/image sets). Extension APKs are Kotlin code hosted
/// through the Kotlin platform-channel bridge as another [MangaSource]
/// implementation — see docs/EXTENSIONS.md.
abstract class MangaSource {
  String get id;
  String get name;

  /// ISO language code(s) the source serves, e.g. 'en', 'ar', 'all'.
  String get lang;

  bool get supportsLatest => true;

  /// Extension package name for extension-backed sources, '' for built-ins.
  String get pkgName => '';

  /// True when this source needs the network (local source: false).
  bool get isOnline => true;

  Future<SourcePage> popular(int page);
  Future<SourcePage> latest(int page);
  Future<SourcePage> search(String query, int page);
  Future<MangaItem> details(MangaItem manga);
  Future<List<ChapterItem>> chapters(MangaItem manga);
  Future<List<PageItem>> pages(ChapterItem chapter);
}
