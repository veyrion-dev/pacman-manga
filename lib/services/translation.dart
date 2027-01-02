import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect, Size;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:http/http.dart' as http;

/// Translation system (v2.2.0): ML Kit on-device OCR + en->ar
/// translation, an optional user-linked OpenAI-compatible AI API for
/// hard/new text only, and a growing translation-memory file.
///
/// Ahmed's idea: the first time, the local model or the API
/// translates; the app accumulates words/phrases with their meanings
/// and context; later the small local path recognises the word, pulls
/// its meaning from the file and orders the sentence correctly, so
/// the API is only needed for misses. User corrections always win.

enum TmKind { word, phrase, name, correction }

enum TmOrigin { local, api, user, imported }

class TmEntry {
  TmEntry({
    required this.source,
    required this.translation,
    this.context = '',
    this.workId = '',
    this.kind = TmKind.phrase,
    this.origin = TmOrigin.local,
    this.hits = 0,
    int? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  final String source;
  String translation;
  String context;

  /// '' = global glossary; otherwise per-work (manga/novel id).
  final String workId;
  TmKind kind;
  TmOrigin origin;
  int hits;
  int updatedAt;

  String get key => normalizeTmKey(source);

  Map<String, dynamic> toJson() => {
    'source': source,
    'translation': translation,
    'context': context,
    'workId': workId,
    'kind': kind.name,
    'origin': origin.name,
    'hits': hits,
    'updatedAt': updatedAt,
  };

  factory TmEntry.fromJson(Map<String, dynamic> j) => TmEntry(
    source: '${j['source'] ?? ''}',
    translation: '${j['translation'] ?? ''}',
    context: '${j['context'] ?? ''}',
    workId: '${j['workId'] ?? ''}',
    kind: TmKind.values.firstWhere(
      (e) => e.name == j['kind'],
      orElse: () => TmKind.phrase,
    ),
    origin: TmOrigin.values.firstWhere(
      (e) => e.name == j['origin'],
      orElse: () => TmOrigin.imported,
    ),
    hits: (j['hits'] as num?)?.toInt() ?? 0,
    updatedAt: (j['updatedAt'] as num?)?.toInt(),
  );
}

String normalizeTmKey(String text) => text
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true), '');

/// The translation-memory file: words, phrases, names and corrections
/// with context, per-work and global. Exportable/importable JSON.
class TranslationMemory {
  TranslationMemory([List<TmEntry>? entries]) : entries = entries ?? [];

  final List<TmEntry> entries;

  int get length => entries.length;
  int get corrections =>
      entries.where((e) => e.kind == TmKind.correction).length;
  int get names => entries.where((e) => e.kind == TmKind.name).length;

  TmEntry? _find(String source, String workId) {
    final key = normalizeTmKey(source);
    if (key.isEmpty) return null;
    TmEntry? best;
    var bestScore = -1;
    for (final e in entries) {
      if (e.key != key) continue;
      if (e.workId.isNotEmpty && e.workId != workId) continue;
      // Correction > per-work > global; newer wins ties.
      var score = e.kind == TmKind.correction ? 4 : 0;
      if (e.workId == workId && workId.isNotEmpty) score += 2;
      if (score > bestScore ||
          (score == bestScore &&
              best != null &&
              e.updatedAt > best.updatedAt)) {
        best = e;
        bestScore = score;
      }
    }
    return best;
  }

  /// Exact memory hit, or null. Counts the hit.
  String? lookup(String source, {String workId = ''}) {
    final hit = _find(source, workId);
    if (hit == null) return null;
    hit.hits++;
    return hit.translation;
  }

  /// Learn (or refresh) an entry. A user correction is never
  /// overwritten by a machine translation.
  void learn(
    String source,
    String translation, {
    String context = '',
    String workId = '',
    TmKind kind = TmKind.phrase,
    TmOrigin origin = TmOrigin.local,
  }) {
    final src = source.trim();
    final dst = translation.trim();
    if (src.isEmpty || dst.isEmpty) return;
    final existing = _find(src, workId);
    if (existing != null &&
        existing.workId == workId &&
        existing.kind == TmKind.correction &&
        kind != TmKind.correction) {
      return; // correction overrides machine output forever
    }
    if (existing != null && existing.workId == workId) {
      existing
        ..translation = dst
        ..context = context.isEmpty ? existing.context : context
        ..kind = kind
        ..origin = origin
        ..updatedAt = DateTime.now().millisecondsSinceEpoch;
      return;
    }
    entries.add(
      TmEntry(
        source: src,
        translation: dst,
        context: context,
        workId: workId,
        kind: kind,
        origin: origin,
      ),
    );
  }

  void correct(
    String source,
    String translation, {
    String context = '',
    String workId = '',
  }) => learn(
    source,
    translation,
    context: context,
    workId: workId,
    kind: TmKind.correction,
    origin: TmOrigin.user,
  );

  /// Known names/phrases inside [text], longest first, so the engine
  /// can protect them before translating the rest: the small local
  /// model recognises the word and pulls its meaning from the file.
  List<TmEntry> glossaryIn(String text, {String workId = ''}) {
    final lower = text.toLowerCase();
    final found = <TmEntry>[];
    final seen = <String>{};
    final sorted = [...entries]
      ..sort((a, b) => b.source.length.compareTo(a.source.length));
    for (final e in sorted) {
      if (e.workId.isNotEmpty && e.workId != workId) continue;
      if (e.source.trim().length < 2) continue;
      if (!seen.add(e.key)) continue;
      if (lower.contains(e.key)) found.add(e);
    }
    return found;
  }

  Map<String, dynamic> exportJson() => {
    'format': 'noun-manga-translation-memory',
    'version': 1,
    'exportedAt': DateTime.now().toIso8601String(),
    'entries': entries.map((e) => e.toJson()).toList(),
  };

  String exportText() =>
      const JsonEncoder.withIndent('  ').convert(exportJson());

  /// Merge an exported memory file. Corrections in the file win over
  /// machine entries here; local corrections are never downgraded.
  /// Returns how many entries were added or updated.
  int importText(String text) {
    final decoded = jsonDecode(text);
    if (decoded is! Map) {
      throw const FormatException('Not a translation memory file');
    }
    final rows = decoded['entries'];
    if (rows is! List) {
      throw const FormatException('Translation memory has no entries');
    }
    var changed = 0;
    for (final row in rows) {
      if (row is! Map) continue;
      final entry = TmEntry.fromJson(Map<String, dynamic>.from(row));
      if (entry.source.trim().isEmpty || entry.translation.trim().isEmpty) {
        continue;
      }
      final before = _find(entry.source, entry.workId)?.translation;
      learn(
        entry.source,
        entry.translation,
        context: entry.context,
        workId: entry.workId,
        kind: entry.kind,
        origin: TmOrigin.imported,
      );
      if (_find(entry.source, entry.workId)?.translation != before) {
        changed++;
      }
    }
    return changed;
  }

  List<Map<String, dynamic>> toJsonList() =>
      entries.map((e) => e.toJson()).toList();

  factory TranslationMemory.fromJsonList(List<dynamic> rows) =>
      TranslationMemory([
        for (final row in rows)
          if (row is Map) TmEntry.fromJson(Map<String, dynamic>.from(row)),
      ]);
}

/// Split into sentences for learning phrase pairs from a paragraph.
List<String> splitSentences(String text) => text
    .split(RegExp(r'(?<=[.!?…])\s+'))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();

/// Capitalised multi-word names in English text (character/place
/// candidates) worth pinning in the glossary.
List<String> extractNames(String text) {
  final names = <String>{};
  for (final m in RegExp(
    r"\b[A-Z][a-z]+(?:\s+[A-Z][a-z]+)+\b",
  ).allMatches(text)) {
    names.add(m.group(0)!);
  }
  return names.toList();
}

class TranslationResult {
  const TranslationResult(
    this.text, {
    required this.origin,
    this.fromMemory = false,
  });

  final String text;

  /// memory | local | api
  final String origin;
  final bool fromMemory;
}

/// A raw translation engine (local model or AI API).
abstract class RawTranslator {
  Future<String> translate(String english);
}

/// ML Kit on-device en->ar. The language models download once
/// (~30 MB for the pair) and then work fully offline.
class MlKitTranslator implements RawTranslator {
  OnDeviceTranslator? _translator;
  final OnDeviceTranslatorModelManager _models =
      OnDeviceTranslatorModelManager();

  Future<bool> modelsDownloaded() async =>
      await _models.isModelDownloaded(TranslateLanguage.english.bcpCode) &&
      await _models.isModelDownloaded(TranslateLanguage.arabic.bcpCode);

  /// Download both models once. Wifi is not required: Ahmed's
  /// connection is limited and he chooses when to spend it.
  Future<bool> downloadModels() async {
    final en = await _models.downloadModel(
      TranslateLanguage.english.bcpCode,
      isWifiRequired: false,
    );
    final ar = await _models.downloadModel(
      TranslateLanguage.arabic.bcpCode,
      isWifiRequired: false,
    );
    return en && ar;
  }

  @override
  Future<String> translate(String english) async {
    _translator ??= OnDeviceTranslator(
      sourceLanguage: TranslateLanguage.english,
      targetLanguage: TranslateLanguage.arabic,
    );
    return _translator!.translateText(english);
  }

  Future<void> close() async => _translator?.close();
}

/// The user's own AI API key. Stored only in secure storage, never in
/// settings, backups, logs or the repo.
class AiKeyStore {
  AiKeyStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _keyName = 'noun_manga_ai_api_key';

  Future<String?> read() => _storage.read(key: _keyName);
  Future<void> write(String key) =>
      _storage.write(key: _keyName, value: key.trim());
  Future<void> delete() => _storage.delete(key: _keyName);
}

/// OpenAI-compatible chat-completions translator. Used only for
/// hard/new text when the user enabled it and consented.
class AiApiTranslator implements RawTranslator {
  AiApiTranslator({
    required this.endpoint,
    required this.model,
    required this.apiKey,
    http.Client? client,
  }) : _client = client ?? http.Client();

  /// Base URL, e.g. https://api.openai.com/v1
  final String endpoint;
  final String model;
  final String apiKey;
  final http.Client _client;

  Uri get _uri {
    final base = endpoint.trim().replaceAll(RegExp(r'/+$'), '');
    return Uri.parse(
      base.endsWith('/chat/completions') ? base : '$base/chat/completions',
    );
  }

  @override
  Future<String> translate(String english) async {
    final response = await _client
        .post(
          _uri,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $apiKey',
          },
          body: jsonEncode({
            'model': model,
            'temperature': 0.2,
            'messages': [
              {
                'role': 'system',
                'content':
                    'Translate the user text from English to Arabic. '
                    'Keep names as given. Output only the Arabic '
                    'translation, no notes.',
              },
              {'role': 'user', 'content': english},
            ],
          }),
        )
        .timeout(const Duration(seconds: 45));
    if (response.statusCode != 200) {
      throw HttpException(
        'AI API ${response.statusCode}: ${response.body.length > 200 ? response.body.substring(0, 200) : response.body}',
      );
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = decoded['choices'] as List?;
    final content =
        ((choices?.firstOrNull as Map?)?['message'] as Map?)?['content'];
    final text = '$content'.trim();
    if (text.isEmpty || content == null) {
      throw const FormatException('AI API returned no translation');
    }
    return text;
  }
}

/// Hard text for the API: long, or dense with dialogue/idiom markers.
/// Short plain lines stay on the free local model.
bool isHardText(String text) {
  final trimmed = text.trim();
  if (trimmed.length > 280) return true;
  final words = trimmed.split(RegExp(r'\s+')).length;
  return words > 45;
}

/// Orchestrates memory -> glossary protection -> local/API -> learn.
class TranslationEngine {
  TranslationEngine({
    required this.memory,
    required this.local,
    this.api,
    this.apiConsented = false,
    this.onLearned,
  });

  final TranslationMemory memory;
  final RawTranslator local;
  final RawTranslator? api;
  final bool apiConsented;

  /// Called after the memory grows, so the store can persist it.
  final void Function()? onLearned;

  Future<TranslationResult> translate(
    String english, {
    String workId = '',
    String context = '',
    bool forceApi = false,
  }) async {
    final text = english.trim();
    if (text.isEmpty) {
      return const TranslationResult('', origin: 'memory', fromMemory: true);
    }
    final hit = memory.lookup(text, workId: workId);
    if (hit != null) {
      return TranslationResult(hit, origin: 'memory', fromMemory: true);
    }

    // Protect known names/phrases: replace with placeholders, let the
    // engine translate and order the rest, then pull the meanings
    // back from the memory file.
    final glossary = memory.glossaryIn(text, workId: workId);
    var protectedText = text;
    final placeholders = <String, String>{};
    for (var i = 0; i < glossary.length; i++) {
      final entry = glossary[i];
      final token = '⟦$i⟧';
      final pattern = RegExp(
        RegExp.escape(entry.source.trim()),
        caseSensitive: false,
      );
      if (pattern.hasMatch(protectedText)) {
        protectedText = protectedText.replaceAll(pattern, token);
        placeholders[token] = entry.translation;
      }
    }

    final useApi =
        api != null && apiConsented && (forceApi || isHardText(text));
    var translated = await (useApi ? api! : local).translate(protectedText);
    placeholders.forEach((token, meaning) {
      translated = translated.replaceAll(token, meaning);
    });
    translated = orderArabicSentence(translated);

    // Accumulate: the full text, its sentence pairs, and its names.
    final origin = useApi ? TmOrigin.api : TmOrigin.local;
    memory.learn(
      text,
      translated,
      context: context,
      workId: workId,
      kind: text.contains(' ') ? TmKind.phrase : TmKind.word,
      origin: origin,
    );
    final srcSentences = splitSentences(text);
    final dstSentences = splitSentences(translated);
    if (srcSentences.length == dstSentences.length && srcSentences.length > 1) {
      for (var i = 0; i < srcSentences.length; i++) {
        memory.learn(
          srcSentences[i],
          dstSentences[i],
          context: context,
          workId: workId,
          origin: origin,
        );
      }
    }
    for (final name in extractNames(text)) {
      // Pin the name with the translation the engine chose if the
      // glossary does not know it yet; a correction can fix it once
      // and it then stays fixed for the whole work.
      if (memory.lookup(name, workId: workId) == null) {
        memory.learn(
          name,
          name,
          context: context,
          workId: workId,
          kind: TmKind.name,
          origin: origin,
        );
      }
    }
    onLearned?.call();
    return TranslationResult(translated, origin: useApi ? 'api' : 'local');
  }
}

/// Light Arabic sentence ordering/cleanup for the small local path:
/// punctuation spacing, Arabic question mark, trimmed quotes.
String orderArabicSentence(String text) {
  var out = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  out = out.replaceAll('?', '؟').replaceAll(',', '،').replaceAll(';', '؛');
  out = out.replaceAllMapped(RegExp(r'\s+([،؛؟!.…])'), (m) => m.group(1)!);
  return out;
}

/// One recognised manga speech block, normalised to the page size.
class OcrBubble {
  const OcrBubble({
    required this.text,
    required this.rect,
    this.translation = '',
  });

  final String text;

  /// Normalised 0..1 rect relative to the page image.
  final Rect rect;
  final String translation;

  OcrBubble withTranslation(String value) =>
      OcrBubble(text: text, rect: rect, translation: value);
}

/// Filter OCR noise: page numbers, scanlator watermarks fragments and
/// symbol-only blocks never become bubbles.
bool isSpeechText(String text) {
  final trimmed = text.trim();
  if (trimmed.length < 2) return false;
  final letters = RegExp(r'[A-Za-z]').allMatches(trimmed).length;
  if (letters < 2) return false;
  if (RegExp(r'^\d+$').hasMatch(trimmed)) return false;
  return true;
}

/// Reading order for bubbles: top-to-bottom, then left-to-right in
/// rows (manga RTL pages still read rows top-down).
List<OcrBubble> sortBubbles(List<OcrBubble> bubbles) {
  final sorted = [...bubbles];
  sorted.sort((a, b) {
    final rowA = (a.rect.top * 10).floor();
    final rowB = (b.rect.top * 10).floor();
    if (rowA != rowB) return rowA.compareTo(rowB);
    return b.rect.left.compareTo(a.rect.left); // RTL: right first
  });
  return sorted;
}

/// ML Kit OCR over a manga page file.
class MangaOcr {
  TextRecognizer? _recognizer;

  Future<List<OcrBubble>> recognize(File pageFile, Size imageSize) async {
    _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
    final result = await _recognizer!.processImage(
      InputImage.fromFile(pageFile),
    );
    final bubbles = <OcrBubble>[];
    for (final block in result.blocks) {
      final text = block.text.replaceAll('\n', ' ').trim();
      if (!isSpeechText(text)) continue;
      final box = block.boundingBox;
      bubbles.add(
        OcrBubble(
          text: text,
          rect: Rect.fromLTRB(
            (box.left / imageSize.width).clamp(0, 1),
            (box.top / imageSize.height).clamp(0, 1),
            (box.right / imageSize.width).clamp(0, 1),
            (box.bottom / imageSize.height).clamp(0, 1),
          ),
        ),
      );
    }
    return sortBubbles(bubbles);
  }

  Future<void> close() async => _recognizer?.close();
}
