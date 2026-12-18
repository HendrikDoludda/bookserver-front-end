import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/progress_saver.dart';
import 'package:bookserver/data/session_controller.dart';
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

  /// Loads [paths] — paths on the book server, which [fetch] answers; without it, files on the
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

/// The audio book loaded, one for the whole app: its tracks as one timeline, from the first track's
/// start to the last one's end, with its chapters on it. It plays at the speed the preferences
/// keep, its sleep timer pauses it, and the user's place in it is saved on the server. A book kept
/// on the device plays from its files, its place kept there as well.
class AudiobookPlayer extends ChangeNotifier {
  AudiobookPlayer({
    required this.session,
    required this._engine,
    required this._focus,
    required this._preferences,
    this.downloads,
  }) {
    _engine.status.addListener(_engineChanged);
    _lost = _focus.lost.listen((_) => unawaited(pause()));
    _preferences.addListener(_preferencesChanged);
    _preferencesChanged();
  }

  /// How long the sleep timer fades the sound out before it pauses, in time passing at any speed.
  static const sleepFade = Duration(seconds: 10);

  // Short enough that the fade's steps aren't heard.
  static const _sleepTick = Duration(milliseconds: 250);

  /// How often the place is saved while the book plays.
  static const saveEvery = Duration(seconds: 15);

  final SessionController session;

  /// The books kept on the device; null keeps every book on the server.
  final DownloadsController? downloads;
  final AudioEngine _engine;
  final AudioFocus _focus;
  final PreferencesController _preferences;
  late final StreamSubscription<void> _lost;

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

  /// The book loaded; null before the first.
  Book? get book => _book;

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
    if (_tracks == null) {
      return Duration.zero;
    }
    final status = _status;
    return _starts[status.track.clamp(0, _starts.length - 1)] + status.position;
  }

  /// Its tracks' lengths added up — those known — and null while none is.
  Duration? get length => _starts.last > Duration.zero ? _starts.last : null;

  /// Its chapters, in its order.
  List<BookChapter> get chapters => _chapters;

  /// How long the sleep timer lets the book play on; null unless it counts time.
  Duration? get sleepLeft => _sleepLeft;

  /// The sleep timer pauses the book at the end of the chapter playing.
  bool get sleepsAtChapterEnd => _sleepChapter != null;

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
    if (_tracks == null) {
      return;
    }
    await _focus.take();
    await _engine.play();
  }

  Future<void> pause() => _engine.pause();

  /// Saves the place, stops the book and unloads it, its sleep timer off: no book is loaded after.
  Future<void> close() async {
    if (_book == null) {
      return;
    }
    _stopSaving();
    _opens++;
    _book = null;
    _tracks = null;
    _lengths = [];
    _measure();
    _loading = false;
    _failed = false;
    _clearSleep();
    _setVolume(1);
    notifyListeners();
    await _engine.stop();
  }

  /// Goes to [to] in the whole book, held within it.
  Future<void> seek(Duration to) async {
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
  }

  void _setVolume(double volume) {
    if (volume != _volume && !_disposed) {
      _volume = volume;
      unawaited(_engine.setVolume(volume));
    }
  }

  void _preferencesChanged() {
    final rate = _preferences.preferences.audiobookSpeed / 100;
    if (rate != _rate) {
      _rate = rate;
      unawaited(_engine.setRate(rate));
      notifyListeners();
    }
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

  void _engineChanged() {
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
    notifyListeners();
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
    _disposed = true;
    _clearSleep();
    _preferences.removeListener(_preferencesChanged);
    _engine.status.removeListener(_engineChanged);
    unawaited(_lost.cancel());
    unawaited(_engine.dispose());
    super.dispose();
  }
}
