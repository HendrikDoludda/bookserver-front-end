import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_handler.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/book_server_player.dart';
import '../support/downloads_server.dart';
import '../support/fake_audio_engine.dart';
import '../support/fake_audiobook.dart';
import '../support/fake_server.dart';
import '../support/memory_preferences_store.dart';
import '../support/screens.dart';

void main() {
  late SessionController session;
  const dune = Book(
    id: 5,
    title: 'dune',
    displayTitle: 'Dune',
    format: BookFormat.audioFolder,
    author: 'Frank Herbert',
    seriesName: 'Dune Chronicles',
  );
  const hyperion = Book(id: 6, title: 'Hyperion', format: BookFormat.audio);

  Map<String, Object?> track(int number, int ms) => {
    'number': number,
    'file_name': '0$number.flac',
    'duration_ms': ms,
  };

  /// Two tracks of a minute each: the first one chapter, the second two, the last from its 30 s.
  final duneTracks = {
    'tracks': [track(1, 60000), track(2, 60000)],
    'chapters': [
      {'track': 1, 'start_ms': 0, 'name': 'A'},
      {'track': 2, 'start_ms': 0, 'name': 'B'},
      {'track': 2, 'start_ms': 30000, 'name': 'C'},
    ],
  };

  /// One track of a minute, without chapters.
  final hyperionTracks = {
    'tracks': [track(1, 60000)],
    'chapters': <Object?>[],
  };

  late FakeAudioEngine engine;
  late PreferencesController preferences;
  late AudiobookPlayer player;
  late AudiobookHandler handler;
  late Directory folder;
  late DateTime now;

  /// [player] and its [handler], signed in to a server that has Dune's cover and not Hyperion's;
  /// Dune's tracks wait for [hold].
  Future<void> start({Future<void>? hold}) async {
    engine = FakeAudioEngine();
    preferences = PreferencesController(store: MemoryPreferencesStore());
    folder = await Directory.systemTemp.createTemp('covers');
    addTearDown(() async {
      // A cover still being saved into the folder makes its delete fail: the folder isn't empty.
      await handler.coversSaved;
      await folder.delete(recursive: true);
    });
    now = DateTime.utc(2026, 12, 18, 20);
    final server = bookServer((request) async {
      switch (request.url.path) {
        case '/api/v1/books/5/tracks':
          await hold;
          return jsonAnswer(duneTracks);
        case '/api/v1/books/6/tracks':
          return jsonAnswer(hyperionTracks);
        case '/api/v1/covers/book/5':
          return http.Response.bytes([1, 2, 3], 200);
        case '/api/v1/music/albums/9/cover':
          return http.Response.bytes([4, 5, 6], 200);
        case _:
          return notFound();
      }
    });
    session = await signedInSession(server);
    player = AudiobookPlayer(
      engine: engine,
      focus: FakeAudioFocus(),
      preferences: preferences,
    );
    addTearDown(player.dispose);
    handler = AudiobookHandler(
      player: player,
      folder: () async => folder,
      clock: () => now,
    );
  }

  PlaybackState state() => handler.playbackState.value;

  /// Puts the engine at [seconds] into the book.
  void at(int seconds) => engine.report(
    track: seconds ~/ 60,
    position: Duration(seconds: seconds % 60),
  );

  test(
    'play, pause, seek, back 15 s and forward 30 s reach the player',
    () async {
      await start();
      await player.openBook(session, dune);
      engine.calls.clear();

      await handler.play();
      await handler.pause();
      await handler.seek(const Duration(seconds: 70));
      await handler.rewind();
      await handler.fastForward();

      expect(engine.calls, [
        'play',
        'pause',
        'seek 1/10000',
        'seek 0/55000',
        'seek 1/25000',
      ]);
    },
  );

  test("Next goes to the next chapter's start, from the last nowhere; Previous to the start of "
      'the chapter playing, within 3 s of it to the one before, before the first to the '
      "book's start", () async {
    await start();
    await player.openBook(session, dune);
    engine.calls.clear();

    at(60);
    await handler.skipToNext();
    at(95);
    await handler.skipToNext();
    await handler.skipToPrevious();
    at(92);
    await handler.skipToPrevious();
    at(63);
    await handler.skipToPrevious();
    at(62);
    await handler.skipToPrevious();
    at(2);
    await handler.skipToPrevious();

    expect(engine.calls, [
      'seek 1/30000',
      'seek 1/30000',
      'seek 1/0',
      'seek 1/0',
      'seek 0/0',
      'seek 0/0',
    ]);
  });

  test(
    "a book without chapters goes back to its start, and nowhere next",
    () async {
      await start();
      await player.openBook(session, hyperion);
      engine.calls.clear();

      at(40);
      await handler.skipToNext();
      await handler.skipToPrevious();

      expect(engine.calls, ['seek 0/0']);
    },
  );

  test('the state follows the player: nothing before a book, loading, ready with its '
      'controls, playing, buffering, at the end, and an error for one that failed', () async {
    final hold = Completer<void>();
    await start(hold: hold.future);
    expect(state().processingState, AudioProcessingState.idle);
    expect(state().controls, isEmpty);
    expect(state().systemActions, isEmpty);

    final opening = player.openBook(session, dune);
    expect(state().processingState, AudioProcessingState.loading);
    hold.complete();
    await opening;
    expect(state().processingState, AudioProcessingState.ready);
    expect(state().controls, [
      MediaControl.skipToPrevious,
      MediaControl.rewind,
      MediaControl.play,
      MediaControl.fastForward,
      MediaControl.skipToNext,
    ]);
    expect(state().androidCompactActionIndices, [1, 2, 3]);
    expect(state().systemActions, {MediaAction.seek});

    await player.play();
    expect((state().playing, state().controls[2]), (true, MediaControl.pause));
    engine.report(buffering: true);
    expect(state().processingState, AudioProcessingState.buffering);
    engine.report(buffering: false, playing: false, completed: true);
    expect(state().processingState, AudioProcessingState.completed);
    engine.report(completed: false, failed: true);
    expect(state().processingState, AudioProcessingState.error);
  });

  test('a book without chapters shows no Previous and Next', () async {
    await start();
    await player.openBook(session, hyperion);

    expect(state().controls, [
      MediaControl.rewind,
      MediaControl.play,
      MediaControl.fastForward,
    ]);
    expect(state().androidCompactActionIndices, [0, 1, 2]);
  });

  test("its speed is the player's", () async {
    await start();
    await player.openBook(session, dune);

    await preferences.setAudiobookSpeed(150);
    engine.report(position: const Duration(seconds: 1));

    expect(state().speed, 1.5);
  });

  test(
    'the place goes to the system only when it leaves the course the system runs it on by '
    'itself: on at the speed while it plays, held while it is paused',
    () async {
      await start();
      await player.openBook(session, dune);
      await player.play();
      at(10);
      final sent = state();
      expect(sent.updatePosition, const Duration(seconds: 10));

      now = now.add(const Duration(seconds: 5));
      at(15);
      engine.report(position: const Duration(milliseconds: 15900));
      expect(state(), same(sent), reason: 'on course, within a second');

      at(40);
      expect(
        state().updatePosition,
        const Duration(seconds: 40),
        reason: 'a seek',
      );

      await preferences.setAudiobookSpeed(200);
      at(40);
      final faster = state();
      now = now.add(const Duration(seconds: 5));
      at(50);
      expect(state(), same(faster), reason: 'twice as far at twice the speed');

      await player.pause();
      final paused = state();
      now = now.add(const Duration(minutes: 1));
      engine.report(position: const Duration(milliseconds: 50500));
      expect(state(), same(paused), reason: 'held while paused');
      at(52);
      expect(state().updatePosition, const Duration(seconds: 52));
    },
  );

  test("Stop unloads the book, as the mini player's Close does, and the controls let it go", () async {
    await start();
    await player.openBook(session, dune);
    await player.play();

    await handler.stop();

    expect(engine.calls.last, 'stop');
    expect(player.serverBook, isNull);
    expect(state().processingState, AudioProcessingState.idle);
    expect(state().controls, isEmpty);
  });

  test("the media item carries the book's title, author, series and length, and its cover "
      'saved to a file of its own; another book replaces it, and its cover file goes', () async {
    await start();
    await player.openBook(session, dune);

    await handler.coversSaved;
    final withCover = handler.mediaItem.value;
    expect(
      (
        withCover!.id,
        withCover.title,
        withCover.artist,
        withCover.album,
        withCover.duration,
      ),
      (
        '5',
        'Dune',
        'Frank Herbert',
        'Dune Chronicles',
        const Duration(minutes: 2),
      ),
    );
    final cover = File.fromUri(withCover.artUri!);
    expect(await cover.readAsBytes(), [1, 2, 3]);

    await player.openBook(session, hyperion);
    final item = handler.mediaItem.value!;
    expect((item.id, item.title, item.artUri), ('6', 'Hyperion', null));
    await handler.coversSaved;
    expect(cover.existsSync(), isFalse);
    expect(folder.listSync(), isEmpty, reason: 'Hyperion has no cover');
  });

  test(
    "a cover that arrives after another book was opened isn't shown, nor kept",
    () async {
      final hold = Completer<void>();
      await start();
      final server = bookServer((request) async {
        switch (request.url.path) {
          case '/api/v1/covers/book/5':
            await hold.future;
            return http.Response.bytes([1, 2, 3], 200);
          case '/api/v1/books/5/tracks':
            return jsonAnswer(duneTracks);
          case '/api/v1/books/6/tracks':
            return jsonAnswer(hyperionTracks);
          case _:
            return notFound();
        }
      });
      session = await signedInSession(server);
      final slow = AudiobookPlayer(
        engine: FakeAudioEngine(),
        focus: FakeAudioFocus(),
        preferences: preferences,
      );
      addTearDown(slow.dispose);
      final slowHandler = AudiobookHandler(
        player: slow,
        folder: () async => folder,
        clock: () => now,
      );

      await slow.openBook(session, dune);
      await slow.openBook(session, hyperion);
      hold.complete();
      await slowHandler.coversSaved;

      expect(slowHandler.mediaItem.value!.artUri, isNull);
      expect(folder.listSync(), isEmpty);
    },
  );

  test("a downloaded book's cover comes from the device, the server out of reach; another book "
      "replaces its copy, the download's cover staying", () async {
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
    final cover = downloads.stored(10)!.cover!;
    final player = AudiobookPlayer(
      engine: FakeAudioEngine(),
      focus: FakeAudioFocus(),
      preferences: PreferencesController(store: MemoryPreferencesStore()),
      downloads: downloads,
    );
    addTearDown(player.dispose);
    final covers = await Directory.systemTemp.createTemp('covers');
    addTearDown(() => covers.delete(recursive: true));
    final handler = AudiobookHandler(
      player: player,
      folder: () async => covers,
    );
    offline = true;

    await player.openBook(session, stored.book);
    await handler.coversSaved;
    final shown = File.fromUri(handler.mediaItem.value!.artUri!);
    expect(shown.readAsStringSync(), 'cover');
    expect(shown.path, isNot(cover.path));

    await player.openBook(
      session,
      const Book(id: 11, title: 'Hyperion', format: BookFormat.audio),
    );
    await handler.coversSaved;
    expect(shown.existsSync(), isFalse);
    expect(cover.readAsStringSync(), 'cover');
  });

  test("another server's book shows its own title, author and cover", () async {
    await start();
    await player.open(FakeAudiobook('jellyfin', 'e1'));
    await handler.coversSaved;

    final item = handler.mediaItem.value!;
    expect((item.id, item.title, item.artist), ('e1', 'Emma', 'Jane Austen'));
    expect(File.fromUri(item.artUri!).readAsStringSync(), 'cover of e1');
  });

  group('a queue', () {
    MusicTrack song(int id, int albumId, List<String> artists) => MusicTrack(
      id: id,
      title: 'Song $id',
      albumId: albumId,
      discNumber: null,
      trackNumber: id,
      durationMs: 180000,
      artists: [
        for (final (index, name) in artists.indexed)
          ArtistName(id: index + 1, name: name),
      ],
    );
    final songs = [
      song(1, 9, ['Björk', 'Mark Bell']),
      song(2, 9, ['Björk']),
      song(3, 8, []),
    ];

    test("the media item carries the track's title, its artists and length, and its album's "
        'cover; a track of the same album keeps the cover, one of an album without any shows '
        'none', () async {
      await start();
      await player.playTracks(songs, from: BookServerMusic(session));
      await handler.coversSaved;

      final first = handler.mediaItem.value!;
      expect(
        (first.id, first.title, first.artist, first.album, first.duration),
        (
          'track 1',
          'Song 1',
          'Björk, Mark Bell',
          null,
          const Duration(minutes: 3),
        ),
      );
      final cover = File.fromUri(first.artUri!);
      expect(await cover.readAsBytes(), [4, 5, 6]);

      await player.next();
      engine.report(track: 1, position: Duration.zero);
      await handler.coversSaved;
      final second = handler.mediaItem.value!;
      expect((second.id, second.artUri), ('track 2', first.artUri));
      expect(folder.listSync(), hasLength(1));

      await player.next();
      engine.report(track: 2, position: Duration.zero);
      await handler.coversSaved;
      final third = handler.mediaItem.value!;
      expect((third.id, third.artist, third.artUri), ('track 3', null, null));
      expect(cover.existsSync(), isFalse);
    });

    test('the controls are Previous, play or pause and Next, all three in the compact '
        'notification; Next and Previous go by tracks', () async {
      await start();
      await player.playTracks(songs, from: BookServerMusic(session));

      expect(state().controls, [
        MediaControl.skipToPrevious,
        MediaControl.pause,
        MediaControl.skipToNext,
      ]);
      expect(state().androidCompactActionIndices, [0, 1, 2]);
      expect(state().processingState, AudioProcessingState.ready);

      engine.calls.clear();
      await handler.skipToNext();
      expect(engine.calls, ['seek 1/0']);
      await handler.skipToPrevious();
      expect(engine.calls.last, 'seek 0/0');
      expect(player.track?.key, '1');
    });
  });
}
