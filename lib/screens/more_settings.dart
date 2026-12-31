import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_scope.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/app_update.dart';
import 'update_card.dart';
import '../services/downloads.dart';
import 'common.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return Scaffold(
      appBar: AppBar(title: Text(s.more)),
      body: ListenableBuilder(
        listenable: Listenable.merge([controller, scope.downloads]),
        builder: (context, _) {
          final activeDownloads = scope.downloads.tasks.length;
          return ListView(
            padding: const EdgeInsets.only(bottom: 120),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: SoftCard(
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.asset(
                          'assets/icon/icon-1024.png',
                          width: 58,
                          height: 58,
                          errorBuilder: (_, _, _) => const CircleAvatar(
                            radius: 29,
                            child: Icon(Icons.menu_book_rounded),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.appName,
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '${s.version} $kCurrentVersionName • ${s.unofficial}',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _tile(
                context,
                icon: Icons.download_rounded,
                title: s.downloads,
                subtitle: activeDownloads > 0
                    ? s.t(
                        '$activeDownloads في القائمة',
                        '$activeDownloads in queue',
                      )
                    : s.t(
                        '${controller.totalDownloaded} فصل منزّل',
                        '${controller.totalDownloaded} chapters downloaded',
                      ),
                onTap: () => _push(context, const DownloadsScreen()),
              ),
              _tile(
                context,
                icon: Icons.bar_chart_rounded,
                title: s.stats,
                subtitle: s.t(
                  '${controller.libraryManga.length} في المكتبة • ${controller.totalChaptersRead} فصل مقروء',
                  '${controller.libraryManga.length} in library • ${controller.totalChaptersRead} chapters read',
                ),
                onTap: () => _push(context, const StatsScreen()),
              ),
              _tile(
                context,
                icon: Icons.settings_rounded,
                title: s.settings,
                subtitle: s.t(
                  'المظهر واللغة والقارئ والمصادر',
                  'Appearance, language, reader, sources',
                ),
                onTap: () => _push(context, const SettingsScreen()),
              ),
              _tile(
                context,
                icon: Icons.backup_rounded,
                title: s.backup,
                subtitle: s.t(
                  'تصدير واستيراد المكتبة والإعدادات',
                  'Export and import library and settings',
                ),
                onTap: () => _push(context, const BackupScreen()),
              ),
              _tile(
                context,
                icon: Icons.sync_alt_rounded,
                title: s.tracking,
                subtitle: s.notConnected,
                onTap: () => _push(context, const TrackingScreen()),
              ),
              _tile(
                context,
                icon: Icons.info_outline_rounded,
                title: s.about,
                subtitle: 'Pac-Man Manga $kCurrentVersionName',
                onTap: () => _push(context, const AboutScreen()),
              ),
            ],
          );
        },
      ),
    );
  }

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  Widget _tile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: PressScale(
        onTap: onTap,
        child: SoftCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              SoftSurface(
                style: SoftStyle.inset,
                radius: 16,
                padding: const EdgeInsets.all(11),
                child: Icon(icon, size: 22, color: context.soft.accentInk),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios_rounded, size: 17),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Downloads
// ---------------------------------------------------------------------------

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  int? _usageBytes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshUsage());
  }

  Future<void> _refreshUsage() async {
    final usage = await AppScope.of(context).downloads.storageUsageBytes();
    if (mounted) setState(() => _usageBytes = usage);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return Scaffold(
      appBar: AppBar(title: Text(s.downloads)),
      body: ListenableBuilder(
        listenable: Listenable.merge([controller, scope.downloads]),
        builder: (context, _) {
          final downloaded = controller.chapterById.values
              .where((c) => c.downloaded)
              .toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 48),
            children: [
              SectionTitle(s.storage),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SoftCard(
                  child: Row(
                    children: [
                      const Icon(Icons.storage_rounded),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _usageBytes == null
                              ? s.loading
                              : formatBytes(_usageBytes!),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded),
                        onPressed: _refreshUsage,
                      ),
                    ],
                  ),
                ),
              ),
              if (scope.downloads.tasks.isNotEmpty) ...[
                SectionTitle(s.t('قائمة التنزيل', 'Download queue')),
                for (final task in scope.downloads.tasks)
                  _taskTile(scope, s, task),
              ],
              SectionTitle(
                s.t(
                  'الفصول المنزّلة (${downloaded.length})',
                  'Downloaded chapters (${downloaded.length})',
                ),
              ),
              if (downloaded.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    s.t(
                      'لا تنزيلات بعد. نزّل فصلًا من صفحة العمل لقراءته دون اتصال.',
                      'No downloads yet. Download a chapter from a title page to read offline.',
                    ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ),
              for (final chapter in downloaded)
                if (controller.mangaById[chapter.mangaId] != null)
                  MangaListTile(
                    manga: controller.mangaById[chapter.mangaId]!,
                    subtitle: chapter.name,
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      tooltip: s.delete,
                      onPressed: () async {
                        await scope.downloads.deleteDownload(
                          controller.mangaById[chapter.mangaId]!,
                          chapter,
                        );
                        _refreshUsage();
                      },
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  Widget _taskTile(AppScope scope, S s, DownloadTask task) {
    final statusLabel = switch (task.status) {
      DownloadStatus.queued => s.t('في الانتظار', 'Queued'),
      DownloadStatus.downloading => s.t('جارٍ التنزيل', 'Downloading'),
      DownloadStatus.paused => s.t('متوقف مؤقتًا', 'Paused'),
      DownloadStatus.failed => s.t('فشل', 'Failed'),
      DownloadStatus.done => s.t('اكتمل', 'Done'),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: SoftCard(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.manga.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${task.chapter.name} • $statusLabel'
                        '${task.pagesTotal > 0 ? ' • ${task.pagesDone}/${task.pagesTotal}' : ''}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (task.error.isNotEmpty)
                        Text(
                          task.error,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
                if (task.status == DownloadStatus.downloading ||
                    task.status == DownloadStatus.queued)
                  IconButton(
                    icon: const Icon(Icons.pause_rounded),
                    tooltip: s.t('إيقاف مؤقت', 'Pause'),
                    onPressed: () => scope.downloads.pause(task.id),
                  ),
                if (task.status == DownloadStatus.paused)
                  IconButton(
                    icon: const Icon(Icons.play_arrow_rounded),
                    tooltip: s.t('استئناف', 'Resume'),
                    onPressed: () => scope.downloads.resume(task.id),
                  ),
                if (task.status == DownloadStatus.failed)
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded),
                    tooltip: s.retry,
                    onPressed: () => scope.downloads.retry(task.id),
                  ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: s.cancel,
                  onPressed: () => scope.downloads.cancel(task.id),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: task.pagesTotal == 0 ? null : task.progress,
              borderRadius: BorderRadius.circular(99),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return Scaffold(
      appBar: AppBar(title: Text(s.settings)),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final settings = controller.settings;
          return ListView(
            padding: const EdgeInsets.only(bottom: 48),
            children: [
              SectionTitle(s.appearance),
              _card(
                context,
                children: [
                  ListTile(
                    title: Text(s.language),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          textStyle: WidgetStatePropertyAll(
                            TextStyle(
                              fontSize: 13,
                              fontFamily: 'NotoKufiArabic',
                              fontFamilyFallback: ['NotoNaskhArabic', 'Roboto'],
                            ),
                          ),
                        ),
                        segments: [
                          ButtonSegment(value: 'auto', label: Text(s.auto)),
                          ButtonSegment(value: 'ar', label: Text(s.arabic)),
                          ButtonSegment(value: 'en', label: Text(s.english)),
                        ],
                        selected: {settings.language},
                        onSelectionChanged: (v) => controller.updateSettings(
                          (st) => st.language = v.first,
                        ),
                      ),
                    ),
                  ),
                  ListTile(
                    title: Text(s.theme),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: SegmentedButton<String>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          textStyle: WidgetStatePropertyAll(
                            TextStyle(
                              fontSize: 13,
                              fontFamily: 'NotoKufiArabic',
                              fontFamilyFallback: ['NotoNaskhArabic', 'Roboto'],
                            ),
                          ),
                        ),
                        segments: [
                          ButtonSegment(value: 'system', label: Text(s.system)),
                          ButtonSegment(value: 'light', label: Text(s.light)),
                          ButtonSegment(value: 'dark', label: Text(s.dark)),
                        ],
                        selected: {settings.themeMode},
                        onSelectionChanged: (v) => controller.updateSettings(
                          (st) => st.themeMode = v.first,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SectionTitle(s.library),
              _card(
                context,
                children: [
                  SwitchListTile(
                    title: Text(s.t('عرض شبكي', 'Grid view')),
                    value: settings.libraryGrid,
                    onChanged: (v) =>
                        controller.updateSettings((st) => st.libraryGrid = v),
                  ),
                  SwitchListTile(
                    title: Text(s.t('المنزّل فقط', 'Downloaded only')),
                    value: settings.downloadedOnly,
                    onChanged: (v) => controller.updateSettings(
                      (st) => st.downloadedOnly = v,
                    ),
                  ),
                ],
              ),
              SectionTitle(s.reader),
              _card(
                context,
                children: [
                  ListTile(
                    title: Text(s.t('وضع القراءة', 'Reading mode')),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final (mode, label) in [
                            (
                              ReaderMode.pagerRtl,
                              s.t('صفحات يمين لليسار', 'Pager RTL'),
                            ),
                            (
                              ReaderMode.pagerLtr,
                              s.t('صفحات يسار لليمين', 'Pager LTR'),
                            ),
                            (
                              ReaderMode.vertical,
                              s.t('صفحات عمودية', 'Vertical pager'),
                            ),
                            (ReaderMode.webtoon, s.t('ويبتون', 'Webtoon')),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: settings.readerMode == mode,
                              onSelected: (_) => controller.updateSettings(
                                (st) => st.readerMode = mode,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SwitchListTile(
                    title: Text(s.t('عكس مناطق اللمس', 'Invert tap zones')),
                    value: settings.invertTapZones,
                    onChanged: (v) => controller.updateSettings(
                      (st) => st.invertTapZones = v,
                    ),
                  ),
                  SwitchListTile(
                    title: Text(s.incognito),
                    subtitle: Text(
                      s.t(
                        'لا يُحفظ التقدم ولا السجل أثناء القراءة',
                        'Progress and history are not saved while reading',
                      ),
                    ),
                    value: settings.incognito,
                    onChanged: (v) =>
                        controller.updateSettings((st) => st.incognito = v),
                  ),
                ],
              ),
              SectionTitle(s.sources),
              _card(
                context,
                children: [
                  ListTile(
                    title: Text(
                      s.t('لغات الفصول المفضلة', 'Preferred chapter languages'),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          for (final (code, label) in [
                            ('ar', s.arabic),
                            ('en', s.english),
                          ])
                            FilterChip(
                              label: Text(label),
                              selected: settings.sourceLanguages.contains(code),
                              onSelected: (selected) {
                                controller.updateSettings((st) {
                                  final langs = [...st.sourceLanguages];
                                  if (selected) {
                                    langs.add(code);
                                  } else {
                                    langs.remove(code);
                                  }
                                  if (langs.isNotEmpty) {
                                    st.sourceLanguages = langs;
                                  }
                                });
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              SectionTitle(s.updates),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: UpdateCard(s: s),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _card(BuildContext context, {required List<Widget> children}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(children: children),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Backup
// ---------------------------------------------------------------------------

class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key});

  Future<void> _export(BuildContext context, AppScope scope, S s) async {
    final data = scope.controller.exportData();
    final docs = await getApplicationDocumentsDirectory();
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final file = File('${docs.path}/pacman-manga-backup-$stamp.json');
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], subject: 'Pac-Man Manga backup'),
    );
  }

  Future<void> _import(BuildContext context, AppScope scope, S s) async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (result.isEmpty || result.first.path == null) return;
    try {
      final text = await File(result.first.path!).readAsString();
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) {
        throw const StoreCorruptException('Backup root is not an object');
      }
      if (decoded['schema'] == null) {
        throw const StoreCorruptException('Not a Pac-Man Manga backup');
      }
      scope.controller.applyData(decoded, validate: true);
      scope.controller.touch();
      if (context.mounted) {
        showMessage(context, s.t('تمت استعادة النسخة', 'Backup restored'));
      }
    } on StoreCorruptException {
      if (context.mounted) {
        showMessage(
          context,
          s.t(
            'ملف النسخة غير صالح، ولم يتغير شيء',
            'Invalid backup file; nothing was changed',
          ),
        );
      }
    } on FormatException {
      if (context.mounted) {
        showMessage(
          context,
          s.t(
            'ملف النسخة غير صالح، ولم يتغير شيء',
            'Invalid backup file; nothing was changed',
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.backup)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
        children: [
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  s.t(
                    'النسخة تشمل المكتبة والتصنيفات وتقدم الفصول والسجل والتحديثات والمستودعات والإضافات المثبتة والإعدادات. الفصول المنزّلة نفسها لا تُنسخ.',
                    'The backup includes library, categories, chapter progress, history, updates, repositories, installed extensions and settings. Downloaded chapter files themselves are not copied.',
                  ),
                  style: const TextStyle(height: 1.6),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => _export(context, scope, s),
                  icon: const Icon(Icons.upload_rounded),
                  label: Text(s.exportBackup),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => _import(context, scope, s),
                  icon: const Icon(Icons.download_rounded),
                  label: Text(s.importBackup),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Stats / Tracking / About
// ---------------------------------------------------------------------------

class StatsScreen extends StatelessWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    final rows = <(IconData, String, String)>[
      (
        Icons.collections_bookmark_rounded,
        s.t('أعمال في المكتبة', 'Titles in library'),
        '${controller.libraryManga.length}',
      ),
      (
        Icons.menu_book_rounded,
        s.t('فصول مقروءة', 'Chapters read'),
        '${controller.totalChaptersRead}',
      ),
      (
        Icons.download_done_rounded,
        s.t('فصول منزّلة', 'Chapters downloaded'),
        '${controller.totalDownloaded}',
      ),
      (Icons.label_rounded, s.categories, '${controller.categories.length}'),
      (
        Icons.extension_rounded,
        s.extensions,
        '${controller.installedExtensions.length}',
      ),
      (Icons.source_rounded, s.sources, '${controller.visibleSources.length}'),
      (
        Icons.history_rounded,
        s.t('عناصر في السجل', 'History entries'),
        '${controller.history.length}',
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(s.stats)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
        children: [
          SoftCard(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              children: [
                for (final (icon, label, value) in rows)
                  ListTile(
                    leading: Icon(icon),
                    title: Text(label),
                    trailing: Text(
                      value,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TrackingScreen extends StatelessWidget {
  const TrackingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final services = [
      'AniList',
      'MyAnimeList',
      'MangaBaka',
      'Kitsu',
      'MangaUpdates',
      'Shikimori',
      'Bangumi',
      'Hikka',
    ];
    return Scaffold(
      appBar: AppBar(title: Text(s.tracking)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
        children: [
          SoftCard(
            child: Text(
              s.t(
                'خدمات التتبع تحتاج مفاتيح OAuth خاصة بالتطبيق غير متوفرة بعد، لذلك الاتصال غير مفعّل حاليًا ولن نمثّل أنه يعمل. تقدمك محفوظ محليًا بالكامل.',
                'Tracking services need app OAuth client keys that are not available yet, so connecting is not enabled and we will not pretend it works. Your progress is fully saved locally.',
              ),
              style: const TextStyle(height: 1.6),
            ),
          ),
          const SizedBox(height: 14),
          SoftCard(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Column(
              children: [
                for (final service in services)
                  ListTile(
                    leading: const Icon(Icons.sync_alt_rounded),
                    title: Text(service),
                    trailing: Text(
                      s.notConnected,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.about)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
        children: [
          SoftCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: Image.asset(
                      'assets/icon/icon-1024.png',
                      width: 92,
                      height: 92,
                      errorBuilder: (_, _, _) => const CircleAvatar(
                        radius: 46,
                        child: Icon(Icons.menu_book_rounded, size: 42),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  s.appName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '${s.version} $kCurrentVersionName',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  s.t(
                    'قارئ مانجا بفلاتر يستضيف إضافات المصادر الحقيقية. التطبيق لا يستضيف أي محتوى؛ المصادر تأتي من الإضافات، وتظهر العربية والإنجليزية فقط.',
                    'A Flutter manga reader hosting real source extensions. The app hosts no content; sources come from extensions, and only Arabic and English ones are shown.',
                  ),
                  style: const TextStyle(height: 1.65),
                ),
                const SizedBox(height: 12),
                Text(
                  s.t(
                    'واجهة المصادر المدمجة مرخّصة Apache-2.0؛ نص الترخيص الكامل محفوظ مع الكود المصدري.',
                    'The bundled source API is licensed under Apache-2.0; the full licence text is kept with the source code.',
                  ),
                  style: const TextStyle(height: 1.65),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
