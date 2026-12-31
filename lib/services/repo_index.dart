import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/source.dart';

/// One extension listed in a repository index.
class RepoExtension {
  const RepoExtension({
    required this.name,
    required this.pkgName,
    required this.apkUrl,
    required this.iconUrl,
    required this.libVersion,
    required this.versionCode,
    required this.versionName,
    required this.contentWarning,
    required this.sources,
    required this.repoUrl,
    required this.repoName,
    required this.signingKey,
  });

  final String name;
  final String pkgName;
  final String apkUrl;
  final String iconUrl;
  final String libVersion;
  final int versionCode;
  final String versionName;

  /// 0 unspecified, 1 safe, 2 mixed, 3 nsfw (upstream ContentWarning).
  final int contentWarning;
  final List<RepoSource> sources;
  final String repoUrl;
  final String repoName;

  /// SHA-256 fingerprint the repo declares for its signing key.
  final String signingKey;

  String get lang {
    final langs = sources.map((s) => s.lang).toSet();
    return langs.length == 1 ? langs.first : 'all';
  }
}

class RepoSource {
  const RepoSource({
    required this.id,
    required this.name,
    required this.lang,
    this.homeUrl = '',
  });

  final int id;
  final String name;
  final String lang;
  final String homeUrl;
}

class RepoIndex {
  const RepoIndex({
    required this.name,
    required this.badgeLabel,
    required this.signingKey,
    required this.extensions,
    this.extensionListUrl = '',
  });

  final String name;
  final String badgeLabel;
  final String signingKey;
  final List<RepoExtension> extensions;
  final String extensionListUrl;
}

/// Normalize a user-entered repository address to its index URL.
/// Accepts a repo base URL, an `index.pb` URL, or a legacy
/// `index.min.json` URL (mapped to the protobuf index beside it).
String normalizeRepoUrl(String input) {
  var url = input.trim();
  if (url.isEmpty) return url;
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = 'https://$url';
  }
  if (url.endsWith('/index.min.json')) {
    return '${url.substring(0, url.length - 'index.min.json'.length)}index.pb';
  }
  if (url.endsWith('.pb') || url.endsWith('.json')) return url;
  if (url.endsWith('/')) url = url.substring(0, url.length - 1);
  return '$url/index.pb';
}

/// Fetch and parse an extension repository index.
///
/// Current format (Keiyoushi and other extension stores): gzip-compressed
/// protobuf `index.pb`, schema mirroring upstream
/// `NetworkExtensionStore` (field numbers in [parseRepoIndexProto]).
/// The extension list may be embedded (field 101) or live at a second
/// URL (field 102). Legacy JSON indexes are still parsed as a fallback.
Future<RepoIndex> fetchRepoIndex(String repoUrl, {http.Client? client}) async {
  final ownClient = client == null;
  final c = client ?? http.Client();
  try {
    final indexUrl = normalizeRepoUrl(repoUrl);
    final bytes = await _getBytes(c, indexUrl);
    if (indexUrl.endsWith('.json')) {
      return parseLegacyRepoJson(utf8.decode(bytes), repoUrl: indexUrl);
    }
    var index = parseRepoIndexProto(maybeGunzip(bytes), repoUrl: indexUrl);
    if (index.extensions.isEmpty && index.extensionListUrl.isNotEmpty) {
      final listBytes = await _getBytes(c, index.extensionListUrl);
      final list = parseExtensionListProto(maybeGunzip(listBytes));
      index = RepoIndex(
        name: index.name,
        badgeLabel: index.badgeLabel,
        signingKey: index.signingKey,
        extensions: [
          for (final e in list)
            RepoExtension(
              name: e.name,
              pkgName: e.pkgName,
              apkUrl: e.apkUrl,
              iconUrl: e.iconUrl,
              libVersion: e.libVersion,
              versionCode: e.versionCode,
              versionName: e.versionName,
              contentWarning: e.contentWarning,
              sources: e.sources,
              repoUrl: indexUrl,
              repoName: index.name,
              signingKey: index.signingKey,
            ),
        ],
      );
    }
    return index;
  } finally {
    if (ownClient) c.close();
  }
}

Future<Uint8List> _getBytes(http.Client client, String url) async {
  final http.Response response;
  try {
    response = await client
        .get(Uri.parse(url), headers: {'User-Agent': 'PacManManga/1.0'})
        .timeout(const Duration(seconds: 60));
  } on SocketException catch (e) {
    throw SourceException(SourceErrorKind.network, e.message);
  } on http.ClientException catch (e) {
    throw SourceException(SourceErrorKind.network, e.message);
  }
  if (response.statusCode == 404) {
    throw SourceException(SourceErrorKind.notFound, 'Repo index 404: $url');
  }
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw SourceException(
      SourceErrorKind.http,
      'Repo index HTTP ${response.statusCode}: $url',
    );
  }
  return response.bodyBytes;
}

/// index.pb ships gzip-compressed; tolerate a raw protobuf body too.
Uint8List maybeGunzip(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
    return Uint8List.fromList(gzip.decode(bytes));
  }
  return bytes;
}

// ---------------------------------------------------------------------------
// Minimal protobuf wire reader (varint + length-delimited + fixed32/64).
// Enough for the repo index schema; unknown fields are skipped safely.
// ---------------------------------------------------------------------------

class _ProtoField {
  const _ProtoField(this.number, this.wireType, this.varint, this.bytes);

  final int number;
  final int wireType;
  final int varint;
  final Uint8List? bytes;

  String get string =>
      bytes == null ? '' : utf8.decode(bytes!, allowMalformed: true);
}

List<_ProtoField> _readFields(Uint8List data) {
  final fields = <_ProtoField>[];
  var offset = 0;

  int readVarint() {
    var result = 0;
    var shift = 0;
    while (offset < data.length) {
      final byte = data[offset++];
      result |= (byte & 0x7f) << shift;
      if (byte & 0x80 == 0) return result;
      shift += 7;
      if (shift > 63) {
        throw const SourceException(
          SourceErrorKind.parse,
          'Protobuf varint too long',
        );
      }
    }
    throw const SourceException(
      SourceErrorKind.parse,
      'Truncated protobuf varint',
    );
  }

  while (offset < data.length) {
    final tag = readVarint();
    final number = tag >> 3;
    final wireType = tag & 0x7;
    if (number == 0) break;
    switch (wireType) {
      case 0: // varint
        fields.add(_ProtoField(number, wireType, readVarint(), null));
      case 1: // 64-bit
        if (offset + 8 > data.length) {
          throw const SourceException(
            SourceErrorKind.parse,
            'Truncated protobuf fixed64',
          );
        }
        fields.add(
          _ProtoField(
            number,
            wireType,
            0,
            Uint8List.sublistView(data, offset, offset + 8),
          ),
        );
        offset += 8;
      case 2: // length-delimited
        final length = readVarint();
        if (length < 0 || offset + length > data.length) {
          throw const SourceException(
            SourceErrorKind.parse,
            'Truncated protobuf bytes field',
          );
        }
        fields.add(
          _ProtoField(
            number,
            wireType,
            0,
            Uint8List.sublistView(data, offset, offset + length),
          ),
        );
        offset += length;
      case 5: // 32-bit
        if (offset + 4 > data.length) {
          throw const SourceException(
            SourceErrorKind.parse,
            'Truncated protobuf fixed32',
          );
        }
        fields.add(
          _ProtoField(
            number,
            wireType,
            0,
            Uint8List.sublistView(data, offset, offset + 4),
          ),
        );
        offset += 4;
      default:
        throw SourceException(
          SourceErrorKind.parse,
          'Unsupported protobuf wire type $wireType',
        );
    }
  }
  return fields;
}

extension on List<_ProtoField> {
  String stringField(int number) {
    for (final f in this) {
      if (f.number == number && f.bytes != null) return f.string;
    }
    return '';
  }

  int intField(int number) {
    for (final f in this) {
      if (f.number == number) return f.varint;
    }
    return 0;
  }

  List<Uint8List> messageFields(int number) => [
    for (final f in this)
      if (f.number == number && f.bytes != null) f.bytes!,
  ];
}

/// Parsed index plus the optional external extension-list URL.
class _IndexWithListUrl extends RepoIndex {
  const _IndexWithListUrl({
    required super.name,
    required super.badgeLabel,
    required super.signingKey,
    required super.extensions,
    required super.extensionListUrl,
  });
}

/// Parse `index.pb` bytes (already gunzipped).
///
/// Schema (upstream NetworkExtensionStore):
/// 1 name, 2 badgeLabel, 3 signingKey, 4 contact,
/// 5 iconUrl, 101 extensionList{1 extensions[]}, 102 extensionListUrl.
/// Extension: 1 name, 2 packageName, 3 resources{1 apkUrl,2 iconUrl},
/// 4 extensionLib, 5 versionCode, 6 versionName, 7 contentWarning,
/// 8 sources[]{1 id,2 name,3 language,4 homeUrl}.
RepoIndex parseRepoIndexProto(Uint8List bytes, {required String repoUrl}) {
  final fields = _readFields(bytes);
  final name = fields.stringField(1);
  final signingKey = fields.stringField(3);
  var extensions = <RepoExtension>[];
  for (final listBytes in fields.messageFields(101)) {
    extensions = [
      for (final e in parseExtensionListProto(listBytes))
        RepoExtension(
          name: e.name,
          pkgName: e.pkgName,
          apkUrl: e.apkUrl,
          iconUrl: e.iconUrl,
          libVersion: e.libVersion,
          versionCode: e.versionCode,
          versionName: e.versionName,
          contentWarning: e.contentWarning,
          sources: e.sources,
          repoUrl: repoUrl,
          repoName: name,
          signingKey: signingKey,
        ),
    ];
  }
  return _IndexWithListUrl(
    name: name,
    badgeLabel: fields.stringField(2),
    signingKey: signingKey,
    extensions: extensions,
    extensionListUrl: fields.stringField(102),
  );
}

/// Parse an ExtensionList message ({1: repeated Extension}).
List<RepoExtension> parseExtensionListProto(Uint8List bytes) {
  final fields = _readFields(bytes);
  return [
    for (final extBytes in fields.messageFields(1))
      _parseExtensionProto(extBytes),
  ];
}

RepoExtension _parseExtensionProto(Uint8List bytes) {
  final fields = _readFields(bytes);
  var apkUrl = '';
  var iconUrl = '';
  for (final resBytes in fields.messageFields(3)) {
    final res = _readFields(resBytes);
    apkUrl = res.stringField(1);
    iconUrl = res.stringField(2);
  }
  final sources = <RepoSource>[];
  for (final srcBytes in fields.messageFields(8)) {
    final src = _readFields(srcBytes);
    sources.add(
      RepoSource(
        id: src.intField(1),
        name: src.stringField(2),
        lang: src.stringField(3),
        homeUrl: src.stringField(4),
      ),
    );
  }
  return RepoExtension(
    name: fields.stringField(1),
    pkgName: fields.stringField(2),
    apkUrl: apkUrl,
    iconUrl: iconUrl,
    libVersion: fields.stringField(4),
    versionCode: fields.intField(5),
    versionName: fields.stringField(6),
    contentWarning: fields.intField(7),
    sources: sources,
    repoUrl: '',
    repoName: '',
    signingKey: '',
  );
}

/// Legacy `index.min.json` fallback (pre-protobuf repos).
RepoIndex parseLegacyRepoJson(String text, {required String repoUrl}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException catch (e) {
    throw SourceException(SourceErrorKind.parse, e.message);
  }
  if (decoded is! List) {
    throw const SourceException(
      SourceErrorKind.parse,
      'Legacy repo index is not a list',
    );
  }
  final base = repoUrl.substring(0, repoUrl.lastIndexOf('/') + 1);
  String abs(String url) => url.startsWith('http')
      ? url
      : '$base${url.replaceFirst(RegExp(r'^/'), '')}';
  final extensions = <RepoExtension>[];
  for (final row in decoded) {
    if (row is! Map) continue;
    final sources = <RepoSource>[];
    final rawSources = row['sources'];
    if (rawSources is List) {
      for (final s in rawSources) {
        if (s is! Map) continue;
        sources.add(
          RepoSource(
            id: int.tryParse('${s['id']}') ?? 0,
            name: '${s['name'] ?? ''}',
            lang: '${s['lang'] ?? ''}',
            homeUrl: '${s['baseUrl'] ?? ''}',
          ),
        );
      }
    }
    extensions.add(
      RepoExtension(
        name: '${row['name'] ?? ''}',
        pkgName: '${row['pkg'] ?? ''}',
        apkUrl: abs('${row['apk'] ?? ''}'),
        iconUrl: abs('${row['icon'] ?? ''}'),
        libVersion: '${row['lib'] ?? ''}',
        versionCode: (row['code'] as num?)?.toInt() ?? 0,
        versionName: '${row['version'] ?? ''}',
        contentWarning: (row['nsfw'] as num?)?.toInt() == 1 ? 3 : 1,
        sources: sources,
        repoUrl: repoUrl,
        repoName: '',
        signingKey: '',
      ),
    );
  }
  return RepoIndex(
    name: '',
    badgeLabel: '',
    signingKey: '',
    extensions: extensions,
  );
}
