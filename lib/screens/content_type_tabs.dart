import 'package:material_ui/material_ui.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/motion.dart';
import '../core/theme.dart';

/// Content types partition Browse and Library (Ahmed, v1.6.0):
/// manga, audiobooks and novels never mix. Each type owns its
/// sources/search (Browse) and its saved items (Library).
enum ContentType { manga, audiobooks, novels, anime, cartoon }

/// Manga | Audiobooks | Novels segmented control, optionally with
/// per-type counts (Library).
class ContentTypeTabs extends StatelessWidget {
  const ContentTypeTabs({
    super.key,
    required this.selected,
    required this.onChanged,
    this.counts = const {},
  });

  final ContentType selected;
  final ValueChanged<ContentType> onChanged;
  final Map<ContentType, int> counts;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    final t = context.soft;
    final types = [
      (ContentType.manga, PacIconName.book, s.t('مانجا', 'Manga')),
      (ContentType.audiobooks, PacIconName.headphones, s.audiobooks),
      (ContentType.novels, PacIconName.layers, s.t('روايات', 'Novels')),
      (ContentType.anime, PacIconName.tv, s.t('أنمي', 'Anime')),
      (ContentType.cartoon, PacIconName.film, s.t('كرتون', 'Cartoon')),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      // Liquid glass top bar (Ahmed v1.8.0), standard quality tier
      // as a Helio G100 performance guard; bottom bar stays premium.
      child: GlassSurface(
        radius: 999,
        qualityCap: 'standard',
        padding: const EdgeInsets.all(5),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (type, icon, label) in types)
                SizedBox(
                  width: 118,
                  child: PressScale(
                    onTap: () => onChanged(type),
                    child: AnimatedContainer(
                      duration: Duration(
                        milliseconds: t.reduceMotion
                            ? 0
                            : Motion.tab.inMilliseconds,
                      ),
                      curve: Motion.spring,
                      constraints: const BoxConstraints(minHeight: 48),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      decoration: BoxDecoration(
                        color: selected == type ? t.accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedScale(
                              scale: selected == type ? 1.12 : 1,
                              duration: Motion.dur(context, Motion.tab),
                              curve: Motion.spring,
                              child: PacIcon(
                                icon,
                                size: 19,
                                color: selected == type
                                    ? t.onAccent
                                    : t.textSecondary,
                                filled: selected == type,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              counts.containsKey(type)
                                  ? '$label ${counts[type]}'
                                  : label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: selected == type
                                    ? t.onAccent
                                    : t.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
