import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:just_audio/just_audio.dart';

import '../core/audio_models.dart';

/// Background audio handler: just_audio renders, audio_service owns
/// the foreground service, media notification / lock-screen session
/// and headset buttons. Queue = the current book's chapters.
class NounAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  NounAudioHandler() {
    _player.playbackEventStream.listen(_broadcastState);
    _player.currentIndexStream.listen((index) {
      final items = queue.value;
      if (index != null && index >= 0 && index < items.length) {
        mediaItem.add(items[index]);
      }
    });
  }

  final AudioPlayer _player = AudioPlayer();
  AudioPlayer get player => _player;

  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 3],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: event.currentIndex,
      ),
    );
  }

  /// Loads a whole book as the queue and starts at [startIndex] /
  /// [startPosition] (the saved listening position).
  Future<void> loadBook(
    AudioBook book,
    List<AudioChapter> chapters, {
    int startIndex = 0,
    Duration startPosition = Duration.zero,
  }) async {
    if (chapters.isEmpty) return;
    final items = [
      for (final chapter in chapters)
        MediaItem(
          id: chapter.playablePath,
          album: book.title,
          title: chapter.title,
          artist: book.author.isEmpty ? book.sourceLabel : book.author,
          duration: chapter.durationSeconds > 0 ? chapter.duration : null,
          artUri: book.coverUrl.isEmpty
              ? null
              : book.coverUrl.startsWith('http')
              ? Uri.tryParse(book.coverUrl)
              : Uri.file(book.coverUrl),
        ),
    ];
    queue.add(items);
    if (items.isNotEmpty) {
      mediaItem.add(items[startIndex.clamp(0, items.length - 1)]);
    }
    await _player.setAudioSources(
      [
        for (var i = 0; i < chapters.length; i++)
          chapters[i].isLocalFile
              ? AudioSource.file(chapters[i].playablePath, tag: items[i])
              : AudioSource.uri(
                  Uri.parse(chapters[i].playablePath),
                  tag: items[i],
                ),
      ],
      initialIndex: startIndex.clamp(0, chapters.length - 1),
      initialPosition: startPosition,
    );
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToQueueItem(int index) =>
      _player.seek(Duration.zero, index: index);

  @override
  Future<void> skipToNext() => _player.seekToNext();

  @override
  Future<void> skipToPrevious() => _player.seekToPrevious();

  @override
  Future<void> fastForward() => seek(
    clampSeek(
      _player.position + const Duration(seconds: 30),
      _player.duration ?? Duration.zero,
    ),
  );

  @override
  Future<void> rewind() => seek(
    clampSeek(
      _player.position - const Duration(seconds: 15),
      _player.duration ?? Duration.zero,
    ),
  );

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);

  @override
  Future<void> onTaskRemoved() async {
    await stop();
    await super.onTaskRemoved();
  }
}

/// UI-facing player controller. Holds the visible state (book, queue,
/// index, position, speed, sleep timer), forwards transport to the
/// handler and reports progress for persistence (throttled, plus on
/// pause / chapter change / stop). Constructible without platform
/// channels for widget tests: the handler is created lazily and
/// [previewQueue] seeds state without touching just_audio.
class AudioPlayerController extends ChangeNotifier {
  AudioPlayerController({NounAudioHandler? handler}) {
    // A handler passed in (AudioService.init in main) must be wired
    // to the state streams too; previously only the lazy-created
    // handler was, so position/playing never updated in the UI
    // while the notification advanced (Ahmed device video v1.6.0).
    if (handler != null) _handler = _wire(handler);
  }

  NounAudioHandler? _handler;
  NounAudioHandler get handler => _handler ??= _wire(NounAudioHandler());

  AudioBook? book;
  List<AudioChapter> chapters = const [];
  int index = 0;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  bool buffering = false;
  double speed = 1.0;
  DateTime? sleepEndsAt;
  String? error;

  /// (bookId, chapterIndex, positionSeconds, finished)
  void Function(String, int, int, bool)? onProgress;

  Timer? _sleepTimer;
  Timer? _sleepTick;
  DateTime _lastProgressSave = DateTime.fromMillisecondsSinceEpoch(0);
  final List<StreamSubscription<dynamic>> _subs = [];

  bool get hasBook => book != null && chapters.isNotEmpty;

  /// Playback is actually running: any stale error banner clears.
  void notePlaying() {
    if (error != null) {
      error = null;
      notifyListeners();
    }
  }

  AudioChapter? get chapter =>
      hasBook ? chapters[index.clamp(0, chapters.length - 1)] : null;
  bool get hasNext => nextChapterIndex(index, chapters.length) != null;
  bool get hasPrevious => previousChapterIndex(index, chapters.length) != null;
  double get bookProgress =>
      hasBook ? audioProgressFraction(chapters, index, position) : 0;
  Duration? get sleepRemaining {
    final end = sleepEndsAt;
    if (end == null) return null;
    final left = end.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  NounAudioHandler _wire(NounAudioHandler handler) {
    final player = handler.player;
    _subs.addAll([
      player.positionStream.listen((p) {
        position = p;
        if (p > Duration.zero) error = null;
        _maybeSaveProgress();
        notifyListeners();
      }),
      player.durationStream.listen((d) {
        if (d != null) duration = d;
        notifyListeners();
      }),
      player.playerStateStream.listen((state) {
        playing = state.playing;
        if (state.playing) error = null;
        buffering =
            state.processingState == ProcessingState.loading ||
            state.processingState == ProcessingState.buffering;
        if (state.processingState == ProcessingState.completed) {
          _saveProgress(finished: !hasNext);
        }
        if (!state.playing) _saveProgress();
        notifyListeners();
      }),
      player.currentIndexStream.listen((i) {
        if (i != null && i != index) {
          index = i;
          position = Duration.zero;
          _saveProgress(force: true);
          notifyListeners();
        }
      }),
      player.speedStream.listen((s) {
        speed = s;
        notifyListeners();
      }),
      // Mid-stream failures (network drop, dead URL) arrive here;
      // without this the player stopped silently with no message.
      player.playbackEventStream.listen(
        (_) {},
        onError: (Object e) {
          if (!playing) {
            error = '$e';
            notifyListeners();
          }
        },
      ),
    ]);
    return handler;
  }

  /// Seeds visible state without starting playback (tests/previews).
  void previewQueue(
    AudioBook previewBook,
    List<AudioChapter> previewChapters, {
    int startIndex = 0,
    Duration startPosition = Duration.zero,
    bool isPlaying = false,
  }) {
    book = previewBook;
    chapters = previewChapters;
    index = startIndex.clamp(0, previewChapters.length - 1);
    position = startPosition;
    duration = chapter?.duration ?? Duration.zero;
    playing = isPlaying;
    notifyListeners();
  }

  Future<void> playBook(
    AudioBook newBook,
    List<AudioChapter> newChapters, {
    int startIndex = 0,
    Duration startPosition = Duration.zero,
  }) async {
    if (newChapters.isEmpty) return;
    book = newBook;
    chapters = newChapters;
    index = startIndex.clamp(0, newChapters.length - 1);
    position = startPosition;
    duration = chapter?.duration ?? Duration.zero;
    error = null;
    notifyListeners();
    try {
      await handler.loadBook(
        newBook,
        newChapters,
        startIndex: index,
        startPosition: startPosition,
      );
      await handler.setSpeed(speed);
      unawaited(
        handler.play().catchError((Object e) {
          if (!playing && position == Duration.zero) {
            error = '$e';
            notifyListeners();
          }
        }),
      );
      _saveProgress(force: true);
    } catch (e) {
      if (!playing) {
        error = '$e';
        playing = false;
        notifyListeners();
      }
    }
  }

  Future<void> toggle() async {
    if (!hasBook) return;
    try {
      if (playing) {
        await handler.pause();
        _saveProgress(force: true);
      } else {
        error = null;
        await handler.play();
      }
    } catch (e) {
      if (!playing) error = '$e';
      notifyListeners();
    }
  }

  Future<void> pause() async {
    await handler.pause();
    _saveProgress(force: true);
  }

  Future<void> seek(Duration target) async {
    final clamped = clampSeek(target, duration);
    position = clamped;
    notifyListeners();
    try {
      await handler.seek(clamped);
    } catch (e) {
      if (!playing) error = '$e';
      notifyListeners();
    }
    _saveProgress(force: true);
  }

  Future<void> seekBy(Duration delta) => seek(position + delta);

  Future<void> next() async {
    final target = nextChapterIndex(index, chapters.length);
    if (target == null) return;
    await skipTo(target);
  }

  Future<void> previous() async {
    // Restart the chapter first when well into it (standard players).
    if (position > const Duration(seconds: 5)) {
      await seek(Duration.zero);
      return;
    }
    final target = previousChapterIndex(index, chapters.length);
    if (target == null) return;
    await skipTo(target);
  }

  Future<void> skipTo(int target) async {
    if (target < 0 || target >= chapters.length) return;
    index = target;
    position = Duration.zero;
    duration = chapters[target].duration;
    error = null;
    notifyListeners();
    try {
      await handler.skipToQueueItem(target);
      await handler.play();
    } catch (e) {
      if (!playing) error = '$e';
      notifyListeners();
    }
    _saveProgress(force: true);
  }

  Future<void> setSpeed(double value) async {
    speed = value.clamp(kAudioSpeeds.first, kAudioSpeeds.last);
    notifyListeners();
    if (_handler != null) await handler.setSpeed(speed);
  }

  /// Sleep timer: pause after [minutes]; 0/null cancels.
  void setSleepTimer(int? minutes) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTick?.cancel();
    _sleepTick = null;
    if (minutes == null || minutes <= 0) {
      sleepEndsAt = null;
    } else {
      sleepEndsAt = DateTime.now().add(Duration(minutes: minutes));
      _sleepTimer = Timer(Duration(minutes: minutes), () async {
        sleepEndsAt = null;
        _sleepTick?.cancel();
        _sleepTick = null;
        await pause();
        notifyListeners();
      });
      // Tick so the remaining-time label actually counts down.
      _sleepTick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (sleepEndsAt == null) {
          _sleepTick?.cancel();
          _sleepTick = null;
          return;
        }
        notifyListeners();
      });
    }
    notifyListeners();
  }

  Future<void> stopAndClear() async {
    _saveProgress(force: true);
    setSleepTimer(null);
    if (_handler != null) await handler.stop();
    book = null;
    chapters = const [];
    index = 0;
    position = Duration.zero;
    duration = Duration.zero;
    playing = false;
    notifyListeners();
  }

  void _maybeSaveProgress() {
    if (DateTime.now().difference(_lastProgressSave) <
        const Duration(seconds: 5)) {
      return;
    }
    _saveProgress();
  }

  void _saveProgress({bool force = false, bool finished = false}) {
    final current = book;
    if (current == null || chapters.isEmpty) return;
    if (!force &&
        DateTime.now().difference(_lastProgressSave) <
            const Duration(seconds: 5)) {
      return;
    }
    _lastProgressSave = DateTime.now();
    onProgress?.call(current.id, index, position.inSeconds, finished);
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _sleepTick?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    super.dispose();
  }
}

/// Account-source credentials (Arabcast). Stored ONLY in
/// flutter_secure_storage (Android Keystore-backed); never logged,
/// never sent anywhere by the app, never in the JSON store/backup.
/// The user signs in on the official site in the in-app browser;
/// this is just a private reminder of their own login details.
class AccountCredentials {
  AccountCredentials([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static String _userKey(String sourceId) => 'audio_account_${sourceId}_user';
  static String _passKey(String sourceId) => 'audio_account_${sourceId}_pass';

  Future<({String username, String password})?> read(String sourceId) async {
    final username = await _storage.read(key: _userKey(sourceId));
    final password = await _storage.read(key: _passKey(sourceId));
    if (username == null || password == null) return null;
    return (username: username, password: password);
  }

  Future<bool> has(String sourceId) async =>
      await _storage.containsKey(key: _userKey(sourceId));

  Future<void> save(String sourceId, String username, String password) async {
    await _storage.write(key: _userKey(sourceId), value: username);
    await _storage.write(key: _passKey(sourceId), value: password);
  }

  Future<void> clear(String sourceId) async {
    await _storage.delete(key: _userKey(sourceId));
    await _storage.delete(key: _passKey(sourceId));
  }
}
