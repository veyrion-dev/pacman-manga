import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalCupertinoLocalizations, GlobalMaterialLocalizations;
import 'package:audio_service/audio_service.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'core/app_scope.dart';
import 'core/source.dart';
import 'core/source_filter.dart';
import 'core/store.dart';
import 'core/strings.dart';
import 'core/motion.dart';
import 'core/theme.dart';
import 'screens/audiobooks.dart';
import 'screens/browse.dart';
import 'screens/library.dart';
import 'screens/more_settings.dart';
import 'screens/updates_history.dart';
import 'services/app_update.dart';
import 'services/audio_player.dart';
import 'services/bundled_extensions.dart';
import 'services/downloads.dart';
import 'services/extension_bridge.dart';
import 'services/local_source.dart';
import 'services/mangadex.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LiquidGlassWidgets.initialize();
  final docs = await getApplicationDocumentsDirectory();
  final store = await LocalStore.appDefault();
  final sources = <String, MangaSource>{
    'mangadex': MangaDexSource(),
    'local': LocalSource(root: docs),
  };
  final controller = AppController(store: store, sources: sources);
  await controller.load();
  // Dated source-health verdicts: broken sources are removed, blocked-here
  // sources start hidden and can be restored from Browse > Hidden.
  try {
    controller.sourceHealth = SourceHealth.parse(
      await rootBundle.loadString('assets/source_blocklist.json'),
    );
  } catch (_) {
    controller.sourceHealth = SourceHealth.empty;
  }
  // Default Keiyoushi repository ships with the app, pinned (Ahmed's
  // order): reseeded whenever missing; other repos can still be added.
  if (controller.loadError == null) {
    controller.ensureDefaultRepo();
    controller.ensureJoinedDate();
  }
  // Reload installed extensions into the Kotlin host so their
  // sources are available immediately. Failures (non-Android, missing
  // file) leave the built-in sources working.
  final bridge = ExtensionBridge();
  // Bundled sources ship inside the app (Ahmed's order): seed records
  // and register sources immediately, offline; APKs extract+load
  // lazily on first use so startup stays fast.
  if (controller.loadError == null) {
    try {
      final manifest = parseBundledManifest(
        await rootBundle.loadString('assets/bundled_extensions.json'),
      );
      await seedBundledExtensions(
        controller: controller,
        bridge: bridge,
        manifest: manifest,
        docsDir: docs,
      );
    } catch (_) {
      // Manifest missing (dev build without fetch step): repo install
      // still works; bundled seeding retries next launch.
    }
  }
  for (final ext in controller.installedExtensions) {
    if (ext.bundled) continue; // lazy-loaded on first use
    if (controller.sourceHealth.brokenPkgs.contains(ext.pkgName) ||
        looksAdultOnly(ext.name)) {
      continue; // removed by Ahmed's source rules
    }
    try {
      final loaded = await bridge.loadExtension(ext.path, repoUrl: ext.repoUrl);
      ext.sources = loaded.sources;
      if (loaded.versionName.isNotEmpty) ext.versionName = loaded.versionName;
      for (final source in sourcesOfExtension(bridge, ext)) {
        controller.sources[source.id] = source;
        try {
          await bridge.enforceSafeContentRating(source.numericId);
        } catch (_) {
          // Non-configurable source; nothing to enforce.
        }
      }
    } catch (_) {
      // Extension file gone or host unavailable; Browse shows it as
      // installed-but-unloaded and the user can reinstall/remove it.
    }
  }
  var lastLanguages = controller.settings.sourceLanguages.join(',');
  controller.sources['mangadex'] = MangaDexSource(
    languages: controller.settings.sourceLanguages,
  );
  controller.addListener(() {
    final current = controller.settings.sourceLanguages.join(',');
    if (current != lastLanguages) {
      lastLanguages = current;
      controller.sources['mangadex'] = MangaDexSource(
        languages: controller.settings.sourceLanguages,
      );
    }
  });
  final downloads = DownloadManager(controller: controller, root: docs);
  // Background audio (v1.6.0): audio_service owns the foreground
  // service + media notification. Failure (unsupported platform)
  // falls back to a direct handler: playback still works in-app.
  NounAudioHandler? audioHandler;
  try {
    audioHandler = await AudioService.init(
      builder: () => NounAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'dev.ahmed.pacmanmanga.audio',
        androidNotificationChannelName: 'Audiobooks',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  } catch (_) {
    audioHandler = null;
  }
  final audio = AudioPlayerController(handler: audioHandler);
  audio.onProgress = (bookId, chapterIndex, positionSeconds, finished) {
    controller.saveAudioProgress(
      bookId,
      chapterIndex: chapterIndex,
      positionSeconds: positionSeconds,
      finished: finished,
    );
  };
  runApp(
    PacManMangaApp(
      controller: controller,
      downloads: downloads,
      bridge: bridge,
      audio: audio,
    ),
  );
}

class PacManMangaApp extends StatelessWidget {
  PacManMangaApp({
    super.key,
    required this.controller,
    required this.downloads,
    required this.bridge,
    AudioPlayerController? audio,
  }) : audio = audio ?? AudioPlayerController();

  final AppController controller;
  final DownloadManager downloads;
  final ExtensionBridge bridge;
  final AudioPlayerController audio;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final settings = controller.settings;
        // Mirror cover settings into CoverImage globals so every
        // cover (details, history, …) honours them without threading
        // settings through each screen.
        CoverImage.hideCoversGlobal = settings.hideCovers;
        CoverImage.dataSaverGlobal = settings.dataSaver;
        final locale = switch (settings.language) {
          'ar' => const Locale('ar'),
          'en' => const Locale('en'),
          _ => null,
        };
        return LiquidGlassWidgets.wrap(
          brightnessResolver: Theme.maybeBrightnessOf,
          adaptiveQuality: settings.glassQuality == 'auto',
          child: MaterialApp(
            title: 'noun Manga',
            debugShowCheckedModeBanner: false,
            locale: locale,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            themeMode: switch (settings.themeMode) {
              'light' => ThemeMode.light,
              'dark' => ThemeMode.dark,
              _ => ThemeMode.system,
            },
            theme: buildTheme(
              dark: false,
              themeId: settings.themeId,
              shapeStyle: settings.shapeStyle,
              liquidGlass: settings.liquidGlass,
              glassQuality: settings.glassQuality,
              amoled: settings.amoledBlack,
              reduceMotion: settings.reduceMotion,
              haptics: settings.haptics,
            ).copyWith(pageTransitionsTheme: springPageTransitions),
            darkTheme: buildTheme(
              dark: true,
              themeId: settings.themeId,
              shapeStyle: settings.shapeStyle,
              liquidGlass: settings.liquidGlass,
              glassQuality: settings.glassQuality,
              amoled: settings.amoledBlack,
              reduceMotion: settings.reduceMotion,
              haptics: settings.haptics,
            ).copyWith(pageTransitionsTheme: springPageTransitions),
            builder: (context, child) => AppScope(
              controller: controller,
              downloads: downloads,
              bridge: bridge,
              audio: audio,
              child: child ?? const SizedBox.shrink(),
            ),
            home: controller.loadError != null
                ? RecoveryScreen(controller: controller)
                : const HomeShell(),
          ),
        );
      },
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // Opt-in launch update check: notify only, never auto-install.
    // Runs once, after the first frame; every failure is silent.
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkUpdate());
  }

  Future<void> _checkUpdate() async {
    if (!mounted) return;
    final scope = AppScope.of(context);
    if (!scope.controller.settings.checkUpdateOnLaunch) return;
    try {
      final check = await const RealUpdateActions().check();
      if (!mounted || check.plan.kind == UpdatePlanKind.upToDate) return;
      final s = AppScope.of(context).strings(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.t(
              'يتوفر تحديث جديد ${check.manifest.versionName}',
              'Update ${check.manifest.versionName} is available',
            ),
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 8),
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            96 + MediaQuery.viewPaddingOf(context).bottom,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
          action: SnackBarAction(
            label: s.t('عرض', 'View'),
            onPressed: () => setState(() => _index = 4),
          ),
        ),
      );
    } catch (_) {
      // Offline / no release yet / platform unavailable: silent.
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final s = scope.strings(context);
    final pages = [
      const LibraryScreen(),
      const UpdatesScreen(),
      const HistoryScreen(),
      const BrowseScreen(),
      const MoreScreen(),
    ];
    return Scaffold(
      extendBody: true,
      body: Stack(
        children: [
          IndexedStack(index: _index, children: pages),
          // Mini-player above the bottom glass bar (structure unchanged).
          Positioned(
            left: 0,
            right: 0,
            bottom: 92 + MediaQuery.viewPaddingOf(context).bottom,
            child: const AudioMiniPlayer(),
          ),
          if (scope.controller.settings.incognito)
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF12172B).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.visibility_off_rounded,
                        size: 15,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        s.incognito,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: GlassBottomBar(
        index: _index,
        onChanged: (i) => setState(() => _index = i),
        items: [
          (
            icon: Icons.collections_bookmark_outlined,
            activeIcon: Icons.collections_bookmark_rounded,
            label: s.library,
          ),
          (
            icon: Icons.new_releases_outlined,
            activeIcon: Icons.new_releases_rounded,
            label: s.updates,
          ),
          (
            icon: Icons.history_outlined,
            activeIcon: Icons.history_rounded,
            label: s.history,
          ),
          (
            icon: Icons.explore_outlined,
            activeIcon: Icons.explore_rounded,
            label: s.browse,
          ),
          (
            icon: Icons.more_horiz_rounded,
            activeIcon: Icons.more_horiz_rounded,
            label: s.more,
          ),
        ],
      ),
    );
  }
}

/// Shown when the local store cannot be read. The corrupt file is never
/// overwritten unless the user explicitly chooses to start fresh.
class RecoveryScreen extends StatelessWidget {
  const RecoveryScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final ar = Localizations.localeOf(context).languageCode == 'ar';
    final s = S(ar);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.warning_amber_rounded, size: 64),
              const SizedBox(height: 20),
              Text(
                s.t(
                  'تعذر قراءة بياناتك المحلية',
                  'Your local data could not be read',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                s.t(
                  'الملف المحلي تالف أو غير مفهوم. لن نمسحه أو نكتب فوقه إلا إذا اخترت البدء من جديد بنفسك. يمكنك إعادة المحاولة أولًا.',
                  'The local file is corrupt or unreadable. It will not be erased or overwritten unless you explicitly choose to start fresh. You can retry first.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(height: 1.6),
              ),
              const SizedBox(height: 28),
              FilledButton.icon(
                onPressed: () => controller.load(),
                icon: const Icon(Icons.refresh_rounded),
                label: Text(s.retry),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(s.t('البدء من جديد؟', 'Start fresh?')),
                      content: Text(
                        s.t(
                          'سيتم حذف المكتبة والسجل والإعدادات المحلية نهائيًا.',
                          'Library, history and local settings will be permanently deleted.',
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: Text(s.cancel),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: Text(s.t('ابدأ من جديد', 'Start fresh')),
                        ),
                      ],
                    ),
                  );
                  if (ok == true) await controller.startFresh();
                },
                child: Text(s.t('البدء من جديد', 'Start fresh')),
              ),
              if (Platform.isAndroid) const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}
