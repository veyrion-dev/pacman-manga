import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/models.dart';
import 'package:pacman_manga/screens/more_settings.dart';
import 'package:pacman_manga/screens/reader.dart';

HistoryEntry _entry(String chapterId, DateTime at) => HistoryEntry(
  mangaId: 'm',
  chapterId: chapterId,
  readAt: at.millisecondsSinceEpoch,
);

void main() {
  group('reader page fit', () {
    test('maps every fit setting to its BoxFit', () {
      expect(readerPageFitBoxFit('screen'), BoxFit.contain);
      expect(readerPageFitBoxFit('width'), BoxFit.fitWidth);
      expect(readerPageFitBoxFit('height'), BoxFit.fitHeight);
      expect(readerPageFitBoxFit('original'), BoxFit.none);
      expect(readerPageFitBoxFit('bogus'), BoxFit.contain);
    });
  });

  group('volume keys', () {
    test('down is forward, up is back, invert swaps', () {
      expect(volumeKeyGoesForward('down', false), isTrue);
      expect(volumeKeyGoesForward('up', false), isFalse);
      expect(volumeKeyGoesForward('down', true), isFalse);
      expect(volumeKeyGoesForward('up', true), isTrue);
    });
  });

  group('per-manga direction', () {
    test('override wins, otherwise the global mode', () {
      final settings = AppSettings(
        readerMode: ReaderMode.pagerRtl,
        perMangaDirection: {'manga-1': 'webtoon', 'manga-2': 'bogus'},
      );
      expect(readerModeFor(settings, 'manga-1'), ReaderMode.webtoon);
      expect(readerModeFor(settings, 'manga-2'), ReaderMode.pagerRtl);
      expect(readerModeFor(settings, 'other'), ReaderMode.pagerRtl);
    });
  });

  group('history stats', () {
    final now = DateTime(2027, 1, 8, 20);
    final history = [
      _entry('a', DateTime(2027, 1, 8, 9)),
      _entry('b', DateTime(2027, 1, 8, 12)),
      // Same chapter again the same day still counts once.
      _entry('a', DateTime(2027, 1, 8, 18)),
      _entry('c', DateTime(2027, 1, 7, 22)),
      _entry('d', DateTime(2027, 1, 6, 8)),
      _entry('e', DateTime(2027, 1, 3, 8)),
      _entry('old', DateTime(2026, 12, 1, 8)),
    ];

    test('last 7 days counts distinct chapters per day, today last', () {
      expect(historyCountsLast7Days(history, now), [0, 1, 0, 0, 1, 1, 2]);
      expect(historyChaptersToday(history, now), 2);
    });

    test('streak counts consecutive days ending today', () {
      expect(historyStreakDays(history, now), 3);
    });

    test('streak survives a not-yet-read today, dies after a gap', () {
      expect(historyStreakDays(history, DateTime(2027, 1, 9, 8)), 3);
      expect(historyStreakDays(history, DateTime(2027, 1, 10, 8)), 0);
      expect(historyStreakDays(const [], now), 0);
    });

    test('empty history is all zeros', () {
      expect(historyCountsLast7Days(const [], now), [0, 0, 0, 0, 0, 0, 0]);
      expect(historyChaptersToday(const [], now), 0);
    });
  });
}
