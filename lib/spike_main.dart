import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// Spike entrypoint: proves a real extension APK loads inside this
/// Flutter app through the Kotlin bridge and returns live data.
/// Run/build with: flutter run -t lib/spike_main.dart
void main() => runApp(const SpikeApp());

const _channel = MethodChannel('dev.ahmed.pacmanmanga/extensions');
const _defaultExtensionUrl =
    'https://github.com/keiyoushi/extensions/releases/download/19bb42f-0/tachiyomi-all.mangadex-v1.6.9.apk';

class SpikeApp extends StatelessWidget {
  const SpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'noun Manga Extension Spike',
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF5B6CFF),
      ),
      home: const SpikeScreen(),
    );
  }
}

class SpikeScreen extends StatefulWidget {
  const SpikeScreen({super.key});

  @override
  State<SpikeScreen> createState() => _SpikeScreenState();
}

class _SpikeScreenState extends State<SpikeScreen> {
  final _log = <String>[];
  bool _busy = false;
  List<dynamic> _sources = const [];
  List<dynamic> _mangas = const [];
  int? _sourceId;

  void _add(String line) => setState(() => _log.add(line));

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _log.clear();
      _mangas = const [];
    });
    try {
      _add('Downloading extension APK…');
      final downloaded = await _channel.invokeMapMethod<String, dynamic>(
        'downloadExtension',
        {'url': _defaultExtensionUrl},
      );
      _add(
        'Downloaded ${downloaded?['bytes']} bytes to ${downloaded?['path']}',
      );

      _add('Loading extension through Kotlin bridge…');
      final loaded = await _channel.invokeMapMethod<String, dynamic>(
        'loadExtension',
        {'path': downloaded?['path']},
      );
      _sources = (loaded?['sources'] as List?) ?? const [];
      _add(
        'Loaded ${loaded?['name']} ${loaded?['versionName']} '
        '(lib ${loaded?['libVersion']}): ${_sources.length} sources',
      );
      final en = _sources.cast<Map<dynamic, dynamic>>().firstWhere(
        (s) => s['lang'] == 'en',
        orElse: () => _sources.first as Map<dynamic, dynamic>,
      );
      _sourceId = (en['id'] as num).toInt();
      _add('Using source ${en['name']} [${en['lang']}] id=$_sourceId');

      final popular = await _channel.invokeMapMethod<String, dynamic>(
        'popular',
        {'sourceId': _sourceId, 'page': 1},
      );
      _mangas = (popular?['mangas'] as List?) ?? const [];
      _add(
        'Popular: ${_mangas.length} manga, hasNext=${popular?['hasNextPage']}',
      );
      for (final m in _mangas.take(3)) {
        _add('• ${(m as Map)['title']}');
      }
      if (_mangas.isNotEmpty) {
        final first = _mangas.first as Map;
        final update = await _channel.invokeMapMethod<String, dynamic>(
          'mangaUpdate',
          {'sourceId': _sourceId, 'mangaUrl': first['url']},
        );
        final chapters = (update?['chapters'] as List?) ?? const [];
        _add(
          'Details+chapters for "${first['title']}": ${chapters.length} chapters',
        );
        if (chapters.isNotEmpty) {
          final chapter = chapters.first as Map;
          final pages = await _channel.invokeListMethod<dynamic>('pages', {
            'sourceId': _sourceId,
            'chapterUrl': chapter['url'],
          });
          _add('Pages for "${chapter['name']}": ${pages?.length}');
          if (pages != null && pages.isNotEmpty) {
            _add('First page: ${(pages.first as Map)['imageUrl']}');
          }
        }
      }
      _add('SPIKE OK — extension works inside Flutter');
    } on PlatformException catch (e) {
      _add('ERROR: ${e.message}');
    } catch (e) {
      _add('ERROR: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('noun Manga Extension Spike')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton.icon(
              onPressed: _busy ? null : _run,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow_rounded),
              label: const Text('Download + load MangaDex extension'),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _log.length,
              itemBuilder: (context, i) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(_log[i], style: const TextStyle(fontSize: 13)),
              ),
            ),
          ),
          if (_mangas.isNotEmpty)
            SizedBox(
              height: 150,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(12),
                itemCount: _mangas.length,
                itemBuilder: (context, i) {
                  final m = _mangas[i] as Map;
                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: SizedBox(
                      width: 90,
                      child: Column(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.network(
                                '${m['thumbnailUrl']}',
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const ColoredBox(color: Colors.black12),
                              ),
                            ),
                          ),
                          Text(
                            '${m['title']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
