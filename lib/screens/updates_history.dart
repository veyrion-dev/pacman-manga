import 'package:material_ui/material_ui.dart';

import '../core/app_scope.dart';
import '../core/models.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import 'common.dart';
import 'reader.dart';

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
        // Group by day label, preserving newest-first order.
        final groups = <String, List<UpdateEntry>>{};
        for (final entry in entries) {
          groups.putIfAbsent(formatDate(entry.foundAt, s), () => []).add(entry);
        }
        return Scaffold(
          appBar: AppBar(
            title: Text(s.updates),
            actions: [
              IconButton(
                icon: _checking
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
                tooltip: s.checkForUpdates,
                onPressed: () => _check(scope, s),
              ),
              if (entries.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.clear_all_rounded),
                  tooltip: s.clearAll,
                  onPressed: controller.clearUpdates,
                ),
            ],
          ),
          body: entries.isEmpty
              ? EmptyState(
                  icon: Icons.new_releases_outlined,
                  message: s.emptyUpdates,
                  action: FilledButton.icon(
                    onPressed: () => _check(scope, s),
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(s.checkForUpdates),
                  ),
                )
              : ListView(
                  padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
                  children: [
                    for (final group in groups.entries) ...[
                      SectionTitle(group.key),
                      for (final entry in group.value) _tile(scope, s, entry),
                    ],
                  ],
                ),
        );
      },
    );
  }

  Widget _tile(AppScope scope, S s, UpdateEntry entry) {
    final controller = scope.controller;
    final manga = controller.mangaById[entry.mangaId]!;
    final chapter = controller.chapterById[entry.chapterId]!;
    return MangaListTile(
      manga: manga,
      subtitle: chapter.name,
      unread: chapter.read ? 0 : 1,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              ReaderScreen(mangaId: manga.id, chapterId: chapter.id),
        ),
      ),
      trailing: IconButton(
        icon: Icon(
          chapter.downloaded
              ? Icons.download_done_rounded
              : Icons.download_outlined,
        ),
        tooltip: s.download,
        onPressed: chapter.downloaded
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
        return Scaffold(
          appBar: AppBar(
            title: Text(s.history),
            actions: [
              if (entries.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.clear_all_rounded),
                  tooltip: s.clearAll,
                  onPressed: () async {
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
            ],
          ),
          body: entries.isEmpty
              ? EmptyState(icon: Icons.history_rounded, message: s.emptyHistory)
              : ListView.builder(
                  padding: EdgeInsets.only(
                    top: 6,
                    bottom: bottomBarClearance(context),
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    final manga = controller.mangaById[entry.mangaId]!;
                    final chapter = controller.chapterById[entry.chapterId]!;
                    return Dismissible(
                      key: ValueKey(entry.chapterId),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        alignment: AlignmentDirectional.centerEnd,
                        padding: const EdgeInsetsDirectional.only(end: 24),
                        child: const Icon(Icons.delete_outline_rounded),
                      ),
                      onDismissed: (_) =>
                          controller.removeHistoryEntry(entry.chapterId),
                      child: MangaListTile(
                        manga: manga,
                        subtitle:
                            '${chapter.name} • ${formatDate(entry.readAt, s)}'
                            '${chapter.pagesCount > 0 ? ' • ${s.page} ${entry.page + 1}/${chapter.pagesCount}' : ''}',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ReaderScreen(
                              mangaId: manga.id,
                              chapterId: chapter.id,
                            ),
                          ),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.close_rounded),
                          tooltip: s.delete,
                          onPressed: () =>
                              controller.removeHistoryEntry(entry.chapterId),
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}
