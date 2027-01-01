import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'image_cache.dart';

/// Dynamic cover colours (v1.4.1): the details screen and the
/// continue-reading card tint themselves from the manga cover, like
/// the reference screenshots Ahmed sent — purple cover, purple Read
/// button; pink cover, pink button.
///
/// The dominant/vibrant colour is extracted once from a tiny 48px
/// decode, cached in memory and on disk keyed by cover URL, and every
/// derived colour passes a WCAG contrast guard (>= 4.5:1 for text)
/// by walking HSL lightness. Any failure — no cover, hide-covers,
/// extraction error — falls back to the theme accent (null palette).

/// Colours derived from one cover seed for one brightness/surface.
class CoverPalette {
  const CoverPalette({
    required this.seed,
    required this.accent,
    required this.onAccent,
    required this.ink,
  });

  /// Raw dominant/vibrant colour from the cover (header tint).
  final Color seed;

  /// Primary button / selected chip background. In dark mode this is
  /// a pastel version of the seed with dark text (as in Ahmed's
  /// screenshots); in light mode a deeper version with white text.
  final Color accent;

  /// Text/icon colour on [accent]; contrast >= 4.5:1 guaranteed.
  final Color onAccent;

  /// Seed adjusted to stay readable as text/icons on the surface.
  final Color ink;

  static CoverPalette lerp(CoverPalette a, CoverPalette b, double t) =>
      CoverPalette(
        seed: Color.lerp(a.seed, b.seed, t)!,
        accent: Color.lerp(a.accent, b.accent, t)!,
        onAccent: Color.lerp(a.onAccent, b.onAccent, t)!,
        ink: Color.lerp(a.ink, b.ink, t)!,
      );

  @override
  bool operator ==(Object other) =>
      other is CoverPalette &&
      other.seed == seed &&
      other.accent == accent &&
      other.onAccent == onAccent &&
      other.ink == ink;

  @override
  int get hashCode => Object.hash(seed, accent, onAccent, ink);
}

/// WCAG relative luminance of [c].
double relativeLuminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// WCAG contrast ratio between two colours (1..21).
double contrastRatio(Color a, Color b) {
  final la = relativeLuminance(a);
  final lb = relativeLuminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// Walks [color]'s HSL lightness (keeping hue/saturation) until its
/// contrast against [background] reaches [minRatio]. Moves away from
/// the background's lightness first; if that direction saturates,
/// tries the other. Always returns the best colour found.
Color ensureContrast(Color color, Color background, {double minRatio = 4.5}) {
  if (contrastRatio(color, background) >= minRatio) return color;
  final hsl = HSLColor.fromColor(color);
  final darkenFirst = relativeLuminance(background) > 0.18;
  for (final direction in [darkenFirst ? -1 : 1, darkenFirst ? 1 : -1]) {
    var best = color;
    var bestRatio = contrastRatio(color, background);
    for (var step = 1; step <= 40; step++) {
      final lightness = (hsl.lightness + direction * step * 0.025).clamp(
        0.0,
        1.0,
      );
      final candidate = hsl.withLightness(lightness).toColor();
      final ratio = contrastRatio(candidate, background);
      if (ratio > bestRatio) {
        best = candidate;
        bestRatio = ratio;
      }
      if (ratio >= minRatio) return candidate;
      if (lightness == 0.0 || lightness == 1.0) break;
    }
    if (bestRatio >= minRatio) return best;
  }
  // Extremely defensive: black or white always reaches 4.5 against
  // any background one of them is paired with here.
  return contrastRatio(Colors.black, background) >=
          contrastRatio(Colors.white, background)
      ? Colors.black
      : Colors.white;
}

/// Builds a [CoverPalette] from a cover [seed] for the given
/// [brightness] and [surface] (the scaffold/card colour text sits on).
CoverPalette paletteFromSeed(
  Color seed, {
  required Brightness brightness,
  required Color surface,
}) {
  final hsl = HSLColor.fromColor(seed);
  // Keep some saturation so a grey cover still tints gently, but do
  // not invent colour for a truly monochrome cover.
  final saturation = hsl.saturation < 0.08
      ? hsl.saturation
      : hsl.saturation.clamp(0.35, 0.85);
  final Color accent;
  final Color onAccent;
  if (brightness == Brightness.dark) {
    // Pastel button, dark text — the look in Ahmed's screenshots.
    var candidate = hsl
        .withSaturation(saturation)
        .withLightness(0.78)
        .toColor();
    final darkText = hsl
        .withSaturation(math.min(saturation, 0.6))
        .withLightness(0.12)
        .toColor();
    candidate = ensureContrast(candidate, darkText);
    accent = candidate;
    onAccent = darkText;
  } else {
    var candidate = hsl
        .withSaturation(saturation)
        .withLightness(0.42)
        .toColor();
    candidate = ensureContrast(candidate, Colors.white);
    accent = candidate;
    onAccent = Colors.white;
  }
  final inkSeed = hsl
      .withSaturation(saturation)
      .withLightness(brightness == Brightness.dark ? 0.75 : 0.38)
      .toColor();
  return CoverPalette(
    seed: seed,
    accent: accent,
    onAccent: onAccent,
    ink: ensureContrast(inkSeed, surface),
  );
}

/// Picks the dominant/vibrant colour from raw RGBA pixels.
///
/// Colours are bucketed to 4 bits per channel; each bucket scores by
/// population weighted toward saturation and mid lightness, so a
/// vivid character/accent colour beats a large dull background, while
/// a mostly monochrome cover still yields its dominant tone.
/// Returns null for empty/fully transparent input.
Color? extractDominantColor(Uint8List rgba, int width, int height) {
  if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
    return null;
  }
  // bucket -> [count, rSum, gSum, bSum]
  final buckets = <int, List<int>>{};
  var sampled = 0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final a = rgba[i + 3];
    if (a < 128) continue;
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    final bucket = buckets.putIfAbsent(key, () => [0, 0, 0, 0]);
    bucket[0]++;
    bucket[1] += r;
    bucket[2] += g;
    bucket[3] += b;
    sampled++;
  }
  if (sampled == 0) return null;
  Color? best;
  var bestScore = -1.0;
  for (final bucket in buckets.values) {
    final count = bucket[0];
    final color = Color.fromARGB(
      255,
      bucket[1] ~/ count,
      bucket[2] ~/ count,
      bucket[3] ~/ count,
    );
    final hsl = HSLColor.fromColor(color);
    // Vibrancy weight: saturated mid-lightness colours win; near
    // black/white backgrounds are heavily discounted but can still
    // win on a monochrome cover by sheer population.
    final lightnessFactor = 1.0 - (hsl.lightness - 0.5).abs() * 1.6;
    final score =
        count *
        (0.25 + hsl.saturation * 1.75) *
        lightnessFactor.clamp(0.08, 1.0);
    if (score > bestScore) {
      bestScore = score;
      best = color;
    }
  }
  return best;
}

/// Top-level entry for [compute]: (rgba, width, height) -> ARGB int.
int? _extractArgb((Uint8List, int, int) input) {
  final color = extractDominantColor(input.$1, input.$2, input.$3);
  return color?.toARGB32();
}

/// Extracts and caches cover seed colours.
///
/// Memory cache + a small JSON file in the app cache directory keyed
/// by a hash of the cover URL/path, so each cover is decoded for
/// palette purposes at most once across app restarts.
class CoverPaletteService {
  CoverPaletteService({this.cacheDir, ImageCacheService? imageCache})
    : _imageCache = imageCache ?? appImageCache;

  /// Injected directory (tests); null uses the app cache dir.
  final Directory? cacheDir;
  final ImageCacheService _imageCache;

  final Map<String, Future<Color?>> _inFlight = {};
  final Map<String, Color?> _memory = {};
  Map<String, int>? _disk;
  Future<void>? _diskLoading;

  String _keyFor(String coverUrl, String coverPath) =>
      sha256.convert(utf8.encode('$coverUrl\n$coverPath')).toString();

  Future<File> _diskFile() async {
    final dir = cacheDir ?? await getApplicationCacheDirectory();
    return File('${dir.path}/cover-palettes.json');
  }

  Future<void> _loadDisk() {
    return _diskLoading ??= () async {
      try {
        final file = await _diskFile();
        if (await file.exists()) {
          final decoded = jsonDecode(await file.readAsString());
          if (decoded is Map) {
            _disk = {
              for (final e in decoded.entries)
                if (e.value is num) '${e.key}': (e.value as num).toInt(),
            };
            return;
          }
        }
      } catch (_) {
        // Corrupt cache is disposable; start fresh.
      }
      _disk = {};
    }();
  }

  Future<void> _saveDisk() async {
    try {
      final file = await _diskFile();
      await file.parent.create(recursive: true);
      // Bound the cache; palettes are tiny and re-extractable.
      final entries = _disk!.entries.toList();
      final trimmed = entries.length > 600
          ? Map.fromEntries(entries.sublist(entries.length - 600))
          : _disk!;
      await file.writeAsString(jsonEncode(trimmed), flush: true);
    } catch (_) {
      // Best effort only.
    }
  }

  /// Seed colour for a cover, or null when there is no usable cover.
  /// With [cacheOnly] (data saver) no network fetch is made: only an
  /// already-cached cover file is decoded.
  Future<Color?> seedFor({
    required String coverUrl,
    String coverPath = '',
    Map<String, String> headers = const {},
    bool cacheOnly = false,
  }) {
    if (coverUrl.isEmpty && coverPath.isEmpty) {
      return Future.value(null);
    }
    final key = _keyFor(coverUrl, coverPath);
    if (_memory.containsKey(key)) return Future.value(_memory[key]);
    return _inFlight.putIfAbsent(key, () async {
      try {
        final seed = await _extract(
          key,
          coverUrl: coverUrl,
          coverPath: coverPath,
          headers: headers,
          cacheOnly: cacheOnly,
        );
        _memory[key] = seed;
        return seed;
      } catch (_) {
        _memory[key] = null;
        return null;
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  Future<Color?> _extract(
    String key, {
    required String coverUrl,
    required String coverPath,
    required Map<String, String> headers,
    required bool cacheOnly,
  }) async {
    await _loadDisk();
    final cached = _disk?[key];
    if (cached != null) return Color(cached);

    File? file;
    if (coverPath.isNotEmpty && await File(coverPath).exists()) {
      file = File(coverPath);
    } else if (coverUrl.isNotEmpty) {
      file = cacheOnly
          ? await _imageCache.cachedFile(coverUrl, headers: headers)
          : await _imageCache.fileFor(coverUrl, headers: headers);
    }
    if (file == null) return null;

    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    // Decode a tiny thumbnail only: palette needs ~48px, not the
    // full cover, so this stays off the jank path.
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 48);
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (data == null) return null;
        final rgba = data.buffer.asUint8List();
        int? argb;
        try {
          argb = await compute(_extractArgb, (
            rgba,
            frame.image.width,
            frame.image.height,
          ));
        } catch (_) {
          argb = _extractArgb((rgba, frame.image.width, frame.image.height));
        }
        if (argb == null) return null;
        _disk![key] = argb;
        await _saveDisk();
        return Color(argb);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }
}

final appCoverPalettes = CoverPaletteService();

/// Builds with the cover's [CoverPalette], animating colour changes
/// smoothly. Yields null (theme accent) while loading, when
/// [enabled] is false, or when extraction fails.
class CoverAccentBuilder extends StatefulWidget {
  const CoverAccentBuilder({
    super.key,
    required this.coverUrl,
    this.coverPath = '',
    this.headers = const {},
    this.enabled = true,
    this.cacheOnly = false,
    this.fallback,
    required this.builder,
  });

  final String coverUrl;
  final String coverPath;
  final Map<String, String> headers;
  final bool enabled;
  final bool cacheOnly;

  /// Palette animated from/to when no cover colour applies; callers
  /// pass their theme accent so transitions match the resting UI.
  final CoverPalette? fallback;
  final Widget Function(BuildContext context, CoverPalette? palette) builder;

  @override
  State<CoverAccentBuilder> createState() => _CoverAccentBuilderState();
}

class _CoverAccentBuilderState extends State<CoverAccentBuilder> {
  Color? _seed;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CoverAccentBuilder old) {
    super.didUpdateWidget(old);
    if (old.coverUrl != widget.coverUrl ||
        old.coverPath != widget.coverPath ||
        old.enabled != widget.enabled) {
      _load();
    }
  }

  void _load() {
    if (!widget.enabled) {
      _seed = null;
      return;
    }
    appCoverPalettes
        .seedFor(
          coverUrl: widget.coverUrl,
          coverPath: widget.coverPath,
          headers: widget.headers,
          cacheOnly: widget.cacheOnly,
        )
        .then((seed) {
          if (mounted && seed != _seed) setState(() => _seed = seed);
        });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = (!widget.enabled || _seed == null)
        ? null
        : paletteFromSeed(
            _seed!,
            brightness: theme.brightness,
            surface: theme.scaffoldBackgroundColor,
          );
    // Animate from the theme accent to the cover palette (and
    // between covers) instead of snapping.
    final fallback =
        widget.fallback ??
        CoverPalette(
          seed: theme.colorScheme.primary,
          accent: theme.colorScheme.primary,
          onAccent: theme.colorScheme.onPrimary,
          ink: theme.colorScheme.primary,
        );
    return TweenAnimationBuilder<CoverPalette>(
      tween: CoverPaletteTween(end: target ?? fallback),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      builder: (context, palette, _) => widget.builder(
        context,
        target == null && palette == fallback ? null : palette,
      ),
    );
  }
}

class CoverPaletteTween extends Tween<CoverPalette> {
  CoverPaletteTween({super.begin, required CoverPalette end}) : super(end: end);

  @override
  CoverPalette lerp(double t) => CoverPalette.lerp(begin!, end!, t);
}
