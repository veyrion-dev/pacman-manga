import 'package:material_ui/material_ui.dart';

import '../services/audio_player.dart';
import '../services/downloads.dart';
import '../services/extension_bridge.dart';
import 'store.dart';
import 'strings.dart';

/// App-wide dependencies available to every screen.
class AppScope extends InheritedWidget {
  AppScope({
    super.key,
    required this.controller,
    required this.downloads,
    required this.bridge,
    AudioPlayerController? audio,
    required super.child,
  }) : audio = audio ?? AudioPlayerController();

  final AppController controller;
  final DownloadManager downloads;
  final ExtensionBridge bridge;

  /// Audiobook player (background playback via audio_service).
  final AudioPlayerController audio;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope not found');
    return scope!;
  }

  S strings(BuildContext context) =>
      S(Localizations.localeOf(context).languageCode == 'ar');

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      controller != oldWidget.controller ||
      downloads != oldWidget.downloads ||
      bridge != oldWidget.bridge ||
      audio != oldWidget.audio;
}
