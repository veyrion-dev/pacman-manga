import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pacman_manga/services/image_cache.dart';

void main() {
  test('reader queue caps at 3 parallel and runs nearest first', () async {
    final queue = PriorityQueue(3);
    var running = 0;
    var maxRunning = 0;
    final started = <int>[];
    final gates = [for (var i = 0; i < 8; i++) Completer<void>()];
    final futures = <Future<void>>[
      for (var i = 0; i < 8; i++)
        queue.add(() async {
          started.add(i);
          running++;
          if (running > maxRunning) maxRunning = running;
          await gates[i].future;
          running--;
        }, priority: i),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(maxRunning, 3);
    expect(started, [0, 1, 2]);
    // Finish page 2: page 3 (next nearest) starts, still capped.
    gates[2].complete();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(started, [0, 1, 2, 3]);
    for (final g in gates) {
      if (!g.isCompleted) g.complete();
    }
    await Future.wait(futures);
    expect(maxRunning, 3);
  });

  test('image headers carry browser UA and referer', () {
    final h = imageHeadersFor('https://cdn.example.com/a.jpg');
    expect(h['User-Agent'], contains('Mozilla'));
    expect(h['Referer'], 'https://cdn.example.com/');
    final custom = imageHeadersFor('https://cdn.example.com/a.jpg', {
      'Referer': 'https://fareeqx.com',
    });
    expect(custom['Referer'], 'https://fareeqx.com');
  });

  test('cache key includes url and headers', () {
    const url = 'https://cdn.example.com/a.jpg';
    expect(imageCacheKey(url, const {}), imageCacheKey(url, const {}));
    expect(
      imageCacheKey(url, const {'Referer': 'https://a.com'}),
      isNot(imageCacheKey(url, const {'Referer': 'https://b.com'})),
    );
    expect(
      imageCacheKey(url, const {}),
      isNot(imageCacheKey('$url?2', const {})),
    );
  });
}
