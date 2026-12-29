import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/data/music_queue.dart';
import 'package:bookserver/data/music_source.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/progress_saver.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/time_log.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// What the engine is doing: the track it is on, counted from 0, where it is in that track and how
/// long the track runs, and whether it plays, waits for data, reached the last track's end or gave
/// up.
@immutable
class TrackStatus {
  const TrackStatus({
    this.track = 0,
    this.position = Duration.zero,
    this.length,
    this.playing = false,
    this.buffering = false,
    this.completed = false,
    this.failed = false,
  });

  final int track;
  final Duration position;

  /// How long the track runs, once known.
  final Duration? length;
  final bool playing;
  final bool buffering;
  final bool completed;

  /// The track didn't load.
  final bool failed;

  @override
  bool operator ==(Object other) =>
      other is TrackStatus &&
      other.track == track &&
      other.position == position &&
      other.length == length &&
      other.playing == playing &&
      other.buffering == buffering &&
      other.completed == completed &&
      other.failed == failed;

  @override
  int get hashCode => Object.hash(
    track,
    position,
    length,
    playing,
    buffering,
    completed,
    failed,
  );
}

/// What plays an audio book's tracks one after another: media_kit's libmpv in the app
/// (`MediaKitAudioEngine`), a fake in tests.
abstract interface class AudioEngine {
  /// What it is doing now, and each change.
  ValueListenable<TrackStatus> get status;

  /// Loads [paths] — which [fetch] answers; without it, files on the
  /// device — as one list, paused at [start] into track [track], counted from 0, in place of what
  /// played before.
  Future<void> open(
    List<String> paths,
    PlayerFetch? fetch, {
    int track = 0,
    Duration start = Duration.zero,
  });

  Future<void> play();

  Future<void> pause();

  /// Goes to [position] into track [track], counted from 0, and plays on if it played: no longer
  /// completed, as libmpv is after a seek.
  Future<void> seek(int track, Duration position);

  /// Stops and unloads the list it plays.
  Future<void> stop();

  /// Plays at [rate] times the normal speed, this list and the ones after.
  Future<void> setRate(double rate);

  /// Sets the sound level, from 0 to 1, for this list and the ones after.
  Future<void> setVolume(double volume);

  Future<void> dispose();
}

/// The device's audio focus: taken before a book plays, so other apps' sound stops. [lost] fires
/// when another app takes it, a call comes in, or the headphones are unplugged.
abstract interface class AudioFocus {
  Future<void> take();

  Stream<void> get lost;
}

/// How far back and forward the buttons beside play go, on the player screen and the system's
/// controls.
const backStep = Duration(seconds: 15);
const forwardStep = Duration(seconds: 30);

/// A chapter of the book loaded: its [number] from 1, where it starts in the whole book, and its
/// [name]; null for one its file leaves unnamed.
typedef BookChapter = ({int number, Duration start, String? name});

/// The audio book or the music queue loaded, one for the whole app; opening one unloads the other.
/// A book's tracks are one timeline, from the first track's start to the last one's end, with its
/// chapters on it: it plays at the speed the preferences keep, and the user's place in it is saved
/// on the server. A book kept on the device plays from its files, its place kept there as well. A
/// queue's tracks each have their own timeline: it plays at the normal speed, shuffled or repeated
/// as chosen, and saves no place. The sleep timer pauses either.
class AudiobookPlayer extends ChangeNotifier {
  AudiobookPlayer({
    required this.session,
    required this._engine,
    required this._focus,
    required this._preferences,
    this.downloads,
    TimeLog? timeLog,
    math.Random? random,
  }) : _random = random ?? math.Random(),
       _time = timeLog == null ? null : ListeningTime(timeLog) {
    _engine.status.addListener(_engineChanged);
    _lost = _focus.lost.listen((_) => unawaited(pause()));
    _preferences.addListener(_preferencesChanged);
    _preferencesChanged();
  }

  /// How long the sleep timer fades the sound out before it pauses, in time passing at any speed.
  static const sleepFade = Duration(seconds: 10);

  // Short enough that the fade's steps aren't heard.
  static const _sleepTick = Duration(milliseconds: 250);

  /// How far into a track Previous goes back to its start, not to the track before.
  static const restartAfter = Duration(seconds: 3);

  /// How often the place is saved while the book plays.
  static const saveEvery = Duration(seconds: 15);

  final SessionController session;

  /// The books kept on the device; null keeps every book on the server.
  final DownloadsController? downloads;
  final AudioEngine _engine;
  final AudioFocus _focus;
  final PreferencesController _preferences;
  late final StreamSubscription<void> _lost;

  /// Measures how long what is loaded plays; null where the app measures no time.
  final ListeningTime? _time;

  /// What a queue shuffles with.
  final math.Random _random;

  /// The music queue loaded; null while a book is, or nothing.
  MusicQueue? _queue;

  /// The entry of the queue whose end the sleep timer waits for.
  QueueEntry? _sleepEntry;

  /// The queue's list is opened in the engine again: its reports until then are the list before.
  var _reopening = false;

  /// The speed and the sound level the engine was last given.
  var _rate = 1.0;
  var _volume = 1.0;

  /// How long the sleep timer lets the book play on, while it counts time.
  Duration? _sleepLeft;
  Timer? _sleepTicks;

  /// The chapter whose start the sleep timer waits for, by its index; the number of chapters
  /// stands for the book's end.
  int? _sleepChapter;

  /// The place at the engine's last report: a chapter ends when the place crosses its end, so a
  /// report from before a seek back doesn't end it.
  var _lastPosition = Duration.zero;

  Book? _book;
  BookTracks? _tracks;

  /// Each track's length: the server's, else the engine's once it reached the track; null while
  /// neither knows it.
  var _lengths = <Duration?>[];

  /// Where each track starts in the book, and the book's length after the last.
  var _starts = <Duration>[Duration.zero];
  var _chapters = <BookChapter>[];
  var _loading = false;
  var _failed = false;

  /// Saves the place in the book loaded, in milliseconds of [_total]; null while there is none to
  /// save, or the user's place in it didn't load.
  ProgressSaver? _saver;
  var _total = 0;

  /// Saves the place every [saveEvery] while the book plays.
  Timer? _saveTicks;

  /// Counts the books opened: an answer for one opened before is dropped.
  var _opens = 0;
  var _disposed = false;

  /// The book loaded; null before the first, and while a queue is.
  Book? get book => _book;

  /// The music queue loaded; null while a book is, or nothing.
  MusicQueue? get queue => _queue;

  /// The queue's track playing; null without a queue.
  Track? get track => _queue?.current.track;

  /// Whether the queue's track playing is [track] of [source].
  bool isPlaying(Track track, MusicSource source) => switch (_queue?.current) {
    final entry? =>
      entry.track.key == track.key && entry.source.id == source.id,
    null => false,
  };

  /// Whether a book or a queue is loaded.
  bool get loaded => _book != null || _queue != null;

  /// Its tracks are on their way.
  bool get loading => _loading;

  /// Its tracks didn't load, or the engine couldn't play them.
  bool get failed => _failed || _status.failed;
  bool get playing => _status.playing;
  bool get buffering => _status.buffering;

  /// It played to its last track's end.
  bool get completed => _status.completed;

  /// How fast it plays, 1 the normal speed.
  double get rate => _rate;

  TrackStatus get _status => _engine.status.value;

  /// Where it is: the tracks' before the one playing added up, then the place in that one.
  Duration get position {
    if (_queue != null) {
      return _status.position;
    }
    if (_tracks == null) {
      return Duration.zero;
    }
    final status = _status;
    return _starts[status.track.clamp(0, _starts.length - 1)] + status.position;
  }

  /// Its tracks' lengths added up — those known — and null while none is; a queue's track's own.
  Duration? get length {
    if (_queue case final queue?) {
      return _status.length ??
          switch (queue.current.track.durationMs) {
            final ms? => Duration(milliseconds: ms),
            null => null,
          };
    }
    return _starts.last > Duration.zero ? _starts.last : null;
  }

  /// Its chapters, in its order.
  List<BookChapter> get chapters => _chapters;

  /// How long the sleep timer lets the book play on; null unless it counts time.
  Duration? get sleepLeft => _sleepLeft;

  /// The sleep timer pauses the book at the end of the chapter playing, or the queue at the end
  /// of the track playing.
  bool get sleepsAtChapterEnd => _sleepChapter != null || _sleepEntry != null;

  /// The chapter it is in: the last to start at or before [position]; null before the first.
  BookChapter? get chapter {
    final at = position;
    return _chapters.where((chapter) => chapter.start <= at).lastOrNull;
  }

  /// Loads [book]'s tracks and opens it, paused, at [start] of the whole book — without one, at the
  /// user's place in it, as the server keeps it. From then on the place is saved: every
  /// [saveEvery] while it plays, when it stops, after a seek once it rests, and at once, finished,
  /// at its end; unless the user's place didn't load. The book loaded already stays as it is,
  /// unless it failed. A sleep timer waiting for a chapter's end ends with the book it was set in;
  /// one counting time counts on.
  Future<void> open(Book book, {Duration? start}) async {
    if (_book?.id == book.id && !failed) {
      return;
    }
    _leaveQueue();
    _stopSaving();
    if (_sleepChapter != null) {
      _sleepChapter = null;
      _setVolume(1);
    }
    final opens = ++_opens;
    _book = book;
    _tracks = null;
    _lengths = [];
    _measure();
    _loading = true;
    _failed = false;
    _measureTime();
    _applyRate();
    notifyListeners();
    try {
      final stored = switch (downloads?.stored(book.id)) {
        final copy? when copy.tracks != null => copy,
        _ => null,
      };
      final details = _detailsOf(book);
      final BookTracks tracks =
          stored?.tracks ??
          await session.authorized(
            (api, sessionToken) =>
                BrowseApi(api).tracksOf(book.id, sessionToken),
          );
      final known = await details;
      if (opens != _opens || _disposed) {
        return;
      }
      if (tracks.tracks.isEmpty) {
        throw const FormatException('An audio book without tracks.');
      }
      _tracks = tracks;
      _lengths = [
        for (final track in tracks.tracks)
          if (track.durationMs case final ms?)
            Duration(milliseconds: ms)
          else
            null,
      ];
      _measure();
      final total = known?.durationMs ?? length?.inMilliseconds ?? 0;
      final progress = known?.progress ?? Progress.none;
      final at = _within(
        start ?? Duration(milliseconds: progress.openAt(total)),
      );
      final (track, offset) = _placeOf(at);
      await _engine.open(
        [
          for (final track in tracks.tracks)
            stored?.trackFile(track.number).path ??
                trackPath(book.id, track.number),
        ],
        stored == null ? _fetch : null,
        track: track,
        start: offset,
      );
      if (known != null && total > 0 && opens == _opens && !_disposed) {
        _total = total;
        _saver = ProgressSaver(
          session: session,
          bookId: book.id,
          opening: (position: _millisecondsOf(at), total: total),
          restarting: progress.finished,
          local: downloads,
        );
      }
    } on Exception {
      if (opens == _opens && !_disposed) {
        _failed = true;
      }
    } finally {
      if (opens == _opens && !_disposed) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> play() async {
    if (_tracks == null && _queue == null) {
      return;
    }
    await _focus.take();
    await _engine.play();
  }

  Future<void> pause() => _engine.pause();

  /// Saves the place, stops the book or the queue and unloads it, its sleep timer off: nothing is
  /// loaded after.
  Future<void> close() async {
    if (!loaded) {
      return;
    }
    _queue = null;
    _stopSaving();
    _opens++;
    _book = null;
    _tracks = null;
    _lengths = [];
    _measure();
    _loading = false;
    _failed = false;
    _measureTime();
    _clearSleep();
    _setVolume(1);
    notifyListeners();
    await _engine.stop();
  }

  /// Goes to [to] in the whole book, held within it; in a queue, in the track playing.
  Future<void> seek(Duration to) async {
    if (_queue case final queue?) {
      final end = length;
      final at = to < Duration.zero
          ? Duration.zero
          : (end != null && to > end ? end : to);
      await _engine.seek(queue.index, at);
      return;
    }
    if (_tracks == null) {
      return;
    }
    final at = _within(to);
    if (_sleepChapter != null) {
      _sleepChapter = _chapterAfter(at);
    }
    _saver?.moved(_millisecondsOf(at), _total);
    final (track, offset) = _placeOf(at);
    await _engine.seek(track, offset);
  }

  /// [to], held within the book: no later than its length known.
  Duration _within(Duration to) {
    final end = length ?? Duration.zero;
    return to < Duration.zero ? Duration.zero : (to > end ? end : to);
  }

  /// The place [at] in the book as it is saved: in milliseconds, before the end of [_total].
  int _millisecondsOf(Duration at) => math.min(at.inMilliseconds, _total - 1);

  /// [book]'s details, for the user's place in it — a stored copy's from the device when the server
  /// doesn't answer; null when they don't come.
  Future<BookDetails?> _detailsOf(Book book) async {
    try {
      return await (downloads?.detailsFor(book.id) ??
          session.authorized(
            (api, sessionToken) => BrowseApi(api).book(book.id, sessionToken),
          ));
    } on Exception {
      return null;
    }
  }

  /// Hands the saver the place while the book plays — its end once it played to it — saves it
  /// every [saveEvery] while it plays, and at once when it stops.
  void _savePlace() {
    final saver = _saver;
    if (saver == null) {
      return;
    }
    final status = _status;
    if (status.completed) {
      saver.ended(_total - 1, _total);
    } else if (status.playing || _saveTicks != null) {
      saver.moved(_millisecondsOf(position), _total);
    }
    if (status.playing && _saveTicks == null) {
      _saveTicks = Timer.periodic(saveEvery, (_) => saver.saveNow());
    } else if (!status.playing && _saveTicks != null) {
      _saveTicks?.cancel();
      _saveTicks = null;
      saver.saveNow();
    }
  }

  /// Sends the place still waiting, and saves no more for the book loaded.
  void _stopSaving() {
    _saveTicks?.cancel();
    _saveTicks = null;
    _saver?.saveNow();
    _saver = null;
  }

  /// Pauses the book once it has played [time] more, the sound fading out over the last
  /// [sleepFade]; in place of a sleep timer set before. Time counts only while the book plays.
  void sleepAfter(Duration time) {
    _clearSleep();
    _setVolume(1);
    _sleepLeft = time;
    _countSleep();
    notifyListeners();
  }

  /// Pauses the book where the next chapter starts — after the last, at the book's end — the
  /// sound fading out over the [sleepFade] before; in place of a sleep timer set before. A seek
  /// makes it wait for the end of the chapter it lands in. Does nothing before the tracks load.
  void sleepAtChapterEnd() {
    if (_queue case final queue?) {
      _clearSleep();
      _setVolume(1);
      _sleepEntry = queue.current;
      notifyListeners();
      return;
    }
    if (_tracks == null) {
      return;
    }
    _clearSleep();
    _setVolume(1);
    _sleepChapter = _chapterAfter(position);
    _lastPosition = position;
    _followChapterEnd();
    notifyListeners();
  }

  /// Turns the sleep timer off, and the sound back up if it was fading.
  void sleepOff() {
    _clearSleep();
    _setVolume(1);
    notifyListeners();
  }

  /// The first chapter to start after [at], by its index; after the last, the number of chapters.
  int _chapterAfter(Duration at) {
    final next = _chapters.indexWhere((chapter) => chapter.start > at);
    return next < 0 ? _chapters.length : next;
  }

  /// Where the chapter the sleep timer waits for ends; null when it waits for none, or for the
  /// book's end while its length isn't known.
  Duration? get _sleepEnd => switch (_sleepChapter) {
    null => null,
    final next when next < _chapters.length => _chapters[next].start,
    _ => length,
  };

  /// Counts the sleep timer down while the book plays, and stops counting while it doesn't.
  void _countSleep() {
    _sleepTicks?.cancel();
    _sleepTicks = null;
    final from = _sleepLeft;
    if (from == null || !playing) {
      return;
    }
    _sleepTicks = Timer.periodic(_sleepTick, (timer) {
      final left = from - _sleepTick * timer.tick;
      if (left <= Duration.zero) {
        unawaited(_fallAsleep());
        return;
      }
      _sleepLeft = left;
      _fadeFor(left);
      notifyListeners();
    });
  }

  /// Fades the sound toward the end of the chapter the sleep timer waits for, and pauses once
  /// the place crosses it.
  void _followChapterEnd() {
    if (_queue case final queue? when _sleepEntry != null) {
      if (identical(queue.current, _sleepEntry)) {
        if (length case final end?) {
          _fadeFor(end - position);
        }
      }
      return;
    }
    final end = _sleepEnd;
    if (end == null) {
      return;
    }
    final at = position;
    if (_lastPosition < end && at >= end) {
      unawaited(_fallAsleep());
      return;
    }
    _fadeFor((end - at) * (1 / _rate));
  }

  /// Sets the sound for [left] until the sleep timer pauses the book: lower through the
  /// [sleepFade], full before it.
  void _fadeFor(Duration left) => _setVolume(
    left > Duration.zero && left < sleepFade
        ? left.inMicroseconds / sleepFade.inMicroseconds
        : 1,
  );

  /// Pauses the book for the sleep timer, then turns the sound back up for the next play.
  Future<void> _fallAsleep() async {
    _clearSleep();
    notifyListeners();
    await pause();
    _setVolume(1);
  }

  void _clearSleep() {
    _sleepTicks?.cancel();
    _sleepTicks = null;
    _sleepLeft = null;
    _sleepChapter = null;
    _sleepEntry = null;
  }

  void _setVolume(double volume) {
    if (volume != _volume && !_disposed) {
      _volume = volume;
      unawaited(_engine.setVolume(volume));
    }
  }

  void _preferencesChanged() {
    if (_applyRate()) {
      notifyListeners();
    }
  }

  /// Gives the engine the speed of what is loaded: a book's from the preferences, a queue's the
  /// normal one. Answers whether it changed.
  bool _applyRate() {
    final rate = _queue != null
        ? 1.0
        : _preferences.preferences.audiobookSpeed / 100;
    if (rate == _rate) {
      return false;
    }
    _rate = rate;
    unawaited(_engine.setRate(rate));
    return true;
  }

  /// Goes [by] forward, or back when negative, held within the book.
  Future<void> skip(Duration by) => seek(position + by);

  /// The track [at] falls in, counted from 0, and the place in it; past the last track's start,
  /// the last track.
  (int, Duration) _placeOf(Duration at) {
    for (var track = 0; track < _lengths.length - 1; track++) {
      if (at < _starts[track + 1]) {
        return (track, at - _starts[track]);
      }
    }
    final last = _lengths.length - 1;
    return (last, at - _starts[last]);
  }

  /// Where each track and chapter starts, from the tracks' lengths: one not known counts as none.
  void _measure() {
    var at = Duration.zero;
    _starts = [];
    for (final length in _lengths) {
      _starts.add(at);
      at += length ?? Duration.zero;
    }
    _starts.add(at);
    _chapters = [
      for (final (index, chapter) in (_tracks?.chapters ?? const []).indexed)
        (
          number: index + 1,
          start:
              _starts[chapter.track - 1] +
              Duration(milliseconds: chapter.startMs),
          name: chapter.name,
        ),
    ];
  }

  /// Hands [_time] what plays now.
  void _measureTime() {
    final status = _status;
    _time?.playing(
      !status.playing || status.completed || _loading
          ? null
          // The server counts time by its own ids: another server's track has none.
          : switch ((_queue?.current.track, _book?.id)) {
              (MusicTrack(:final id), _) => (kind: TimedKind.track, id: id),
              (_, final book?) => (kind: TimedKind.book, id: book),
              _ => null,
            },
    );
  }

  void _engineChanged() {
    if (_queue != null) {
      _followQueue();
      _measureTime();
      _followChapterEnd();
      if (_sleepLeft != null && _status.playing != (_sleepTicks != null)) {
        _countSleep();
      }
      notifyListeners();
      return;
    }
    final status = _status;
    if (status.length case final length?
        when status.track < _lengths.length && _lengths[status.track] == null) {
      _lengths[status.track] = length;
      _measure();
    }
    if (_sleepLeft != null && status.playing != (_sleepTicks != null)) {
      _countSleep();
    }
    _followChapterEnd();
    _lastPosition = position;
    _savePlace();
    _measureTime();
    notifyListeners();
  }

  /// Loads [tracks], on the server [from], as the queue, in place of the book or queue loaded, and plays it from the one
  /// at [start] — shuffled, that one first, with [shuffle]. Without a [start], from the first, or
  /// shuffled from any.
  Future<void> playTracks(
    List<Track> tracks, {
    required MusicSource from,
    int? start,
    bool shuffle = false,
  }) async {
    if (tracks.isEmpty) {
      return;
    }
    final first = start ?? (shuffle ? _random.nextInt(tracks.length) : 0);
    final queue = MusicQueue(tracks, from: from, start: first, random: _random)
      ..shuffle(on: shuffle);
    _stopSaving();
    // A sleep timer waiting for an end ends with what it was set in; one counting time counts on.
    if (_sleepChapter != null || _sleepEntry != null) {
      _sleepChapter = null;
      _sleepEntry = null;
      _setVolume(1);
    }
    _book = null;
    _tracks = null;
    _lengths = [];
    _measure();
    _queue = queue;
    final opens = ++_opens;
    _loading = true;
    _failed = false;
    _measureTime();
    _applyRate();
    notifyListeners();
    try {
      await _openQueue(queue, Duration.zero);
      if (opens == _opens && !_disposed) {
        _loading = false;
        await play();
      }
    } on Exception {
      if (opens == _opens && !_disposed) {
        _failed = true;
      }
    } finally {
      if (opens == _opens && !_disposed) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  /// Puts [tracks], on the server [from], right after the queue's track playing; without a queue,
  /// plays them as one.
  Future<void> playNext(List<Track> tracks, {required MusicSource from}) =>
      _changeQueue(tracks, from, (queue) => queue.playNext(tracks, from: from));

  /// Puts [tracks], on the server [from], at the queue's end; without a queue, plays them as one.
  Future<void> addToQueue(List<Track> tracks, {required MusicSource from}) =>
      _changeQueue(tracks, from, (queue) => queue.add(tracks, from: from));

  /// Takes [entry], one coming up, out of the queue.
  Future<void> removeFromQueue(QueueEntry entry) async {
    final queue = _queue;
    if (queue == null) {
      return;
    }
    queue.remove(entry);
    await _reopen(queue);
  }

  Future<void> _changeQueue(
    List<Track> tracks,
    MusicSource from,
    void Function(MusicQueue queue) change,
  ) async {
    final queue = _queue;
    if (queue == null) {
      await playTracks(tracks, from: from);
      return;
    }
    if (tracks.isEmpty) {
      return;
    }
    change(queue);
    await _reopen(queue);
  }

  /// Shuffles the queue's tracks but the one playing, or puts their order back; the track plays on.
  Future<void> setShuffle({required bool on}) async {
    final queue = _queue;
    if (queue == null || queue.shuffled == on) {
      return;
    }
    queue.shuffle(on: on);
    await _reopen(queue);
  }

  void setRepeat(QueueRepeat repeat) {
    final queue = _queue;
    if (queue == null || queue.repeat == repeat) {
      return;
    }
    queue.repeat = repeat;
    notifyListeners();
  }

  /// Goes to the queue's next track; after the last, to the first while it repeats all.
  Future<void> next() async {
    if (_queue?.nextIndex case final next?) {
      await playEntry(next);
    }
  }

  /// Goes to the start of the track playing, or within [restartAfter] of it to the track before —
  /// before the first, to the last while the queue repeats all, else to the first's start.
  Future<void> previous() async {
    final queue = _queue;
    if (queue == null) {
      return;
    }
    final before = queue.previousIndex;
    if (position > restartAfter || before == null) {
      await _engine.seek(queue.index, Duration.zero);
      return;
    }
    await playEntry(before);
  }

  /// Plays the queue's entry at [index] of its entries from its start.
  Future<void> playEntry(int index) async {
    final queue = _queue;
    if (queue == null) {
      return;
    }
    final ended = _status.completed;
    queue.moveTo(index);
    _measureTime();
    notifyListeners();
    await _engine.seek(index, Duration.zero);
    if (ended || !playing) {
      await play();
    }
  }

  /// Opens [queue]'s entries in the engine as one list, at [start] into the one playing: from the
  /// device while a downloaded album or playlist holds every one of them, else each from its own server.
  Future<void> _openQueue(MusicQueue queue, Duration start) {
    final entries = queue.entries;
    final files = [
      for (final entry in entries)
        switch (entry.track) {
          MusicTrack(:final id) => downloads?.storedTrack(id),
          _ => null,
        },
    ];
    // The engine takes one list from one place: a single track missing plays them all from their
    // servers.
    final stored = files.every((file) => file != null);
    return _engine.open(
      stored
          ? [for (final file in files) file!.path]
          : [
              for (final (index, entry) in entries.indexed)
                '/$index/${Uri.encodeComponent(entry.track.key)}',
            ],
      stored ? null : _fetchFrom(entries),
      track: queue.index,
      start: start,
    );
  }

  /// Answers the engine for the list it opened of [entries]: a path starts with its entry's place
  /// in them, and the entry's own server gets the request, whatever the queue holds by then.
  static PlayerFetch _fetchFrom(List<QueueEntry> entries) =>
      (method, path, {range, abort}) {
        final index = int.tryParse(path.split('/').elementAtOrNull(1) ?? '');
        if (index == null || index < 0 || index >= entries.length) {
          throw const FormatException('Not a track of the queue');
        }
        final entry = entries[index];
        return entry.source.fetch(
          entry.track,
          method,
          range: range,
          abort: abort,
        );
      };

  /// Opens [queue]'s list again after a change to its order, at the place in the track playing,
  /// playing on if it played.
  Future<void> _reopen(MusicQueue queue) async {
    final wasPlaying = playing;
    final at = _status.position;
    _reopening = true;
    try {
      await _openQueue(queue, at);
    } finally {
      _reopening = false;
    }
    if (wasPlaying && identical(queue, _queue)) {
      await play();
    }
    notifyListeners();
  }

  /// Follows the engine through the queue: a track it went on to by itself becomes the one
  /// playing — unless the queue repeats one, which plays the track that ended again — and at the
  /// last track's end the queue starts over while it repeats. The sleep timer waiting for a
  /// track's end pauses there.
  void _followQueue() {
    final queue = _queue;
    if (queue == null || _loading || _reopening) {
      return;
    }
    final status = _status;
    final ended = queue.current;
    final sleeps = identical(_sleepEntry, ended);
    if (status.track != queue.index && status.track < queue.entries.length) {
      if (queue.repeat == QueueRepeat.one && !sleeps) {
        unawaited(_engine.seek(queue.index, Duration.zero));
        return;
      }
      queue.moveTo(status.track);
      if (sleeps) {
        unawaited(_fallAsleep());
      }
      return;
    }
    if (!status.completed) {
      return;
    }
    if (sleeps) {
      _clearSleep();
      _setVolume(1);
      return;
    }
    switch (queue.repeat) {
      case QueueRepeat.off:
        return;
      case QueueRepeat.one:
        unawaited(_playAgain(queue.index));
      case QueueRepeat.all:
        queue.moveTo(0);
        unawaited(_playAgain(0));
    }
  }

  /// Plays the queue's entry at [index] from its start, after the list played to its end.
  Future<void> _playAgain(int index) async {
    await _engine.seek(index, Duration.zero);
    await play();
  }

  /// Unloads the queue, for a book to take its place.
  void _leaveQueue() {
    if (_queue == null) {
      return;
    }
    _queue = null;
    if (_sleepEntry != null) {
      _sleepEntry = null;
      _setVolume(1);
    }
  }

  Future<http.StreamedResponse> _fetch(
    String method,
    String path, {
    String? range,
    Future<void>? abort,
  }) => session.authorized(
    (api, sessionToken) =>
        api.stream(path, bearer: sessionToken, headers: {'range': ?range}),
  );

  @override
  void dispose() {
    _stopSaving();
    _time?.playing(null);
    _disposed = true;
    _clearSleep();
    _preferences.removeListener(_preferencesChanged);
    _engine.status.removeListener(_engineChanged);
    unawaited(_lost.cancel());
    unawaited(_engine.dispose());
    super.dispose();
  }
}
