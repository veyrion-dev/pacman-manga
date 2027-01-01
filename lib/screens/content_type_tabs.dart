import 'package:material_ui/material_ui.dart';

import '../core/app_scope.dart';
import '../core/icons.dart';
import '../core/theme.dart';

/// Content types partition Browse and Library (Ahmed, v1.6.0):
/// manga, audiobooks and novels never mix. Each type owns its
/// sources/search (Browse) and its saved items (Library). Novels is
/// a placeholder section until the novels release plugs in here.
enum ContentType { manga, audiobooks, novels }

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
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: SoftSurface(
        style: SoftStyle.inset,
        radius: 999,
        padding: const EdgeInsets.all(5),
        child: Row(
          children: [
            for (final (type, icon, label) in types)
              Expanded(
                child: PressScale(
                  onTap: () => onChanged(type),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 240),
                    curve: const Cubic(0.34, 1.4, 0.64, 1),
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
                          PacIcon(
                            icon,
                            size: 19,
                            color: selected == type
                                ? t.onAccent
                                : t.textSecondary,
                            filled: selected == type,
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
    );
  }
}

/// Novels placeholder section (Browse + Library), ar/en.
class NovelsPlaceholder extends StatelessWidget {
  const NovelsPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).strings(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SoftSurface(
              style: SoftStyle.inset,
              radius: 999,
              padding: const EdgeInsets.all(22),
              child: const PacIcon(PacIconName.layers, size: 44),
            ),
            const SizedBox(height: 20),
            Text(
              s.t('الروايات', 'Novels'),
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              s.t(
                'قادمة في الإصدار القادم — مصادر الروايات ومكتبتها ستظهر هنا في قسمها الخاص.',
                'Coming in the next release — novel sources and their library will live here in their own section.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                height: 1.7,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
