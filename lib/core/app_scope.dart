import 'package:material_ui/material_ui.dart';

import '../services/downloads.dart';
import '../services/extension_bridge.dart';
import 'store.dart';
import 'strings.dart';

/// App-wide dependencies available to every screen.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.controller,
    required this.downloads,
    required this.bridge,
    required super.child,
  });

  final AppController controller;
  final DownloadManager downloads;
  final ExtensionBridge bridge;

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
      bridge != oldWidget.bridge;
}
