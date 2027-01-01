import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_scope.dart';

import 'dart:math' as math;

import '../core/models.dart';
import '../core/profile.dart';
import '../core/source.dart';
import '../core/store.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/app_update.dart';
import '../services/rust_core.dart';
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
            padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
            children: [
              const ProfileHeader(),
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
                          sourceErrorMessage(
                            s,
                            SourceException(
                              classifyErrorMessage(task.error),
                              task.error,
                            ),
                          ),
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

Widget _swatch(Color color) => Container(
  width: 22,
  height: 22,
  margin: const EdgeInsetsDirectional.only(end: 5),
  decoration: BoxDecoration(
    color: color,
    shape: BoxShape.circle,
    border: Border.all(color: Colors.black26, width: 0.6),
  ),
);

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
              _card(
                context,
                children: [
                  SwitchListTile(
                    title: Text(s.t('الزجاج السائل', 'Liquid Glass')),
                    subtitle: Text(
                      s.t(
                        'أسطح زجاجية شفافة مثل آيفون في كل منحنيات التطبيق',
                        'iPhone-style translucent glass on every app shape',
                      ),
                    ),
                    value: settings.liquidGlass,
                    onChanged: (v) =>
                        controller.updateSettings((st) => st.liquidGlass = v),
                  ),
                ],
              ),
              if (settings.liquidGlass)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (id, label) in [
                        ('auto', s.t('تلقائي حسب الجهاز', 'Auto (device)')),
                        ('premium', s.t('فاخر', 'Premium')),
                        ('standard', s.t('قياسي', 'Standard')),
                        ('minimal', s.t('خفيف', 'Minimal')),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: settings.glassQuality == id,
                          onSelected: (_) => controller.updateSettings(
                            (st) => st.glassQuality = id,
                          ),
                        ),
                    ],
                  ),
                ),
              SectionTitle(s.t('ألوان الثيم', 'Theme colours')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final def in appThemes)
                      PressScale(
                        onTap: () => controller.updateSettings(
                          (st) => st.themeId = def.id,
                        ),
                        child: SoftCard(
                          padding: const EdgeInsets.all(12),
                          depth: settings.themeId == def.id ? 2 : 5,
                          child: SizedBox(
                            width: 152,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    _swatch(def.light.base),
                                    _swatch(def.light.accent),
                                    _swatch(def.dark.base),
                                    _swatch(def.dark.accent),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        def.name(s.ar),
                                        maxLines: 2,
                                        softWrap: true,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (settings.themeId == def.id)
                                      Icon(
                                        Icons.check_circle_rounded,
                                        size: 18,
                                        color: context.soft.accentInk,
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SectionTitle(s.t('شكل العناصر', 'Element shape')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (id, label) in [
                      ('soft', s.t('ناعم مستدير', 'Soft rounded')),
                      ('sharp', s.t('حاد', 'Sharp')),
                      ('pill', s.t('كبسولة', 'Pill')),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: settings.shapeStyle == id,
                        onSelected: (_) => controller.updateSettings(
                          (st) => st.shapeStyle = id,
                        ),
                      ),
                  ],
                ),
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
    final reading =
        controller.readingSecondsByManga.entries
            .where((e) => e.value > 0 && controller.mangaById[e.key] != null)
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    return Scaffold(
      appBar: AppBar(title: Text(s.stats)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
        children: [
          if (reading.isNotEmpty) ...[
            SoftCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.t('وقت القراءة لكل عمل', 'Reading time per title'),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Center(
                    child: ReadingDonut(
                      entries: reading.take(7).toList(),
                      totalSeconds: controller.totalReadingSeconds,
                      ar: s.ar,
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (var i = 0; i < reading.length && i < 10; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: donutColors[i % donutColors.length],
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              controller.mangaById[reading[i].key]!.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            formatReadingTime(reading[i].value, ar: s.ar),
                            style: TextStyle(
                              color: context.soft.textSecondary,
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 34,
                            height: 48,
                            child: CoverImage(
                              manga: controller.mangaById[reading[i].key]!,
                              radius: 8,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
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
                Text(
                  rustCoreVersion() == null
                      ? s.t(
                          'نواة راست: غير متاحة (دارت)',
                          'Rust core: unavailable (Dart)',
                        )
                      : s.t(
                          'نواة راست ${rustCoreVersion()}',
                          'Rust core ${rustCoreVersion()}',
                        ),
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

// ---------------------------------------------------------------------------
// Profile header (Ahmed's reference): cover banner, avatar with level
// progress ring + rank badge, display name, level chip, joined date,
// reading-time and chapters-read stat cards. All local, no account.
// ---------------------------------------------------------------------------

class ProfileHeader extends StatelessWidget {
  const ProfileHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    final t = context.soft;
    final profile = controller.profile;
    final xp = readingXp(
      chaptersRead: controller.totalChaptersRead,
      readingSeconds: controller.totalReadingSeconds,
    );
    final level = levelForXp(xp);
    final name = profile.displayName.trim().isEmpty
        ? s.t('قارئ باك-مان', 'Pac-Man Reader')
        : profile.displayName.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: SoftCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(t.radius(28)),
                  ),
                  child: SizedBox(
                    height: 118,
                    width: double.infinity,
                    child:
                        profile.coverPath.isNotEmpty &&
                            File(profile.coverPath).existsSync()
                        ? Image.file(
                            File(profile.coverPath),
                            fit: BoxFit.cover,
                            cacheWidth: 1200,
                          )
                        : DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [t.navy, t.accentInk, t.accent],
                              ),
                            ),
                            child: const Align(
                              alignment: Alignment.center,
                              child: Padding(
                                padding: EdgeInsets.zero,
                                child: PacMark(size: 44),
                              ),
                            ),
                          ),
                  ),
                ),
                PositionedDirectional(
                  start: 18,
                  bottom: -42,
                  child: _AvatarRing(
                    profile: profile,
                    progress: levelProgress(xp),
                    rank: rankForLevel(level),
                  ),
                ),
                PositionedDirectional(
                  end: 10,
                  top: 10,
                  child: IconButton.filledTonal(
                    tooltip: s.t('تعديل الملف الشخصي', 'Edit profile'),
                    icon: const Icon(Icons.edit_rounded, size: 18),
                    onPressed: () => _editProfile(context, scope, s),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 50),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: t.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          s.t('المستوى $level', 'Level $level'),
                          style: TextStyle(
                            color: t.onAccent,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Icon(
                        Icons.calendar_month_rounded,
                        size: 16,
                        color: t.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        joinedRelative(profile.joinedAt, ar: s.ar),
                        style: TextStyle(color: t.textSecondary, fontSize: 13),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _statCard(
                          context,
                          icon: Icons.schedule_rounded,
                          value: formatReadingTime(
                            controller.totalReadingSeconds,
                            ar: s.ar,
                          ),
                          label: s.t('وقت القراءة', 'Reading time'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _statCard(
                          context,
                          icon: Icons.menu_book_rounded,
                          value: '${controller.totalChaptersRead}',
                          label: s.t('فصل مقروء', 'Chapters read'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(
    BuildContext context, {
    required IconData icon,
    required String value,
    required String label,
  }) {
    final t = context.soft;
    return SoftSurface(
      style: SoftStyle.inset,
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: t.accentInk),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              value,
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
          Text(label, style: TextStyle(fontSize: 12.5, color: t.textSecondary)),
        ],
      ),
    );
  }

  Future<void> _editProfile(BuildContext context, AppScope scope, S s) async {
    final controller = scope.controller;
    final nameController = TextEditingController(
      text: controller.profile.displayName,
    );
    Future<String?> pickAndCopy(String kind) async {
      final result = await FilePicker.pickFiles(type: FileType.image);
      final path = result.firstOrNull?.path;
      if (path == null) return null;
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/profile');
      await dir.create(recursive: true);
      final ext = path.contains('.') ? path.split('.').last : 'jpg';
      final dest = File('${dir.path}/$kind.$ext');
      await File(path).copy(dest.path);
      return dest.path;
    }

    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                s.t('الملف الشخصي', 'Profile'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: nameController,
                decoration: InputDecoration(
                  labelText: s.t('اسم العرض', 'Display name'),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.account_circle_rounded),
                label: Text(s.t('اختيار صورة شخصية', 'Pick avatar image')),
                onPressed: () async {
                  final path = await pickAndCopy('avatar');
                  if (path != null) {
                    controller.updateProfile((p) => p.avatarPath = path);
                  }
                },
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.image_rounded),
                label: Text(s.t('اختيار صورة الغلاف', 'Pick cover image')),
                onPressed: () async {
                  final path = await pickAndCopy('cover');
                  if (path != null) {
                    controller.updateProfile((p) => p.coverPath = path);
                  }
                },
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () {
                  controller.updateProfile(
                    (p) => p.displayName = nameController.text.trim(),
                  );
                  Navigator.pop(sheetContext);
                },
                child: Text(s.save),
              ),
            ],
          ),
        ),
      ),
    );
    nameController.dispose();
  }
}

class _AvatarRing extends StatelessWidget {
  const _AvatarRing({
    required this.profile,
    required this.progress,
    required this.rank,
  });

  final UserProfile profile;
  final double progress;
  final String rank;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    const size = 92.0;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          CustomPaint(
            size: const Size(size, size),
            painter: _RingPainter(
              progress: progress,
              color: t.accent,
              track: t.shadowDark,
            ),
          ),
          Center(
            child: CircleAvatar(
              radius: 38,
              backgroundColor: t.inset,
              backgroundImage:
                  profile.avatarPath.isNotEmpty &&
                      File(profile.avatarPath).existsSync()
                  ? FileImage(File(profile.avatarPath))
                  : null,
              child:
                  profile.avatarPath.isEmpty ||
                      !File(profile.avatarPath).existsSync()
                  ? Icon(Icons.person_rounded, size: 40, color: t.accentInk)
                  : null,
            ),
          ),
          PositionedDirectional(
            end: -2,
            bottom: 2,
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.accent,
                shape: BoxShape.circle,
                border: Border.all(color: t.base, width: 2.5),
              ),
              child: Text(
                rank,
                style: TextStyle(
                  color: t.onAccent,
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  fontFamily: 'Roboto',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.color,
    required this.track,
  });

  final double progress;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect.deflate(3),
      0,
      math.pi * 2,
      false,
      paint..color = track,
    );
    canvas.drawArc(
      rect.deflate(3),
      -math.pi / 2,
      math.pi * 2 * progress.clamp(0.0, 1.0),
      false,
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color || old.track != track;
}

/// Donut chart of reading time per title (custom painter, no dep).
const List<Color> donutColors = [
  Color(0xFFFFC21C),
  Color(0xFF2F6BFF),
  Color(0xFFFF6FA5),
  Color(0xFF17B978),
  Color(0xFFE63B47),
  Color(0xFF8B6FFF),
  Color(0xFF17A2B8),
];

class ReadingDonut extends StatelessWidget {
  const ReadingDonut({
    super.key,
    required this.entries,
    required this.totalSeconds,
    required this.ar,
  });

  final List<MapEntry<String, int>> entries;
  final int totalSeconds;
  final bool ar;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    return SizedBox(
      width: 210,
      height: 210,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: const Size(210, 210),
            painter: _DonutPainter(entries: entries),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                formatReadingTime(totalSeconds, ar: ar),
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                ar ? 'وقت القراءة' : 'Reading time',
                style: TextStyle(fontSize: 12, color: t.textSecondary),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.entries});

  final List<MapEntry<String, int>> entries;

  @override
  void paint(Canvas canvas, Size size) {
    final total = entries.fold<int>(0, (a, e) => a + e.value);
    if (total <= 0) return;
    final rect = (Offset.zero & size).deflate(16);
    var start = -math.pi / 2;
    for (var i = 0; i < entries.length; i++) {
      final sweep = math.pi * 2 * entries[i].value / total;
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 30
          ..color = donutColors[i % donutColors.length],
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.entries != entries;
}
