/// Cover fullscreen zoom + save (v1.8.0, Ahmed): tap a cover in
/// manga/audio/novel details to pinch-zoom it and save the image
/// to the device Downloads folder (share fallback).
library;

import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_scope.dart';
import '../core/theme.dart';

String coverFileName(String title, String url) {
  final safe = title
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
      .trim()
      .replaceAll(RegExp(r'\s+'), '-');
  final ext = RegExp(r'\.(png|webp|jpeg|jpg)(\?|$)')
      .firstMatch(url.toLowerCase())
      ?.group(1);
  return '${safe.isEmpty ? 'cover' : safe}.${ext ?? 'jpg'}';
}

/// Saves cover bytes to public Downloads when writable; returns the
/// path, or null when the caller should fall back to sharing.
Future<String?> saveCoverBytes(
  List<int> bytes,
  String fileName, {
  Directory? downloadsDir,
}) async {
  final dir =
      downloadsDir ?? Directory('/storage/emulated/0/Download/nounManga');
  try {
    await dir.create(recursive: true);
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  } catch (_) {
    return null;
  }
}

void openCoverZoom(
  BuildContext context, {
  required String title,
  required String coverUrl,
}) {
  if (coverUrl.isEmpty) return;
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CoverZoomScreen(title: title, coverUrl: coverUrl),
    ),
  );
}

class CoverZoomScreen extends StatefulWidget {
  const CoverZoomScreen({
    super.key,
    required this.title,
    required this.coverUrl,
  });
  final String title;
  final String coverUrl;

  @override
  State<CoverZoomScreen> createState() => _CoverZoomScreenState();
}

class _CoverZoomScreenState extends State<CoverZoomScreen> {
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final s = AppScope.of(context).strings(context);
    try {
      final List<int> bytes;
      if (widget.coverUrl.startsWith('http')) {
        final res = await http
            .get(Uri.parse(widget.coverUrl))
            .timeout(const Duration(seconds: 30));
        if (res.statusCode != 200) throw StateError('HTTP ${res.statusCode}');
        bytes = res.bodyBytes;
      } else {
        bytes = await File(widget.coverUrl).readAsBytes();
      }
      final name = coverFileName(widget.title, widget.coverUrl);
      final saved = await saveCoverBytes(bytes, name);
      if (!mounted) return;
      if (saved != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              s.t('اتحفظ الغلاف في التنزيلات', 'Cover saved to Downloads'),
            ),
          ),
        );
      } else {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/$name');
        await file.writeAsBytes(bytes, flush: true);
        await SharePlus.instance.share(
          ShareParams(files: [XFile(file.path)], text: widget.title),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.t('تعذر حفظ الغلاف', 'Could not save the cover')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    final reduceMotion =
        context.soft.reduceMotion || MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              minScale: 1,
              maxScale: 5,
              child: Center(
                child: widget.coverUrl.startsWith('http')
                    ? Image.network(
                        widget.coverUrl,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 64,
                        ),
                      )
                    : Image.file(
                        File(widget.coverUrl),
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 64,
                        ),
                      ),
              ),
            ),
          ),
          PositionedDirectional(
            top: MediaQuery.paddingOf(context).top + 12,
            start: 16,
            child: GlassSurface(
              radius: 999,
              child: IconButton(
                tooltip: s.t('رجوع', 'Back'),
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ),
          PositionedDirectional(
            top: MediaQuery.paddingOf(context).top + 12,
            end: 16,
            child: GlassSurface(
              radius: 999,
              child: IconButton(
                tooltip: s.t('حفظ الغلاف', 'Save cover'),
                icon: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded),
                onPressed: _saving ? null : _save,
              ),
            ),
          ),
          if (!reduceMotion)
            Positioned(
              bottom: MediaQuery.paddingOf(context).bottom + 18,
              left: 0,
              right: 0,
              child: Text(
                s.t('قرّب بإصبعين للتكبير', 'Pinch to zoom'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
