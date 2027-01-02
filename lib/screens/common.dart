import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app_scope.dart';
import '../core/models.dart';
import '../core/motion.dart';
import '../core/source.dart';
import '../core/strings.dart';
import '../core/theme.dart';
import 'manga_details.dart';

/// Localized, recoverable message for a source failure. The main
/// message is always friendly ar/en; raw exception text is only
/// available via [sourceErrorDetail] for small secondary display.
String sourceErrorMessage(S s, Object error) {
  final kind = error is SourceException
      ? (error.kind == SourceErrorKind.unknown
            ? classifyErrorMessage(error.detail)
            : error.kind)
      : classifyErrorMessage('$error');
  return switch (kind) {
    SourceErrorKind.network => s.errorNetwork,
    SourceErrorKind.timeout => s.errorTimeout,
    SourceErrorKind.http => s.errorHttp,
    SourceErrorKind.rateLimited => s.errorRateLimited,
    SourceErrorKind.notFound => s.errorNotFound,
    _ => s.errorGeneric,
  };
}

/// Technical detail for diagnostics, shown small under the friendly
/// message (never as the main message).
String sourceErrorDetail(Object error) {
  final detail = error is SourceException ? error.detail.trim() : '$error';
  if (detail.isEmpty) return '';
  return detail.length > 220 ? '${detail.substring(0, 220)}…' : detail;
}

/// Friendly error + expandable technical detail + retry, shared by
/// novel sections/details (same pattern as LNReader).
class SourceErrorBox extends StatelessWidget {
  const SourceErrorBox({
    super.key,
    required this.error,
    this.onRetry,
    this.center = false,
  });

  final Object error;
  final VoidCallback? onRetry;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    final detail = sourceErrorDetail(error);
    return Column(
      crossAxisAlignment: center
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(
          sourceErrorMessage(s, error),
          textAlign: center ? TextAlign.center : TextAlign.start,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        if (detail.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(s.t('تفاصيل الخطأ', 'Error details')),
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SelectableText(detail),
              ),
            ],
          ),
        if (onRetry != null)
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(s.retry),
          ),
      ],
    );
  }
}

String statusLabel(S s, MangaStatus status) => switch (status) {
  MangaStatus.ongoing => s.ongoing,
  MangaStatus.completed => s.completed,
  MangaStatus.hiatus => s.hiatus,
  MangaStatus.cancelled => s.cancelled,
  MangaStatus.unknown => s.unknown,
};

/// Settings for card/grid rendering, or defaults when pumped without
/// an AppScope (widget tests, previews). Hide-covers/data-saver are
/// also mirrored into CoverImage globals by main.dart; passing them
/// explicitly here keeps cards correct even before that runs.
AppSettings settingsOf(BuildContext context) =>
    context
        .dependOnInheritedWidgetOfExactType<AppScope>()
        ?.controller
        .settings ??
    AppSettings();

/// Capsule reading-progress bar shown under a manga title.
class MangaProgressBar extends StatelessWidget {
  const MangaProgressBar({super.key, required this.progress});

  /// 0..1 read fraction.
  final double progress;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: LinearProgressIndicator(
        value: progress.clamp(0.0, 1.0),
        minHeight: 5,
        borderRadius: BorderRadius.circular(999),
        backgroundColor: t.inset,
        color: t.accentInk,
      ),
    );
  }
}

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
    this.progress,
  });

  final MangaItem manga;
  final int unread;
  final int downloaded;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Read fraction 0..1 when known (library passes read/total);
  /// null hides the progress bar regardless of settings.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = settingsOf(context);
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
                HeroCover(
                  tag: manga.id,
                  child: CoverImage(
                    manga: manga,
                    radius: 22,
                    hideCover: settings.hideCovers,
                    dataSaver: settings.dataSaver,
                  ),
                ),
                if (selected)
                  Container(
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(22),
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
                      if (settings.showUnreadBadge) CountBadge(count: unread),
                      if (settings.showDownloadBadge && downloaded > 0) ...[
                        if (settings.showUnreadBadge && unread > 0)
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
          if (settings.showProgressBar && progress != null)
            MangaProgressBar(progress: progress!),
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
    this.progress,
  });

  final MangaItem manga;
  final String subtitle;
  final int unread;
  final int downloaded;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  /// Read fraction 0..1 when known; null hides the progress bar.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = settingsOf(context);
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
          borderRadius: BorderRadius.circular(24),
          boxShadow: softShadow(context, 4),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: 74,
              child: CoverImage(
                manga: manga,
                radius: 16,
                hideCover: settings.hideCovers,
                dataSaver: settings.dataSaver,
              ),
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
                  if (settings.showProgressBar && progress != null)
                    MangaProgressBar(progress: progress!),
                ],
              ),
            ),
            if (settings.showUnreadBadge) CountBadge(count: unread),
            if (settings.showDownloadBadge && downloaded > 0) ...[
              if (settings.showUnreadBadge && unread > 0)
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

/// Responsive manga grid. Column count: explicit [columns] wins,
/// else `settings.libraryColumns` (2–5), else auto — 3 on phones,
/// more on wide screens.
class MangaGrid extends StatelessWidget {
  const MangaGrid({
    super.key,
    required this.children,
    this.padding,
    this.columns,
  });

  final List<Widget> children;
  final EdgeInsets? padding;
  final int? columns;

  @override
  Widget build(BuildContext context) {
    final settingColumns = settingsOf(context).libraryColumns;
    return LayoutBuilder(
      builder: (context, constraints) {
        final auto = (constraints.maxWidth / 128).floor().clamp(3, 6);
        final columns =
            (this.columns ??
                    (settingColumns == 0 ? auto : settingColumns.clamp(2, 5)))
                .clamp(1, 6);
        return GridView.count(
          crossAxisCount: columns,
          padding:
              padding ??
              EdgeInsets.fromLTRB(16, 8, 16, bottomBarClearance(context)),
          mainAxisSpacing: 14,
          crossAxisSpacing: 12,
          childAspectRatio: 0.52,
          children: children,
        );
      },
    );
  }
}

/// Work title in details: long-press copies it to the clipboard
/// with a localized toast (Ahmed v2.2.2).
class CopyableTitle extends StatelessWidget {
  const CopyableTitle({
    super.key,
    required this.title,
    required this.copiedMessage,
    this.style,
  });

  final String title;
  final String copiedMessage;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () async {
        await Clipboard.setData(ClipboardData(text: title));
        if (!context.mounted) return;
        showMessage(context, copiedMessage);
      },
      child: Text(title, textAlign: TextAlign.center, style: style),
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
        margin: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          96 + MediaQuery.viewPaddingOf(context).bottom,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
    );
}

/// Direction of a paragraph from its first strong character:
/// Arabic block -> RTL, Latin -> LTR (mixed ar/en descriptions
/// garbled when forced into one direction, Ahmed v1.6.0 device proof).
TextDirection paragraphDirection(String text) {
  for (final rune in text.runes) {
    if (rune >= 0x0600 && rune <= 0x06FF) return TextDirection.rtl;
    if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A)) {
      return TextDirection.ltr;
    }
  }
  return TextDirection.rtl;
}

/// Renders mixed Arabic/English description text paragraph by
/// paragraph, each with its own directionality.
class BidiParagraphs extends StatelessWidget {
  const BidiParagraphs({super.key, required this.text, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final paragraphs = text
        .split(RegExp(r'\n\s*\n'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final paragraph in paragraphs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Directionality(
              textDirection: paragraphDirection(paragraph),
              child: Text(
                paragraph,
                textAlign: TextAlign.start,
                style: style ?? const TextStyle(height: 1.7),
              ),
            ),
          ),
      ],
    );
  }
}
