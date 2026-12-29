import 'dart:math' as math;

import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/music_queue.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_music_source.dart';

void main() {
  final source = FakeMusicSource('a');

  MusicTrack track(int id) => MusicTrack(
    id: id,
    title: 'Track $id',
    albumId: 1,
    discNumber: null,
    trackNumber: id,
    durationMs: 1000,
    artists: const [],
  );

  List<int> ids(Iterable<QueueEntry> entries) => [
    for (final entry in entries) int.parse(entry.track.key),
  ];

  MusicQueue queueOf(List<int> tracks, {int start = 0, int seed = 1}) =>
      MusicQueue(
        [for (final id in tracks) track(id)],
        from: source,
        start: start,
        random: math.Random(seed),
      );

  test('holds the tracks in their order, from the one at start', () {
    final queue = queueOf([1, 2, 3, 4], start: 1);

    expect(ids(queue.entries), [1, 2, 3, 4]);
    expect(queue.index, 1);
    expect(queue.current.track.key, '2');
    expect(ids(queue.upNext), [3, 4]);
    expect(queue.shuffled, isFalse);
    expect(queue.repeat, QueueRepeat.off);
  });

  test('refuses no tracks, and a start outside them', () {
    expect(() => MusicQueue(const [], from: source), throwsArgumentError);
    expect(() => queueOf([1, 2], start: 2), throwsRangeError);
    expect(() => queueOf([1, 2], start: -1), throwsRangeError);
  });

  test('a track twice is two entries, told apart', () {
    final queue = queueOf([1, 1]);

    expect(ids(queue.entries), [1, 1]);
    expect(identical(queue.entries[0], queue.entries[1]), isFalse);
  });

  test(
    'next and previous stop at the ends, and wrap round while it repeats all',
    () {
      final queue = queueOf([1, 2, 3]);

      expect(queue.previousIndex, isNull);
      expect(queue.nextIndex, 1);
      queue.moveTo(2);
      expect(queue.nextIndex, isNull);
      expect(queue.previousIndex, 1);

      queue.repeat = QueueRepeat.all;
      expect(queue.nextIndex, 0);
      queue.moveTo(0);
      expect(queue.previousIndex, 2);

      queue.repeat = QueueRepeat.one;
      expect(queue.previousIndex, isNull, reason: 'one plays its own track');
    },
  );

  test('moving to a place outside the entries is refused', () {
    final queue = queueOf([1, 2]);

    expect(() => queue.moveTo(2), throwsRangeError);
    expect(queue.index, 0);
  });

  test('shuffling keeps the track playing first and every other track once; off puts the order '
      'back with that track where it was', () {
    final queue = queueOf([1, 2, 3, 4, 5, 6, 7, 8], start: 3, seed: 7)
      ..shuffle(on: true);

    expect(queue.shuffled, isTrue);
    expect(queue.index, 0);
    expect(queue.current.track.key, '4');
    expect(ids(queue.upNext).toSet(), {1, 2, 3, 5, 6, 7, 8});
    expect(queue.entries, hasLength(8));
    expect(
      ids(queue.upNext),
      isNot([1, 2, 3, 5, 6, 7, 8]),
      reason: 'seed 7 shuffles them',
    );

    queue
      ..moveTo(5)
      ..shuffle(on: false);
    final playing = queue.current.track.key;
    expect(ids(queue.entries), [1, 2, 3, 4, 5, 6, 7, 8]);
    expect(queue.current.track.key, playing);
    expect(queue.index, int.parse(playing) - 1);
  });

  test('shuffling to the way it is already changes nothing', () {
    final queue = queueOf([1, 2, 3], start: 2)..shuffle(on: false);

    expect(ids(queue.entries), [1, 2, 3]);
    expect(queue.index, 2);
  });

  test('play next puts tracks right after the one playing, also where they come back once the '
      'shuffle is off', () {
    final queue = queueOf([1, 2, 3, 4], seed: 3)
      ..moveTo(1)
      ..playNext([track(9), track(10)], from: source);

    expect(ids(queue.entries), [1, 2, 9, 10, 3, 4]);
    expect(queue.current.track.key, '2');

    queue.shuffle(on: true);
    final playing = queue.current.track.key;
    queue.playNext([track(11)], from: source);
    expect(queue.upNext.first.track.key, '11');

    queue.shuffle(on: false);
    expect(
      ids(queue.entries),
      [1, 2, 9, 10, 3, 4]
        ..insert([1, 2, 9, 10, 3, 4].indexOf(int.parse(playing)) + 1, 11),
    );
  });

  test('add puts tracks at the end, shuffled or not', () {
    final queue = queueOf([1, 2])..add([track(3)], from: source);
    expect(ids(queue.entries), [1, 2, 3]);

    queue
      ..shuffle(on: true)
      ..add([track(4)], from: source);
    expect(queue.entries.last.track.key, '4');
    queue.shuffle(on: false);
    expect(ids(queue.entries), [1, 2, 3, 4]);
  });

  test('remove takes out only the entry given, of those coming up', () {
    final queue = queueOf([1, 2, 1, 3]);
    final secondOne = queue.entries[2];

    queue.remove(secondOne);

    expect(ids(queue.entries), [1, 2, 3]);
    expect(
      queue.current.track.key,
      '1',
      reason: 'the first entry of track 1 stays',
    );
    queue.shuffle(on: true);
    queue.shuffle(on: false);
    expect(ids(queue.entries), [
      1,
      2,
      3,
    ], reason: 'gone from the given order too');
  });

  test(
    'the entry playing, one before it, and one not in the queue are refused',
    () {
      final queue = queueOf([1, 2, 3], start: 1);

      expect(() => queue.remove(queue.current), throwsArgumentError);
      expect(() => queue.remove(queue.entries.first), throwsArgumentError);
      expect(
        () => queue.remove(QueueEntry(track(3), source)),
        throwsArgumentError,
      );
      expect(ids(queue.entries), [1, 2, 3]);
    },
  );

  test('the lists it answers can not be changed from outside', () {
    final queue = queueOf([1, 2]);

    expect(
      () => queue.entries.add(QueueEntry(track(3), source)),
      throwsUnsupportedError,
    );
    expect(() => queue.upNext.clear(), throwsUnsupportedError);
  });
}
