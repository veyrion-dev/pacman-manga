import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/models.dart';
import '../core/profile.dart';
import '../core/source.dart';
import '../core/store.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/app_update.dart';
import '../services/downloads.dart';
import '../services/image_cache.dart';
import '../services/rust_core.dart';
import '../services/tachibk_import.dart';
import 'common.dart';
import 'reader.dart';
import 'translation_ui.dart';
import 'update_card.dart';

/// Icons from lib/core/icons.dart (part A): PacIcon / CapsuleBadge.

// ---------------------------------------------------------------------------
// Honest history stats (no fake data). History holds one entry per
// chapter, stamped at the last progress save, so these counts are
// "chapters touched that day" — the UI labels say exactly that.
// ---------------------------------------------------------------------------

DateTime _dayOf(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return DateTime(d.year, d.month, d.day);
}

/// Distinct chapters touched on each of the last 7 days, oldest first
/// (index 6 = today).
List<int> historyCountsLast7Days(List<HistoryEntry> history, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final byDay = <DateTime, Set<String>>{};
  for (final entry in history) {
    if (entry.readAt <= 0) continue;
    (byDay[_dayOf(entry.readAt)] ??= {}).add(entry.chapterId);
  }
  return [
    for (var i = 6; i >= 0; i--)
      byDay[today.subtract(Duration(days: i))]?.length ?? 0,
  ];
}

/// Chapters touched today (from history).
int historyChaptersToday(List<HistoryEntry> history, DateTime now) =>
    historyCountsLast7Days(history, now).last;

/// Consecutive days with reading, ending today (or yesterday, so the
/// streak does not read as broken before today's first chapter).
int historyStreakDays(List<HistoryEntry> history, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final days = <DateTime>{
    for (final entry in history)
      if (entry.readAt > 0) _dayOf(entry.readAt),
  };
  var cursor = days.contains(today)
      ? today
      : today.subtract(const Duration(days: 1));
  if (!days.contains(cursor)) return 0;
  var streak = 0;
  while (days.contains(cursor)) {
    streak++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return streak;
}

/// Daily chapter goal shown on the More bento.
const int kDailyChapterGoal = 5;

void _push(BuildContext context, Widget screen) {
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
}

/// Glass-circle PacIcon used by grouped rows and bento cards.
Widget _glassCircleIcon(
  BuildContext context,
  PacIconName icon, {
  double size = 44,
  Color? color,
}) {
  return SoftSurface(
    style: SoftStyle.inset,
    radius: 999,
    padding: EdgeInsets.all((size - 22) / 2),
    child: PacIcon(icon, size: 22, color: color ?? context.soft.accentInk),
  );
}

// ---------------------------------------------------------------------------
// More / Profile: bento layout
// ---------------------------------------------------------------------------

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
          final now = DateTime.now();
          final today = historyChaptersToday(controller.history, now);
          final streak = historyStreakDays(controller.history, now);
          final week = historyCountsLast7Days(controller.history, now);
          return ListView(
            padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
            children: [
              const ProfileHeader(),
              _continueCard(context, scope, s),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _goalCard(context, s, today)),
                      const SizedBox(width: 12),
                      Expanded(child: _streakCard(context, s, streak)),
                    ],
                  ),
                ),
              ),
              _weekChartCard(context, s, week, now),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                child: SoftCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      _groupRow(
                        context,
                        icon: PacIconName.download,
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
                        badge: '${controller.totalDownloaded}',
                        onTap: () => _push(context, const DownloadsScreen()),
                      ),
                      _divider(context),
                      _groupRow(
                        context,
                        icon: PacIconName.chart,
                        title: s.stats,
                        subtitle: s.t(
                          '${controller.libraryManga.length} في المكتبة • ${controller.totalChaptersRead} فصل مقروء',
                          '${controller.libraryManga.length} in library • ${controller.totalChaptersRead} chapters read',
                        ),
                        badge: '${controller.totalChaptersRead}',
                        onTap: () => _push(context, const StatsScreen()),
                      ),
                      _divider(context),
                      _groupRow(
                        context,
                        icon: PacIconName.settings,
                        title: s.settings,
                        subtitle: s.t(
                          'المظهر والمكتبة والقارئ والتنزيلات والمصادر',
                          'Appearance, library, reader, downloads, sources',
                        ),
                        onTap: () => _push(context, const SettingsScreen()),
                      ),
                      _divider(context),
                      _groupRow(
                        context,
                        icon: PacIconName.database,
                        title: s.backup,
                        subtitle: s.t(
                          'تصدير واستيراد المكتبة والإعدادات',
                          'Export and import library and settings',
                        ),
                        onTap: () => _push(context, const BackupScreen()),
                      ),
                      _divider(context),
                      _divider(context),
                      _groupRow(
                        context,
                        icon: PacIconName.shield,
                        title: s.about,
                        subtitle: 'noun Manga $kCurrentVersionName',
                        badge: kCurrentVersionName,
                        onTap: () => _push(context, const AboutScreen()),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _divider(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 74, end: 12),
    child: Divider(height: 1, color: context.soft.shadowDark),
  );

  Widget _groupRow(
    BuildContext context, {
    required PacIconName icon,
    required String title,
    required String subtitle,
    String? badge,
    required VoidCallback onTap,
  }) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return PressScale(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
        child: Row(
          children: [
            _glassCircleIcon(context, icon),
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (badge != null) ...[
              CapsuleBadge(label: badge),
              const SizedBox(width: 6),
            ],
            PacIcon(
              rtl ? PacIconName.chevronLeft : PacIconName.chevronRight,
              size: 18,
              color: context.soft.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  /// Wide bento card: continue the latest history chapter, else the
  /// latest discovered chapter, else an honest empty prompt.
  Widget _continueCard(BuildContext context, AppScope scope, S s) {
    final controller = scope.controller;
    MangaItem? manga;
    ChapterItem? chapter;
    var latest = false;
    for (final entry in controller.history) {
      final m = controller.mangaById[entry.mangaId];
      final c = controller.chapterById[entry.chapterId];
      if (m != null && c != null) {
        manga = m;
        chapter = c;
        break;
      }
    }
    if (manga == null) {
      for (final entry in controller.updates) {
        final m = controller.mangaById[entry.mangaId];
        final c = controller.chapterById[entry.chapterId];
        if (m != null && c != null) {
          manga = m;
          chapter = c;
          latest = true;
          break;
        }
      }
    }
    final t = context.soft;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: PressScale(
        onTap: manga == null || chapter == null
            ? null
            : () => _push(
                context,
                ReaderScreen(mangaId: manga!.id, chapterId: chapter!.id),
              ),
        child: SoftCard(
          padding: const EdgeInsets.all(14),
          child: manga == null || chapter == null
              ? Row(
                  children: [
                    _glassCircleIcon(context, PacIconName.book),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.continueReading,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            s.t(
                              'لا قراءة بعد. افتح عملًا من المكتبة أو تصفح المصادر.',
                              'Nothing read yet. Open a title from the library or browse sources.',
                            ),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: t.textSecondary,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    SizedBox(
                      width: 54,
                      height: 76,
                      child: CoverImage(manga: manga, radius: 14),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CapsuleBadge(
                            label: latest
                                ? s.t('أحدث فصل', 'Latest chapter')
                                : s.continueReading,
                            icon: PacIconName.clock,
                          ),
                          const SizedBox(height: 7),
                          Text(
                            manga.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            chapter.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: t.textSecondary,
                            ),
                          ),
                          if (chapter.pagesCount > 0) ...[
                            const SizedBox(height: 9),
                            LinearProgressIndicator(
                              value:
                                  ((chapter.lastPageRead + 1) /
                                          chapter.pagesCount)
                                      .clamp(0.0, 1.0),
                              minHeight: 6,
                              borderRadius: BorderRadius.circular(99),
                              color: t.accent,
                              backgroundColor: t.inset,
                            ),
                            const SizedBox(height: 5),
                            Text(
                              s.t(
                                'صفحة ${chapter.lastPageRead + 1} من ${chapter.pagesCount}',
                                'Page ${chapter.lastPageRead + 1} of ${chapter.pagesCount}',
                              ),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: t.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: t.accent,
                        shape: BoxShape.circle,
                      ),
                      child: PacIcon(
                        PacIconName.play,
                        size: 22,
                        color: t.onAccent,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _goalCard(BuildContext context, S s, int today) {
    final t = context.soft;
    final fraction = (today / kDailyChapterGoal).clamp(0.0, 1.0);
    return SoftCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _glassCircleIcon(context, PacIconName.book, size: 38),
              const Spacer(),
              CapsuleBadge(label: '$today / $kDailyChapterGoal'),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: 64,
            height: 64,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: fraction,
                    strokeWidth: 7,
                    strokeCap: StrokeCap.round,
                    color: t.accent,
                    backgroundColor: t.inset,
                  ),
                ),
                Text(
                  '$today',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            s.t('هدف اليوم', 'Daily goal'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          Text(
            today >= kDailyChapterGoal
                ? s.t('أنجزت هدف اليوم', 'Goal reached today')
                : s.t(
                    'فصول من سجل اليوم، الهدف $kDailyChapterGoal',
                    'Chapters from today\'s history, goal $kDailyChapterGoal',
                  ),
            style: TextStyle(fontSize: 12, color: t.textSecondary, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _streakCard(BuildContext context, S s, int streak) {
    final t = context.soft;
    return SoftCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _glassCircleIcon(context, PacIconName.flame, size: 38),
              const Spacer(),
              CapsuleBadge(
                label: s.t('$streak يوم', '$streak days'),
                icon: PacIconName.flame,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '$streak',
            style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            s.t('سلسلة القراءة', 'Reading streak'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          Text(
            streak == 0
                ? s.t(
                    'اقرأ فصلًا اليوم لبدء السلسلة',
                    'Read a chapter today to start it',
                  )
                : s.t(
                    'أيام متتالية فيها قراءة من السجل',
                    'Consecutive days with reading, from history',
                  ),
            style: TextStyle(fontSize: 12, color: t.textSecondary, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _weekChartCard(
    BuildContext context,
    S s,
    List<int> week,
    DateTime now,
  ) {
    final t = context.soft;
    final maxCount = week.fold<int>(1, math.max);
    const arDays = {
      DateTime.monday: 'اثن',
      DateTime.tuesday: 'ثلا',
      DateTime.wednesday: 'أرب',
      DateTime.thursday: 'خمي',
      DateTime.friday: 'جمع',
      DateTime.saturday: 'سبت',
      DateTime.sunday: 'أحد',
    };
    const enDays = {
      DateTime.monday: 'Mon',
      DateTime.tuesday: 'Tue',
      DateTime.wednesday: 'Wed',
      DateTime.thursday: 'Thu',
      DateTime.friday: 'Fri',
      DateTime.saturday: 'Sat',
      DateTime.sunday: 'Sun',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: SoftCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _glassCircleIcon(context, PacIconName.chart, size: 38),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.t('آخر ٧ أيام', 'Last 7 days'),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        s.t(
                          'فصول من السجل لكل يوم',
                          'Chapters from history per day',
                        ),
                        style: TextStyle(fontSize: 12, color: t.textSecondary),
                      ),
                    ],
                  ),
                ),
                CapsuleBadge(
                  label: '${week.fold<int>(0, (a, b) => a + b)}',
                  icon: PacIconName.book,
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 104,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            '${week[i]}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: i == 6 ? t.accentInk : t.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Container(
                            width: 22,
                            height: 8 + 52 * (week[i] / maxCount),
                            decoration: BoxDecoration(
                              color: i == 6
                                  ? t.accent
                                  : t.accent.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            (s.ar ? arDays : enDays)[now
                                    .subtract(Duration(days: 6 - i))
                                    .weekday] ??
                                '',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: i == 6
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                              color: t.textSecondary,
                            ),
                          ),
                        ],
                      ),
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
    final usage = await AppScope.of(context).downloads.downloadsSizeBytes();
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
                      _glassCircleIcon(context, PacIconName.database),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.t('حجم التنزيلات', 'Downloads size'),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: context.soft.textSecondary,
                              ),
                            ),
                            Text(
                              _usageBytes == null
                                  ? s.loading
                                  : formatBytes(_usageBytes!),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                      CapsuleBadge(label: '${downloaded.length}'),
                      IconButton(
                        icon: const PacIcon(PacIconName.refresh, size: 20),
                        tooltip: s.t('تحديث', 'Refresh'),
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
                      icon: const PacIcon(PacIconName.trash, size: 20),
                      tooltip: s.delete,
                      onPressed: () async {
                        await scope.downloads.deleteChapterDownload(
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
                      const SizedBox(height: 3),
                      CapsuleBadge(
                        label:
                            '${task.chapter.name} • $statusLabel'
                            '${task.pagesTotal > 0 ? ' • ${task.pagesDone}/${task.pagesTotal}' : ''}',
                        icon: PacIconName.download,
                      ),
                      if (task.error.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(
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
                    icon: const PacIcon(PacIconName.play, size: 20),
                    tooltip: s.t('استئناف', 'Resume'),
                    onPressed: () => scope.downloads.resume(task.id),
                  ),
                if (task.status == DownloadStatus.failed)
                  IconButton(
                    icon: const PacIcon(PacIconName.refresh, size: 20),
                    tooltip: s.retry,
                    onPressed: () => scope.downloads.retry(task.id),
                  ),
                IconButton(
                  icon: const PacIcon(PacIconName.close, size: 20),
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
// Settings: searchable section list, each section its own grouped page.
// Every control writes through controller.updateSettings immediately.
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

typedef _SettingsBody = List<Widget> Function(
  BuildContext context,
  AppScope scope,
  S s,
);

class _SettingsSection {
  const _SettingsSection({
    required this.icon,
    required this.title,
    required this.summary,
    required this.keywords,
    required this.body,
  });

  final PacIconName icon;
  final String title;
  final String summary;

  /// Arabic + English search terms for every setting inside, so the
  /// search field finds the section by any setting name.
  final String keywords;
  final _SettingsBody body;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _query = '';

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
          final sections = _sections(s, controller.settings);
          final query = _query.trim().toLowerCase();
          final visible = query.isEmpty
              ? sections
              : sections
                    .where(
                      (section) =>
                          section.title.toLowerCase().contains(query) ||
                          section.summary.toLowerCase().contains(query) ||
                          section.keywords.toLowerCase().contains(query),
                    )
                    .toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 48),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                child: TextField(
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: s.t('ابحث في الإعدادات...', 'Search settings...'),
                    prefixIcon: const Padding(
                      padding: EdgeInsets.all(12),
                      child: PacIcon(PacIconName.search, size: 20),
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const PacIcon(PacIconName.close, size: 18),
                            onPressed: () => setState(() => _query = ''),
                          ),
                  ),
                ),
              ),
              if (visible.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 28, 20, 0),
                  child: Text(
                    s.t(
                      'لا إعدادات مطابقة لبحثك.',
                      'No settings match your search.',
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.soft.textSecondary),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                child: SoftCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < visible.length; i++) ...[
                        if (i > 0)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 74,
                              end: 12,
                            ),
                            child: Divider(
                              height: 1,
                              color: context.soft.shadowDark,
                            ),
                          ),
                        _sectionRow(context, visible[i]),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _sectionRow(BuildContext context, _SettingsSection section) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return PressScale(
      onTap: () => _push(context, _SettingsSectionPage(section: section)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 11, 8, 11),
        child: Row(
          children: [
            _glassCircleIcon(context, section.icon),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    section.title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    section.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            PacIcon(
              rtl ? PacIconName.chevronLeft : PacIconName.chevronRight,
              size: 18,
              color: context.soft.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  List<_SettingsSection> _sections(S s, AppSettings settings) {
    final themeName = appThemes
        .firstWhere(
          (def) => def.id == settings.themeId,
          orElse: () => appThemes.first,
        )
        .name(s.ar);
    final modeLabel = switch (settings.readerMode) {
      ReaderMode.pagerRtl => s.t('يمين لليسار', 'Pager RTL'),
      ReaderMode.pagerLtr => s.t('يسار لليمين', 'Pager LTR'),
      ReaderMode.vertical => s.t('عمودي', 'Vertical'),
      ReaderMode.webtoon => s.t('ويبتون', 'Webtoon'),
    };
    return [
      _SettingsSection(
        icon: PacIconName.palette,
        title: s.appearance,
        summary: s.t(
          '$themeName • ${settings.themeMode == 'dark'
              ? 'داكن'
              : settings.themeMode == 'light'
              ? 'فاتح'
              : 'النظام'}',
          '$themeName • ${settings.themeMode}',
        ),
        keywords:
            'appearance theme dark light system amoled black reduce motion '
            'haptics vibration liquid glass quality shape language arabic '
            'english المظهر الثيم داكن فاتح أسود نقي تقليل الحركة اهتزاز '
            'الزجاج السائل الشكل اللغة عربي إنجليزي ألوان',
        body: _appearanceBody,
      ),
      _SettingsSection(
        icon: PacIconName.grid,
        title: s.library,
        summary: settings.libraryColumns == 0
            ? s.t('أعمدة تلقائية', 'Auto columns')
            : s.t(
                '${settings.libraryColumns} أعمدة',
                '${settings.libraryColumns} columns',
              ),
        keywords:
            'library grid columns unread badge download badge progress bar '
            'continue card hide covers downloaded only المكتبة شبكة أعمدة '
            'شارة غير مقروء شارة التنزيل شريط التقدم بطاقة المتابعة '
            'إخفاء الأغلفة المنزل فقط',
        body: _libraryBody,
      ),
      _SettingsSection(
        icon: PacIconName.book,
        title: s.reader,
        summary: s.t(
          '$modeLabel • ملاءمة ${switch (settings.readerPageFit) {
            'width' => 'العرض',
            'height' => 'الارتفاع',
            'original' => 'الأصلي',
            _ => 'الشاشة',
          }} • تحميل مسبق ${settings.effectivePreload}',
          '$modeLabel • ${settings.readerPageFit} fit • preload ${settings.effectivePreload}',
        ),
        keywords:
            'reader mode direction background tap zones page fit screen '
            'width height original preload page number keep screen awake '
            'timeout volume keys invert double tap zoom القارئ وضع القراءة '
            'اتجاه خلفية مناطق اللمس ملاءمة الصفحة عرض ارتفاع أصلي تحميل '
            'مسبق رقم الصفحة إبقاء الشاشة مضيئة مؤقت أزرار الصوت عكس '
            'تكبير النقر المزدوج',
        body: _readerBody,
      ),
      _SettingsSection(
        icon: PacIconName.download,
        title: s.t('التنزيلات والبيانات', 'Downloads & Data'),
        summary: s.t(
          '${settings.parallelDownloads} بالتوازي${settings.dataSaver ? ' • توفير البيانات' : ''}',
          '${settings.parallelDownloads} parallel${settings.dataSaver ? ' • data saver on' : ''}',
        ),
        keywords:
            'downloads data saver parallel delete after read storage image '
            'cache clear size التنزيلات توفير البيانات بالتوازي حذف بعد '
            'القراءة التخزين ذاكرة الصور مسح الحجم',
        body: _downloadsDataBody,
      ),
      _SettingsSection(
        icon: PacIconName.refresh,
        title: s.updates,
        summary: settings.checkUpdateOnLaunch
            ? s.t('فحص عند التشغيل مفعّل', 'Check on launch is on')
            : s.t('فحص يدوي فقط', 'Manual check only'),
        keywords:
            'updates check on launch version التحديثات فحص عند التشغيل '
            'الإصدار',
        body: _updatesBody,
      ),
      _SettingsSection(
        icon: PacIconName.sparkles,
        title: s.t('الترجمة', 'Translation'),
        summary: s.t(
          'إنجليزي لعربي • ${switch (settings.translationMode) {
            'off' => 'إيقاف',
            'auto' => 'تلقائي',
            _ => 'عند الطلب',
          }}',
          'English to Arabic • ${settings.translationMode}',
        ),
        keywords:
            'translation translate arabic ocr ml kit model offline api '
            'memory glossary correction font size الترجمة ترجمة عربي '
            'نموذج بدون نت ملف الترجمة قاموس تصحيح حجم الخط',
        body: (context, scope, s) => [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: TranslationSettingsBody(),
          ),
        ],
      ),
      _SettingsSection(
        icon: PacIconName.globe,
        title: s.sources,
        summary: s.t(
          'لغات الفصول${settings.incognito ? ' • التخفي مفعّل' : ''}',
          'Chapter languages${settings.incognito ? ' • incognito on' : ''}',
        ),
        keywords:
            'sources languages arabic english incognito private المصادر '
            'لغات الفصول عربي إنجليزي وضع التخفي خصوصية',
        body: _sourcesBody,
      ),
    ];
  }

  // ---- Shared row builders ---------------------------------------------

  Widget _card(BuildContext context, {required List<Widget> children}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(children: children),
      ),
    );
  }

  Widget _switch(
    AppScope scope, {
    required String title,
    String? subtitle,
    required bool value,
    required void Function(AppSettings st, bool v) apply,
  }) {
    return SwitchListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      value: value,
      onChanged: (v) => scope.controller.updateSettings((st) => apply(st, v)),
    );
  }

  Widget _chips<T>(
    AppScope scope, {
    required String title,
    String? subtitle,
    required List<(T, String)> options,
    required T selected,
    required void Function(AppSettings st, T v) apply,
  }) {
    return ListTile(
      title: Text(title),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (subtitle != null) ...[
              Text(subtitle),
              const SizedBox(height: 10),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (value, label) in options)
                  ChoiceChip(
                    label: Text(label),
                    selected: selected == value,
                    onSelected: (_) => scope.controller.updateSettings(
                      (st) => apply(st, value),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _segmented(
    AppScope scope, {
    required String title,
    required List<(String, String)> options,
    required String selected,
    required void Function(AppSettings st, String v) apply,
  }) {
    return ListTile(
      title: Text(title),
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
            for (final (value, label) in options)
              ButtonSegment(value: value, label: Text(label)),
          ],
          selected: {selected},
          onSelectionChanged: (v) =>
              scope.controller.updateSettings((st) => apply(st, v.first)),
        ),
      ),
    );
  }

  // ---- Section bodies ----------------------------------------------------

  List<Widget> _appearanceBody(BuildContext context, AppScope scope, S s) {
    final settings = scope.controller.settings;
    return [
      _card(
        context,
        children: [
          _segmented(
            scope,
            title: s.theme,
            options: [
              ('system', s.system),
              ('light', s.light),
              ('dark', s.dark),
            ],
            selected: settings.themeMode,
            apply: (st, v) => st.themeMode = v,
          ),
          _segmented(
            scope,
            title: s.language,
            options: [('auto', s.auto), ('ar', s.arabic), ('en', s.english)],
            selected: settings.language,
            apply: (st, v) => st.language = v,
          ),
        ],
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
                onTap: () => scope.controller.updateSettings(
                  (st) => st
                    ..themeId = def.id
                    ..nounThemeMigrated = true,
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
                              PacIcon(
                                PacIconName.check,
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
      _card(
        context,
        children: [
          _chips<String>(
            scope,
            title: s.t('شكل العناصر', 'Element shape'),
            options: [
              ('soft', s.t('ناعم مستدير', 'Soft rounded')),
              ('sharp', s.t('حاد', 'Sharp')),
              ('pill', s.t('كبسولة', 'Pill')),
            ],
            selected: settings.shapeStyle,
            apply: (st, v) => st.shapeStyle = v,
          ),
          _switch(
            scope,
            title: s.t('أسود AMOLED نقي', 'AMOLED pure black'),
            subtitle: s.t(
              'خلفية سوداء تمامًا في الوضع الداكن',
              'True-black background in dark mode',
            ),
            value: settings.amoledBlack,
            apply: (st, v) => st.amoledBlack = v,
          ),
          _switch(
            scope,
            title: s.t('ألوان الغلاف الديناميكية', 'Dynamic cover colors'),
            subtitle: s.t(
              'تتلون شاشة التفاصيل وزر القراءة من ألوان غلاف العمل',
              'Details screen and Read button tint from the cover art',
            ),
            value: settings.dynamicCoverColors,
            apply: (st, v) => st.dynamicCoverColors = v,
          ),
          _switch(
            scope,
            title: s.t('تقليل الحركة', 'Reduce motion'),
            subtitle: s.t(
              'حركات أهدأ وأقصر في كل التطبيق',
              'Calmer, shorter animation everywhere',
            ),
            value: settings.reduceMotion,
            apply: (st, v) => st.reduceMotion = v,
          ),
          _switch(
            scope,
            title: s.t('الاهتزاز اللمسي', 'Haptics'),
            subtitle: s.t(
              'اهتزاز خفيف عند تقليب الصفحات والإجراءات',
              'Light vibration on page turns and actions',
            ),
            value: settings.haptics,
            apply: (st, v) => st.haptics = v,
          ),
          _switch(
            scope,
            title: s.t('الزجاج السائل', 'Liquid Glass'),
            subtitle: s.t(
              'أسطح زجاجية شفافة مثل آيفون في كل منحنيات التطبيق',
              'iPhone-style translucent glass on every app shape',
            ),
            value: settings.liquidGlass,
            apply: (st, v) => st.liquidGlass = v,
          ),
          if (settings.liquidGlass)
            _chips<String>(
              scope,
              title: s.t('جودة الزجاج', 'Glass quality'),
              options: [
                ('auto', s.t('تلقائي حسب الجهاز', 'Auto (device)')),
                ('premium', s.t('فاخر', 'Premium')),
                ('standard', s.t('قياسي', 'Standard')),
                ('minimal', s.t('خفيف', 'Minimal')),
              ],
              selected: settings.glassQuality,
              apply: (st, v) => st.glassQuality = v,
            ),
        ],
      ),
    ];
  }

  List<Widget> _libraryBody(BuildContext context, AppScope scope, S s) {
    final settings = scope.controller.settings;
    return [
      _card(
        context,
        children: [
          _chips<int>(
            scope,
            title: s.t('أعمدة الشبكة', 'Grid columns'),
            options: [
              (0, s.t('تلقائي', 'Auto')),
              (2, '2'),
              (3, '3'),
              (4, '4'),
              (5, '5'),
            ],
            selected: settings.libraryColumns,
            apply: (st, v) => st.libraryColumns = v,
          ),
          _switch(
            scope,
            title: s.t('عرض شبكي', 'Grid view'),
            value: settings.libraryGrid,
            apply: (st, v) => st.libraryGrid = v,
          ),
          _switch(
            scope,
            title: s.t('شارة غير المقروء', 'Unread badge'),
            subtitle: s.t(
              'عدد الفصول غير المقروءة على الأغلفة',
              'Unread chapter count on covers',
            ),
            value: settings.showUnreadBadge,
            apply: (st, v) => st.showUnreadBadge = v,
          ),
          _switch(
            scope,
            title: s.t('شارة التنزيل', 'Download badge'),
            subtitle: s.t(
              'عدد الفصول المنزّلة على الأغلفة',
              'Downloaded chapter count on covers',
            ),
            value: settings.showDownloadBadge,
            apply: (st, v) => st.showDownloadBadge = v,
          ),
          _switch(
            scope,
            title: s.t('شريط تقدم القراءة', 'Reading progress bar'),
            value: settings.showProgressBar,
            apply: (st, v) => st.showProgressBar = v,
          ),
          _switch(
            scope,
            title: s.t('بطاقة متابعة القراءة', 'Continue reading card'),
            value: settings.showContinueCard,
            apply: (st, v) => st.showContinueCard = v,
          ),
          _switch(
            scope,
            title: s.t('إخفاء الأغلفة', 'Hide covers'),
            subtitle: s.t(
              'قائمة نصية دون صور أغلفة',
              'Text-only list without cover art',
            ),
            value: settings.hideCovers,
            apply: (st, v) => st.hideCovers = v,
          ),
          _switch(
            scope,
            title: s.t('المنزّل فقط', 'Downloaded only'),
            value: settings.downloadedOnly,
            apply: (st, v) => st.downloadedOnly = v,
          ),
        ],
      ),
    ];
  }

  List<Widget> _readerBody(BuildContext context, AppScope scope, S s) {
    final settings = scope.controller.settings;
    return [
      _card(
        context,
        children: [
          _chips<ReaderMode>(
            scope,
            title: s.t('وضع القراءة الافتراضي', 'Default reading mode'),
            subtitle: s.t(
              'يمكن تغيير الاتجاه لكل عمل من داخل القارئ',
              'Direction can be changed per title inside the reader',
            ),
            options: [
              (ReaderMode.pagerRtl, s.t('صفحات يمين لليسار', 'Pager RTL')),
              (ReaderMode.pagerLtr, s.t('صفحات يسار لليمين', 'Pager LTR')),
              (ReaderMode.vertical, s.t('صفحات عمودية', 'Vertical pager')),
              (ReaderMode.webtoon, s.t('ويبتون', 'Webtoon')),
            ],
            selected: settings.readerMode,
            apply: (st, v) => st.readerMode = v,
          ),
          _chips<String>(
            scope,
            title: s.t('خلفية القارئ', 'Reader background'),
            options: [
              ('black', s.t('أسود', 'Black')),
              ('gray', s.t('رمادي', 'Gray')),
              ('white', s.t('أبيض', 'White')),
            ],
            selected: settings.readerBackground,
            apply: (st, v) => st.readerBackground = v,
          ),
          _chips<String>(
            scope,
            title: s.t('ملاءمة الصفحة', 'Page fit'),
            options: [
              ('screen', s.t('الشاشة', 'Screen')),
              ('width', s.t('العرض', 'Width')),
              ('height', s.t('الارتفاع', 'Height')),
              ('original', s.t('الحجم الأصلي', 'Original')),
            ],
            selected: settings.readerPageFit,
            apply: (st, v) => st.readerPageFit = v,
          ),
          _chips<int>(
            scope,
            title: s.t('التحميل المسبق للصفحات', 'Preload pages ahead'),
            subtitle: settings.dataSaver
                ? s.t(
                    'توفير البيانات مفعّل: صفحة واحدة فعليًا',
                    'Data saver is on: effectively 1 page',
                  )
                : s.t(
                    'بحد أقصى ٣ صفحات بالتوازي',
                    'At most 3 pages in parallel',
                  ),
            options: [(1, '1'), (2, '2'), (3, '3')],
            selected: settings.readerPreload,
            apply: (st, v) => st.readerPreload = v,
          ),
          _switch(
            scope,
            title: s.t('إظهار رقم الصفحة', 'Show page number'),
            subtitle: s.t(
              'كبسولة «صفحة X من Y» في القارئ',
              'The "Page X of Y" capsule in the reader',
            ),
            value: settings.showPageNumber,
            apply: (st, v) => st.showPageNumber = v,
          ),
          _switch(
            scope,
            title: s.t('عكس مناطق اللمس', 'Invert tap zones'),
            value: settings.invertTapZones,
            apply: (st, v) => st.invertTapZones = v,
          ),
        ],
      ),
      _card(
        context,
        children: [
          _switch(
            scope,
            title: s.t('إبقاء الشاشة مضيئة', 'Keep screen awake'),
            subtitle: s.t('أثناء القراءة فقط', 'Only while reading'),
            value: settings.keepScreenAwake,
            apply: (st, v) => st.keepScreenAwake = v,
          ),
          _chips<int>(
            scope,
            title: s.t('مؤقت إطفاء الإبقاء', 'Keep-awake timeout'),
            subtitle: s.t(
              'يُطفأ بعد هذه الدقائق دون تقليب صفحة',
              'Turns off after this many minutes without a page turn',
            ),
            options: [
              (0, s.t('حتى الخروج', 'Until exit')),
              (5, s.t('٥ دقائق', '5 min')),
              (10, s.t('١٠ دقائق', '10 min')),
              (15, s.t('١٥ دقيقة', '15 min')),
              (30, s.t('٣٠ دقيقة', '30 min')),
            ],
            selected: settings.keepAwakeMinutes,
            apply: (st, v) => st.keepAwakeMinutes = v,
          ),
          _switch(
            scope,
            title: s.t('تقليب الصفحات بأزرار الصوت', 'Volume keys turn pages'),
            subtitle: s.t(
              'خفض الصوت للصفحة التالية ورفعه للسابقة، أثناء القراءة فقط',
              'Volume down for next page, up for previous, while reading',
            ),
            value: settings.volumeKeys,
            apply: (st, v) => st.volumeKeys = v,
          ),
          _switch(
            scope,
            title: s.t('عكس أزرار الصوت', 'Invert volume keys'),
            value: settings.volumeKeysInvert,
            apply: (st, v) => st.volumeKeysInvert = v,
          ),
          ListTile(
            title: Text(s.t('تكبير النقر المزدوج', 'Double-tap zoom')),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Slider(
                      value: settings.doubleTapZoom.clamp(1.5, 4.0),
                      min: 1.5,
                      max: 4.0,
                      divisions: 25,
                      onChanged: (v) => scope.controller.updateSettings(
                        (st) => st.doubleTapZoom = v,
                      ),
                    ),
                  ),
                  CapsuleBadge(
                    label: '${settings.doubleTapZoom.toStringAsFixed(1)}×',
                    icon: PacIconName.maximize,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _downloadsDataBody(BuildContext context, AppScope scope, S s) {
    final settings = scope.controller.settings;
    return [
      _card(
        context,
        children: [
          _switch(
            scope,
            title: s.t('توفير البيانات', 'Data saver'),
            subtitle: s.t(
              'يقلل التحميل المسبق للصفحات إلى صفحة واحدة',
              'Limits page preloading to a single page',
            ),
            value: settings.dataSaver,
            apply: (st, v) => st.dataSaver = v,
          ),
          _chips<int>(
            scope,
            title: s.t('تنزيلات بالتوازي', 'Parallel downloads'),
            options: [(1, '1'), (2, '2'), (3, '3'), (4, '4')],
            selected: settings.parallelDownloads,
            apply: (st, v) => st.parallelDownloads = v,
          ),
          _switch(
            scope,
            title: s.t(
              'حذف التنزيل بعد القراءة',
              'Delete download after reading',
            ),
            subtitle: s.t(
              'عند إنهاء فصل منزّل ومغادرته',
              'When a downloaded chapter is finished and left',
            ),
            value: settings.deleteAfterRead,
            apply: (st, v) => st.deleteAfterRead = v,
          ),
        ],
      ),
      SectionTitle(s.storage),
      const _StorageRows(),
    ];
  }

  List<Widget> _updatesBody(BuildContext context, AppScope scope, S s) {
    final settings = scope.controller.settings;
    return [
      _card(
        context,
        children: [
          _switch(
            scope,
            title: s.t('الفحص عند تشغيل التطبيق', 'Check on app launch'),
            subtitle: s.t(
              'يتحقق من تحديث التطبيق عند الفتح',
              'Checks for an app update when opened',
            ),
            value: settings.checkUpdateOnLaunch,
            apply: (st, v) => st.checkUpdateOnLaunch = v,
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: UpdateCard(s: s),
      ),
    ];
  }

  List<Widget> _sourcesBody(BuildContext context, AppScope scope, S s) {
    final settings = scope.controller.settings;
    return [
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
                        scope.controller.updateSettings((st) {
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
          _switch(
            scope,
            title: s.incognito,
            subtitle: s.t(
              'لا يُحفظ التقدم ولا السجل أثناء القراءة',
              'Progress and history are not saved while reading',
            ),
            value: settings.incognito,
            apply: (st, v) => st.incognito = v,
          ),
        ],
      ),
    ];
  }
}

class _SettingsSectionPage extends StatelessWidget {
  const _SettingsSectionPage({required this.section});

  final _SettingsSection section;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    return Scaffold(
      appBar: AppBar(title: Text(section.title)),
      body: ListenableBuilder(
        listenable: scope.controller,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.only(bottom: 48),
          children: section.body(context, scope, s),
        ),
      ),
    );
  }
}

/// Storage rows for Downloads & Data: image-cache size with a clear
/// button, and total downloads size. Real measured bytes, refreshed
/// after clearing.
class _StorageRows extends StatefulWidget {
  const _StorageRows();

  @override
  State<_StorageRows> createState() => _StorageRowsState();
}

class _StorageRowsState extends State<_StorageRows> {
  int? _cacheBytes;
  int? _downloadsBytes;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    final scope = AppScope.of(context);
    final cache = await appImageCache.cacheSizeBytes();
    final downloads = await scope.downloads.downloadsSizeBytes();
    if (mounted) {
      setState(() {
        _cacheBytes = cache;
        _downloadsBytes = downloads;
      });
    }
  }

  Future<void> _clearCache(S s) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(s.t('مسح ذاكرة الصور؟', 'Clear image cache?')),
        content: Text(
          s.t(
            'ستُحذف الأغلفة والصفحات المخزنة مؤقتًا وتُحمّل من جديد عند الحاجة. التنزيلات لا تتأثر.',
            'Cached covers and pages will be deleted and fetched again when needed. Downloads are not affected.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(s.t('مسح', 'Clear')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    await appImageCache.clearCache();
    if (!mounted) return;
    setState(() => _clearing = false);
    showMessage(context, s.t('تم مسح ذاكرة الصور', 'Image cache cleared'));
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    Widget row({
      required PacIconName icon,
      required String title,
      required int? bytes,
      Widget? trailing,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            _glassCircleIcon(context, icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    bytes == null ? s.loading : formatBytes(bytes),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.soft.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: SoftCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          children: [
            row(
              icon: PacIconName.eye,
              title: s.t('ذاكرة الصور المؤقتة', 'Image cache'),
              bytes: _cacheBytes,
              trailing: OutlinedButton.icon(
                onPressed: _clearing ? null : () => _clearCache(s),
                icon: const PacIcon(PacIconName.trash, size: 17),
                label: Text(s.t('مسح', 'Clear')),
              ),
            ),
            Divider(height: 18, color: context.soft.shadowDark),
            row(
              icon: PacIconName.download,
              title: s.t('التنزيلات', 'Downloads'),
              bytes: _downloadsBytes,
              trailing: CapsuleBadge(
                label: '${scope.controller.totalDownloaded}',
                icon: PacIconName.book,
              ),
            ),
          ],
        ),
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
    final file = File('${docs.path}/noun-manga-backup-$stamp.json');
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], subject: 'noun Manga backup'),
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
        throw const StoreCorruptException('Not a noun Manga backup');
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

  /// Tachiyomi/Mihon .tachibk import: parse, preview counts and
  /// unmatched sources, then merge on confirmation (never a wipe).
  Future<void> _importTachibk(BuildContext context, AppScope scope, S s) async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['tachibk', 'gz', 'proto'],
    );
    if (result.isEmpty || result.first.path == null) return;
    final TachibkImportPlan plan;
    try {
      final bytes = await File(result.first.path!).readAsBytes();
      plan = planTachibkImport(scope.controller, parseTachibk(bytes));
    } catch (e) {
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(s.t('تعذر قراءة النسخة', 'Could not read the backup')),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.t(
                    'الملف ليس نسخة تاتشيومي/ميهون صالحة، ولم يتغير شيء.',
                    'The file is not a valid Tachiyomi/Mihon backup; nothing was changed.',
                  ),
                ),
                const SizedBox(height: 12),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(s.t('تفاصيل الخطأ', 'Error details')),
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SelectableText('$e'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(s.t('حسنًا', 'OK')),
            ),
          ],
        ),
      );
      return;
    }
    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          s.t('استيراد نسخة تاتشيومي/ميهون', 'Import Tachiyomi/Mihon backup'),
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.t(
                  'سيتم الدمج مع مكتبتك الحالية دون حذف أي شيء:\n'
                      '• ${plan.matchedManga} عملًا مطابقًا (${plan.newManga} جديد، ${plan.existingManga} موجود)\n'
                      '• ${plan.chapterCount} فصلًا (${plan.readChapterCount} مقروء)\n'
                      '• ${plan.categoryCount} تصنيفًا و${plan.historyCount} عنصر سجل',
                  'This merges into your current library without deleting anything:\n'
                      '• ${plan.matchedManga} matched titles (${plan.newManga} new, ${plan.existingManga} existing)\n'
                      '• ${plan.chapterCount} chapters (${plan.readChapterCount} read)\n'
                      '• ${plan.categoryCount} categories and ${plan.historyCount} history entries',
                ),
                style: const TextStyle(height: 1.6),
              ),
              if (plan.unmatched.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  s.t(
                    'مصادر غير موجودة عندنا ستُتخطى (${plan.skippedManga} عملًا):',
                    'Sources we do not have will be skipped (${plan.skippedManga} titles):',
                  ),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                for (final unmatched in plan.unmatched.take(12))
                  Text('• ${unmatched.name} (${unmatched.mangaCount})'),
                if (plan.unmatched.length > 12)
                  Text(
                    s.t(
                      'و${plan.unmatched.length - 12} مصدرًا آخر…',
                      'and ${plan.unmatched.length - 12} more sources…',
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: plan.matchedManga == 0
                ? null
                : () => Navigator.pop(dialogContext, true),
            child: Text(s.t('استيراد ودمج', 'Import and merge')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final imported = applyTachibkImport(scope.controller, plan);
    showMessage(
      context,
      s.t(
        'تم الاستيراد: ${imported.importedManga} عملًا جديدًا و${imported.updatedManga} محدّثًا و${imported.importedChapters} فصلًا',
        'Imported: ${imported.importedManga} new titles, ${imported.updatedManga} updated, ${imported.importedChapters} chapters',
      ),
    );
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
                Row(
                  children: [
                    _glassCircleIcon(context, PacIconName.shield),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.backup,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    CapsuleBadge(
                      label: s.t(
                        '${scope.controller.libraryManga.length} في المكتبة',
                        '${scope.controller.libraryManga.length} in library',
                      ),
                      icon: PacIconName.book,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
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
                  icon: const PacIcon(PacIconName.download, size: 19),
                  label: Text(s.importBackup),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => _importTachibk(context, scope, s),
                  icon: const PacIcon(PacIconName.layers, size: 19),
                  label: Text(
                    s.t(
                      'استيراد نسخة تاتشيومي/ميهون (.tachibk)',
                      'Import Tachiyomi/Mihon backup (.tachibk)',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  s.t(
                    'ينقل المكتبة والتصنيفات والفصول المقروءة والسجل من تاتشيومي أو ميهون ويدمجها دون حذف. الفصول المنزّلة نفسها لا تنتقل.',
                    'Brings your library, categories, read chapters and history from Tachiyomi or Mihon and merges them without deleting. Downloaded chapter files themselves do not transfer.',
                  ),
                  style: const TextStyle(height: 1.6, fontSize: 13),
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
// Stats / About
// ---------------------------------------------------------------------------

class StatsScreen extends StatelessWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    final rows = <(PacIconName, String, String)>[
      (
        PacIconName.book,
        s.t('أعمال في المكتبة', 'Titles in library'),
        '${controller.libraryManga.length}',
      ),
      (
        PacIconName.check,
        s.t('فصول مقروءة', 'Chapters read'),
        '${controller.totalChaptersRead}',
      ),
      (
        PacIconName.download,
        s.t('فصول منزّلة', 'Chapters downloaded'),
        '${controller.totalDownloaded}',
      ),
      (PacIconName.layers, s.categories, '${controller.categories.length}'),
      (
        PacIconName.zap,
        s.extensions,
        '${controller.installedExtensions.length}',
      ),
      (PacIconName.globe, s.sources, '${controller.visibleSources.length}'),
      (
        PacIconName.history,
        s.t('عناصر في السجل', 'History entries'),
        '${controller.history.length}',
      ),
      (
        PacIconName.flame,
        s.t('سلسلة القراءة (أيام)', 'Reading streak (days)'),
        '${historyStreakDays(controller.history, DateTime.now())}',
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
                  Row(
                    children: [
                      _glassCircleIcon(context, PacIconName.chart, size: 38),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Text(
                          s.t('وقت القراءة لكل عمل', 'Reading time per title'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      CapsuleBadge(
                        label: formatReadingTime(
                          controller.totalReadingSeconds,
                          ar: s.ar,
                        ),
                        icon: PacIconName.clock,
                      ),
                    ],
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
                    leading: _glassCircleIcon(context, icon, size: 40),
                    title: Text(label),
                    trailing: CapsuleBadge(label: value),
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
                        child: PacIcon(PacIconName.book, size: 40),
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
                const SizedBox(height: 8),
                Center(
                  child: CapsuleBadge(
                    label: '${s.version} $kCurrentVersionName',
                    icon: PacIconName.zap,
                  ),
                ),
                const SizedBox(height: 8),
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
// progress ring + rank badge, display name, level capsule, joined
// date, reading-time and chapters-read stat cards, and a compact
// reading-time donut when there is reading data. All local, no account.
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
        ? s.t('قارئ ناون', 'noun Reader')
        : profile.displayName.trim();
    final reading =
        controller.readingSecondsByManga.entries
            .where((e) => e.value > 0 && controller.mangaById[e.key] != null)
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value));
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
                                child: NounMark(size: 72),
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
                      CapsuleBadge(
                        label: s.t('المستوى $level', 'Level $level'),
                        icon: PacIconName.zap,
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      PacIcon(
                        PacIconName.clock,
                        size: 15,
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
                          icon: PacIconName.clock,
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
                          icon: PacIconName.book,
                          value: '${controller.totalChaptersRead}',
                          label: s.t('فصل مقروء', 'Chapters read'),
                        ),
                      ),
                    ],
                  ),
                  if (reading.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    SoftSurface(
                      style: SoftStyle.inset,
                      radius: 20,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 104,
                            height: 104,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: ReadingDonut(
                                entries: reading.take(7).toList(),
                                totalSeconds: controller.totalReadingSeconds,
                                ar: s.ar,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.t('الأكثر قراءة', 'Most read'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: t.textSecondary,
                                  ),
                                ),
                                Text(
                                  controller
                                      .mangaById[reading.first.key]!
                                      .title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                CapsuleBadge(
                                  label: formatReadingTime(
                                    reading.first.value,
                                    ar: s.ar,
                                  ),
                                  icon: PacIconName.clock,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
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
    required PacIconName icon,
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
          PacIcon(icon, size: 19, color: t.accentInk),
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
                icon: const PacIcon(PacIconName.eye, size: 19),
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
                  ? PacIcon(PacIconName.eye, size: 38, color: t.accentInk)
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
