import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/music_queue.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/time_log.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/book_server_player.dart';
import '../support/downloads_server.dart';
import '../support/fake_audio_engine.dart';
import '../support/fake_audiobook.dart';
import '../support/fake_music_source.dart';
import '../support/fake_server.dart';
import '../support/memory_preferences_store.dart';
import '../support/recording_time_log.dart';
import '../support/music_server.dart';
import '../support/screens.dart';

void main() {
  late SessionController session;
  const dune = Book(id: 5, title: 'Dune', format: BookFormat.audioFolder);
  const hyperion = Book(id: 6, title: 'Hyperion', format: BookFormat.audio);

  Map<String, Object?> track(int number, int? ms) => {
    'number': number,
    'file_name': '0$number.flac',
    'duration_ms': ms,
  };
  Map<String, Object?> chapter(int track, int start, String? name) => {
    'track': track,
    'start_ms': start,
    'name': name,
  };

  /// Three tracks of 1, 2 and 3 s; the first two marked by their titles, the third with two
  /// chapters of its own, one without a name.
  final threeTracks = {
    'tracks': [track(1, 1000), track(2, 2000), track(3, 3000)],
    'chapters': [
      chapter(1, 0, 'Opening'),
      chapter(2, 0, 'Arrakis'),
      chapter(3, 0, null),
      chapter(3, 1500, 'Dune'),
    ],
  };

  /// Two tracks of a minute each: the first one chapter, the second two, the last from its 30 s.
  final twoMinutes = {
    'tracks': [track(1, 60000), track(2, 60000)],
    'chapters': [
      chapter(1, 0, 'A'),
      chapter(2, 0, 'B'),
      chapter(2, 30000, 'C'),
    ],
  };

  /// A book's details as the server answers them: [durationMs] long, with the user's [place] in it.
  Map<String, Object?> details({
    int? durationMs,
    Place? place,
    bool finished = false,
  }) => {
    'series': 4,
    'reading_mode': 'ltr',
    'format': 'audio_folder',
    'duration_ms': durationMs,
    'progress': {
      if (place != null) ...{'position': place.position, 'total': place.total},
      'finished': finished,
    },
  };

  late FakeAudioEngine engine;
  late FakeAudioFocus focus;
  late PreferencesController preferences;

  /// A server that answers each book's tracks from [tracks] and its details from [known], by its
  /// id — holding book 5's tracks back until [hold] — and takes every place saved.
  FakeServer audioServer(
    Map<int, Object?> tracks, {
    Map<int, Object?> known = const {},
    Future<void>? hold,
  }) => bookServer((request) async {
    final segments = request.url.pathSegments;
    final id = int.parse(segments[3]);
    if (segments.length == 4) {
      return switch (known[id]) {
        final answer? => jsonAnswer(answer),
        null => notFound(),
      };
    }
    if (segments.last == 'progress') {
      return jsonAnswer({'finished': false});
    }
    if (id == 5) {
      await hold;
    }
    return switch (tracks[id]) {
      final answer? => jsonAnswer(answer),
      null => notFound(),
    };
  });

  /// A player signed in to [audioServer], with [kept] as the device's preferences.
  Future<(AudiobookPlayer, FakeServer)> start(
    Map<int, Object?> tracks, {
    Map<int, Object?> known = const {},
    Future<void>? hold,
    Preferences? kept,
    TimeLog? timeLog,
  }) async {
    engine = FakeAudioEngine();
    focus = FakeAudioFocus();
    preferences = PreferencesController(
      store: MemoryPreferencesStore()..preferences = kept,
    );
    await preferences.load();
    final server = audioServer(tracks, known: known, hold: hold);
    session = await signedInSession(server);
    final player = AudiobookPlayer(
      engine: engine,
      focus: focus,
      preferences: preferences,
      timeLog: timeLog,
    );
    addTearDown(player.dispose);
    return (player, server);
  }

  /// The sound levels the engine was given, in order.
  List<String> volumes() => [
    for (final call in engine.calls)
      if (call.startsWith('volume')) call,
  ];

  const second = Duration(seconds: 1);

  test("opens a book's tracks in play order, from the server with the session, paused at its "
      'start', () async {
    final (player, server) = await start({5: threeTracks});
    final loading = <bool>[];
    player.addListener(() => loading.add(player.loading));

    await player.openBook(session, dune);

    final request = server.requests.singleWhere(
      (request) => request.url.path.endsWith('/tracks'),
    );
    expect(request.url.path, '/api/v1/books/5/tracks');
    expect(request.headers['authorization'], 'Bearer session-1');
    expect(engine.calls, [
      'open /api/v1/books/5/tracks/1,/api/v1/books/5/tracks/2,/api/v1/books/5/tracks/3 at 0/0',
    ]);
    expect(loading.first, isTrue);
    expect(player.loading, isFalse);
    expect(
      (player.serverBook, player.failed, player.playing),
      (dune, false, false),
    );
  });

  test('its place runs over the tracks as one timeline, and its length is theirs added up', () async {
    final (player, _) = await start({5: threeTracks});
    await player.openBook(session, dune);

    expect(
      (player.position, player.length),
      (Duration.zero, const Duration(seconds: 6)),
    );
    engine.report(position: const Duration(milliseconds: 400));
    expect(player.position, const Duration(milliseconds: 400));
    engine.report(track: 1, position: const Duration(milliseconds: 500));
    expect(player.position, const Duration(milliseconds: 1500));
    engine.report(track: 2, position: const Duration(milliseconds: 2999));
    expect(player.position, const Duration(milliseconds: 5999));
  });

  test("its chapters lie on the book's timeline, numbered in its order; the one playing is the "
      'last to start at or before its place', () async {
    final (player, _) = await start({5: threeTracks});
    await player.openBook(session, dune);

    expect(player.chapters, [
      (number: 1, start: Duration.zero, name: 'Opening'),
      (number: 2, start: const Duration(seconds: 1), name: 'Arrakis'),
      (number: 3, start: const Duration(seconds: 3), name: null),
      (number: 4, start: const Duration(milliseconds: 4500), name: 'Dune'),
    ]);
    for (final (track, ms, number) in [
      (0, 0, 1),
      (0, 999, 1),
      (1, 0, 2),
      (2, 0, 3),
      (2, 1499, 3),
      (2, 1500, 4),
      (2, 3000, 4),
    ]) {
      engine.report(
        track: track,
        position: Duration(milliseconds: ms),
      );
      expect(player.chapter?.number, number, reason: '$track/$ms');
    }
  });

  test(
    'a book whose first chapter starts later is in none before it',
    () async {
      final (player, _) = await start({
        5: {
          'tracks': [track(1, 5000)],
          'chapters': [chapter(1, 2000, 'Late')],
        },
      });
      await player.openBook(session, dune);

      expect(player.chapter, isNull);
      engine.report(position: const Duration(seconds: 2));
      expect(player.chapter?.name, 'Late');
    },
  );

  test("a track whose length the server couldn't read counts as none until the engine reaches it, "
      'and then moves what comes after', () async {
    final (player, _) = await start({
      5: {
        'tracks': [track(1, 1000), track(2, null), track(3, 3000)],
        'chapters': [
          chapter(1, 0, 'A'),
          chapter(2, 0, 'B'),
          chapter(3, 0, 'C'),
        ],
      },
    });
    await player.openBook(session, dune);

    expect(player.length, const Duration(seconds: 4));
    expect(
      [for (final c in player.chapters) c.start.inMilliseconds],
      [0, 1000, 1000],
    );

    engine.report(track: 1, length: const Duration(seconds: 2));

    expect(player.length, const Duration(seconds: 6));
    expect(
      [for (final c in player.chapters) c.start.inMilliseconds],
      [0, 1000, 3000],
    );
    engine.report(track: 2, position: const Duration(milliseconds: 10));
    expect(player.position, const Duration(milliseconds: 3010));
  });

  test('a track whose length the server read keeps it, whatever the engine reports', () async {
    final (player, _) = await start({5: threeTracks});
    await player.openBook(session, dune);

    engine.report(track: 1, length: const Duration(seconds: 9));

    expect(player.length, const Duration(seconds: 6));
  });

  test("a place to go to in the whole book is found in its track: within the track playing, "
      'across tracks, and held within the book', () async {
    final (player, _) = await start({5: threeTracks});
    await player.openBook(session, dune);
    engine.calls.clear();

    for (final ms in [500, 999, 1000, 2999, 3000, 5999, 6000, 9000, -100]) {
      await player.seek(Duration(milliseconds: ms));
    }

    expect(engine.calls, [
      'seek 0/500',
      'seek 0/999',
      'seek 1/0',
      'seek 1/1999',
      'seek 2/0',
      'seek 2/2999',
      'seek 2/3000',
      'seek 2/3000',
      'seek 0/0',
    ]);
  });

  test(
    'a skip goes forward or back from the place, held within the book',
    () async {
      final (player, _) = await start({5: threeTracks});
      await player.openBook(session, dune);
      engine
        ..report(track: 1, position: const Duration(milliseconds: 1500))
        ..calls.clear();

      await player.skip(const Duration(milliseconds: 1000));
      await player.skip(const Duration(seconds: -15));
      await player.skip(const Duration(seconds: 30));

      expect(engine.calls, ['seek 2/500', 'seek 0/0', 'seek 2/3000']);
    },
  );

  test(
    'a book opened at a place opens at its track and the place in it',
    () async {
      final (player, _) = await start({5: threeTracks});

      await player.openBook(
        session,
        dune,
        start: const Duration(milliseconds: 4200),
      );

      expect(engine.calls.single, endsWith(' at 2/1200'));
      expect(player.position, const Duration(milliseconds: 4200));
    },
  );

  test("a book in one file is its own track", () async {
    final (player, _) = await start({
      6: {
        'tracks': [track(1, 3128)],
        'chapters': [chapter(1, 0, 'Opening'), chapter(1, 1000, 'Arrakis')],
      },
    });

    await player.openBook(session, hyperion);

    expect(engine.calls, ['open /api/v1/books/6/tracks/1 at 0/0']);
    expect(player.length, const Duration(milliseconds: 3128));
  });

  test('play takes the audio focus first; losing it pauses', () async {
    final (player, _) = await start({5: threeTracks});
    await player.openBook(session, dune);
    engine.calls.clear();

    await player.play();
    expect(focus.taken, 1);
    expect(engine.calls, ['play']);
    expect(player.playing, isTrue);

    focus.lose();
    await pumpEventQueue();

    expect(engine.calls, ['play', 'pause']);
    expect(player.playing, isFalse);
  });

  test('before a book loads, play, seek and skip do nothing', () async {
    final (player, _) = await start({});

    await player.play();
    await player.seek(const Duration(seconds: 1));
    await player.skip(const Duration(seconds: 30));

    expect(engine.calls, isEmpty);
    expect(focus.taken, 0);
    expect(
      (player.position, player.length, player.chapter),
      (Duration.zero, null, null),
    );
  });

  test("a book whose tracks don't load, or that has none, failed; so did one the engine couldn't "
      'play', () async {
    final (player, _) = await start({
      6: {'tracks': [], 'chapters': []},
    });

    await player.openBook(session, dune);
    expect((player.failed, player.loading), (true, false));
    expect(engine.calls, isEmpty);

    await player.openBook(session, hyperion);
    expect(player.failed, isTrue);
    expect(engine.calls, isEmpty);

    final (other, _) = await start({5: threeTracks});
    await other.openBook(session, dune);
    expect(other.failed, isFalse);
    engine.report(failed: true);
    expect(other.failed, isTrue);
  });

  test('the book loaded opens once; another takes its place, and one that failed loads again', () async {
    final (player, server) = await start({
      5: threeTracks,
      6: {
        'tracks': [track(1, 3128)],
        'chapters': [],
      },
    });

    int tracksAsked() => server.requests
        .where((request) => request.url.path.endsWith('/tracks'))
        .length;

    await player.openBook(session, dune);
    await player.openBook(session, dune);
    expect(tracksAsked(), 1);

    await player.openBook(session, hyperion);
    expect(player.serverBook, hyperion);
    expect(engine.calls.last, 'open /api/v1/books/6/tracks/1 at 0/0');

    engine.report(failed: true);
    await player.openBook(session, hyperion);
    expect(tracksAsked(), 3);
  });

  test("a book opened while another's tracks are on their way takes its place; the earlier answer "
      'is dropped', () async {
    final hold = Completer<void>();
    final (player, _) = await start({
      5: threeTracks,
      6: {
        'tracks': [track(1, 3128)],
        'chapters': [],
      },
    }, hold: hold.future);

    final first = player.openBook(session, dune);
    await pumpEventQueue();
    await player.openBook(session, hyperion);
    hold.complete();
    await first;

    expect(player.serverBook, hyperion);
    expect(engine.calls, ['open /api/v1/books/6/tracks/1 at 0/0']);
    expect(
      (player.loading, player.length),
      (false, const Duration(milliseconds: 3128)),
    );
  });

  test('the engine fetches a track from the server with the session, asking for the range it '
      'wants', () async {
    final (player, server) = await start({5: threeTracks});
    await player.openBook(session, dune);

    final answer = await engine.fetch!(
      'GET',
      '/api/v1/books/5/tracks/2',
      range: 'bytes=100-',
    );
    await answer.stream.drain<void>();

    final request = server.requests.last;
    expect(request.url.path, '/api/v1/books/5/tracks/2');
    expect(request.headers['authorization'], 'Bearer session-1');
    expect(request.headers['range'], 'bytes=100-');
  });

  test("a book's playing time is measured in real time, pauses and loading left out", () async {
    final log = RecordingTimeLog();
    final (player, _) = await start({
      5: threeTracks,
      6: twoMinutes,
    }, timeLog: log);
    await player.openBook(session, dune);
    log.pass(const Duration(minutes: 1));

    engine.report(playing: true);
    log.pass(const Duration(minutes: 3));
    engine.report(track: 1, position: second);
    engine.report(playing: false);
    log.pass(const Duration(hours: 1));
    engine.report(playing: true);
    log.pass(const Duration(minutes: 2));
    await player.openBook(session, hyperion);
    engine.report(playing: false);
    log.pass(const Duration(minutes: 5));

    expect(log.added, [
      ((kind: TimedKind.book, id: 5), const Duration(minutes: 3)),
      ((kind: TimedKind.book, id: 5), const Duration(minutes: 2)),
    ]);
  });

  test("a queue's time is each track's own; closing ends it", () async {
    MusicTrack song(int id) => MusicTrack(
      id: id,
      title: 'Song $id',
      albumId: 1,
      discNumber: null,
      trackNumber: id,
      durationMs: 60000,
      artists: const [],
    );
    final log = RecordingTimeLog();
    final (player, _) = await start({}, timeLog: log);
    await player.playTracks([song(1), song(2)], from: BookServerMusic(session));
    engine.report(playing: true);
    log.pass(const Duration(minutes: 1));
    engine.report(track: 1);
    log.pass(const Duration(seconds: 30));
    await player.close();
    log.pass(const Duration(minutes: 5));

    expect(log.added, [
      ((kind: TimedKind.track, id: 1), const Duration(minutes: 1)),
      ((kind: TimedKind.track, id: 2), const Duration(seconds: 30)),
    ]);
  });

  test('every change of the engine reaches the listeners', () async {
    final (player, _) = await start({5: threeTracks});
    await player.openBook(session, dune);
    var heard = 0;
    player.addListener(() => heard++);

    engine.report(position: const Duration(milliseconds: 10));
    engine.report(buffering: true);
    expect((heard, player.buffering), (2, true));
    engine.report(completed: true);
    expect(player.completed, isTrue);
  });

  test('disposing the player disposes its engine, and it follows the speed no more', () async {
    final engine = FakeAudioEngine();
    final preferences = PreferencesController(store: MemoryPreferencesStore());
    session = await signedInSession(bookServer());
    final player = AudiobookPlayer(
      engine: engine,
      focus: FakeAudioFocus(),
      preferences: preferences,
    );

    player.dispose();
    await preferences.setAudiobookSpeed(150);

    expect(engine.calls, ['dispose']);
  });

  test('it plays at the speed kept from the start, and follows each change of it, telling its '
      'listeners', () async {
    final (player, _) = await start({
      5: threeTracks,
    }, kept: const Preferences(audiobookSpeed: 130));
    expect((engine.calls.single, player.rate), ('rate 1.3', 1.3));
    var heard = 0;
    player.addListener(() => heard++);

    await preferences.setAudiobookSpeed(200);
    await preferences.setHandedness(Handedness.left);
    await preferences.setAudiobookSpeed(100);

    expect(engine.calls, ['rate 1.3', 'rate 2.0', 'rate 1.0']);
    expect((heard, player.rate), (2, 1.0));
  });

  group('sleep timer', () {
    testWidgets('a time set counts down while the book plays, fades out over its last 10 s, then '
        'pauses and turns the sound back up', (tester) async {
      final (player, _) = await start({5: twoMinutes});
      await player.openBook(session, dune);
      await player.play();

      player.sleepAfter(const Duration(seconds: 30));
      expect(player.sleepLeft, const Duration(seconds: 30));
      await tester.pump(second * 20);
      expect(player.sleepLeft, second * 10);
      expect(volumes(), isEmpty, reason: 'full sound until the last 10 s');

      await tester.pump(second * 5);
      expect((player.sleepLeft, engine.volume), (second * 5, 0.5));

      await tester.pump(second * 5);
      expect(volumes(), [
        for (var quarter = 39; quarter > 0; quarter--) 'volume ${quarter / 40}',
        'volume 1.0',
      ]);
      expect(engine.calls.sublist(engine.calls.length - 2), [
        'pause',
        'volume 1.0',
      ], reason: 'paused before the sound comes back');
      expect((player.sleepLeft, player.playing), (null, false));

      await tester.pump(const Duration(minutes: 5));
      expect(engine.calls.where((call) => call == 'pause'), hasLength(1));
    });

    testWidgets('time counts only while the book plays', (tester) async {
      final (player, _) = await start({5: twoMinutes});
      await player.openBook(session, dune);

      player.sleepAfter(const Duration(seconds: 30));
      await tester.pump(const Duration(minutes: 1));
      expect(player.sleepLeft, const Duration(seconds: 30));

      await player.play();
      await tester.pump(second * 10);
      focus.lose();
      await tester.pump(const Duration(hours: 1));
      expect((player.sleepLeft, player.playing), (second * 20, false));

      await player.play();
      await tester.pump(second * 19);
      expect(player.playing, isTrue);
      await tester.pump(second);
      expect((player.sleepLeft, player.playing), (null, false));
    });

    testWidgets('another time set or turning it off puts the sound back up, and the count it '
        'replaces stops', (tester) async {
      final (player, _) = await start({5: twoMinutes});
      await player.openBook(session, dune);
      await player.play();

      player.sleepAfter(second * 15);
      await tester.pump(second * 10);
      expect(engine.volume, 0.5);
      player.sleepAfter(const Duration(minutes: 1));
      expect(engine.volume, 1);
      await tester.pump(second * 5);
      expect(player.sleepLeft, second * 55);

      player.sleepAfter(second * 5);
      await tester.pump(second);
      expect(engine.volume, 0.4);
      player.sleepOff();
      expect((player.sleepLeft, engine.volume), (null, 1.0));
      await tester.pump(const Duration(minutes: 2));
      expect(player.playing, isTrue);
      expect(engine.calls, isNot(contains('pause')));
    });

    testWidgets("at a chapter's end it fades out over the last 10 s before it, then pauses and "
        'turns the sound back up', (tester) async {
      final (player, _) = await start({5: twoMinutes});
      await player.openBook(session, dune);
      await player.play();
      engine.report(position: second * 5);

      player.sleepAtChapterEnd();
      expect((player.sleepsAtChapterEnd, player.sleepLeft), (true, null));
      engine.report(position: second * 45);
      expect(volumes(), isEmpty);
      engine.report(position: second * 55);
      expect(engine.volume, 0.5);
      engine.report(position: const Duration(milliseconds: 59750));
      expect(engine.volume, 0.025);

      engine.report(track: 1, position: Duration.zero);
      await tester.pump();
      expect(engine.calls.sublist(engine.calls.length - 2), [
        'pause',
        'volume 1.0',
      ]);
      expect((player.sleepsAtChapterEnd, player.playing), (false, false));
    });

    testWidgets('the fade runs 10 s however fast the book plays', (
      tester,
    ) async {
      final (player, _) = await start({
        5: twoMinutes,
      }, kept: const Preferences(audiobookSpeed: 200));
      await player.openBook(session, dune);
      await player.play();

      player.sleepAtChapterEnd();
      engine.report(position: second * 45);
      expect(engine.volume, 0.75);
    });

    testWidgets("in the last chapter it waits for the book's end", (
      tester,
    ) async {
      final (player, _) = await start({5: twoMinutes});
      await player.openBook(session, dune);
      await player.play();
      engine.report(track: 1, position: second * 35);

      player.sleepAtChapterEnd();
      engine.report(position: second * 55);
      expect(engine.volume, 0.5);
      engine.report(position: second * 60, playing: false, completed: true);
      await tester.pump();
      expect(player.sleepsAtChapterEnd, isFalse);
      expect(engine.calls.sublist(engine.calls.length - 2), [
        'pause',
        'volume 1.0',
      ]);
    });

    testWidgets('a seek waits for the end of the chapter it lands in, and a place reported from '
        "before a seek back doesn't end that one", (tester) async {
      final (player, _) = await start({5: twoMinutes});
      await player.openBook(session, dune);
      await player.play();
      engine.report(track: 1, position: second * 20);

      player.sleepAtChapterEnd();
      engine.reportSeeks = false;
      await player.seek(second * 10);
      engine.report(position: const Duration(milliseconds: 20250));
      expect(player.playing, isTrue, reason: 'B starts behind 1:20, not ahead');
      expect(volumes(), isEmpty);

      engine.report(track: 0, position: second * 10);
      engine.report(position: second * 59);
      expect(engine.volume, closeTo(0.1, 1e-9));
      engine.report(track: 1, position: Duration.zero);
      await tester.pump();
      expect(player.playing, isFalse);
    });

    testWidgets("opening another book ends a chapter's timer and puts the sound back up; a time "
        'counts on', (tester) async {
      final (player, _) = await start({5: twoMinutes, 6: threeTracks});
      await player.openBook(session, dune);
      engine.report(position: second * 55);
      player.sleepAtChapterEnd();
      expect(engine.volume, 0.5);

      await player.openBook(session, hyperion);
      expect((player.sleepsAtChapterEnd, engine.volume), (false, 1.0));

      player.sleepAfter(const Duration(minutes: 1));
      await player.openBook(session, dune);
      expect(player.sleepLeft, const Duration(minutes: 1));
    });

    testWidgets("before a book's tracks load, it has no chapter to wait for", (
      tester,
    ) async {
      final (player, _) = await start({5: twoMinutes});

      player.sleepAtChapterEnd();

      expect(player.sleepsAtChapterEnd, isFalse);
      expect(engine.calls, isEmpty);
    });

    testWidgets('disposing the player stops its count', (tester) async {
      final engine = FakeAudioEngine();
      session = await signedInSession(
        bookServer((_) async => jsonAnswer(twoMinutes)),
      );
      final player = AudiobookPlayer(
        engine: engine,
        focus: FakeAudioFocus(),
        preferences: PreferencesController(store: MemoryPreferencesStore()),
      );
      await player.openBook(session, dune);
      await player.play();
      player.sleepAfter(const Duration(minutes: 1));

      player.dispose();
      // The test fails on its own if a timer still runs once it ends.
    });
  });

  group('close', () {
    testWidgets(
      'stops and unloads the book, its sleep timer off and its sound back up',
      (tester) async {
        final (player, _) = await start({5: twoMinutes});
        await player.openBook(session, dune);
        await player.play();
        player.sleepAfter(second * 15);
        await tester.pump(second * 10);
        expect(engine.volume, 0.5);
        var heard = 0;
        player.addListener(() => heard++);

        await player.close();

        expect(engine.calls.sublist(engine.calls.length - 2), [
          'volume 1.0',
          'stop',
        ]);
        expect(heard, greaterThan(0));
        expect(player.serverBook, isNull);
        expect(player.chapters, isEmpty);
        expect(player.length, isNull);
        expect(player.position, Duration.zero);
        expect(player.sleepLeft, isNull);
        await tester.pump(const Duration(minutes: 1));
        expect(engine.calls, isNot(contains('pause')));
      },
    );

    test(
      'drops tracks still on their way, and the same book opens anew after',
      () async {
        final hold = Completer<void>();
        final (player, _) = await start({5: twoMinutes}, hold: hold.future);

        final opening = player.openBook(session, dune);
        await player.close();
        hold.complete();
        await opening;

        expect(engine.calls, ['stop']);
        expect((player.serverBook, player.loading), (null, false));

        await player.openBook(session, dune);
        expect(engine.calls.last, startsWith('open '));
        expect(player.serverBook, dune);
      },
    );

    test('with no book loaded, does nothing', () async {
      final (player, _) = await start({5: twoMinutes});

      await player.close();

      expect(engine.calls, isEmpty);
    });
  });

  group('progress', () {
    /// The bodies of the places saved for [book] on [server], in order.
    List<Object?> saves(FakeServer server, {Book book = dune}) => [
      for (final request in server.requests)
        if (request.url.path == '/api/v1/books/${book.id}/progress')
          jsonDecode(request.body),
    ];

    /// Dune's two minutes with the user's [place] in them, kept as two minutes long.
    Map<int, Object?> duneAt(Place? place, {bool finished = false}) => {
      5: details(durationMs: 120000, place: place, finished: finished),
    };

    /// Plays [seconds] on from [from] in the first track, the engine reporting its place each
    /// quarter of a second, as libmpv does.
    Future<void> playFor(
      WidgetTester tester,
      int seconds, {
      Duration from = Duration.zero,
    }) async {
      const quarter = Duration(milliseconds: 250);
      for (var tick = 1; tick <= seconds * 4; tick++) {
        await tester.pump(quarter);
        engine.report(position: from + quarter * tick);
      }
    }

    test("a book opens at the user's place, as the server keeps it in milliseconds of its "
        'length, and at a place given in its stead', () async {
      final (player, server) = await start(
        {5: threeTracks, 6: threeTracks},
        known: {
          5: details(durationMs: 6000, place: (position: 4200, total: 6000)),
          6: details(durationMs: 6000, place: (position: 1000, total: 6000)),
        },
      );

      await player.openBook(session, dune);
      expect(engine.calls.last, endsWith(' at 2/1200'));
      expect(player.position, const Duration(milliseconds: 4200));
      expect(
        server.requests.where(
          (request) => request.url.path == '/api/v1/books/5',
        ),
        hasLength(1),
      );

      await player.openBook(
        session,
        hyperion,
        start: const Duration(milliseconds: 2500),
      );
      expect(engine.calls.last, endsWith(' at 1/1500'));
    });

    test('a place counted out of another length opens in proportion, and one past the tracks '
        'at their end', () async {
      final (player, _) = await start(
        {5: threeTracks, 6: threeTracks},
        known: {
          5: details(durationMs: 6000, place: (position: 700, total: 1000)),
          6: details(durationMs: 9000, place: (position: 8000, total: 9000)),
        },
      );

      await player.openBook(session, dune);
      expect(player.position, const Duration(milliseconds: 4200));
      await player.openBook(session, hyperion);
      expect(player.position, const Duration(seconds: 6));
    });

    testWidgets(
      'while the book plays its place is saved every 15 s, the last one reported',
      (tester) async {
        final (player, server) = await start({
          5: twoMinutes,
        }, known: duneAt(null));
        await player.openBook(session, dune);
        await player.play();

        await playFor(tester, 14);
        expect(saves(server), isEmpty);
        await playFor(tester, 1, from: second * 14);
        expect(saves(server), [
          {'position': 14750, 'total': 120000},
        ]);
        await playFor(tester, 15, from: second * 15);
        expect(saves(server).last, {'position': 29750, 'total': 120000});
        expect(saves(server), hasLength(2));
      },
    );

    testWidgets('a pause saves the place at once — the one libmpv last reports as it pauses — and saves '
        'stop while it is paused', (tester) async {
      final (player, server) = await start({
        5: twoMinutes,
      }, known: duneAt(null));
      await player.openBook(session, dune);
      await player.play();
      await playFor(tester, 5);

      engine.report(
        position: const Duration(milliseconds: 5100),
        playing: false,
      );
      await tester.pump();
      expect(saves(server), [
        {'position': 5100, 'total': 120000},
      ]);
      await tester.pump(const Duration(minutes: 1));
      expect(saves(server), hasLength(1));
    });

    testWidgets('a seek while paused is saved once the place rests', (
      tester,
    ) async {
      final (player, server) = await start({
        5: twoMinutes,
      }, known: duneAt((position: 1000, total: 120000)));
      await player.openBook(session, dune);

      await player.seek(const Duration(seconds: 70));
      await tester.pump(second);
      await player.skip(-backStep);
      await tester.pump(second);
      expect(saves(server), isEmpty, reason: 'still moving');
      await tester.pump(second);

      expect(saves(server), [
        {'position': 55000, 'total': 120000},
      ]);
    });

    testWidgets(
      "a place past the length the server keeps is saved as its last millisecond",
      (tester) async {
        final (player, server) = await start(
          {5: twoMinutes},
          known: {5: details(durationMs: 100000)},
        );
        await player.openBook(session, dune);

        await player.seek(const Duration(seconds: 110));
        await tester.pump(second * 2);

        expect(saves(server), [
          {'position': 99999, 'total': 100000},
        ]);
      },
    );

    testWidgets('the end is saved at once, finished, the first time only', (
      tester,
    ) async {
      final (player, server) = await start({
        5: twoMinutes,
      }, known: duneAt((position: 110000, total: 120000)));
      await player.openBook(session, dune);
      await player.play();

      engine.report(
        track: 1,
        position: second * 60,
        playing: false,
        completed: true,
      );
      await tester.pump();
      expect(saves(server), [
        {
          'position': 119999,
          'total': 120000,
          'finished': true,
          'utc_offset': utcOffsetNow,
        },
      ]);
      engine.report(position: second * 60);
      await tester.pump(const Duration(minutes: 1));
      expect(saves(server), hasLength(1));

      await player.seek(const Duration(seconds: 30));
      await tester.pump(second * 2);
      expect(saves(server).last, {'position': 30000, 'total': 120000});
    });

    testWidgets(
      'a finished book opens at its start, and playing it again unmarks it',
      (tester) async {
        final (player, server) = await start({
          5: twoMinutes,
        }, known: duneAt((position: 119999, total: 120000), finished: true));
        await player.openBook(session, dune);
        expect(engine.calls.last, endsWith(' at 0/0'));

        await player.play();
        await playFor(tester, 2);
        await player.pause();
        await tester.pump();

        expect(saves(server), [
          {'position': 2000, 'total': 120000, 'finished': false},
        ]);
      },
    );

    testWidgets(
      'closing the book, or opening another, saves the place still waiting first',
      (tester) async {
        final (player, server) = await start(
          {5: twoMinutes, 6: twoMinutes},
          known: {...duneAt(null), 6: details(durationMs: 120000)},
        );
        await player.openBook(session, dune);
        await player.play();
        await playFor(tester, 3);

        await player.openBook(session, hyperion);
        await tester.pump();
        expect(saves(server), [
          {'position': 3000, 'total': 120000},
        ]);

        await player.play();
        await playFor(tester, 4);
        await player.close();
        await tester.pump(const Duration(minutes: 1));
        expect(saves(server, book: hyperion), [
          {'position': 4000, 'total': 120000},
        ]);
        expect(saves(server), hasLength(1));
      },
    );

    testWidgets('disposing the player saves the place still waiting', (
      tester,
    ) async {
      engine = FakeAudioEngine();
      final server = audioServer({5: twoMinutes}, known: duneAt(null));
      session = await signedInSession(server);
      final player = AudiobookPlayer(
        engine: engine,
        focus: FakeAudioFocus(),
        preferences: PreferencesController(store: MemoryPreferencesStore()),
      );
      await player.openBook(session, dune);
      await player.play();
      await playFor(tester, 3);

      player.dispose();
      await tester.pump(const Duration(minutes: 1));

      expect(saves(server), [
        {'position': 3000, 'total': 120000},
      ]);
    });

    testWidgets(
      "without the user's place the book opens at its start, and nothing is saved",
      (tester) async {
        final (player, server) = await start({5: twoMinutes});
        await player.openBook(session, dune);
        expect(engine.calls.last, endsWith(' at 0/0'));

        await player.play();
        await playFor(tester, 20);
        await player.seek(const Duration(seconds: 50));
        await player.pause();
        await player.close();
        await tester.pump(const Duration(minutes: 1));

        expect(saves(server), isEmpty);
      },
    );

    testWidgets('a book of no length known saves nothing', (tester) async {
      final (player, server) = await start(
        {
          5: {
            'tracks': [track(1, null)],
            'chapters': [],
          },
        },
        known: {5: details()},
      );
      await player.openBook(session, dune);

      await player.play();
      engine.report(length: second * 60);
      await playFor(tester, 3);
      await player.pause();
      engine.report(position: second * 60, completed: true);
      await tester.pump(const Duration(minutes: 1));

      expect(saves(server), isEmpty);
    });

    testWidgets(
      "a place libmpv reports while paused, no seek asked for, isn't saved",
      (tester) async {
        final (player, server) = await start({
          5: twoMinutes,
        }, known: duneAt((position: 30000, total: 120000)));
        await player.openBook(session, dune);

        engine.report(position: Duration.zero);
        await tester.pump(const Duration(minutes: 1));

        expect(saves(server), isEmpty);
      },
    );

    testWidgets("once another book is opened, the one before isn't saved, though it plays on "
        "while the other's tracks load", (tester) async {
      final hold = Completer<void>();
      final (player, server) = await start(
        {5: twoMinutes, 6: twoMinutes},
        known: {...duneAt(null), 6: details(durationMs: 120000)},
        hold: hold.future,
      );
      await player.openBook(session, hyperion);
      await player.play();
      await playFor(tester, 3);

      final opening = player.openBook(session, dune);
      await playFor(tester, 20, from: second * 3);
      hold.complete();
      await opening;
      await tester.pump(const Duration(minutes: 1));

      expect(saves(server, book: hyperion), [
        {'position': 3000, 'total': 120000},
      ]);
    });

    testWidgets("a book whose list loads after another was opened doesn't save its place over "
        "the other's", (tester) async {
      final (player, server) = await start(
        {5: twoMinutes, 6: twoMinutes},
        known: {...duneAt(null), 6: details(durationMs: 120000)},
      );
      final hold = Completer<void>();
      engine.holdOpen = hold.future;
      final first = player.openBook(session, dune);
      await tester.pump();
      engine.holdOpen = null;
      await player.openBook(session, hyperion);
      hold.complete();
      await first;

      await player.seek(const Duration(seconds: 40));
      await tester.pump(second * 2);

      expect(saves(server), isEmpty);
      expect(saves(server, book: hyperion), [
        {'position': 40000, 'total': 120000},
      ]);
    });

    testWidgets(
      "a book whose length the server doesn't keep counts its tracks' lengths",
      (tester) async {
        final (player, server) = await start(
          {5: twoMinutes},
          known: {5: details(place: (position: 30000, total: 120000))},
        );
        await player.openBook(session, dune);
        expect(engine.calls.last, endsWith(' at 0/30000'));

        await player.seek(const Duration(seconds: 90));
        await tester.pump(second * 2);

        expect(saves(server), [
          {'position': 90000, 'total': 120000},
        ]);
      },
    );
  });

  test('a book kept on the device plays from its files without the server, and its place waits '
      'there, where the book opens next', () async {
    const stored = ServedBook(
      10,
      'Berserk 4',
      series: 2,
      volume: 4,
      format: 'audio_folder',
    );
    var offline = false;
    final server = downloadsServer(
      books: [stored],
      answer: (request) async =>
          offline ? throw http.ClientException('Network is unreachable') : null,
    );
    final session = await signedInSession(server);
    final downloads = DownloadsController(
      session: session,
      account: AccountController(session: session)..load(),
      root: () async => downloadsFolder(),
    )..load();
    addTearDown(downloads.dispose);
    Future<void> until(bool Function() done) async {
      for (var wait = 0; !done(); wait++) {
        expect(wait, lessThan(1000), reason: 'still waiting');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    await until(() => downloads.ready);
    downloads.download([stored.book]);
    await until(() => downloads.count == 1);
    final copy = downloads.stored(10)!;
    engine = FakeAudioEngine();
    final player = AudiobookPlayer(
      engine: engine,
      focus: FakeAudioFocus(),
      preferences: PreferencesController(store: MemoryPreferencesStore()),
      downloads: downloads,
    );
    addTearDown(player.dispose);
    offline = true;
    final asked = server.requests.length;

    await player.openBook(session, stored.book);
    expect(engine.calls, [
      'open ${copy.trackFile(1).path},${copy.trackFile(2).path} at 0/0',
    ]);
    expect(engine.fetch, isNull);
    expect(player.length, const Duration(seconds: 2));

    await player.play();
    engine.report(position: const Duration(milliseconds: 500));
    await player.pause();
    await until(() => downloads.progressOf(10).place != null);
    expect(downloads.progressOf(10).place, (position: 500, total: 2000));
    expect(
      [
        for (final request in server.requests.skip(asked))
          if (request.url.path.contains('/tracks')) request.url.path,
      ],
      isEmpty,
      reason: 'its tracks come from the device',
    );

    await player.close();
    engine.calls.clear();
    await player.openBook(session, stored.book);
    expect(engine.calls.single, endsWith(' at 0/500'));
  });

  group("another server's book", () {
    test('opens at its own place, on one timeline with its chapters, and is fetched from its server '
        'alone', () async {
      final (player, server) = await start({});
      final before = server.requests.length;
      final emma = FakeAudiobook('jellyfin', 'e1', openedAt: 1500);

      await player.open(emma);

      expect(engine.calls.last, 'open /e1/a,/e1/b at 1/500');
      expect(player.book, emma);
      expect((player.length, player.chapter?.name), (second * 3, 'Two'));
      final answer = await engine.fetch!('GET', '/e1/b');
      expect(await answer.stream.bytesToString(), 'jellyfin/e1/b');
      expect(server.requests, hasLength(before));
    });

    test('its place goes to it alone: while it plays, at its end, and as it closes', () async {
      final (player, server) = await start({});
      final before = server.requests.length;
      final emma = FakeAudiobook('jellyfin', 'e1');
      await player.open(emma);

      await player.play();
      engine.report(position: const Duration(milliseconds: 400));
      await player.seek(const Duration(milliseconds: 2500));
      expect(emma.kept, containsAllInOrder(['400/3000', '2500/3000']));
      engine.report(completed: true, playing: false);
      expect(emma.kept.last, 'end 2999/3000');
      await player.close();

      expect(emma.kept.last, 'close');
      expect(server.requests, hasLength(before));
    });

    test('without its place it plays from the start, and keeps none', () async {
      final (player, _) = await start({});
      final emma = FakeAudiobook('jellyfin', 'e1', hasPlace: false);
      await player.open(emma);
      await player.play();
      engine.report(position: second);
      await player.close();

      expect(engine.calls, contains('open /e1/a,/e1/b at 0/0'));
      expect(emma.kept, isEmpty);
    });

    test('the same id on another server is another book; the same book stays as it is', () async {
      final (player, _) = await start({});
      final emma = FakeAudiobook('jellyfin', '5');
      await player.open(emma);
      final again = FakeAudiobook('jellyfin', '5');
      await player.open(again);
      expect(again.asked, isEmpty);

      final other = FakeAudiobook('emby', '5');
      await player.open(other);
      expect(player.book, other);
      expect(emma.kept, ['close']);
    });

    test("one that doesn't load says so, and opens once it does", () async {
      final (player, _) = await start({});
      final emma = FakeAudiobook('jellyfin', 'e1')
        ..failure = const ConnectionException('gone');
      await player.open(emma);
      expect((player.failed, player.loading), (true, false));

      emma.failure = null;
      await player.open(emma);
      expect(player.failed, isFalse);
    });

    test('counts no time on the book server', () async {
      final log = RecordingTimeLog();
      final (player, _) = await start({}, timeLog: log);
      await player.open(FakeAudiobook('jellyfin', '5'));
      engine.report(playing: true);
      log.pass(const Duration(minutes: 1));
      await player.close();

      expect(log.added, isEmpty);
    });
  });

  group('a queue', () {
    MusicTrack song(int id, {int? ms = 4000}) => MusicTrack(
      id: id,
      title: 'Song $id',
      albumId: 9,
      discNumber: null,
      trackNumber: id,
      durationMs: ms,
      artists: const [],
    );
    final songs = [song(1), song(2), song(3)];
    // Each its place in the list opened, then its track.
    String listOf(List<int> ids) =>
        [for (final (index, id) in ids.indexed) '/$index/$id'].join(',');

    /// A player like [start]'s, shuffling with [seed]; its book 5 is [threeTracks].
    Future<AudiobookPlayer> startQueue({
      int seed = 1,
      Preferences? kept,
      FakeServer? server,
    }) async {
      engine = FakeAudioEngine();
      focus = FakeAudioFocus();
      preferences = PreferencesController(
        store: MemoryPreferencesStore()..preferences = kept,
      );
      await preferences.load();
      session = await signedInSession(server ?? audioServer({5: threeTracks}));
      final player = AudiobookPlayer(
        engine: engine,
        focus: focus,
        preferences: preferences,
        random: math.Random(seed),
      );
      addTearDown(player.dispose);
      return player;
    }

    List<int> order(AudiobookPlayer player) => [
      for (final entry in player.queue!.entries) int.parse(entry.track.key),
    ];

    test('plays its tracks as one list from the server, from the one chosen, at the normal speed '
        'whatever the book speed', () async {
      final player = await startQueue(
        kept: const Preferences(audiobookSpeed: 150),
      );

      engine.calls.clear();

      await player.playTracks(songs, from: BookServerMusic(session), start: 1);

      expect(engine.calls, [
        'rate 1.0',
        'open ${listOf([1, 2, 3])} at 1/0',
        'play',
      ]);
      expect(engine.fetch, isNotNull, reason: 'from the server');
      expect(player.rate, 1.0);
      expect(focus.taken, 1);
      expect(player.loaded, isTrue);
      expect(player.serverBook, isNull);
      expect(player.track?.key, '2');
      expect(player.chapters, isEmpty);
    });

    test('no tracks loads nothing', () async {
      final player = await startQueue();

      await player.playTracks(const [], from: BookServerMusic(session));

      expect(player.loaded, isFalse);
      expect(engine.calls, isEmpty);
    });

    test('a track runs on its own timeline: its place, its length — the server\'s until the engine '
        'knows it — and a seek held within it', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session));

      expect(player.length, const Duration(seconds: 4));
      engine.report(
        track: 1,
        position: second,
        length: const Duration(seconds: 5),
      );
      expect(player.position, second);
      expect(player.length, const Duration(seconds: 5));

      await player.seek(const Duration(seconds: 9));
      expect(engine.calls.last, 'seek 1/5000');
      await player.seek(-second);
      expect(engine.calls.last, 'seek 1/0');
    });

    test('shuffled without a track chosen, it starts at any and plays every other once', () async {
      final player = await startQueue(seed: 4);

      await player.playTracks(
        [song(1), song(2), song(3), song(4), song(5)],
        from: BookServerMusic(session),
        shuffle: true,
      );

      final ids = order(player);
      expect(player.queue!.shuffled, isTrue);
      expect(player.queue!.index, 0);
      expect(ids.toSet(), {1, 2, 3, 4, 5});
      expect(engine.calls, contains('open ${listOf(ids)} at 0/0'));
    });

    test('follows the engine on to the next track', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session));

      engine.report(track: 1, position: Duration.zero);

      expect(player.queue!.index, 1);
      expect(player.track?.key, '2');
    });

    test(
      'repeating one, the track that ended plays again in place of the next',
      () async {
        final player = await startQueue();
        await player.playTracks(songs, from: BookServerMusic(session));
        player.setRepeat(QueueRepeat.one);
        engine.calls.clear();

        engine.report(track: 1, position: Duration.zero);

        expect(engine.calls, ['seek 0/0']);
        expect(player.queue!.index, 0);
      },
    );

    test('at the last track\'s end it stops; repeating all it starts over from the first, repeating '
        'one the last plays again', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session), start: 2);
      engine.calls.clear();

      engine.report(completed: true, playing: false);
      expect(engine.calls, isEmpty);

      player.setRepeat(QueueRepeat.all);
      engine.report(completed: false);
      engine.report(completed: true);
      await pumpEventQueue();
      expect(engine.calls, ['seek 0/0', 'play']);
      expect(player.queue!.index, 0);

      await player.playEntry(2);
      player.setRepeat(QueueRepeat.one);
      engine.calls.clear();
      engine.report(completed: true, playing: false);
      await pumpEventQueue();
      expect(engine.calls, ['seek 2/0', 'play']);
      expect(player.queue!.index, 2);
    });

    test('next goes to the next track, and after the last only while it repeats all', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session), start: 2);
      engine.calls.clear();

      await player.next();
      expect(engine.calls, isEmpty);

      player.setRepeat(QueueRepeat.all);
      await player.next();
      expect(engine.calls, ['seek 0/0']);
      expect(player.queue!.index, 0);
    });

    test('previous goes to the track before within its first seconds, else to the start of the one '
        'playing — the first\'s too', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session), start: 1);
      engine.calls.clear();

      engine.report(position: AudiobookPlayer.restartAfter + second);
      await player.previous();
      expect(engine.calls, ['seek 1/0']);
      expect(player.queue!.index, 1);

      await player.previous();
      expect(engine.calls.last, 'seek 0/0');
      expect(player.queue!.index, 0);

      await player.previous();
      expect(engine.calls.last, 'seek 0/0', reason: 'nothing before the first');
      expect(player.queue!.index, 0);
    });

    test(
      'a chosen entry plays from its start, also once the list has ended',
      () async {
        final player = await startQueue();
        await player.playTracks(songs, from: BookServerMusic(session));
        engine.report(completed: true, playing: false);
        engine.calls.clear();

        await player.playEntry(1);

        expect(engine.calls, ['seek 1/0', 'play']);
        expect(player.track?.key, '2');
      },
    );

    test('shuffling while it plays opens the new order at the same place in the same track and '
        'plays on; off puts the order back', () async {
      final player = await startQueue(seed: 2);
      await player.playTracks(
        [song(1), song(2), song(3), song(4)],
        from: BookServerMusic(session),
        start: 2,
      );
      engine.report(position: second);
      engine.calls.clear();

      await player.setShuffle(on: true);

      final shuffled = order(player);
      expect(shuffled.first, 3);
      expect(engine.calls, ['open ${listOf(shuffled)} at 0/1000', 'play']);

      engine.report(position: const Duration(seconds: 2));
      engine.calls.clear();
      await player.setShuffle(on: false);
      expect(engine.calls, [
        'open ${listOf([1, 2, 3, 4])} at 2/2000',
        'play',
      ]);
    });

    test('a paused queue reopened stays paused', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session));
      await player.pause();
      engine.calls.clear();

      await player.addToQueue([song(4)], from: BookServerMusic(session));

      expect(engine.calls, [
        'open ${listOf([1, 2, 3, 4])} at 0/0',
      ]);
    });

    test(
      'play next, add to queue and remove change the list the engine plays',
      () async {
        final player = await startQueue();
        await player.playTracks(songs, from: BookServerMusic(session));

        await player.playNext([song(7)], from: BookServerMusic(session));
        expect(order(player), [1, 7, 2, 3]);
        await player.addToQueue([song(8)], from: BookServerMusic(session));
        expect(order(player), [1, 7, 2, 3, 8]);
        await player.removeFromQueue(player.queue!.entries[2]);
        expect(order(player), [1, 7, 3, 8]);
        expect(
          engine.calls.where((call) => call.startsWith('open')).last,
          'open ${listOf([1, 7, 3, 8])} at 0/0',
        );
      },
    );

    test('play next and add to queue without a queue play the tracks as one, in place of a book', () async {
      final player = await startQueue();
      await player.openBook(session, dune);

      await player.playNext([song(7)], from: BookServerMusic(session));

      expect(player.serverBook, isNull);
      expect(order(player), [7]);
      expect(engine.calls.last, 'play');
    });

    test('a book after a queue unloads the queue and plays at the book speed again; a queue after a '
        'book unloads the book', () async {
      final player = await startQueue(
        kept: const Preferences(audiobookSpeed: 150),
      );
      await player.openBook(session, dune);
      expect(player.rate, 1.5);

      await player.playTracks(songs, from: BookServerMusic(session));
      expect(player.serverBook, isNull);
      expect(player.rate, 1.0);
      expect(engine.calls, contains('rate 1.0'));

      await player.openBook(session, dune);
      expect(player.queue, isNull);
      expect(player.track, isNull);
      expect(player.serverBook, dune);
      expect(player.rate, 1.5);
      expect(engine.calls.last, startsWith('open /api/v1/books/5/'));
    });

    test('a book\'s speed changed while a queue plays leaves the queue at the normal speed', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session));
      engine.calls.clear();

      await preferences.setAudiobookSpeed(200);

      expect(player.rate, 1.0);
      expect(engine.calls, isNot(contains('rate 2.0')));
    });

    test('closing unloads the queue', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session));

      await player.close();

      expect(player.loaded, isFalse);
      expect(player.queue, isNull);
      expect(engine.calls.last, 'stop');
    });

    test('the sleep timer set for the end of a track pauses as the next one starts, and lets a '
        'repeated track play no more', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session));

      player.sleepAtChapterEnd();
      expect(player.sleepsAtChapterEnd, isTrue);
      engine.report(track: 1, position: Duration.zero);
      await pumpEventQueue();

      expect(engine.calls.last, 'pause');
      expect(player.sleepsAtChapterEnd, isFalse);
      expect(player.track?.key, '2');

      await player.play();
      player
        ..setRepeat(QueueRepeat.one)
        ..sleepAtChapterEnd();
      engine.calls.clear();
      engine.report(track: 2, position: Duration.zero);
      await pumpEventQueue();
      expect(engine.calls, isNot(contains('seek 1/0')));
      expect(engine.calls, contains('pause'));
    });

    test('a sleep timer waiting for a track\'s end ends with a new queue; one counting time counts '
        'on', () async {
      final player = await startQueue();
      await player.playTracks(songs, from: BookServerMusic(session));
      player.sleepAtChapterEnd();

      await player.playTracks(songs, from: BookServerMusic(session));
      expect(player.sleepsAtChapterEnd, isFalse);

      player.sleepAfter(const Duration(minutes: 5));
      await player.playTracks(songs, from: BookServerMusic(session));
      expect(player.sleepLeft, const Duration(minutes: 5));
    });

    group('of several servers', () {
      final plex = FakeMusicSource('plex');
      final jellyfin = FakeMusicSource('jellyfin');
      setUp(() {
        for (final source in [plex, jellyfin]) {
          source.asked.clear();
          source.failure = null;
        }
      });

      /// What the engine gets for the [index]th path of the last list it opened.
      Future<String> played(int index, {String? range}) async {
        final paths = engine.calls
            .lastWhere((call) => call.startsWith('open'))
            .split(' ')[1]
            .split(',');
        final answer = await engine.fetch!('GET', paths[index], range: range);
        return answer.stream.bytesToString();
      }

      test('each track is asked of its own server alone, also where the ids are the same, with '
          'the range the engine wants', () async {
        final player = await startQueue();
        await player.playTracks(const [FakeTrack('1', 'A')], from: plex);
        await player.addToQueue(const [FakeTrack('1', 'B')], from: jellyfin);

        expect(await played(0, range: 'bytes=5-'), 'plex 1');
        expect(plex.asked, ['GET 1 bytes=5-']);
        expect(jellyfin.asked, isEmpty);
        expect(await played(1), 'jellyfin 1');
        expect(plex.asked, hasLength(1));
        expect(jellyfin.asked, ['GET 1 null']);
      });

      test("the book server's own track goes to it with the session, and to no other", () async {
        final server = MusicServer().server;
        final player = await startQueue(server: server);
        await player.playTracks([song(2)], from: BookServerMusic(session));
        await player.addToQueue(const [FakeTrack('2', 'B')], from: plex);

        expect(await played(0), 'song 2');
        expect(
          server.requests.last.headers['authorization'],
          startsWith('Bearer '),
        );
        expect(plex.asked, isEmpty);
      });

      test('a shuffled queue and one with a track taken out still reach the right server', () async {
        final player = await startQueue();
        await player.playTracks(const [
          FakeTrack('1', 'A'),
          FakeTrack('2', 'B'),
          FakeTrack('3', 'C'),
        ], from: plex);
        await player.playNext(const [
          FakeTrack('1', 'D'),
          FakeTrack('2', 'E'),
        ], from: jellyfin);
        await player.setShuffle(on: true);
        await player.removeFromQueue(player.queue!.upNext.first);

        for (final (index, entry) in player.queue!.entries.indexed) {
          expect(await played(index), '${entry.source.id} ${entry.track.key}');
        }
      });

      test('it repeats from the last server to the first', () async {
        final player = await startQueue();
        await player.playTracks(const [FakeTrack('1', 'A')], from: plex);
        await player.addToQueue(const [FakeTrack('1', 'B')], from: jellyfin);
        player.setRepeat(QueueRepeat.all);
        engine.report(track: 1, position: Duration.zero);
        expect(player.queue!.current.source, jellyfin);

        await player.next();

        expect(player.queue!.current.source, plex);
        expect(engine.calls.last, 'seek 0/0');
      });

      test("a server that doesn't answer fails its own track alone", () async {
        final player = await startQueue();
        await player.playTracks(const [FakeTrack('1', 'A')], from: plex);
        await player.addToQueue(const [FakeTrack('1', 'B')], from: jellyfin);
        plex.failure = const ConnectionException('gone');

        await expectLater(played(0), throwsA(isA<ConnectionException>()));
        expect(await played(1), 'jellyfin 1');
      });

      test('a path that names no track of the list is refused, and asked of nobody', () async {
        final player = await startQueue();
        await player.playTracks(const [FakeTrack('1', 'A')], from: plex);

        for (final path in ['/1/1', '/-1/1', '/x', '/', '/api/v1/account']) {
          expect(() => engine.fetch!('GET', path), throwsFormatException);
        }
        expect(plex.asked, isEmpty);
      });

      test('an id with a slash stays one part of its path', () async {
        final player = await startQueue();
        await player.playTracks(const [FakeTrack('a/b?c', 'A')], from: plex);

        expect(engine.calls, contains('open /0/a%2Fb%3Fc at 0/0'));
        expect(await played(0), 'plex a/b?c');
      });

      test('the track playing is known by its server too', () async {
        final player = await startQueue();
        const track = FakeTrack('1', 'A');
        await player.playTracks(const [track], from: plex);

        expect(player.isPlaying(track, plex), isTrue);
        expect(player.isPlaying(track, jellyfin), isFalse);
        await player.close();
        expect(player.isPlaying(track, plex), isFalse);
      });
    });
  });

  test("another server's track counts no time on the book server", () async {
    final log = RecordingTimeLog();
    final (player, _) = await start({}, timeLog: log);
    await player.playTracks(const [
      FakeTrack('1', 'A'),
    ], from: FakeMusicSource('plex'));
    engine.report(playing: true);
    log.pass(const Duration(minutes: 1));
    await player.close();

    expect(log.added, isEmpty);
  });
}
