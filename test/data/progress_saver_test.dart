import 'dart:convert';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/progress_saver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const rest = Duration(seconds: 2);

  /// The bodies of the saves [server] got, in order.
  List<Object?> saves(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path == '/api/v1/books/7/progress')
        jsonDecode(request.body),
  ];

  /// A saver for book 7, opened at [opening], with a server that answers every save with
  /// [answer] — 200 by default.
  Future<(FakeServer, ProgressSaver)> saverFor({
    Place opening = (position: 0, total: 10),
    bool restarting = false,
    http.Response Function()? answer,
    LocalProgress? local,
    DateTime Function()? clock,
  }) async {
    final server = FakeServer(
      (_) async =>
          answer?.call() ??
          jsonAnswer({'position': 0, 'total': 10, 'finished': false}),
    );
    final saver = ProgressSaver(
      session: await signedInSession(server),
      bookId: 7,
      opening: opening,
      restarting: restarting,
      local: local,
      clock: clock ?? DateTime.now,
    );
    return (server, saver);
  }

  testWidgets('a place is saved once it rests, the last of several moves', (
    tester,
  ) async {
    final (server, saver) = await saverFor();

    saver.moved(1, 10);
    await tester.pump(const Duration(seconds: 1));
    saver.moved(2, 10);
    await tester.pump(const Duration(seconds: 1));
    expect(saves(server), isEmpty, reason: 'still moving');
    await tester.pump(const Duration(seconds: 1));

    expect(saves(server), [
      {'position': 2, 'total': 10},
    ]);
  });

  testWidgets('the place the reader opened at is no move', (tester) async {
    final (server, saver) = await saverFor(opening: (position: 3, total: 10));

    saver.moved(3, 10);
    await tester.pump(rest * 2);

    expect(saves(server), isEmpty);
  });

  testWidgets('the end is saved at once and finished, the first time only', (
    tester,
  ) async {
    final (server, saver) = await saverFor();

    saver.ended(9, 10);
    await tester.pump();
    expect(saves(server), [
      {
        'position': 9,
        'total': 10,
        'finished': true,
        'utc_offset': utcOffsetNow,
      },
    ]);

    saver.moved(5, 10);
    saver.ended(9, 10);
    await tester.pump(rest);

    expect(saves(server), [
      {
        'position': 9,
        'total': 10,
        'finished': true,
        'utc_offset': utcOffsetNow,
      },
      {'position': 9, 'total': 10},
    ], reason: 'the end again is a move');
  });

  testWidgets('a page reader reaches the end on its last page', (tester) async {
    final (server, saver) = await saverFor();

    saver.pageShown(3, 10);
    saver.pageShown(9, 10);
    await tester.pump(rest);

    expect(saves(server), [
      {
        'position': 9,
        'total': 10,
        'finished': true,
        'utc_offset': utcOffsetNow,
      },
    ], reason: 'the end drops the move still waiting');
  });

  testWidgets('a finished book is unmarked by its first move only', (
    tester,
  ) async {
    final (server, saver) = await saverFor(restarting: true);

    saver.moved(1, 10);
    await tester.pump(rest);
    saver.moved(2, 10);
    await tester.pump(rest);

    expect(saves(server), [
      {'position': 1, 'total': 10, 'finished': false},
      {'position': 2, 'total': 10},
    ]);
  });

  testWidgets(
    'a finish says the book was started again until the server knows it',
    (tester) async {
      var offline = true;
      final (server, saver) = await saverFor(
        restarting: true,
        answer: () => offline
            ? throw http.ClientException('Connection refused')
            : jsonAnswer({'position': 0, 'total': 10, 'finished': false}),
      );
      saver.moved(1, 10);
      await tester.pump(rest);
      offline = false;
      saver.ended(9, 10);
      await tester.pump();

      final (known, told) = await saverFor(restarting: true);
      told.moved(1, 10);
      await tester.pump(rest);
      told.ended(9, 10);
      await tester.pump();

      final finish = {
        'position': 9,
        'total': 10,
        'finished': true,
        'utc_offset': utcOffsetNow,
      };
      expect(saves(server).last, {...finish, 'restarted': true});
      expect(saves(known).last, finish);
    },
  );

  testWidgets(
    'closing sends what waits at once, and nothing when nothing does',
    (tester) async {
      final (server, saver) = await saverFor();
      final (quiet, idle) = await saverFor();

      saver.moved(4, 10);
      saver.close();
      idle.close();
      await tester.pump();
      expect(saves(server), [
        {'position': 4, 'total': 10},
      ]);
      await tester.pump(rest * 2);

      expect(saves(server), hasLength(1), reason: 'the timer went with it');
      expect(saves(quiet), isEmpty);
    },
  );

  testWidgets('saving now sends what waits at once, nothing when nothing does, and the saver '
      'saves on after', (tester) async {
    final (server, saver) = await saverFor();

    saver.moved(4, 10);
    saver.saveNow();
    await tester.pump();
    expect(saves(server), [
      {'position': 4, 'total': 10},
    ]);
    saver.saveNow();
    await tester.pump(rest * 2);
    expect(saves(server), hasLength(1));

    saver.moved(5, 10);
    await tester.pump(rest);
    expect(saves(server).last, {'position': 5, 'total': 10});
  });

  testWidgets('a refused save is dropped, and the next one still goes', (
    tester,
  ) async {
    var refused = true;
    final (server, saver) = await saverFor(
      answer: () => refused
          ? jsonAnswer({'error': 'internal_error'}, 500)
          : jsonAnswer({'position': 2, 'total': 10, 'finished': false}),
    );

    saver.moved(1, 10);
    await tester.pump(rest);
    refused = false;
    saver.moved(2, 10);
    await tester.pump(rest);

    expect(saves(server), [
      {'position': 1, 'total': 10},
      {'position': 2, 'total': 10},
    ]);
  });

  group('with a device that keeps the place', () {
    testWidgets(
      'a place goes there as reached and when, and is settled once the server takes it',
      (tester) async {
        var now = DateTime(2026, 12, 7, 20);
        final reached = now;
        final kept = _KeptPlaces();
        final (server, saver) = await saverFor(local: kept, clock: () => now);

        saver.moved(1, 10);
        now = now.add(rest);
        await tester.pump(rest);

        expect(saves(server), [
          {'position': 1, 'total': 10},
        ], reason: 'a live save goes without when it was reached');
        expect(kept.calls, [
          ['reached', 7, (position: 1, total: 10), null, reached],
          ['settled', 7, reached],
        ], reason: 'the moment it was reached, not the one it was sent');
      },
    );

    testWidgets('the end goes there at once, finished', (tester) async {
      final now = DateTime(2026, 12, 7, 20);
      final kept = _KeptPlaces();
      final (_, saver) = await saverFor(local: kept, clock: () => now);

      saver.ended(9, 10);
      await tester.pump();

      expect(kept.calls, [
        ['reached', 7, (position: 9, total: 10), true, now],
        ['settled', 7, now],
      ]);
    });

    testWidgets('a mark it keeps waiting goes with the next place', (
      tester,
    ) async {
      final (server, saver) = await saverFor(local: _KeptPlaces(mark: true));

      saver.moved(1, 10);
      await tester.pump(rest);

      expect(saves(server), [
        {
          'position': 1,
          'total': 10,
          'finished': true,
          'utc_offset': utcOffsetNow,
        },
      ]);

      final (again, second) = await saverFor(
        local: _KeptPlaces(mark: true, restarted: true),
      );
      second.moved(1, 10);
      await tester.pump(rest);
      expect(saves(again).single, containsPair('restarted', true));
    });

    testWidgets(
      'a place waits there while the server is out of reach, and while no session is left',
      (tester) async {
        final offline = _KeptPlaces();
        final (_, unreachable) = await saverFor(
          local: offline,
          answer: () => throw http.ClientException('Connection refused'),
        );
        final signedOut = _KeptPlaces();
        final (_, ended) = await saverFor(
          local: signedOut,
          answer: () => jsonAnswer({'error': 'unauthorized'}, 401),
        );

        unreachable.moved(1, 10);
        ended.moved(1, 10);
        await tester.pump(rest);

        for (final kept in [offline, signedOut]) {
          expect(kept.calls, [
            ['reached', 7, (position: 1, total: 10), null, isA<DateTime>()],
          ]);
        }
      },
    );

    testWidgets('a place the server refused is settled: nothing will take it', (
      tester,
    ) async {
      final kept = _KeptPlaces();
      final (_, saver) = await saverFor(
        local: kept,
        answer: () => jsonAnswer({'error': 'not_found'}, 404),
      );

      saver.moved(1, 10);
      await tester.pump(rest);

      expect(kept.calls.map((call) => call.first), ['reached', 'settled']);
    });
  });
}

/// Keeps a record of every place a saver hands it, and answers the [mark] it keeps waiting.
class _KeptPlaces implements LocalProgress {
  _KeptPlaces({this.mark, this.restarted = false});

  final bool? mark;
  final bool restarted;
  final calls = <List<Object?>>[];

  @override
  WaitingMark reached(
    int bookId,
    Place place, {
    bool? finished,
    required DateTime at,
  }) {
    calls.add(['reached', bookId, place, finished, at]);
    return (finished: finished ?? mark, restarted: restarted);
  }

  @override
  void settled(int bookId, DateTime at) => calls.add(['settled', bookId, at]);
}
