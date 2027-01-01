import 'package:material_ui/material_ui.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/models.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import 'common.dart';
import 'reader.dart';

Widget _glassBtn(
  BuildContext context,
  PacIconName icon, {
  required String tooltip,
  required VoidCallback? onTap,
  bool filled = false,
  bool busy = false,
}) {
  final t = context.soft;
  return Tooltip(
    message: tooltip,
    child: PressScale(
      onTap: onTap,
      child: SoftSurface(
        radius: 999,
        depth: 3,
        padding: const EdgeInsets.all(10),
        child: busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : PacIcon(
                icon,
                size: 20,
                color: filled ? t.accentInk : t.textPrimary,
                filled: filled,
              ),
      ),
    ),
  );
}

Widget _header(BuildContext context, String title, List<Widget> actions) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
        ),
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          actions[i],
        ],
      ],
    ),
  );
}

Widget _dayHeader(BuildContext context, String label, int count) {
  final t = context.soft;
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
    child: Row(
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(width: 9),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
          decoration: BoxDecoration(
            color: t.accent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '$count',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: t.onAccent,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Small-cover row with thin progress, shared by Updates and History.
Widget _row(
  BuildContext context, {
  required MangaItem manga,
  required String subtitle,
  double? progress,
  bool unread = false,
  required VoidCallback onTap,
  Widget? trailing,
}) {
  final t = context.soft;
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
    child: PressScale(
      onTap: onTap,
      child: SoftSurface(
        radius: 22,
        depth: 2.5,
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            SizedBox(
              width: 48,
              height: 68,
              child: CoverImage(manga: manga, radius: 14),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          manga.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (unread) ...[
                        const SizedBox(width: 8),
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: t.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: t.textSecondary),
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: progress.clamp(0.0, 1.0),
                        minHeight: 4,
                        backgroundColor: t.inset,
                        color: t.accent,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    ),
  );
}

class UpdatesScreen extends StatefulWidget {
  const UpdatesScreen({super.key});

  @override
  State<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends State<UpdatesScreen> {
  bool _checking = false;

  Future<void> _check(AppScope scope, S s) async {
    if (_checking) return;
    setState(() => _checking = true);
    final controller = scope.controller;
    var found = 0;
    var failed = 0;
    for (final manga in controller.libraryManga) {
      final source = controller.sources[manga.sourceId];
      if (source == null || !source.isOnline) continue;
      try {
        final fresh = await source.chapters(manga);
        final hadAny = controller.chaptersFor(manga.id).isNotEmpty;
        final added = controller.upsertChapters(manga.id, fresh, notify: false);
        manga.lastUpdateCheck = DateTime.now().millisecondsSinceEpoch;
        if (hadAny && added.isNotEmpty) {
          found += added.length;
          controller.addUpdateEntries([
            for (final ch in added)
              UpdateEntry(
                mangaId: manga.id,
                chapterId: ch.id,
                foundAt: DateTime.now().millisecondsSinceEpoch,
              ),
          ]);
        }
      } catch (_) {
        failed++;
      }
    }
    controller.touch();
    if (!mounted) return;
    setState(() => _checking = false);
    showMessage(
      context,
      found > 0
          ? s.t('وجدنا $found فصلًا جديدًا', 'Found $found new chapters')
          : failed > 0
          ? s.t(
              'لا فصول جديدة، وتعذر فحص $failed عملًا',
              'No new chapters; $failed titles could not be checked',
            )
          : s.t('لا فصول جديدة', 'No new chapters'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.updates
            .where(
              (u) =>
                  controller.mangaById.containsKey(u.mangaId) &&
                  controller.chapterById.containsKey(u.chapterId),
            )
            .toList();
        final groups = <String, List<UpdateEntry>>{};
        for (final entry in entries) {
          groups.putIfAbsent(formatDate(entry.foundAt, s), () => []).add(entry);
        }
        return Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(context, s.updates, [
                  _glassBtn(
                    context,
                    PacIconName.refresh,
                    tooltip: s.checkForUpdates,
                    busy: _checking,
                    onTap: () => _check(scope, s),
                  ),
                  if (entries.isNotEmpty)
                    _glassBtn(
                      context,
                      PacIconName.trash,
                      tooltip: s.clearAll,
                      onTap: controller.clearUpdates,
                    ),
                ]),
                Expanded(
                  child: entries.isEmpty
                      ? EmptyState(
                          icon: Icons.new_releases_outlined,
                          message: s.emptyUpdates,
                          action: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            onPressed: () => _check(scope, s),
                            icon: PacIcon(
                              PacIconName.refresh,
                              size: 18,
                              color: context.soft.onAccent,
                            ),
                            label: Text(s.checkForUpdates),
                          ),
                        )
                      : ListView(
                          padding: EdgeInsets.only(
                            bottom: bottomBarClearance(context),
                          ),
                          children: [
                            for (final group in groups.entries) ...[
                              _dayHeader(
                                context,
                                group.key,
                                group.value.length,
                              ),
                              for (final entry in group.value)
                                _tile(scope, s, entry),
                            ],
                          ],
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tile(AppScope scope, S s, UpdateEntry entry) {
    final controller = scope.controller;
    final manga = controller.mangaById[entry.mangaId]!;
    final chapter = controller.chapterById[entry.chapterId]!;
    return _row(
      context,
      manga: manga,
      subtitle: chapter.name,
      unread: !chapter.read,
      progress: controller.settings.showProgressBar && chapter.pagesCount > 0
          ? (chapter.lastPageRead + 1) / chapter.pagesCount
          : null,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              ReaderScreen(mangaId: manga.id, chapterId: chapter.id),
        ),
      ),
      trailing: _glassBtn(
        context,
        chapter.downloaded ? PacIconName.check : PacIconName.download,
        tooltip: s.download,
        filled: chapter.downloaded,
        onTap: chapter.downloaded
            ? null
            : () => scope.downloads.enqueue(manga, chapter),
      ),
    );
  }
}

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.history
            .where(
              (h) =>
                  controller.mangaById.containsKey(h.mangaId) &&
                  controller.chapterById.containsKey(h.chapterId),
            )
            .toList();
        final groups = <String, List<HistoryEntry>>{};
        for (final entry in entries) {
          groups.putIfAbsent(formatDate(entry.readAt, s), () => []).add(entry);
        }
        return Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(context, s.history, [
                  if (entries.isNotEmpty)
                    _glassBtn(
                      context,
                      PacIconName.trash,
                      tooltip: s.clearAll,
                      onTap: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: Text(s.clearAll),
                            content: Text(
                              s.t(
                                'سيتم مسح سجل القراءة كله.',
                                'The whole reading history will be cleared.',
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: Text(s.cancel),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: Text(s.clearAll),
                              ),
                            ],
                          ),
                        );
                        if (ok == true) controller.clearHistory();
                      },
                    ),
                ]),
                Expanded(
                  child: entries.isEmpty
                      ? EmptyState(
                          icon: Icons.history_rounded,
                          message: s.emptyHistory,
                        )
                      : ListView(
                          padding: EdgeInsets.only(
                            bottom: bottomBarClearance(context),
                          ),
                          children: [
                            for (final group in groups.entries) ...[
                              _dayHeader(
                                context,
                                group.key,
                                group.value.length,
                              ),
                              for (final entry in group.value)
                                _tile(context, scope, s, entry),
                            ],
                          ],
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tile(BuildContext context, AppScope scope, S s, HistoryEntry entry) {
    final controller = scope.controller;
    final manga = controller.mangaById[entry.mangaId]!;
    final chapter = controller.chapterById[entry.chapterId]!;
    return Dismissible(
      key: ValueKey(entry.chapterId),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: AlignmentDirectional.centerEnd,
        padding: const EdgeInsetsDirectional.only(end: 28),
        child: PacIcon(
          PacIconName.trash,
          size: 24,
          color: Theme.of(context).colorScheme.error,
        ),
      ),
      onDismissed: (_) => controller.removeHistoryEntry(entry.chapterId),
      child: _row(
        context,
        manga: manga,
        subtitle:
            '${chapter.name}'
            '${chapter.pagesCount > 0 ? ' • ${s.page} ${entry.page + 1}/${chapter.pagesCount}' : ''}',
        progress: controller.settings.showProgressBar && chapter.pagesCount > 0
            ? (entry.page + 1) / chapter.pagesCount
            : null,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                ReaderScreen(mangaId: manga.id, chapterId: chapter.id),
          ),
        ),
        trailing: _glassBtn(
          context,
          PacIconName.trash,
          tooltip: s.delete,
          onTap: () => controller.removeHistoryEntry(entry.chapterId),
        ),
      ),
    );
  }
}
