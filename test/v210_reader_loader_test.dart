import 'dart:async';
import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/services/reader_page_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('v2.1.0 reader page loader', () {
    test('window is current + next pages, at most 3', () {
      expect(readerWindowIndices(0, 20, 3), [0, 1, 2]);
      expect(readerWindowIndices(5, 20, 3), [5, 6, 7]);
      expect(readerWindowIndices(19, 20, 3), [19]);
      expect(readerWindowIndices(0, 20, 1), [0]); // data saver
      expect(readerWindowIndices(0, 20, 99), [0, 1, 2]); // hard cap 3
      expect(readerWindowIndices(0, 0, 3), isEmpty);
    });

    test('never starts a 4th page until a current load completes', () async {
      final loader = ReaderPageLoader(maxConcurrent: 3);
      final gates = <String, Completer<String>>{};
      final started = <String>[];
      Future<String> task(String key) {
        started.add(key);
        return (gates[key] = Completer<String>()).future;
      }

      final futures = [
        for (var i = 0; i < 6; i++)
          loader.schedule('p$i', i, () => task('p$i')),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(started, ['p0', 'p1', 'p2']);
      expect(loader.runningCount, 3);
      expect(loader.pendingCount, 3);

      gates['p1']!.complete('done');
      await Future<void>.delayed(Duration.zero);
      expect(started, ['p0', 'p1', 'p2', 'p3']); // exactly one more
      expect(loader.runningCount, 3);

      for (final key in ['p0', 'p2', 'p3']) {
        gates[key]!.complete('done');
        await Future<void>.delayed(Duration.zero);
      }
      expect(started, ['p0', 'p1', 'p2', 'p3', 'p4', 'p5']);
      gates['p4']!.complete('done');
      gates['p5']!.complete('done');
      expect(await Future.wait(futures), everyElement('done'));
      expect(loader.runningCount, 0);
    });

    test(
      'priority: nearest pending page starts first, reprioritised',
      () async {
        final loader = ReaderPageLoader(maxConcurrent: 1);
        final gate = Completer<void>();
        final started = <String>[];
        final first = loader.schedule('current', 0, () async {
          started.add('current');
          await gate.future;
          return 'current';
        });
        final far = loader.schedule('far', 5, () async {
          started.add('far');
          return 'far';
        });
        final near = loader.schedule('near', 1, () async {
          started.add('near');
          return 'near';
        });
        // Reader moved: far page becomes nearest, near deprioritised.
        final farAgain = loader.schedule('far', 0, () async => 'duplicate');
        expect(identical(far, farAgain), isTrue); // dedupe, no second load
        gate.complete();
        expect(await first, 'current');
        expect(await far, 'far');
        expect(await near, 'near');
        expect(started, ['current', 'far', 'near']);
      },
    );

    test('far pending pages are cancelled when the window moves', () async {
      final loader = ReaderPageLoader(maxConcurrent: 3);
      final gates = <String, Completer<String>>{};
      Future<String> task(String key) =>
          (gates[key] = Completer<String>()).future;
      final futures = [
        for (var i = 0; i < 6; i++)
          loader.schedule('p$i', i, () => task('p$i')),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(loader.pendingKeys, {'p3', 'p4', 'p5'});

      // Reader jumped: only p5 stays in the window.
      loader.cancelPendingExcept({'p5'});
      expect(loader.pendingKeys, {'p5'});
      await expectLater(futures[3], throwsA(isA<ReaderPageCancelled>()));
      await expectLater(futures[4], throwsA(isA<ReaderPageCancelled>()));
      expect(loader.isScheduled('p3'), isFalse);

      gates['p0']!.complete('done');
      await Future<void>.delayed(Duration.zero);
      // p5 starts next; cancelled p3/p4 never start.
      expect(gates.keys, containsAll(['p0', 'p1', 'p2', 'p5']));
      expect(gates.keys, isNot(contains('p3')));
      for (final key in ['p1', 'p2', 'p5']) {
        gates[key]!.complete('done');
      }
      expect(await futures[5], 'done');
    });

    test(
      'decoded cache keeps pages alive in an LRU for back navigation',
      () async {
        // 1x1 transparent PNG.
        final png = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
        );
        final cache = DecodedPageCache(maxEntries: 3);
        cache.retain('p0', MemoryImage(png));
        cache.retain('p1', MemoryImage(png));
        cache.retain('p2', MemoryImage(png));
        expect(cache.length, 3);
        cache.retain('p0', MemoryImage(png)); // back navigation refresh
        expect(cache.keysOldestFirst, ['p1', 'p2', 'p0']);
        cache.retain('p3', MemoryImage(png)); // evicts oldest (p1), keeps p0
        expect(cache.contains('p0'), isTrue);
        expect(cache.contains('p1'), isFalse);
        expect(cache.length, 3);
        cache.clear();
        expect(cache.length, 0);
      },
    );
  });
}
