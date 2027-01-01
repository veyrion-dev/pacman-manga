/// Embedded audio metadata extraction (v1.7.0): ID3v2 APIC/TIT2/
/// TPE1/TALB/TLEN (MP3), FLAC PICTURE + Vorbis comments, MP4/M4A
/// covr. Own parser, no new dependency, so local podcast files show
/// their embedded cover in library/details/player/notification
/// (Ahmed screenshot: file manager showed it, the app did not).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'rust_core.dart';

class AudioMetadata {
  AudioMetadata({
    this.title = '',
    this.artist = '',
    this.album = '',
    this.durationSeconds = 0,
    this.artwork,
    this.artworkMime = 'image/jpeg',
  });
  String title;
  String artist;
  String album;
  int durationSeconds;
  Uint8List? artwork;
  String artworkMime;
  bool get hasArtwork => artwork != null && artwork!.isNotEmpty;
}

String _decodeText(Uint8List bytes) {
  if (bytes.isEmpty) return '';
  final encoding = bytes.first;
  final body = bytes.sublist(1);
  try {
    return switch (encoding) {
      1 => _decodeUtf16(body),
      2 => _decodeUtf16(body, bigEndian: true),
      3 => utf8.decode(body),
      _ => latin1.decode(body),
    }.replaceAll('\x00', '').trim();
  } catch (_) {
    return latin1.decode(body).replaceAll('\x00', '').trim();
  }
}

String _decodeUtf16(Uint8List bytes, {bool bigEndian = false}) {
  var offset = 0;
  var be = bigEndian;
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    offset = 2;
    be = false;
  } else if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    offset = 2;
    be = true;
  }
  final units = <int>[];
  for (var i = offset; i + 1 < bytes.length; i += 2) {
    units.add(
      be ? (bytes[i] << 8) | bytes[i + 1] : bytes[i] | (bytes[i + 1] << 8),
    );
  }
  return String.fromCharCodes(units);
}

int _syncSafe(Uint8List b, int o) =>
    ((b[o] & 0x7F) << 21) |
    ((b[o + 1] & 0x7F) << 14) |
    ((b[o + 2] & 0x7F) << 7) |
    (b[o + 3] & 0x7F);

AudioMetadata _parseId3(Uint8List bytes) {
  final meta = AudioMetadata();
  if (bytes.length < 10 || latin1.decode(bytes.sublist(0, 3)) != 'ID3') {
    return meta;
  }
  final major = bytes[3];
  final tagSize = _syncSafe(bytes, 6);
  var offset = 10;
  final end = (10 + tagSize).clamp(0, bytes.length);
  while (offset + 10 <= end) {
    final id = latin1.decode(bytes.sublist(offset, offset + 4));
    if (id.trim().isEmpty || id.codeUnits.first == 0) break;
    final size = major >= 4
        ? _syncSafe(bytes, offset + 4)
        : (bytes[offset + 4] << 24) |
              (bytes[offset + 5] << 16) |
              (bytes[offset + 6] << 8) |
              bytes[offset + 7];
    final frameStart = offset + 10;
    if (size <= 0 || frameStart + size > bytes.length) break;
    final frame = bytes.sublist(frameStart, frameStart + size);
    switch (id) {
      case 'TIT2':
        meta.title = _decodeText(frame);
      case 'TPE1':
        meta.artist = _decodeText(frame);
      case 'TALB':
        meta.album = _decodeText(frame);
      case 'TLEN':
        meta.durationSeconds = (int.tryParse(_decodeText(frame)) ?? 0) ~/ 1000;
      case 'APIC':
        // encoding(1) mime\0 pictureType(1) description\0/\0\0 image
        if (frame.length > 4) {
          final encoding = frame[0];
          var i = 1;
          while (i < frame.length && frame[i] != 0) {
            i++;
          }
          meta.artworkMime = latin1.decode(frame.sublist(1, i));
          i++; // mime terminator
          i++; // picture type
          if (encoding == 1 || encoding == 2) {
            while (i + 1 < frame.length &&
                !(frame[i] == 0 && frame[i + 1] == 0)) {
              i += 2;
            }
            i += 2;
          } else {
            while (i < frame.length && frame[i] != 0) {
              i++;
            }
            i++;
          }
          // mime '-->' means the image is a linked URL, not bytes.
          if (i < frame.length && meta.artworkMime != '-->') {
            meta.artwork = frame.sublist(i);
          }
        }
    }
    offset = frameStart + size;
  }
  return meta;
}

AudioMetadata _parseFlac(Uint8List bytes) {
  final meta = AudioMetadata();
  if (bytes.length < 4 || latin1.decode(bytes.sublist(0, 4)) != 'fLaC') {
    return meta;
  }
  var offset = 4;
  while (offset + 4 <= bytes.length) {
    final last = bytes[offset] & 0x80 != 0;
    final type = bytes[offset] & 0x7F;
    final size =
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
    final start = offset + 4;
    if (start + size > bytes.length) break;
    final block = bytes.sublist(start, start + size);
    if (type == 4) {
      // Vorbis comment: vendor len + count + entries (little endian)
      var i = 0;
      int read32() {
        final v =
            block[i] |
            (block[i + 1] << 8) |
            (block[i + 2] << 16) |
            (block[i + 3] << 24);
        i += 4;
        return v;
      }

      if (block.length > 8) {
        i += read32();
        final count = read32();
        for (var n = 0; n < count && i + 4 <= block.length; n++) {
          final len = read32();
          if (i + len > block.length) break;
          final entry = utf8.decode(
            block.sublist(i, i + len),
            allowMalformed: true,
          );
          i += len;
          final eq = entry.indexOf('=');
          if (eq <= 0) continue;
          final key = entry.substring(0, eq).toUpperCase();
          final value = entry.substring(eq + 1);
          if (key == 'TITLE') meta.title = value;
          if (key == 'ARTIST') meta.artist = value;
          if (key == 'ALBUM') meta.album = value;
        }
      }
    } else if (type == 6) {
      // PICTURE: type(4) mimeLen(4) mime descLen(4) desc dims(16) dataLen(4) data
      var i = 4;
      int read32be() {
        final v =
            (block[i] << 24) |
            (block[i + 1] << 16) |
            (block[i + 2] << 8) |
            block[i + 3];
        i += 4;
        return v;
      }

      if (block.length > 32) {
        final mimeLen = read32be();
        meta.artworkMime = latin1.decode(block.sublist(i, i + mimeLen));
        i += mimeLen;
        final descLen = read32be();
        i += descLen + 16;
        final dataLen = read32be();
        if (i + dataLen <= block.length) {
          meta.artwork = block.sublist(i, i + dataLen);
        }
      }
    }
    offset = start + size;
    if (last) break;
  }
  return meta;
}

AudioMetadata _parseMp4(Uint8List bytes) {
  final meta = AudioMetadata();
  // Find covr atom and take its data payload image bytes.
  final covr = _indexOf(bytes, latin1.encode('covr'));
  if (covr > 0) {
    final data = _indexOf(bytes, latin1.encode('data'), covr);
    if (data > 0 && data + 12 < bytes.length) {
      final size =
          (bytes[data - 4] << 24) |
          (bytes[data - 3] << 16) |
          (bytes[data - 2] << 8) |
          bytes[data - 1];
      final start = data + 12; // 'data' + type(4) + locale(4)
      final end = (data - 4 + size).clamp(0, bytes.length);
      if (start < end) meta.artwork = bytes.sublist(start, end);
    }
  }
  return meta;
}

int _indexOf(Uint8List haystack, List<int> needle, [int from = 0]) {
  outer:
  for (var i = from; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}

/// Ogg Vorbis / Opus: comment packet ('\\x03vorbis' or 'OpusTags')
/// with TITLE/ARTIST/ALBUM and METADATA_BLOCK_PICTURE (base64 FLAC
/// picture block). Local .ogg/.opus files previously showed no art.
AudioMetadata _parseOgg(Uint8List bytes) {
  final meta = AudioMetadata();
  var start = _indexOf(bytes, [3, ...latin1.encode('vorbis')]);
  var headerLen = 7;
  if (start < 0) {
    start = _indexOf(bytes, latin1.encode('OpusTags'));
    headerLen = 8;
  }
  if (start < 0) return meta;
  var i = start + headerLen;
  int read32() {
    if (i + 4 > bytes.length) return -1;
    final v =
        bytes[i] |
        (bytes[i + 1] << 8) |
        (bytes[i + 2] << 16) |
        (bytes[i + 3] << 24);
    i += 4;
    return v;
  }

  final vendorLen = read32();
  if (vendorLen < 0) return meta;
  i += vendorLen;
  final count = read32();
  if (count < 0 || count > 512) return meta;
  for (var n = 0; n < count; n++) {
    final len = read32();
    if (len < 0 || i + len > bytes.length) break;
    final entry = utf8.decode(bytes.sublist(i, i + len), allowMalformed: true);
    i += len;
    final eq = entry.indexOf('=');
    if (eq <= 0) continue;
    final key = entry.substring(0, eq).toUpperCase();
    final value = entry.substring(eq + 1);
    switch (key) {
      case 'TITLE':
        meta.title = value;
      case 'ARTIST':
        meta.artist = value;
      case 'ALBUM':
        meta.album = value;
      case 'METADATA_BLOCK_PICTURE':
        try {
          final block = base64.decode(value.trim());
          // FLAC picture block: type(4) mimeLen(4) mime descLen(4)
          // desc dims(16) dataLen(4) data (big endian).
          var j = 4;
          int be32() {
            final v =
                (block[j] << 24) |
                (block[j + 1] << 16) |
                (block[j + 2] << 8) |
                block[j + 3];
            j += 4;
            return v;
          }

          final mimeLen = be32();
          meta.artworkMime = latin1.decode(block.sublist(j, j + mimeLen));
          j += mimeLen;
          final descLen = be32();
          j += descLen + 16;
          final dataLen = be32();
          if (j + dataLen <= block.length) {
            meta.artwork = block.sublist(j, j + dataLen);
          }
        } catch (_) {}
    }
  }
  return meta;
}

/// Parses embedded metadata from the head of an audio file.
/// Rust first; the Dart parsers below are the fallback.
AudioMetadata parseAudioMetadata(Uint8List bytes) {
  final rust = _rustMetadata(bytes);
  if (rust != null &&
      (rust.title.isNotEmpty || rust.hasArtwork || rust.artist.isNotEmpty)) {
    return rust;
  }
  return parseAudioMetadataDart(bytes);
}

AudioMetadata? _rustMetadata(Uint8List bytes) {
  final packed = rustAccel('pm_audio_metadata', bytes);
  if (packed == null || packed.length < 20) return null;
  try {
    final view = ByteData.sublistView(packed);
    var offset = 0;
    String str() {
      final len = view.getUint32(offset, Endian.little);
      offset += 4;
      final v = utf8.decode(packed.sublist(offset, offset + len));
      offset += len;
      return v;
    }

    final meta = AudioMetadata(
      title: str(),
      artist: str(),
      album: str(),
      artworkMime: str(),
    );
    if (meta.artworkMime.isEmpty) meta.artworkMime = 'image/jpeg';
    meta.durationSeconds = view.getUint32(offset, Endian.little);
    offset += 4;
    final artLen = view.getUint32(offset, Endian.little);
    offset += 4;
    if (artLen > 0) {
      meta.artwork = packed.sublist(offset, offset + artLen);
    }
    return meta;
  } catch (_) {
    return null;
  }
}

AudioMetadata parseAudioMetadataDart(Uint8List bytes) {
  if (bytes.length >= 3 && latin1.decode(bytes.sublist(0, 3)) == 'ID3') {
    return _parseId3(bytes);
  }
  if (bytes.length >= 4 && latin1.decode(bytes.sublist(0, 4)) == 'fLaC') {
    return _parseFlac(bytes);
  }
  if (bytes.length >= 4 && latin1.decode(bytes.sublist(0, 4)) == 'OggS') {
    return _parseOgg(bytes);
  }
  return _parseMp4(bytes);
}

/// Reads metadata from [path] (head 2 MB is enough for tags/art)
/// and caches artwork under documents/artwork, returning the
/// metadata with [AudioMetadata.artwork] replaced by nothing and
/// the cached cover file path (empty when no artwork).
Future<({AudioMetadata meta, String coverPath})> extractAudioMetadata(
  String path,
) async {
  final file = File(path);
  final raf = await file.open();
  try {
    final length = await raf.length();
    final head = await raf.read(length.clamp(0, 4 * 1024 * 1024));
    var meta = parseAudioMetadata(head);
    // MP4/M4A without faststart keeps moov (and covr) at the end.
    if (!meta.hasArtwork && length > head.length) {
      final tailLen = (length - head.length).clamp(0, 4 * 1024 * 1024);
      await raf.setPosition(length - tailLen);
      final tailMeta = _parseMp4(await raf.read(tailLen));
      if (tailMeta.hasArtwork) meta = tailMeta;
    }
    var coverPath = '';
    if (meta.hasArtwork) {
      final dir = await getApplicationDocumentsDirectory();
      final ext = meta.artworkMime.contains('png') ? 'png' : 'jpg';
      final hash = sha256.convert(meta.artwork!).toString().substring(0, 16);
      final cover = File('${dir.path}/artwork/$hash.$ext');
      await cover.parent.create(recursive: true);
      if (!await cover.exists()) {
        await cover.writeAsBytes(meta.artwork!, flush: true);
      }
      coverPath = cover.path;
    }
    return (meta: meta, coverPath: coverPath);
  } finally {
    await raf.close();
  }
}
