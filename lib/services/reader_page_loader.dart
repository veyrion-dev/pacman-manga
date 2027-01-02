/// Reader page loading window (v2.1.0, Ahmed's screenshot bug: many
/// loading circles at once).
///
/// Strict rules:
/// - At most [maxConcurrent] pages load in parallel (never more than
///   3); a 4th page does not start until one of the current loads
///   completes.
/// - Only the visible window is scheduled: current page first, then
///   the next pages in order. Far pages are never enqueued by their
///   widgets; when the reader moves, pending far pages are cancelled
///   and the new window is reprioritised.
/// - Scheduling the same page twice shares one load (dedupe by key).
/// - Decoded pages are kept alive in a small LRU so navigating back
///   shows the page instantly without reload or re-decode.
library;

import 'dart:async';

import 'package:flutter/painting.dart';

class ReaderPageCancelled implements Exception {
  const ReaderPageCancelled(this.key);
  final String key;
  @override
  String toString() => 'ReaderPageCancelled($key)';
}

/// Indices to load for [current]: current, then next pages in order,
/// at most [cap] (1–3) of them.
List<int> readerWindowIndices(int current, int total, int cap) {
  if (total <= 0) return const [];
  final clampedCap = cap.clamp(1, 3);
  final start = current.clamp(0, total - 1);
  return [for (var i = start; i < total && i < start + clampedCap; i++) i];
}

class _PendingPage {
  _PendingPage({
    required this.key,
    required this.priority,
    required this.seq,
    required this.run,
    required this.cancel,
  });
  final String key;
  int priority;
  final int seq;
  final Future<void> Function() run;
  final void Function() cancel;
}

class ReaderPageLoader {
  ReaderPageLoader({int maxConcurrent = 3})
    : _maxConcurrent = maxConcurrent.clamp(1, 3);

  int _maxConcurrent;
  int get maxConcurrent => _maxConcurrent;

  /// Data-saver / preload setting changes apply immediately; lowering
  /// the cap never kills running loads, it only delays new starts.
  set maxConcurrent(int value) {
    _maxConcurrent = value.clamp(1, 3);
    _pump();
  }

  int _running = 0;
  int _seq = 0;
  final Map<String, _PendingPage> _pending = {};
  final Map<String, Future<dynamic>> _inFlight = {};

  int get runningCount => _running;
  int get pendingCount => _pending.length;
  Set<String> get pendingKeys => _pending.keys.toSet();
  bool isScheduled(String key) => _inFlight.containsKey(key);

  /// Schedules [task] for [key] at [priority] (lower runs first).
  /// Re-scheduling a pending key only updates its priority; a running
  /// key returns the same future. Never starts more than
  /// [maxConcurrent] tasks at once.
  Future<T> schedule<T>(String key, int priority, Future<T> Function() task) {
    final existing = _inFlight[key];
    if (existing != null) {
      _pending[key]?.priority = priority;
      return existing as Future<T>;
    }
    final completer = Completer<T>();
    _inFlight[key] = completer.future;
    _pending[key] = _PendingPage(
      key: key,
      priority: priority,
      seq: _seq++,
      run: () async {
        try {
          completer.complete(await task());
        } catch (e, st) {
          if (!completer.isCompleted) completer.completeError(e, st);
        }
      },
      cancel: () {
        if (!completer.isCompleted) {
          completer.completeError(ReaderPageCancelled(key));
        }
      },
    );
    _pump();
    return completer.future;
  }

  /// Cancels every pending (not yet started) page outside [keepKeys]:
  /// far pages the reader has moved away from never start loading.
  /// Running loads finish into the disk cache but start nothing new.
  void cancelPendingExcept(Set<String> keepKeys) {
    final cancelled = _pending.keys
        .where((k) => !keepKeys.contains(k))
        .toList();
    for (final key in cancelled) {
      final pending = _pending.remove(key)!;
      _inFlight.remove(key);
      pending.cancel();
    }
  }

  void cancelAllPending() => cancelPendingExcept(const {});

  void _pump() {
    while (_running < _maxConcurrent && _pending.isNotEmpty) {
      final sorted = _pending.values.toList()
        ..sort((a, b) {
          final byPriority = a.priority.compareTo(b.priority);
          return byPriority != 0 ? byPriority : a.seq.compareTo(b.seq);
        });
      final next = sorted.first;
      _pending.remove(next.key);
      _running++;
      unawaited(
        next.run().whenComplete(() {
          _running--;
          _inFlight.remove(next.key);
          _pump();
        }),
      );
    }
  }
}

/// Keeps decoded page images alive (resolved [ImageStream] listeners)
/// in a small LRU, so going back a page renders instantly from the
/// decoded bitmap instead of reloading and re-decoding the file.
class DecodedPageCache {
  DecodedPageCache({this.maxEntries = 12});

  final int maxEntries;
  final Map<String, ({ImageStream stream, ImageStreamListener listener})>
  _entries = {};

  int get length => _entries.length;
  bool contains(String key) => _entries.containsKey(key);
  List<String> get keysOldestFirst => _entries.keys.toList();

  void retain(String key, ImageProvider provider) {
    final existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing; // refresh LRU position
      return;
    }
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (_, _) {},
      onError: (_, _) {
        // A failed decode must not pin a broken entry forever.
        final entry = _entries.remove(key);
        if (entry != null) entry.stream.removeListener(entry.listener);
      },
    );
    stream.addListener(listener);
    _entries[key] = (stream: stream, listener: listener);
    while (_entries.length > maxEntries) {
      final oldestKey = _entries.keys.first;
      final oldest = _entries.remove(oldestKey)!;
      oldest.stream.removeListener(oldest.listener);
    }
  }

  void clear() {
    for (final entry in _entries.values) {
      entry.stream.removeListener(entry.listener);
    }
    _entries.clear();
  }
}
