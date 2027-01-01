import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/audio_models.dart';
import '../core/models.dart';
import '../core/source.dart';
import '../core/source_filter.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import '../services/bundled_extensions.dart';
import '../services/extension_bridge.dart';
import '../services/local_source.dart';
import '../services/repo_index.dart';
import 'audiobooks.dart';
import 'common.dart';
import 'content_type_tabs.dart';
import 'novels.dart';
import '../core/video_models.dart';
import 'video.dart';

// ---- shared Yomu-inspired chrome (original, local to Browse) ----

Widget _glassBtn(
  BuildContext context,
  PacIconName icon, {
  required String tooltip,
  required VoidCallback? onTap,
  bool filled = false,
  double size = 20,
  double pad = 10,
}) {
  final t = context.soft;
  return Tooltip(
    message: tooltip,
    child: PressScale(
      onTap: onTap,
      child: SoftSurface(
        radius: 999,
        depth: 3,
        padding: EdgeInsets.all(pad),
        child: PacIcon(
          icon,
          size: size,
          color: filled ? t.accentInk : t.textPrimary,
          filled: filled,
        ),
      ),
    ),
  );
}

Widget _langCapsule(BuildContext context, String lang) {
  final t = context.soft;
  final label = switch (lang.toLowerCase()) {
    'ar' => 'AR',
    'en' => 'EN',
    'all' => 'ALL',
    _ => lang.toUpperCase(),
  };
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: t.inset.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        color: t.textSecondary,
      ),
    ),
  );
}

Widget _section(
  BuildContext context,
  String label, {
  int? count,
  Widget? trailing,
}) {
  final t = context.soft;
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 22, 16, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
          ),
        ),
        if (count != null)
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
        ?trailing,
      ],
    ),
  );
}

InputDecoration _capsuleSearch(BuildContext context, String hint) {
  final t = context.soft;
  OutlineInputBorder border([Color? color]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(999),
    borderSide: color == null
        ? BorderSide.none
        : BorderSide(color: color, width: 1.6),
  );
  return InputDecoration(
    hintText: hint,
    prefixIcon: Padding(
      padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
      child: PacIcon(PacIconName.search, size: 20, color: t.accentInk),
    ),
    prefixIconConstraints: const BoxConstraints(),
    border: border(),
    enabledBorder: border(),
    focusedBorder: border(t.accentInk),
  );
}

/// Browse tab: visible sources (English/Arabic only, no adult or broken
/// sources), extension repositories with install/uninstall, hidden items
/// with restore, global search, and local import.
class BrowseScreen extends StatefulWidget {
  const BrowseScreen({
    super.key,
    this.previewArabicAudio,
    this.previewEnglishAudio,
  });

  /// Injected audio catalogue rows (tests/screenshots).
  final List<AudioBook>? previewArabicAudio;
  final List<AudioBook>? previewEnglishAudio;

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen>
    with SingleTickerProviderStateMixin {
  ContentType _contentType = ContentType.manga;
  late final TabController _tabs = TabController(length: 3, vsync: this)
    ..addListener(() {
      if (mounted) setState(() {});
    });

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final t = context.soft;
    final labels = [s.sources, s.extensions, s.hidden];
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.browse,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                    ),
                  ),
                  _glassBtn(
                    context,
                    PacIconName.headphones,
                    tooltip: s.audiobooks,
                    filled: _contentType == ContentType.audiobooks,
                    onTap: () =>
                        setState(() => _contentType = ContentType.audiobooks),
                  ),
                  const SizedBox(width: 10),
                  _glassBtn(
                    context,
                    PacIconName.search,
                    tooltip: s.globalSearch,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const GlobalSearchScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ContentTypeTabs(
              selected: _contentType,
              onChanged: (type) => setState(() => _contentType = type),
            ),
            if (_contentType == ContentType.audiobooks)
              Expanded(
                child: AudiobooksScreen(
                  embedded: true,
                  previewArabic: widget.previewArabicAudio,
                  previewEnglish: widget.previewEnglishAudio,
                ),
              )
            else if (_contentType == ContentType.novels)
              const Expanded(child: NovelsScreen(embedded: true))
            else if (_contentType == ContentType.anime)
              const Expanded(child: VideoSectionScreen(kind: VideoKind.anime))
            else if (_contentType == ContentType.cartoon)
              const Expanded(child: VideoSectionScreen(kind: VideoKind.cartoon))
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
                // English labels at 20pt overflow a 360dp screen; scale
                // the whole tab row down a touch instead of clipping.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < labels.length; i++) ...[
                        if (i > 0) const SizedBox(width: 22),
                        PressScale(
                          onTap: () => _tabs.animateTo(i),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                labels[i],
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: _tabs.index == i
                                      ? t.textPrimary
                                      : t.textSecondary.withValues(alpha: 0.55),
                                ),
                              ),
                              const SizedBox(height: 5),
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 240),
                                curve: const Cubic(0.34, 1.4, 0.64, 1),
                                width: _tabs.index == i ? 26 : 0,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: t.accent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: const [
                    _SourcesTab(),
                    _ExtensionsTab(),
                    _HiddenTab(),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sources tab
// ---------------------------------------------------------------------------

class _SourcesTab extends StatelessWidget {
  const _SourcesTab();

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final sources = controller.visibleSources;
        final pinned = sources
            .where(
              (src) => controller.settings.pinnedSourceIds.contains(src.id),
            )
            .toList();
        final byLang = <String, List<MangaSource>>{};
        for (final src in sources) {
          byLang.putIfAbsent(src.lang, () => []).add(src);
        }
        final langs = byLang.keys.toList()
          ..sort((a, b) {
            int rank(String l) => l == 'ar'
                ? 0
                : l == 'en'
                ? 1
                : l == 'all'
                ? 2
                : 3;
            final r = rank(a).compareTo(rank(b));
            return r != 0 ? r : a.compareTo(b);
          });
        final items = <Widget>[
          if (pinned.isNotEmpty) ...[
            _section(context, s.pinned, count: pinned.length),
            for (final src in pinned) _sourceTile(context, scope, s, src),
          ],
          for (final lang in langs) ...[
            _section(context, _langLabel(s, lang), count: byLang[lang]!.length),
            for (final src
                in byLang[lang]!..sort((a, b) => a.name.compareTo(b.name)))
              _sourceTile(context, scope, s, src),
          ],
          _section(context, s.localSource),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SoftCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.t(
                      'استورد ملفات CBZ أو ZIP أو صور صفحات من جهازك واقرأها دون اتصال.',
                      'Import CBZ/ZIP archives or page images from your device and read offline.',
                    ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    onPressed: () => _importLocal(context, scope, s),
                    icon: PacIcon(
                      PacIconName.download,
                      size: 18,
                      color: context.soft.onAccent,
                    ),
                    label: Text(s.importLocal),
                  ),
                ],
              ),
            ),
          ),
        ];
        return ListView.builder(
          padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
          itemCount: items.length,
          itemBuilder: (context, i) => items[i],
        );
      },
    );
  }

  String _langLabel(S s, String lang) => switch (lang) {
    'ar' => s.t('العربية', 'Arabic'),
    'en' => s.t('الإنجليزية', 'English'),
    _ => s.t('مدمجة ومحلية', 'Built-in & local'),
  };

  Widget _sourceTile(
    BuildContext context,
    AppScope scope,
    S s,
    MangaSource source,
  ) {
    final controller = scope.controller;
    final isPinned = controller.settings.pinnedSourceIds.contains(source.id);
    void open() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SourceBrowseScreen(sourceId: source.id),
      ),
    );
    Widget icon() {
      final ext = source is ExtensionSource ? source : null;
      Widget fallback() => PacIcon(
        source.id == 'local'
            ? PacIconName.database
            : source.id == 'mangadex'
            ? PacIconName.book
            : PacIconName.globe,
        size: 22,
        color: context.soft.accentInk,
      );
      if (ext != null && ext.iconAssetPath.isNotEmpty) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.asset(
            ext.iconAssetPath,
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback(),
          ),
        );
      }
      if (ext != null && ext.iconUrl.isNotEmpty) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.network(
            ext.iconUrl,
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback(),
          ),
        );
      }
      return fallback();
    }

    // Light row: whole row opens the source (press-scale, no ripple),
    // small glass actions keep their own taps.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 3, 16, 3),
      child: PressScale(
        onTap: open,
        child: SoftSurface(
          key: ValueKey('source-row-${source.id}'),
          radius: 22,
          depth: 2,
          padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
          child: Row(
            children: [
              SizedBox(width: 44, height: 44, child: Center(child: icon())),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      source.name,
                      maxLines: 2,
                      softWrap: true,
                      textDirection: TextDirection.ltr,
                      textAlign: TextAlign.start,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      source.id == 'local'
                          ? s.t('على الجهاز', 'On device')
                          : s.t('إضافة', 'Extension'),
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              _langCapsule(context, source.lang),
              const SizedBox(width: 6),
              if (source is ExtensionSource)
                _glassBtn(
                  context,
                  PacIconName.settings,
                  tooltip: s.settings,
                  size: 17,
                  pad: 8,
                  onTap: () => _sourcePreferences(context, scope, s, source),
                ),
              const SizedBox(width: 6),
              _glassBtn(
                context,
                PacIconName.bookmark,
                tooltip: isPinned ? s.unpin : s.pin,
                filled: isPinned,
                size: 17,
                pad: 8,
                onTap: () => controller.togglePinSource(source.id),
              ),
              const SizedBox(width: 6),
              _glassBtn(
                context,
                PacIconName.eyeOff,
                tooltip: s.hide,
                size: 17,
                pad: 8,
                onTap: () {
                  controller.hideKey(sourceHideKey(source.id));
                  showMessage(
                    context,
                    s.t(
                      'أُخفي ${source.name} — استرجعه من تبويب المخفية',
                      'Hid ${source.name} — restore it from the Hidden tab',
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sourcePreferences(
    BuildContext context,
    AppScope scope,
    S s,
    ExtensionSource source,
  ) async {
    List<Map<String, dynamic>> prefs;
    try {
      prefs = await scope.bridge.sourcePreferences(
        source.numericId,
        pkgName: source.pkgName,
      );
    } catch (e) {
      if (context.mounted) showMessage(context, sourceErrorMessage(s, e));
      return;
    }
    if (!context.mounted) return;
    if (prefs.isEmpty) {
      showMessage(
        context,
        s.t('لا إعدادات لهذا المصدر', 'This source has no settings'),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  source.name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                for (final pref in prefs)
                  _preferenceTile(context, scope, s, source, pref, setLocal),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _preferenceTile(
    BuildContext context,
    AppScope scope,
    S s,
    ExtensionSource source,
    Map<String, dynamic> pref,
    StateSetter setLocal,
  ) {
    final key = pref['key'] as String? ?? '';
    final title = pref['title'] as String? ?? key;
    final type = pref['type'] as String? ?? '';
    final value = pref['value'] ?? pref['defaultValue'];
    Future<void> save(Object? newValue) async {
      try {
        await scope.bridge.setSourcePreference(source.numericId, key, newValue);
        pref['value'] = newValue;
        setLocal(() {});
      } catch (e) {
        if (context.mounted) showMessage(context, sourceErrorMessage(s, e));
      }
    }

    if (type.contains('Switch') || value is bool) {
      return SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: (pref['summary'] as String?)?.isNotEmpty == true
            ? Text(pref['summary'] as String)
            : null,
        value: value as bool? ?? false,
        onChanged: save,
      );
    }
    if (type.contains('List') || type.contains('MultiSelect')) {
      final rawEntries = ((pref['entries'] as List?) ?? const [])
          .map((e) => '$e')
          .toList();
      final rawValues = ((pref['entryValues'] as List?) ?? const [])
          .map((e) => '$e')
          .toList();
      // Adult content ratings are never offered (Ahmed's rule).
      bool adult(String v) {
        final lower = v.toLowerCase();
        return lower.contains('pornographic') ||
            lower.contains('erotica') ||
            lower.contains('hentai');
      }

      final entries = <String>[];
      final values = <String>[];
      for (var i = 0; i < rawEntries.length; i++) {
        final value = i < rawValues.length ? rawValues[i] : rawEntries[i];
        if (adult(rawEntries[i]) || adult(value)) continue;
        entries.add(rawEntries[i]);
        values.add(value);
      }
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text('$value'),
        trailing: const Icon(Icons.arrow_drop_down_rounded),
        onTap: () async {
          final chosen = await showDialog<String>(
            context: context,
            builder: (context) => SimpleDialog(
              title: Text(title),
              children: [
                for (var i = 0; i < entries.length; i++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(
                      context,
                      i < values.length ? values[i] : entries[i],
                    ),
                    child: Text(entries[i]),
                  ),
              ],
            ),
          );
          if (chosen != null) await save(chosen);
        },
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text('$value'),
      trailing: const Icon(Icons.edit_outlined),
      onTap: () async {
        final textController = TextEditingController(text: '$value');
        final chosen = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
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
        if (chosen != null) await save(chosen);
      },
    );
  }

  Future<void> _importLocal(BuildContext context, AppScope scope, S s) async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['cbz', 'zip', 'jpg', 'jpeg', 'png', 'webp', 'gif'],
    );
    if (result.isEmpty) return;
    final docs = await getApplicationDocumentsDirectory();
    var imported = 0;
    MangaItem? last;
    try {
      final archives = result
          .where((f) => f.path != null)
          .where(
            (f) =>
                f.path!.toLowerCase().endsWith('.cbz') ||
                f.path!.toLowerCase().endsWith('.zip'),
          )
          .toList();
      final images = result
          .where((f) => f.path != null && isImageName(f.path!))
          .toList();
      for (final file in archives) {
        last = await importArchiveToLocal(
          archiveFile: File(file.path!),
          root: docs,
        );
        imported++;
      }
      if (images.isNotEmpty) {
        if (!context.mounted) return;
        final title = await _promptTitle(context, s);
        if (title == null || title.trim().isEmpty) return;
        last = await importImagesToLocal(
          images: images.map((f) => File(f.path!)).toList(),
          root: docs,
          title: title,
        );
        imported++;
      }
    } on FormatException {
      if (context.mounted) {
        showMessage(
          context,
          s.t(
            'الملف غير قابل للقراءة كعمل مانجا.',
            'That file could not be read as a manga title.',
          ),
        );
      }
      return;
    } catch (e) {
      if (context.mounted) showMessage(context, sourceErrorMessage(s, e));
      return;
    }
    if (!context.mounted) return;
    showMessage(
      context,
      s.t('تم استيراد $imported عملًا', 'Imported $imported title(s)'),
    );
    if (last != null) {
      final stored = scope.controller.upsertManga(last);
      scope.controller.setInLibrary(stored, true);
      if (context.mounted) openManga(context, stored);
    }
  }

  Future<String?> _promptTitle(BuildContext context, S s) async {
    final textController = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.t('اسم العمل', 'Title')),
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

// ---------------------------------------------------------------------------
// Extensions tab
// ---------------------------------------------------------------------------

class _ExtensionsTab extends StatefulWidget {
  const _ExtensionsTab();

  @override
  State<_ExtensionsTab> createState() => _ExtensionsTabState();
}

class _ExtensionsTabState extends State<_ExtensionsTab> {
  final Map<String, RepoIndex> _indexes = {};
  final Map<String, Object> _indexErrors = {};
  final Set<String> _loadingRepos = {};
  final Set<String> _installing = {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  AppScope get _scope => AppScope.of(context);

  Future<void> _loadAll() async {
    for (final repo in _scope.controller.extensionRepos) {
      unawaited(_loadRepo(repo.url));
    }
  }

  Future<void> _loadRepo(String url) async {
    if (_loadingRepos.contains(url)) return;
    setState(() {
      _loadingRepos.add(url);
      _indexErrors.remove(url);
    });
    try {
      final index = await fetchRepoIndex(url);
      if (!mounted) return;
      setState(() {
        _indexes[url] = index;
        _loadingRepos.remove(url);
      });
      // Remember the repo's display name.
      final controller = _scope.controller;
      for (final repo in controller.extensionRepos) {
        if (repo.url == url && index.name.isNotEmpty) repo.name = index.name;
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _indexErrors[url] = e;
        _loadingRepos.remove(url);
      });
    }
  }

  Future<void> _install(RepoExtension ext, S s) async {
    if (_installing.contains(ext.pkgName)) return;
    setState(() => _installing.add(ext.pkgName));
    try {
      final installed = await _scope.bridge.installFromRepo(ext);
      _scope.controller.upsertInstalledExtension(installed);
      for (final source in sourcesOfExtension(_scope.bridge, installed)) {
        _scope.controller.sources[source.id] = source;
        try {
          await _scope.bridge.enforceSafeContentRating(source.numericId);
        } catch (_) {
          // Non-configurable source; nothing to enforce.
        }
      }
      _scope.controller.touch();
      if (mounted) {
        showMessage(
          context,
          s.t('تم تثبيت ${ext.name}', 'Installed ${ext.name}'),
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, sourceErrorMessage(s, e));
    } finally {
      if (mounted) setState(() => _installing.remove(ext.pkgName));
    }
  }

  Future<void> _uninstall(InstalledExtension ext, S s) async {
    if (ext.bundled) {
      // Bundled: record removal so seeding/update never resurrects it;
      // restorable from Browse > Hidden > Removed.
      _scope.controller.updateSettings((st) {
        if (!st.removedBundledPkgs.contains(ext.pkgName)) {
          st.removedBundledPkgs = [...st.removedBundledPkgs, ext.pkgName];
        }
      });
    }
    try {
      await _scope.bridge.uninstallExtension(ext.pkgName);
    } catch (_) {
      // Still drop it locally; the file may already be gone.
    }
    _scope.controller.removeInstalledExtension(ext.pkgName);
    _scope.controller.sources.removeWhere(
      (id, source) =>
          source is ExtensionSource && source.pkgName == ext.pkgName,
    );
    _scope.controller.touch();
    if (mounted) {
      showMessage(context, s.t('تمت إزالة ${ext.name}', 'Removed ${ext.name}'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final s = scope.strings(context);
    final controller = scope.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final installedByPkg = {
          for (final e in controller.installedExtensions) e.pkgName: e,
        };
        final items = <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: GlassSurface(
              radius: 999,
              qualityCap: 'standard',
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: _capsuleSearch(
                  context,
                  s.t('ابحث في الإضافات...', 'Search extensions...'),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            child: Text(
              s.t(
                'تظهر الإضافات العربية والإنجليزية فقط؛ الإباحية والمعطوبة محذوفة.',
                'Only Arabic/English extensions show; adult and broken ones are removed.',
              ),
              style: TextStyle(
                fontSize: 12.5,
                color: context.soft.textSecondary,
              ),
            ),
          ),
          if (controller.installedExtensions
              .where(
                (e) =>
                    !controller.sourceHealth.brokenPkgs.contains(e.pkgName) &&
                    !looksAdultOnly(e.name) &&
                    !controller.isHiddenKey(extensionHideKey(e.pkgName)),
              )
              .isNotEmpty) ...[
            _section(context, s.t('المثبتة', 'Installed')),
            for (final ext in controller.installedExtensions.where(
              (e) =>
                  !controller.sourceHealth.brokenPkgs.contains(e.pkgName) &&
                  !looksAdultOnly(e.name) &&
                  !controller.isHiddenKey(extensionHideKey(e.pkgName)),
            ))
              _installedTile(scope, s, ext),
          ],
          _section(
            context,
            s.t('مستودعات الإضافات', 'Extension repositories'),
            trailing: _glassBtn(
              context,
              PacIconName.plus,
              tooltip: s.add,
              size: 18,
              pad: 8,
              onTap: () => _addRepo(scope, s),
            ),
          ),
          if (controller.extensionRepos.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SoftCard(
                child: Text(
                  s.t(
                    'لا مستودعات بعد. أضف رابط مستودع إضافات (index.pb) لتثبيت المصادر.',
                    'No repositories yet. Add an extension repository (index.pb) to install sources.',
                  ),
                  style: const TextStyle(height: 1.5),
                ),
              ),
            ),
          for (final repo in controller.extensionRepos)
            ..._repoSection(scope, s, repo, installedByPkg),
        ];
        return ListView.builder(
          padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
          itemCount: items.length,
          itemBuilder: (context, i) => items[i],
        );
      },
    );
  }

  Widget _installedTile(AppScope scope, S s, InstalledExtension ext) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: SoftCard(
        radius: 22,
        depth: 2.5,
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            SoftSurface(
              style: SoftStyle.inset,
              radius: 16,
              padding: const EdgeInsets.all(11),
              child: PacIcon(
                PacIconName.layers,
                size: 22,
                color: context.soft.accentInk,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ext.name,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '${ext.versionName} • ${ext.sources.length} ${s.sources}'
                    '${ext.bundled ? ' • ${s.t('مدمجة', 'Bundled')}' : ''}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            _glassBtn(
              context,
              PacIconName.eyeOff,
              tooltip: s.hide,
              size: 18,
              pad: 9,
              onTap: () =>
                  scope.controller.hideKey(extensionHideKey(ext.pkgName)),
            ),
            TextButton(
              onPressed: () => _uninstall(ext, s),
              child: Text(s.t('إزالة', 'Uninstall')),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _repoSection(
    AppScope scope,
    S s,
    ExtensionRepo repo,
    Map<String, InstalledExtension> installedByPkg,
  ) {
    final index = _indexes[repo.url];
    final error = _indexErrors[repo.url];
    final loading = _loadingRepos.contains(repo.url);
    final q = _query.trim().toLowerCase();
    final controller = scope.controller;
    var extensions = filterRepoExtensions(
      index?.extensions ?? const <RepoExtension>[],
      controller.sourceHealth,
    );
    // Blocked-here and user-hidden extensions live in the Hidden tab.
    extensions = extensions
        .where(
          (e) =>
              !controller.isHiddenKey(extensionHideKey(e.pkgName)) &&
              (!extensionBlockedHere(e, controller.sourceHealth) ||
                  controller.settings.restoredBlockedPkgs.contains(e.pkgName)),
        )
        .toList();
    if (q.isNotEmpty) {
      extensions = extensions
          .where((e) => e.name.toLowerCase().contains(q))
          .toList();
    }
    extensions = [...extensions]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 8, 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    repo.name.isNotEmpty
                        ? repo.name
                        : (index?.name.isNotEmpty == true
                              ? index!.name
                              : s.t('مستودع', 'Repository')),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    repo.url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (scope.controller.isDefaultRepo(repo.url))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: PacIcon(
                  PacIconName.bookmark,
                  size: 18,
                  color: context.soft.accentInk,
                  filled: true,
                ),
              ),
            _glassBtn(
              context,
              PacIconName.refresh,
              tooltip: s.retry,
              size: 18,
              pad: 9,
              onTap: () => unawaited(_loadRepo(repo.url)),
            ),
            if (!scope.controller.isDefaultRepo(repo.url))
              _glassBtn(
                context,
                PacIconName.trash,
                tooltip: s.delete,
                size: 18,
                pad: 9,
                onTap: () {
                  scope.controller.removeExtensionRepo(repo.url);
                  setState(() {
                    _indexes.remove(repo.url);
                    _indexErrors.remove(repo.url);
                  });
                },
              ),
          ],
        ),
      ),
      if (loading)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (error != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ErrorState(
            s: s,
            message: sourceErrorMessage(s, error),
            detail: sourceErrorDetail(error),
            onRetry: () => unawaited(_loadRepo(repo.url)),
          ),
        )
      else if (extensions.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Text(
            s.noResults,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        )
      else
        for (final ext in extensions)
          _repoExtensionTile(s, ext, installedByPkg[ext.pkgName]),
    ];
  }

  Widget _repoExtensionTile(
    S s,
    RepoExtension ext,
    InstalledExtension? installed,
  ) {
    final installing = _installing.contains(ext.pkgName);
    final updateAvailable =
        installed != null && installed.versionName != ext.versionName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: SoftCard(
        radius: 22,
        depth: 2.5,
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ext.iconUrl.isEmpty
                  ? SoftSurface(
                      style: SoftStyle.inset,
                      radius: 14,
                      padding: const EdgeInsets.all(10),
                      child: PacIcon(
                        PacIconName.layers,
                        size: 22,
                        color: context.soft.accentInk,
                      ),
                    )
                  : Image.network(
                      ext.iconUrl,
                      width: 44,
                      height: 44,
                      errorBuilder: (_, _, _) => SoftSurface(
                        style: SoftStyle.inset,
                        radius: 14,
                        padding: const EdgeInsets.all(10),
                        child: PacIcon(
                          PacIconName.layers,
                          size: 22,
                          color: context.soft.accentInk,
                        ),
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ext.name,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final lang in ext.sources.map((e) => e.lang).toSet())
                        _langCapsule(context, lang),
                      Text(
                        ext.versionName,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (installing)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            else if (installed != null && !updateAvailable)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: context.soft.inset.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PacIcon(
                      PacIconName.check,
                      size: 15,
                      color: context.soft.accentInk,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      s.t('مثبتة', 'Installed'),
                      style: TextStyle(
                        color: context.soft.accentInk,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              )
            else
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 42),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                ),
                onPressed: () => _install(ext, s),
                child: Text(
                  updateAvailable
                      ? s.t('تحديث', 'Update')
                      : s.t('تثبيت', 'Install'),
                ),
              ),
            const SizedBox(width: 6),
            _glassBtn(
              context,
              PacIconName.eyeOff,
              tooltip: s.hide,
              size: 18,
              pad: 9,
              onTap: () =>
                  _scope.controller.hideKey(extensionHideKey(ext.pkgName)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addRepo(AppScope scope, S s) async {
    final textController = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.t('إضافة مستودع', 'Add repository')),
        content: TextField(
          controller: textController,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://.../index.pb'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, textController.text),
            child: Text(s.add),
          ),
        ],
      ),
    );
    textController.dispose();
    if (url == null || url.trim().isEmpty) return;
    final normalized = normalizeRepoUrl(url);
    if (scope.controller.addExtensionRepo(normalized)) {
      unawaited(_loadRepo(normalized));
    } else if (mounted) {
      showMessage(
        context,
        s.t('المستودع موجود أصلًا', 'Repository already added'),
      );
    }
  }
}

// ---------------------------------------------------------------------------
// Source browse (popular / latest / search within one source)
// ---------------------------------------------------------------------------

class SourceBrowseScreen extends StatefulWidget {
  const SourceBrowseScreen({super.key, required this.sourceId});

  final String sourceId;

  @override
  State<SourceBrowseScreen> createState() => _SourceBrowseScreenState();
}

enum _BrowseMode { popular, latest, search }

class _SourceBrowseScreenState extends State<SourceBrowseScreen> {
  _BrowseMode _mode = _BrowseMode.popular;
  String _query = '';
  final List<MangaItem> _items = [];
  int _page = 0;
  bool _hasNext = true;
  bool _loading = false;
  Object? _error;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 600) {
        _loadMore();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _reset());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  MangaSource? get _source =>
      AppScope.of(context).controller.sources[widget.sourceId];

  Future<void> _reset() async {
    setState(() {
      _items.clear();
      _page = 0;
      _hasNext = true;
      _error = null;
    });
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasNext) return;
    final source = _source;
    if (source == null) return;
    setState(() => _loading = true);
    try {
      final nextPage = _page + 1;
      final result = switch (_mode) {
        _BrowseMode.popular => await source.popular(nextPage),
        _BrowseMode.latest => await source.latest(nextPage),
        _BrowseMode.search => await source.search(_query, nextPage),
      };
      if (!mounted) return;
      setState(() {
        _page = nextPage;
        _hasNext = result.hasNextPage && result.manga.isNotEmpty;
        _items.addAll(result.manga);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final source = _source;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          source?.name ?? widget.sourceId,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: TextField(
              onSubmitted: (v) {
                _query = v.trim();
                _mode = _BrowseMode.search;
                _reset();
              },
              decoration: _capsuleSearch(context, s.searchHint),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _modeChip(
                  s.popular,
                  PacIconName.flame,
                  _mode != _BrowseMode.latest,
                  () {
                    _mode = _BrowseMode.popular;
                    _reset();
                  },
                ),
                if (source?.supportsLatest ?? true) ...[
                  const SizedBox(width: 8),
                  _modeChip(
                    s.latest,
                    PacIconName.clock,
                    _mode == _BrowseMode.latest,
                    () {
                      _mode = _BrowseMode.latest;
                      _reset();
                    },
                  ),
                ],
                if (source != null) ...[
                  const Spacer(),
                  _langCapsule(context, source.lang),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: _body(scope, s)),
        ],
      ),
    );
  }

  Widget _modeChip(
    String label,
    PacIconName icon,
    bool selected,
    VoidCallback onTap,
  ) {
    final t = context.soft;
    final fg = selected ? t.onAccent : t.textPrimary;
    return PressScale(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? t.accent : t.base,
          borderRadius: BorderRadius.circular(999),
          boxShadow: selected ? const [] : t.raised(2.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PacIcon(icon, size: 17, color: fg, filled: selected),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(AppScope scope, S s) {
    if (_items.isEmpty && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty && _error != null) {
      return ErrorState(
        s: s,
        message: sourceErrorMessage(s, _error!),
        detail: sourceErrorDetail(_error!),
        onRetry: _reset,
      );
    }
    if (_items.isEmpty) {
      return EmptyState(icon: Icons.search_off_rounded, message: s.noResults);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final settingCols = scope.controller.settings.libraryColumns;
        final columns = settingCols >= 2 && settingCols <= 5
            ? settingCols
            : (constraints.maxWidth / 128).floor().clamp(3, 6);
        return GridView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 14,
            crossAxisSpacing: 12,
            childAspectRatio: 0.52,
          ),
          itemCount: _items.length + (_loading ? columns : 0),
          itemBuilder: (context, index) {
            if (index >= _items.length) {
              return const Center(child: CircularProgressIndicator());
            }
            final manga = _items[index];
            final stored = scope.controller.mangaById[manga.id];
            final chapters = stored == null
                ? const <ChapterItem>[]
                : scope.controller.chaptersFor(stored.id);
            return MangaCard(
              manga: stored ?? manga,
              unread:
                  stored == null || !scope.controller.settings.showUnreadBadge
                  ? 0
                  : scope.controller.unreadCount(stored.id),
              downloaded:
                  stored == null || !scope.controller.settings.showDownloadBadge
                  ? 0
                  : scope.controller.downloadedCount(stored.id),
              progress:
                  scope.controller.settings.showProgressBar &&
                      chapters.isNotEmpty
                  ? chapters.where((c) => c.read).length / chapters.length
                  : null,
            );
          },
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Global search across all installed sources
// ---------------------------------------------------------------------------

class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({super.key});

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  final Map<String, List<MangaItem>> _results = {};
  final Map<String, Object> _errors = {};
  bool _searching = false;
  String _query = '';

  Future<void> _search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final scope = AppScope.of(context);
    setState(() {
      _query = q;
      _searching = true;
      _results.clear();
      _errors.clear();
    });
    final sources = scope.controller.visibleSources;
    await Future.wait([
      for (final source in sources)
        () async {
          try {
            final page = await source.search(q, 1);
            if (!mounted) return;
            setState(() => _results[source.id] = page.manga);
          } catch (e) {
            if (!mounted) return;
            setState(() => _errors[source.id] = e);
          }
        }(),
    ]);
    if (mounted) setState(() => _searching = false);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final sources = scope.controller.visibleSources;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          s.globalSearch,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            child: TextField(
              autofocus: true,
              onSubmitted: _search,
              decoration: _capsuleSearch(context, s.searchHint),
            ),
          ),
          if (_searching) const LinearProgressIndicator(),
          Expanded(
            child: _query.isEmpty
                ? EmptyState(
                    icon: Icons.search_rounded,
                    message: s.t(
                      'ابحث في كل المصادر المثبتة دفعة واحدة',
                      'Search every installed source at once',
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 40),
                    children: [
                      for (final source in sources) ...[
                        _section(
                          context,
                          source.name,
                          count: (_results[source.id] ?? const []).isEmpty
                              ? null
                              : _results[source.id]!.length,
                        ),
                        if (_errors.containsKey(source.id))
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              sourceErrorMessage(s, _errors[source.id]!),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          )
                        else if ((_results[source.id] ?? const []).isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              _searching ? s.loading : s.noResults,
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          SizedBox(
                            height: 210,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              itemCount: _results[source.id]!.length,
                              itemBuilder: (context, index) => SizedBox(
                                width: 118,
                                child: Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    end: 12,
                                  ),
                                  child: MangaCard(
                                    manga: _results[source.id]![index],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Hidden tab: user-hidden sources/extensions + blocked-here extensions
// ---------------------------------------------------------------------------

class _HiddenTab extends StatelessWidget {
  const _HiddenTab();

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final controller = scope.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final hiddenKeys = controller.settings.hiddenSourceKeys;
        final hiddenSources = controller.sources.values
            .where((src) => hiddenKeys.contains(sourceHideKey(src.id)))
            .toList();
        final hiddenExtKeys = hiddenKeys
            .where((k) => k.startsWith('ext:'))
            .toList();
        final blocked = controller.sourceHealth.blockedNames.entries
            .where(
              (e) =>
                  !controller.settings.restoredBlockedPkgs.contains(e.key) &&
                  !hiddenKeys.contains(extensionHideKey(e.key)),
            )
            .toList();
        if (hiddenSources.isEmpty &&
            hiddenExtKeys.isEmpty &&
            blocked.isEmpty &&
            controller.settings.removedBundledPkgs.isEmpty) {
          return EmptyState(
            icon: Icons.visibility_rounded,
            message: s.t(
              'لا شيء مخفي. أخفِ أي مصدر لا تريده وسيظهر هنا لاسترجاعه.',
              'Nothing hidden. Hide any source you do not want and it will appear here for restore.',
            ),
          );
        }
        Widget tile({
          required String title,
          required String subtitle,
          required VoidCallback onRestore,
        }) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: SoftCard(
              radius: 22,
              depth: 2.5,
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              child: Row(
                children: [
                  SoftSurface(
                    style: SoftStyle.inset,
                    radius: 16,
                    padding: const EdgeInsets.all(11),
                    child: PacIcon(
                      PacIconName.eyeOff,
                      size: 22,
                      color: context.soft.accentInk,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.start,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.soft.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                    ),
                    onPressed: onRestore,
                    child: Text(s.restore),
                  ),
                ],
              ),
            ),
          );
        }

        final items = <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    s.t(
                      'المخفية لا تظهر في التصفح ولا البحث.',
                      'Hidden items stay out of Browse and search.',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: context.soft.textSecondary,
                    ),
                  ),
                ),
                if (hiddenKeys.isNotEmpty)
                  TextButton(
                    onPressed: controller.restoreAllHidden,
                    child: Text(s.restoreAll),
                  ),
              ],
            ),
          ),
          if (hiddenSources.isNotEmpty) ...[
            _section(context, s.sources, count: hiddenSources.length),
            for (final src in hiddenSources)
              tile(
                title: src.name,
                subtitle: src.lang.toUpperCase(),
                onRestore: () => controller.restoreKey(sourceHideKey(src.id)),
              ),
          ],
          if (hiddenExtKeys.isNotEmpty) ...[
            _section(context, s.extensions, count: hiddenExtKeys.length),
            for (final key in hiddenExtKeys)
              tile(
                title:
                    controller.installedExtensions
                        .where((e) => extensionHideKey(e.pkgName) == key)
                        .map((e) => e.name)
                        .firstOrNull ??
                    key.substring(4),
                subtitle: key.substring(4),
                onRestore: () => controller.restoreKey(key),
              ),
          ],
          if (controller.settings.removedBundledPkgs.isNotEmpty) ...[
            _section(
              context,
              s.t('مدمجة أزلتها', 'Removed bundled'),
              count: controller.settings.removedBundledPkgs.length,
            ),
            for (final pkg in controller.settings.removedBundledPkgs)
              tile(
                title: controller.bundledNames[pkg] ?? pkg,
                subtitle: pkg,
                onRestore: () async {
                  controller.updateSettings((st) {
                    st.removedBundledPkgs = st.removedBundledPkgs
                        .where((p) => p != pkg)
                        .toList();
                  });
                  final entry = controller.bundledManifest
                      .where((b) => b.pkg == pkg)
                      .firstOrNull;
                  if (entry != null) {
                    final docs = await getApplicationDocumentsDirectory();
                    await seedBundledExtensions(
                      controller: controller,
                      bridge: scope.bridge,
                      manifest: [entry],
                      docsDir: docs,
                    );
                    controller.touch();
                  }
                },
              ),
          ],
          if (blocked.isNotEmpty) ...[
            _section(
              context,
              s.t('محجوبة في الفحص', 'Blocked during health check'),
              count: blocked.length,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(
                s.t(
                  'هذه المواقع حجبت فحصنا (Cloudflare أو منطقة)؛ قد تعمل على جهازك. استرجعها لتجربتها.',
                  'These sites blocked our check (Cloudflare or region); they may work on your device. Restore to try them.',
                ),
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: context.soft.textSecondary,
                ),
              ),
            ),
            for (final entry in blocked)
              tile(
                title: entry.value,
                subtitle: entry.key,
                onRestore: () => controller.restoreBlockedPkg(entry.key),
              ),
          ],
        ];
        return ListView.builder(
          padding: EdgeInsets.only(bottom: bottomBarClearance(context)),
          itemCount: items.length,
          itemBuilder: (context, i) => items[i],
        );
      },
    );
  }
}
