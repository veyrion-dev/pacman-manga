import 'package:material_ui/material_ui.dart';

import '../core/app_scope.dart';
import '../core/models.dart';
import '../core/source.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import 'manga_details.dart';

/// Localized, recoverable message for a source failure. Raw exceptions
/// never reach the screen.
String sourceErrorMessage(S s, Object error) {
  if (error is SourceException) {
    final base = switch (error.kind) {
      SourceErrorKind.network => s.errorNetwork,
      SourceErrorKind.rateLimited => s.errorRateLimited,
      SourceErrorKind.notFound => s.errorNotFound,
      _ => s.errorGeneric,
    };
    // Technical detail is shown small under the localized message so a
    // failure is diagnosable (v1.0.0 hid the real cause behind the
    // generic message and every install looked identical).
    final detail = error.detail.trim();
    if (detail.isEmpty) return base;
    final short = detail.length > 220 ? '${detail.substring(0, 220)}…' : detail;
    return '$base\n($short)';
  }
  return '${s.errorGeneric}\n($error)';
}

String statusLabel(S s, MangaStatus status) => switch (status) {
  MangaStatus.ongoing => s.ongoing,
  MangaStatus.completed => s.completed,
  MangaStatus.hiatus => s.hiatus,
  MangaStatus.cancelled => s.cancelled,
  MangaStatus.unknown => s.unknown,
};

Future<void> openManga(BuildContext context, MangaItem manga) {
  final scope = AppScope.of(context);
  final stored = scope.controller.upsertManga(manga);
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MangaDetailsScreen(mangaId: stored.id),
    ),
  );
}

/// Cover + title card used by library and browse grids.
class MangaCard extends StatelessWidget {
  const MangaCard({
    super.key,
    required this.manga,
    this.unread = 0,
    this.downloaded = 0,
    this.selected = false,
    this.onTap,
    this.onLongPress,
  });

  final MangaItem manga;
  final int unread;
  final int downloaded;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressScale(
      onTap: onTap ?? () => openManga(context, manga),
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                CoverImage(manga: manga),
                if (selected)
                  Container(
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: scheme.primary, width: 2.5),
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.topEnd,
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: CircleAvatar(
                          radius: 13,
                          backgroundColor: scheme.primary,
                          child: Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: scheme.onPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                PositionedDirectional(
                  top: 6,
                  start: 6,
                  child: Row(
                    children: [
                      CountBadge(count: unread),
                      if (downloaded > 0) ...[
                        const SizedBox(width: 4),
                        CountBadge(
                          count: downloaded,
                          icon: Icons.download_done_rounded,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          Text(
            manga.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}

class MangaListTile extends StatelessWidget {
  const MangaListTile({
    super.key,
    required this.manga,
    this.subtitle = '',
    this.unread = 0,
    this.downloaded = 0,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.trailing,
  });

  final MangaItem manga;
  final String subtitle;
  final int unread;
  final int downloaded;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressScale(
      onTap: onTap ?? () => openManga(context, manga),
      onLongPress: onLongPress,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 5, 16, 5),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.14)
              : cardColor(context),
          borderRadius: BorderRadius.circular(20),
          boxShadow: softShadow(context, 4),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: 74,
              child: CoverImage(manga: manga, radius: 12),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    manga.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            CountBadge(count: unread),
            if (downloaded > 0) ...[
              const SizedBox(width: 4),
              CountBadge(count: downloaded, icon: Icons.download_done_rounded),
            ],
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// Responsive manga grid (3 columns on phones, more on wide screens).
class MangaGrid extends StatelessWidget {
  const MangaGrid({super.key, required this.children, this.padding});

  final List<Widget> children;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 128).floor().clamp(3, 6);
        return GridView.count(
          crossAxisCount: columns,
          padding: padding ?? const EdgeInsets.fromLTRB(16, 8, 16, 120),
          mainAxisSpacing: 14,
          crossAxisSpacing: 12,
          childAspectRatio: 0.52,
          children: children,
        );
      },
    );
  }
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 96),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
}
