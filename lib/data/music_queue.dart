import 'dart:math' as math;

import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/data/music_source.dart';

/// What a queue does at a track's end: plays on and stops after the last, starts over after the
/// last, or plays the same track again.
enum QueueRepeat { off, all, one }

/// One place in a queue. A track may be in a queue more than once, each time its own entry,
/// which tells it apart by identity.
class QueueEntry {
  QueueEntry(this.track, this.source);

  final Track track;

  /// The server [track] is on.
  final MusicSource source;
}

/// The tracks the player plays one after another: an album, a playlist or tracks added one by
/// one, in the order given or shuffled, with the one playing and what comes after it. It only
/// keeps the order; the player plays it. Its tracks may be on different servers.
class MusicQueue {
  /// [tracks], on the server [from], in their order, from the one at [start].
  MusicQueue(
    Iterable<Track> tracks, {
    required MusicSource from,
    int start = 0,
    math.Random? random,
  }) : _random = random ?? math.Random() {
    _given.addAll([for (final track in tracks) QueueEntry(track, from)]);
    if (_given.isEmpty) {
      throw ArgumentError.value(tracks, 'tracks', 'A queue holds a track.');
    }
    RangeError.checkValidIndex(start, _given, 'start');
    _order = [..._given];
    _index = start;
  }

  final math.Random _random;

  /// The entries in the order they were given, those added later where they went.
  final _given = <QueueEntry>[];

  /// The entries in the order they play: [_given]'s, or shuffled.
  var _order = <QueueEntry>[];
  var _index = 0;
  var _shuffled = false;

  var repeat = QueueRepeat.off;

  /// The entries in the order they play.
  List<QueueEntry> get entries => List.unmodifiable(_order);

  /// The place of the entry playing in [entries].
  int get index => _index;

  QueueEntry get current => _order[_index];

  /// The entries after the one playing, in the order they play.
  List<QueueEntry> get upNext => List.unmodifiable(_order.skip(_index + 1));

  bool get shuffled => _shuffled;

  /// The place in [entries] of the entry after the one playing: after the last, the first while
  /// the queue repeats all; null at the end.
  int? get nextIndex => _index + 1 < _order.length
      ? _index + 1
      : (repeat == QueueRepeat.all ? 0 : null);

  /// The place in [entries] of the entry before the one playing: before the first, the last
  /// while the queue repeats all; null at the start.
  int? get previousIndex => _index > 0
      ? _index - 1
      : (repeat == QueueRepeat.all ? _order.length - 1 : null);

  /// Makes the entry at [index] of [entries] the one playing.
  void moveTo(int index) {
    RangeError.checkValidIndex(index, _order, 'index');
    _index = index;
  }

  /// Shuffles every entry but the one playing, which then comes first; off, the order given
  /// comes back, the one playing where it was in it.
  void shuffle({required bool on}) {
    if (on == _shuffled) {
      return;
    }
    final playing = current;
    if (on) {
      final rest = [
        for (final entry in _given)
          if (!identical(entry, playing)) entry,
      ]..shuffle(_random);
      _order = [playing, ...rest];
      _index = 0;
    } else {
      _order = [..._given];
      _index = _order.indexWhere((entry) => identical(entry, playing));
    }
    _shuffled = on;
  }

  /// Puts [tracks], on the server [from], right after the one playing, in their order — shuffled
  /// or not.
  void playNext(Iterable<Track> tracks, {required MusicSource from}) {
    final added = [for (final track in tracks) QueueEntry(track, from)];
    final playing = current;
    _order.insertAll(_index + 1, added);
    final at = _given.indexWhere((entry) => identical(entry, playing));
    _given.insertAll(at + 1, added);
  }

  /// Puts [tracks], on the server [from], at the queue's end, in their order.
  void add(Iterable<Track> tracks, {required MusicSource from}) {
    final added = [for (final track in tracks) QueueEntry(track, from)];
    _order.addAll(added);
    _given.addAll(added);
  }

  /// Takes [entry], one of [upNext], out of the queue.
  void remove(QueueEntry entry) {
    final at = _order.indexWhere((one) => identical(one, entry));
    if (at <= _index) {
      throw ArgumentError.value(entry, 'entry', 'Not one coming up.');
    }
    _order.removeAt(at);
    _given.removeWhere((one) => identical(one, entry));
  }
}
