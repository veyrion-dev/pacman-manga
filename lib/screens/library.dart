import 'package:material_ui/material_ui.dart';

import '../core/app_scope.dart';
import '../core/models.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import 'common.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  String _query = '';
  String? _categoryId; // null = all, '' = default/uncategorized
  bool _unreadOnly = false;
  bool _completedOnly = false;
  final Set<String> _selected = {};
  bool _checking = false;

  List<MangaItem> _visible(AppScope scope) {
    final controller = scope.controller;
    var items = controller.libraryManga;
    if (_categoryId == '') {
      items = items.where((m) => m.categoryIds.isEmpty).toList();
    } else if (_categoryId != null) {
      items = items.where((m) => m.categoryIds.contains(_categoryId)).toList();
    }
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      items = items.where((m) => m.title.toLowerCase().contains(q)).toList();
    }
    if (_unreadOnly) {
      items = items.where((m) => controller.unreadCount(m.id) > 0).toList();
    }
    if (controller.settings.downloadedOnly) {
      items = items.where((m) => controller.downloadedCount(m.id) > 0).toList();
    }
    if (_completedOnly) {
      items = items.where((m) => m.status == MangaStatus.completed).toList();
    }
    switch (controller.settings.librarySort) {
      case LibrarySort.title:
        items.sort((a, b) => naturalCompare(a.title, b.title));
      case LibrarySort.lastRead:
        items.sort(
          (a, b) => controller
              .lastReadAt(b.id)
              .compareTo(controller.lastReadAt(a.id)),
        );
      case LibrarySort.dateAdded:
        items.sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
      case LibrarySort.unreadCount:
        items.sort(
          (a, b) => controller
              .unreadCount(b.id)
              .compareTo(controller.unreadCount(a.id)),
        );
    }
    return items;
  }

  Future<void> _checkUpdates(AppScope scope, S s) async {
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
        final items = _visible(scope);
        final selecting = _selected.isNotEmpty;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              selecting
                  ? s.t(
                      '${_selected.length} محدد',
                      '${_selected.length} selected',
                    )
                  : s.library,
            ),
            actions: selecting
                ? [
                    IconButton(
                      icon: const Icon(Icons.label_outline_rounded),
                      tooltip: s.categories,
                      onPressed: () => _assignCategories(scope, s),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      tooltip: s.removeFromLibrary,
                      onPressed: () {
                        for (final id in _selected) {
                          final manga = controller.mangaById[id];
                          if (manga != null) {
                            controller.setInLibrary(manga, false);
                          }
                        }
                        setState(_selected.clear);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      tooltip: s.cancel,
                      onPressed: () => setState(_selected.clear),
                    ),
                  ]
                : [
                    IconButton(
                      icon: _checking
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                      tooltip: s.checkForUpdates,
                      onPressed: () => _checkUpdates(scope, s),
                    ),
                    IconButton(
                      icon: Icon(
                        controller.settings.libraryGrid
                            ? Icons.view_list_rounded
                            : Icons.grid_view_rounded,
                      ),
                      tooltip: s.t('تبديل العرض', 'Toggle view'),
                      onPressed: () => controller.updateSettings(
                        (st) => st.libraryGrid = !st.libraryGrid,
                      ),
                    ),
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.sort_rounded),
                      tooltip: s.sort,
                      onSelected: (value) {
                        if (value == 'unreadOnly') {
                          setState(() => _unreadOnly = !_unreadOnly);
                        } else if (value == 'completedOnly') {
                          setState(() => _completedOnly = !_completedOnly);
                        } else if (value == 'downloadedOnly') {
                          controller.updateSettings(
                            (st) => st.downloadedOnly = !st.downloadedOnly,
                          );
                        } else {
                          controller.updateSettings(
                            (st) => st.librarySort = LibrarySort.values
                                .firstWhere((e) => e.name == value),
                          );
                        }
                      },
                      itemBuilder: (context) => [
                        CheckedPopupMenuItem(
                          value: 'title',
                          checked:
                              controller.settings.librarySort ==
                              LibrarySort.title,
                          child: Text(s.t('العنوان', 'Title')),
                        ),
                        CheckedPopupMenuItem(
                          value: 'lastRead',
                          checked:
                              controller.settings.librarySort ==
                              LibrarySort.lastRead,
                          child: Text(s.t('آخر قراءة', 'Last read')),
                        ),
                        CheckedPopupMenuItem(
                          value: 'dateAdded',
                          checked:
                              controller.settings.librarySort ==
                              LibrarySort.dateAdded,
                          child: Text(s.t('تاريخ الإضافة', 'Date added')),
                        ),
                        CheckedPopupMenuItem(
                          value: 'unreadCount',
                          checked:
                              controller.settings.librarySort ==
                              LibrarySort.unreadCount,
                          child: Text(s.t('عدد غير المقروء', 'Unread count')),
                        ),
                        const PopupMenuDivider(),
                        CheckedPopupMenuItem(
                          value: 'unreadOnly',
                          checked: _unreadOnly,
                          child: Text(s.t('غير المقروء فقط', 'Unread only')),
                        ),
                        CheckedPopupMenuItem(
                          value: 'downloadedOnly',
                          checked: controller.settings.downloadedOnly,
                          child: Text(s.t('المنزّل فقط', 'Downloaded only')),
                        ),
                        CheckedPopupMenuItem(
                          value: 'completedOnly',
                          checked: _completedOnly,
                          child: Text(s.t('المكتملة فقط', 'Completed only')),
                        ),
                      ],
                    ),
                  ],
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: s.searchHint,
                    prefixIcon: const Icon(Icons.search_rounded),
                  ),
                ),
              ),
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _categoryChip(s.all, null, s),
                    _categoryChip(s.defaultCategory, '', s),
                    for (final cat in controller.categories)
                      _categoryChip(cat.name, cat.id, s),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(start: 4),
                      child: ActionChip(
                        avatar: const Icon(Icons.tune_rounded, size: 17),
                        label: Text(s.t('إدارة', 'Manage')),
                        onPressed: () => _manageCategories(scope, s),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? EmptyState(
                        icon: Icons.collections_bookmark_outlined,
                        message: controller.libraryManga.isEmpty
                            ? s.emptyLibrary
                            : s.noResults,
                      )
                    : controller.settings.libraryGrid
                    ? MangaGrid(
                        children: [
                          for (final manga in items)
                            MangaCard(
                              manga: manga,
                              unread: controller.unreadCount(manga.id),
                              downloaded: controller.downloadedCount(manga.id),
                              selected: _selected.contains(manga.id),
                              onTap: selecting
                                  ? () => _toggleSelect(manga.id)
                                  : null,
                              onLongPress: () => _toggleSelect(manga.id),
                            ),
                        ],
                      )
                    : ListView(
                        padding: EdgeInsets.only(
                          top: 6,
                          bottom: bottomBarClearance(context),
                        ),
                        children: [
                          for (final manga in items)
                            MangaListTile(
                              manga: manga,
                              subtitle: statusLabel(s, manga.status),
                              unread: controller.unreadCount(manga.id),
                              downloaded: controller.downloadedCount(manga.id),
                              selected: _selected.contains(manga.id),
                              onTap: selecting
                                  ? () => _toggleSelect(manga.id)
                                  : null,
                              onLongPress: () => _toggleSelect(manga.id),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _toggleSelect(String id) => setState(() {
    _selected.contains(id) ? _selected.remove(id) : _selected.add(id);
  });

  Widget _categoryChip(String label, String? id, S s) {
    final selected = _categoryId == id;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _categoryId = id),
      ),
    );
  }

  Future<void> _assignCategories(AppScope scope, S s) async {
    final controller = scope.controller;
    if (controller.categories.isEmpty) {
      showMessage(
        context,
        s.t(
          'أنشئ تصنيفًا أولًا من «إدارة»',
          'Create a category first (Manage)',
        ),
      );
      return;
    }
    final chosen = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(s.categories),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final cat in controller.categories)
                CheckboxListTile(
                  title: Text(cat.name),
                  value: chosen.contains(cat.id),
                  onChanged: (v) => setLocal(() {
                    v == true ? chosen.add(cat.id) : chosen.remove(cat.id);
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.save),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      for (final id in _selected) {
        controller.setMangaCategories(id, chosen.toList());
      }
      setState(_selected.clear);
    }
  }

  Future<void> _manageCategories(AppScope scope, S s) async {
    final controller = scope.controller;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  s.categories,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                if (controller.categories.isEmpty)
                  Text(
                    s.t('لا تصنيفات بعد', 'No categories yet'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                Flexible(
                  child: ReorderableListView(
                    shrinkWrap: true,
                    onReorderItem: (oldIndex, newIndex) {
                      controller.moveCategory(oldIndex, newIndex);
                      setLocal(() {});
                    },
                    children: [
                      for (final cat in controller.categories)
                        ListTile(
                          key: ValueKey(cat.id),
                          leading: const Icon(Icons.label_outline_rounded),
                          title: Text(cat.name),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                tooltip: s.rename,
                                onPressed: () async {
                                  final name = await _promptName(
                                    s,
                                    initial: cat.name,
                                  );
                                  if (name != null && name.trim().isNotEmpty) {
                                    controller.renameCategory(cat.id, name);
                                    setLocal(() {});
                                  }
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded),
                                tooltip: s.delete,
                                onPressed: () {
                                  controller.deleteCategory(cat.id);
                                  if (_categoryId == cat.id) {
                                    setState(() => _categoryId = null);
                                  }
                                  setLocal(() {});
                                },
                              ),
                              const Icon(Icons.drag_handle_rounded),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  label: Text(s.t('تصنيف جديد', 'New category')),
                  onPressed: () async {
                    final name = await _promptName(s);
                    if (name != null && name.trim().isNotEmpty) {
                      controller.addCategory(name);
                      setLocal(() {});
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<String?> _promptName(S s, {String initial = ''}) async {
    final textController = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.t('اسم التصنيف', 'Category name')),
        content: TextField(controller: textController, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, textController.text),
            child: Text(s.save),
          ),
        ],
      ),
    );
    textController.dispose();
    return result;
  }
}
