/// Anime + Cartoon (v1.9.0, Ahmed): separate partitions, bundled-ready
/// sources with dubbed-Arabic / subtitled / original filters, details
/// with Description first, HLS adaptive player (manual quality, speed,
/// seek gestures, skip intro, next episode, embedded/external
/// subtitles, resume, watched tracking, offline download), and a
/// simple-by-default customizable library.
library;

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../core/video_models.dart';

import 'dart:convert';
import 'dart:typed_data';

import '../services/rust_core.dart';
import '../services/video_catalog.dart';
import 'common.dart';
import 'cover_zoom.dart';

String _modeLabel(S s, VideoAudioMode mode, String language) => switch (mode) {
  VideoAudioMode.dubbed =>
    language == 'ar'
        ? s.t('مدبلج عربي', 'Arabic dubbed')
        : s.t('مدبلج', 'Dubbed'),
  VideoAudioMode.subtitled => s.t('مترجم', 'Subtitled'),
  VideoAudioMode.original => s.t('الأصلي', 'Original'),
};

class VideoSectionScreen extends StatefulWidget {
  const VideoSectionScreen({super.key, required this.kind, this.previewTitles});
  final VideoKind kind;

  /// Injected rows (tests/screenshots); null = live Archive catalogue.
  final List<VideoTitle>? previewTitles;

  @override
  State<VideoSectionScreen> createState() => _VideoSectionScreenState();
}

class _VideoSectionScreenState extends State<VideoSectionScreen> {
  VideoFilter _filter = VideoFilter.all;
  String _query = '';
  List<VideoTitle> _titles = const [];
  bool _loading = false;
  String? _error;
  final _catalog = VideoCatalog();

  List<VideoSourceDef> get _sources => videoSourcesFor(widget.kind);
  List<VideoSourceDef> get _visibleSources {
    final hidden = AppScope.of(context).controller.videoHiddenSources;
    // Working sources ship visible; unproven ship hidden. The stored
    // set toggles either state (hide working / show unproven).
    return _sources
        .where((s) => s.working != hidden.contains(s.id))
        .where(
          (s) => _filter.accepts(
            language: s.language == 'all' ? 'ar' : s.language,
            mode: s.mode,
          ),
        )
        .toList();
  }

  @override
  void initState() {
    super.initState();
    if (widget.previewTitles != null) {
      _titles = widget.previewTitles!;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final archiveSources = _sources.where((s) => s.isArchive).toList();
    final results = <VideoTitle>[];
    Object? failure;
    for (final source in archiveSources) {
      try {
        results.addAll(await _catalog.search(source, _query));
      } catch (e) {
        failure = e;
      }
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _titles = results;
      _error = results.isEmpty && failure != null ? '$failure' : null;
    });
  }

  List<VideoTitle> get _filteredTitles => _titles
      .where((t) => _filter.accepts(language: t.language, mode: t.mode))
      .where(
        (t) =>
            _query.trim().isEmpty ||
            t.title.toLowerCase().contains(_query.trim().toLowerCase()),
      )
      .toList();

  Future<void> _importLocal() async {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['mp4', 'mkv', 'webm', 'mov', 'm3u8'],
    );
    if (picked.isEmpty || !mounted) return;
    for (final file in picked) {
      final path = file.path;
      if (path == null) continue;
      final title = VideoTitle(
        id: 'local-${widget.kind.name}:$path',
        title: file.name.replaceAll(RegExp(r'\.[^.]+$'), ''),
        kind: widget.kind,
        language: 'all',
        mode: VideoAudioMode.original,
        sourceId: 'local-${widget.kind.name}',
        sourceLabel: s.t('ملفات محلية', 'Local files'),
        episodes: [
          VideoEpisode(
            id: 'local:$path',
            title: file.name,
            localPath: path,
            number: 1,
          ),
        ],
      );
      scope.controller.upsertVideoTitle(title, notify: false);
      scope.controller.setVideoSaved(title, true);
    }
    if (mounted) {
      showMessage(context, s.t('اتحفظ في المكتبة', 'Saved to your library'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    final isAnime = widget.kind == VideoKind.anime;
    final filters = <(VideoFilter, String)>[
      (VideoFilter.all, s.all),
      (VideoFilter.dubbedArabic, s.t('مدبلج عربي', 'Arabic dubbed')),
      (VideoFilter.subtitled, s.t('مترجم', 'Subtitled')),
      (VideoFilter.original, s.t('الأصلي', 'Original')),
      (VideoFilter.arabic, s.t('عربي', 'Arabic')),
      (VideoFilter.english, s.t('إنجليزي', 'English')),
    ];
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, bottomBarClearance(context)),
      children: [
        Text(
          isAnime ? s.t('أنمي', 'Anime') : s.t('كرتون', 'Cartoon'),
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        GlassSurface(
          radius: 999,
          qualityCap: 'standard',
          child: TextField(
            onChanged: (v) => setState(() => _query = v),
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              hintText: s.t('ابحث…', 'Search…'),
              prefixIcon: const Padding(
                padding: EdgeInsetsDirectional.only(start: 16, end: 8),
                child: PacIcon(PacIconName.search, size: 20),
              ),
              prefixIconConstraints: const BoxConstraints(),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide(color: t.accentInk, width: 1.6),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (filter, label) in filters)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: PressScale(
                    onTap: () => setState(() => _filter = filter),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: _filter == filter ? t.accent : t.inset,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: t.inset),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: _filter == filter
                              ? t.onAccent
                              : t.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          s.t('المصادر الجاهزة', 'Ready sources'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        for (final source in _visibleSources)
          _SourceTile(source: source, onImportLocal: _importLocal),
        _HiddenSources(kind: widget.kind),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                s.t('الأعمال', 'Titles'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (_loading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_error != null)
          Text(
            s.t(
              'تعذر تحميل الكتالوج، جرّب تاني.',
              'Could not load the catalogue; try again.',
            ),
            style: TextStyle(color: t.textSecondary),
          )
        else if (_filteredTitles.isEmpty && !_loading)
          Text(
            s.t('لا أعمال مطابقة للفلتر.', 'No titles match this filter.'),
            style: TextStyle(color: t.textSecondary),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 14,
              crossAxisSpacing: 12,
              childAspectRatio: 0.62,
            ),
            itemCount: _filteredTitles.length,
            itemBuilder: (context, i) =>
                VideoTitleCard(title: _filteredTitles[i]),
          ),
      ],
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({required this.source, required this.onImportLocal});
  final VideoSourceDef source;
  final VoidCallback onImportLocal;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SoftCard(
        child: Row(
          children: [
            PacIcon(
              source.kind == VideoKind.anime
                  ? PacIconName.tv
                  : PacIconName.film,
              size: 24,
              color: t.accentInk,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    source.name,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  Text(
                    '${_modeLabel(s, source.mode, source.language)} • '
                    '${source.language.toUpperCase()}'
                    '${source.working ? '' : ' • ${s.t('غير مثبت', 'unproven')}'}',
                    style: TextStyle(color: t.textSecondary, fontSize: 12.5),
                  ),
                  if (!source.working)
                    Text(
                      s.t(source.noteAr, source.noteEn),
                      style: TextStyle(color: t.textSecondary, fontSize: 12),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: s.t('إخفاء', 'Hide'),
              onPressed: () =>
                  scope.controller.setVideoSourceHidden(source.id, true),
              icon: const PacIcon(PacIconName.eyeOff, size: 20),
            ),
            if (source.isLocal)
              FilledButton(
                onPressed: onImportLocal,
                child: Text(s.t('استيراد', 'Import')),
              )
            else if (source.homeUrl.isNotEmpty)
              IconButton(
                tooltip: s.t('فتح', 'Open'),
                onPressed: () => launchUrl(
                  Uri.parse(source.homeUrl),
                  mode: LaunchMode.inAppBrowserView,
                ),
                icon: const PacIcon(PacIconName.external, size: 20),
              ),
          ],
        ),
      ),
    );
  }
}

class _HiddenSources extends StatelessWidget {
  const _HiddenSources({required this.kind});
  final VideoKind kind;
  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    return ListenableBuilder(
      listenable: scope.controller,
      builder: (context, _) {
        final all = videoSourcesFor(kind)
            .where(
              (src) =>
                  src.working ==
                  scope.controller.videoHiddenSources.contains(src.id),
            )
            .toList();
        if (all.isEmpty) return const SizedBox.shrink();
        return ExpansionTile(
          title: Text(
            s.t(
              'مصادر مخفية قابلة للاسترجاع (${all.length})',
              'Hidden restorable sources (${all.length})',
            ),
          ),
          children: [
            for (final source in all)
              ListTile(
                title: Text(source.name),
                subtitle: Text(s.t(source.noteAr, source.noteEn)),
                trailing: TextButton(
                  onPressed: () => scope.controller.setVideoSourceHidden(
                    source.id,
                    !scope.controller.videoHiddenSources.contains(source.id),
                  ),
                  child: Text(s.t('استرجاع', 'Restore')),
                ),
              ),
          ],
        );
      },
    );
  }
}

class VideoTitleCard extends StatelessWidget {
  const VideoTitleCard({super.key, required this.title});
  final VideoTitle title;
  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    final t = context.soft;
    return PressScale(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoDetailsScreen(title: title),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: title.coverUrl.isEmpty
                  ? Container(
                      color: t.inset,
                      alignment: Alignment.center,
                      child: PacIcon(
                        title.kind == VideoKind.anime
                            ? PacIconName.tv
                            : PacIconName.film,
                        size: 40,
                        color: t.textSecondary,
                      ),
                    )
                  : Image.network(
                      title.coverUrl,
                      fit: BoxFit.cover,
                      width: double.infinity,
                      errorBuilder: (_, _, _) => Container(color: t.inset),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          Text(
            _modeLabel(s, title.mode, title.language),
            style: TextStyle(color: t.textSecondary, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

class VideoDetailsScreen extends StatefulWidget {
  const VideoDetailsScreen({super.key, required this.title});
  final VideoTitle title;
  @override
  State<VideoDetailsScreen> createState() => _VideoDetailsScreenState();
}

class _VideoDetailsScreenState extends State<VideoDetailsScreen> {
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.title.episodes.isEmpty &&
        widget.title.sourceId.startsWith('archive-')) {
      _loadEpisodes();
    }
  }

  Future<void> _loadEpisodes() async {
    setState(() => _loading = true);
    try {
      final episodes = await VideoCatalog().episodes(widget.title);
      if (!mounted) return;
      setState(() => widget.title.episodes = episodes);
      AppScope.of(context).controller.upsertVideoTitle(widget.title);
    } catch (_) {
      if (mounted) setState(() => _error = 'load');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _download(VideoEpisode episode) async {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    if (episode.streamUrl.isEmpty || isHlsUrl(episode.streamUrl)) {
      showMessage(
        context,
        s.t(
          'التنزيل متاح للملفات المباشرة، والبث HLS للمشاهدة.',
          'Download is for direct files; HLS is for streaming.',
        ),
      );
      return;
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/video/${episode.id.hashCode.abs()}.mp4');
      await file.parent.create(recursive: true);
      final res = await http
          .get(Uri.parse(episode.streamUrl))
          .timeout(const Duration(minutes: 10));
      if (res.statusCode != 200) throw StateError('HTTP ${res.statusCode}');
      await file.writeAsBytes(res.bodyBytes, flush: true);
      scope.controller.upsertVideoTitle(widget.title, notify: false);
      scope.controller.recordEpisodeDownload(
        widget.title.id,
        episode.id,
        file.path,
      );
      if (mounted) {
        setState(() => episode.localPath = file.path);
        showMessage(context, s.t('اتنزلت الحلقة', 'Episode downloaded'));
      }
    } catch (_) {
      if (mounted) {
        showMessage(context, s.t('تعذر التنزيل', 'Download failed'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    final title = scope.controller.videoTitles[widget.title.id] ?? widget.title;
    final progress = scope.controller.videoProgress[title.id];
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            title.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PressScale(
                    onTap: () => openCoverZoom(
                      context,
                      title: title.title,
                      coverUrl: title.coverUrl,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: SizedBox(
                        width: 104,
                        height: 150,
                        child: title.coverUrl.isEmpty
                            ? Container(color: t.inset)
                            : Image.network(
                                title.coverUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    Container(color: t.inset),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title.title,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${title.sourceLabel} • ${_modeLabel(s, title.mode, title.language)}',
                          style: TextStyle(color: t.textSecondary),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: () => scope.controller.setVideoSaved(
                            title,
                            !title.saved,
                          ),
                          icon: PacIcon(
                            PacIconName.bookmark,
                            size: 18,
                            color: t.onAccent,
                            filled: title.saved,
                          ),
                          label: Text(
                            title.saved
                                ? s.t('في المكتبة', 'In library')
                                : s.t('أضف للمكتبة', 'Add to library'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            TabBar(
              tabs: [
                Tab(text: s.t('الوصف', 'Description')),
                Tab(text: s.t('الحلقات', 'Episodes')),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      Text(
                        title.description.isEmpty
                            ? s.t('لا وصف متاح.', 'No description available.')
                            : title.description,
                        style: const TextStyle(height: 1.7),
                      ),
                    ],
                  ),
                  _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null
                      ? Center(
                          child: Text(
                            s.t(
                              'تعذر تحميل الحلقات.',
                              'Could not load episodes.',
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: EdgeInsets.only(
                            bottom: bottomBarClearance(context),
                          ),
                          itemCount: title.episodes.length,
                          itemBuilder: (context, i) {
                            final episode = title.episodes[i];
                            final watched =
                                progress?.watchedEpisodeIds.contains(
                                  episode.id,
                                ) ??
                                false;
                            return ListTile(
                              leading: PacIcon(
                                watched ? PacIconName.check : PacIconName.play,
                                color: t.accentInk,
                              ),
                              title: Text(
                                episode.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                episode.isDownloaded
                                    ? s.t('منزلة', 'Downloaded')
                                    : _modeLabel(s, title.mode, title.language),
                              ),
                              trailing: IconButton(
                                tooltip: s.t('تنزيل', 'Download'),
                                onPressed: () => _download(episode),
                                icon: const PacIcon(
                                  PacIconName.download,
                                  size: 20,
                                ),
                              ),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => VideoPlayerScreen(
                                    title: title,
                                    episodeIndex: i,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({
    super.key,
    required this.title,
    required this.episodeIndex,
    this.previewMode = false,
  });
  final VideoTitle title;
  final int episodeIndex;

  /// Tests/screenshots: render chrome without a platform player.
  final bool previewMode;
  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  VideoPlayerController? _player;
  late int _index = widget.episodeIndex;
  double _speed = 1;
  bool _fullscreen = false;
  List<HlsVariant> _variants = const [];
  String _qualityLabel = 'Auto';
  List<SubtitleCue> _cues = const [];
  double _subtitleSize = 18;
  int _subtitleOffsetMs = 0;
  Timer? _saveTimer;
  String? _error;

  VideoEpisode get _episode => widget.title.episodes[_index];

  @override
  void initState() {
    super.initState();
    if (!widget.previewMode) _open(_episode, resume: true);
  }

  Future<void> _open(VideoEpisode episode, {bool resume = false}) async {
    await _player?.dispose();
    _saveTimer?.cancel();
    setState(() {
      _error = null;
      _variants = const [];
      _qualityLabel = 'Auto';
      _cues = const [];
    });
    final url = episode.localPath.isNotEmpty
        ? episode.localPath
        : episode.streamUrl;
    if (url.isEmpty) {
      setState(() => _error = 'empty');
      return;
    }
    final controller = episode.localPath.isNotEmpty
        ? VideoPlayerController.file(File(url))
        : VideoPlayerController.networkUrl(Uri.parse(url));
    _player = controller;
    try {
      await controller.initialize();
      await controller.setPlaybackSpeed(_speed);
      if (resume && mounted) {
        final progress = AppScope.of(context)
            .controller
            .videoProgress[widget.title.id];
        if (progress != null &&
            progress.episodeId == episode.id &&
            progress.positionMs > 0) {
          await controller.seekTo(Duration(milliseconds: progress.positionMs));
        }
      }
      await controller.play();
      controller.addListener(_onTick);
      _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
      if (isHlsUrl(url)) _loadVariants(url);
      if (episode.subtitleUrl.isNotEmpty) _loadSubtitles(episode.subtitleUrl);
    } catch (_) {
      if (mounted) setState(() => _error = 'play');
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadVariants(String url) async {
    try {
      final res = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200 && mounted) {
        setState(() => _variants = parseHlsVariants(res.body, Uri.parse(url)));
      }
    } catch (_) {}
  }

  Future<void> _loadSubtitles(String url) async {
    try {
      final res = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200 && mounted) {
        setState(() => _cues = _parseSubtitlesFast(res.body));
      }
    } catch (_) {}
  }

  Future<void> _pickSubtitleFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt', 'vtt'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null) return;
    final text = await File(path).readAsString();
    if (mounted) setState(() => _cues = _parseSubtitlesFast(text));
  }

  void _onTick() {
    final player = _player;
    if (player == null || !mounted) return;
    final value = player.value;
    if (value.isInitialized &&
        value.duration > Duration.zero &&
        value.position >= value.duration - const Duration(seconds: 2)) {
      _save(watched: true);
      _next(auto: true);
      return;
    }
    setState(() {});
  }

  void _save({bool watched = false}) {
    final player = _player;
    if (player == null || !player.value.isInitialized || !mounted) return;
    AppScope.of(context).controller.saveVideoProgress(
      widget.title.id,
      episodeId: _episode.id,
      positionMs: player.value.position.inMilliseconds,
      durationMs: player.value.duration.inMilliseconds,
      episodeWatched: watched,
      finished: watched && _index >= widget.title.episodes.length - 1,
    );
  }

  void _next({bool auto = false}) {
    if (_index + 1 >= widget.title.episodes.length) return;
    setState(() => _index++);
    if (!widget.previewMode) _open(_episode);
  }

  Future<void> _seekBy(int seconds) async {
    final player = _player;
    if (player == null) return;
    await player.seekTo(player.value.position + Duration(seconds: seconds));
  }

  Future<void> _setQuality(HlsVariant? variant) async {
    final player = _player;
    if (player == null) return;
    final position = player.value.position;
    final url = variant?.url ?? _episode.streamUrl;
    setState(() => _qualityLabel = variant?.label ?? 'Auto');
    await player.dispose();
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    _player = controller;
    await controller.initialize();
    await controller.seekTo(position);
    await controller.setPlaybackSpeed(_speed);
    await controller.play();
    controller.addListener(_onTick);
    if (mounted) setState(() {});
  }

  Future<void> _toggleFullscreen() async {
    setState(() => _fullscreen = !_fullscreen);
    if (_fullscreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  @override
  void dispose() {
    _save();
    _saveTimer?.cancel();
    _player?.removeListener(_onTick);
    _player?.dispose();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final sec = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$sec' : '$m:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    final player = _player;
    final value = player?.value;
    final position = value?.position ?? Duration.zero;
    final duration = value?.duration ?? Duration.zero;
    final cue = subtitleAt(
      _cues,
      position.inMilliseconds,
      offsetMs: _subtitleOffsetMs,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: _fullscreen
          ? null
          : AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: Text(
                _episode.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
      body: Column(
        children: [
          Expanded(
            child: GestureDetector(
              onDoubleTapDown: (details) {
                final width = MediaQuery.sizeOf(context).width;
                _seekBy(details.globalPosition.dx < width / 2 ? -10 : 10);
              },
              onHorizontalDragEnd: (details) {
                final v = details.primaryVelocity ?? 0;
                if (v.abs() > 300) _seekBy(v > 0 ? 15 : -15);
              },
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (widget.previewMode)
                    Container(
                      color: const Color(0xFF111111),
                      alignment: Alignment.center,
                      child: const PacIcon(
                        PacIconName.play,
                        size: 72,
                        color: Colors.white,
                        filled: true,
                      ),
                    )
                  else if (_error != null)
                    Text(
                      s.t('تعذر تشغيل الحلقة.', 'Could not play this episode.'),
                      style: const TextStyle(color: Colors.white),
                    )
                  else if (player != null && value!.isInitialized)
                    AspectRatio(
                      aspectRatio: value.aspectRatio == 0
                          ? 16 / 9
                          : value.aspectRatio,
                      child: VideoPlayer(player),
                    )
                  else
                    const CircularProgressIndicator(color: Colors.white),
                  if (cue != null)
                    Positioned(
                      bottom: 28,
                      left: 24,
                      right: 24,
                      child: Text(
                        cue,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: _subtitleSize,
                          fontWeight: FontWeight.w700,
                          shadows: const [
                            Shadow(blurRadius: 6, color: Colors.black),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
            child: Column(
              children: [
                Row(
                  children: [
                    Text(
                      _fmt(position),
                      style: const TextStyle(color: Colors.white),
                    ),
                    Expanded(
                      child: Slider(
                        value: duration.inMilliseconds == 0
                            ? 0
                            : position.inMilliseconds / duration.inMilliseconds,
                        onChanged: widget.previewMode
                            ? null
                            : (v) => player?.seekTo(
                                Duration(
                                  milliseconds: (v * duration.inMilliseconds)
                                      .round(),
                                ),
                              ),
                      ),
                    ),
                    Text(
                      _fmt(duration),
                      style: const TextStyle(color: Colors.white),
                    ),
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: '-10s',
                      onPressed: () => _seekBy(-10),
                      icon: const PacIcon(
                        PacIconName.skipBack,
                        color: Colors.white,
                      ),
                    ),
                    IconButton(
                      tooltip: s.t('تشغيل/إيقاف', 'Play/Pause'),
                      onPressed: widget.previewMode
                          ? null
                          : () => value?.isPlaying == true
                                ? player?.pause()
                                : player?.play(),
                      icon: PacIcon(
                        value?.isPlaying == true
                            ? PacIconName.pause
                            : PacIconName.play,
                        color: Colors.white,
                        size: 30,
                        filled: true,
                      ),
                    ),
                    IconButton(
                      tooltip: '+10s',
                      onPressed: () => _seekBy(10),
                      icon: const PacIcon(
                        PacIconName.skipForward,
                        color: Colors.white,
                      ),
                    ),
                    TextButton(
                      onPressed: () => _seekBy(85),
                      child: Text(s.t('تخطي المقدمة', 'Skip intro')),
                    ),
                    TextButton(
                      onPressed: _index + 1 < widget.title.episodes.length
                          ? () => _next()
                          : null,
                      child: Text(s.t('الحلقة التالية', 'Next episode')),
                    ),
                    PopupMenuButton<double>(
                      tooltip: s.t('السرعة', 'Speed'),
                      initialValue: _speed,
                      onSelected: (v) {
                        setState(() => _speed = v);
                        player?.setPlaybackSpeed(v);
                      },
                      itemBuilder: (_) => [
                        for (final v in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                          PopupMenuItem(value: v, child: Text('${v}x')),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          '${_speed}x',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                    PopupMenuButton<HlsVariant?>(
                      tooltip: s.t('الجودة', 'Quality'),
                      onSelected: _setQuality,
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: null,
                          child: Text(s.t('تلقائي', 'Auto')),
                        ),
                        for (final v in _variants)
                          PopupMenuItem(value: v, child: Text(v.label)),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          _qualityLabel,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: s.t('ترجمة خارجية', 'External subtitles'),
                      onPressed: _pickSubtitleFile,
                      icon: const PacIcon(
                        PacIconName.list,
                        color: Colors.white,
                      ),
                    ),
                    IconButton(
                      tooltip: s.t('ملء الشاشة', 'Fullscreen'),
                      onPressed: _toggleFullscreen,
                      icon: const PacIcon(
                        PacIconName.maximize,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        s.t('حجم الترجمة', 'Subtitle size'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        min: 12,
                        max: 32,
                        value: _subtitleSize,
                        onChanged: (v) => setState(() => _subtitleSize = v),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _subtitleOffsetMs -= 500),
                      child: const Text('-0.5s'),
                    ),
                    Text(
                      '${(_subtitleOffsetMs / 1000).toStringAsFixed(1)}s',
                      style: const TextStyle(color: Colors.white70),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _subtitleOffsetMs += 500),
                      child: const Text('+0.5s'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Partitioned video library: continue watching first, then saved;
/// sort / grid-list / hide-finished customization.
class VideoLibrarySection extends StatelessWidget {
  const VideoLibrarySection({super.key, required this.kind});
  final VideoKind kind;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final saved = controller.savedVideos(kind);
        final continueWatching = controller.continueWatching(kind);
        final prefs = controller.videoLibraryPrefs;
        if (saved.isEmpty && continueWatching.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
              child: Text(
                kind == VideoKind.anime
                    ? s.t(
                        'لا أنمي محفوظ بعد. احفظ عملًا من قسم الأنمي وسيظهر هنا.',
                        'No saved anime yet. Save one from the Anime section.',
                      )
                    : s.t(
                        'لا كرتون محفوظ بعد. احفظ عملًا من قسم الكرتون وسيظهر هنا.',
                        'No saved cartoons yet. Save one from the Cartoon section.',
                      ),
                textAlign: TextAlign.center,
                style: const TextStyle(height: 1.7),
              ),
            ),
          );
        }
        return ListView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, bottomBarClearance(context)),
          children: [
            Row(
              children: [
                PopupMenuButton<VideoLibrarySort>(
                  tooltip: s.sort,
                  initialValue: prefs.sort,
                  onSelected: (v) =>
                      controller.setVideoLibraryPrefs((p) => p.sort = v),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: VideoLibrarySort.recent,
                      child: Text(s.t('الأحدث مشاهدة', 'Recently watched')),
                    ),
                    PopupMenuItem(
                      value: VideoLibrarySort.title,
                      child: Text(s.t('العنوان', 'Title')),
                    ),
                    PopupMenuItem(
                      value: VideoLibrarySort.dateAdded,
                      child: Text(s.t('تاريخ الإضافة', 'Date added')),
                    ),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: PacIcon(PacIconName.sort, size: 20),
                  ),
                ),
                IconButton(
                  tooltip: s.t('شبكة/قائمة', 'Grid/List'),
                  onPressed: () =>
                      controller.setVideoLibraryPrefs((p) => p.grid = !p.grid),
                  icon: PacIcon(
                    prefs.grid ? PacIconName.list : PacIconName.grid,
                    size: 20,
                  ),
                ),
                Expanded(
                  child: SwitchListTile(
                    dense: true,
                    title: Text(s.t('إخفاء المنتهي', 'Hide finished')),
                    value: prefs.hideFinished,
                    onChanged: (v) => controller.setVideoLibraryPrefs(
                      (p) => p.hideFinished = v,
                    ),
                  ),
                ),
              ],
            ),
            if (continueWatching.isNotEmpty) ...[
              Text(
                s.t('أكمل المشاهدة', 'Continue watching'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              for (final title in continueWatching)
                _VideoLibraryTile(title: title),
              const SizedBox(height: 12),
            ],
            Text(
              s.t('المحفوظ', 'Saved'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            if (prefs.grid)
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.62,
                ),
                itemCount: saved.length,
                itemBuilder: (context, i) => VideoTitleCard(title: saved[i]),
              )
            else
              for (final title in saved) _VideoLibraryTile(title: title),
          ],
        );
      },
    );
  }
}

class _VideoLibraryTile extends StatelessWidget {
  const _VideoLibraryTile({required this.title});
  final VideoTitle title;
  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final progress = scope.controller.videoProgress[title.id];
    return ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 46,
          height: 64,
          child: title.coverUrl.isEmpty
              ? Container(color: context.soft.inset)
              : Image.network(
                  title.coverUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      Container(color: context.soft.inset),
                ),
        ),
      ),
      title: Text(title.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        progress == null
            ? _modeLabel(s, title.mode, title.language)
            : '${(progress.fraction * 100).round()}% • '
                  '${progress.watchedEpisodeIds.length}/${title.episodes.length}',
      ),
      trailing: IconButton(
        tooltip: s.t('إزالة', 'Remove'),
        onPressed: () => scope.controller.setVideoSaved(title, false),
        icon: const PacIcon(PacIconName.bookmark, size: 20, filled: true),
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoDetailsScreen(title: title),
        ),
      ),
    );
  }
}

/// Rust subtitle parse with Dart fallback (v1.10.0).
List<SubtitleCue> _parseSubtitlesFast(String text) {
  final packed = rustAccel(
    'pm_subtitle_parse',
    Uint8List.fromList(utf8.encode(text)),
  );
  if (packed == null || packed.length < 4) return parseSubtitles(text);
  try {
    final view = ByteData.sublistView(packed);
    var offset = 0;
    int u32() {
      final v = view.getUint32(offset, Endian.little);
      offset += 4;
      return v;
    }

    final count = u32();
    final cues = <SubtitleCue>[];
    for (var i = 0; i < count; i++) {
      final start = u32();
      final end = u32();
      final len = u32();
      cues.add(
        SubtitleCue(
          start,
          end,
          utf8.decode(packed.sublist(offset, offset + len)),
        ),
      );
      offset += len;
    }
    return cues.isEmpty ? parseSubtitles(text) : cues;
  } catch (_) {
    return parseSubtitles(text);
  }
}
