import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/scan_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  ScanApi apiFor(FakeServer server) =>
      ScanApi(ApiClient(server.client, origin));

  /// A running scan exactly as the server sends one.
  Map<String, Object?> running({
    Object? scope = 'all',
    String phase = 'reading',
    List<Object?> triggers = const ['request', 'watcher'],
    String? book = 'Manga/Berserk v01.cbz',
  }) => {
    'scope': scope,
    'triggers': triggers,
    'started_at': 1800000000,
    'phase': phase,
    'found': 40,
    'added': 3,
    'updated': 2,
    'unchanged': 10,
    'moved': 1,
    'failed': 4,
    'book': book,
    'elapsed_seconds': 754,
  };

  /// A completed scan's measures exactly as the server sends them.
  const measures = {
    'walk_ms': 1200,
    'hash_ms': 845000,
    'details_ms': 120400,
    'store_ms': 9000,
    'threads': 4,
    'bytes_hashed': 312000000000,
    'slowest': [
      {
        'directory_id': 2,
        'relative_path': 'Manga/Berserk Deluxe v01.cbz',
        'format': 'cbz',
        'size': 2400000000,
        'ms': 41000,
      },
      {
        'directory_id': 3,
        'relative_path': 'Pluto v01',
        'format': 'image_comic',
        'size': null,
        'ms': 900,
      },
    ],
  };

  /// A finished scan exactly as the server sends one.
  Map<String, Object?> finished({
    String outcome = 'failed',
    Object? measures = measures,
  }) => {
    'scope': {
      'folders': ['/books/manga', '/books/comics/Saga'],
    },
    'triggers': ['directory_added'],
    'started_at': 1800000000,
    'finished_at': 1800000090,
    'outcome': outcome,
    'added': 5,
    'updated': 6,
    'unchanged': 7,
    'moved': 8,
    'removed': 9,
    'failure_count': 250,
    'failures': [
      {
        'directory_id': 2,
        'relative_path': 'Berserk/v01.cbz',
        'error_key': 'file_unreadable',
      },
      {'directory_id': 3, 'relative_path': '', 'error_key': 'stalled'},
    ],
    'measures': measures,
  };

  Map<String, Object?> status({
    Object? current,
    Object? pending,
    Object? last,
  }) => {
    'state': current == null ? 'idle' : 'running',
    'current': current,
    'pending': pending,
    'last': last,
  };

  test('status asks with the session, and reads an idle server', () async {
    final server = FakeServer((_) async => jsonAnswer(status()));

    final idle = await apiFor(server).status('session-1');

    expect(idle.current, isNull);
    expect(idle.pending, isNull);
    expect(idle.last, isNull);
    expect(idle.busy, isFalse);
    final request = server.requests.single;
    expect(request.method, 'GET');
    expect(request.url.path, '/api/v1/scan/status');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('a running scan is read with every count', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(status(current: running())),
    );

    final scan = (await apiFor(server).status('session-1')).current!;

    expect(scan.folders, isNull);
    expect(scan.triggers, [ScanTrigger.request, ScanTrigger.watcher]);
    expect(scan.startedAt, DateTime.utc(2027, 1, 15, 8));
    expect(scan.phase, ScanPhase.reading);
    expect(
      [scan.found, scan.added, scan.updated, scan.unchanged, scan.moved],
      [40, 3, 2, 10, 1],
    );
    expect(scan.failed, 4);
    expect(scan.handled, 20);
    expect(scan.book, 'Manga/Berserk v01.cbz');
    expect(scan.elapsed, const Duration(minutes: 12, seconds: 34));
  });

  test('a scan still looking for books reads on none', () async {
    final server = FakeServer(
      (_) async =>
          jsonAnswer(status(current: running(phase: 'walking', book: null))),
    );

    final scan = (await apiFor(server).status('session-1')).current!;

    expect((scan.phase, scan.book), (ScanPhase.walking, null));
  });

  test('a scan waiting for its folders is busy too', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(
        status(
          pending: {
            'scope': {
              'folders': ['/books/manga'],
            },
            'triggers': ['watcher'],
          },
        ),
      ),
    );

    final waiting = await apiFor(server).status('session-1');

    expect(waiting.busy, isTrue);
    expect(waiting.pending!.folders, ['/books/manga']);
    expect(waiting.pending!.triggers, [ScanTrigger.watcher]);
  });

  test('the last scan is read with its problems and their count', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(status(last: finished())),
    );

    final last = (await apiFor(server).status('session-1')).last!;

    expect(last.folders, ['/books/manga', '/books/comics/Saga']);
    expect(last.triggers, [ScanTrigger.directoryAdded]);
    expect(last.startedAt, DateTime.utc(2027, 1, 15, 8));
    expect(last.finishedAt, DateTime.utc(2027, 1, 15, 8, 1, 30));
    expect(last.outcome, ScanOutcome.failed);
    expect(
      [last.added, last.updated, last.unchanged, last.moved, last.removed],
      [5, 6, 7, 8, 9],
    );
    expect(last.problemCount, 250);
    expect(
      [
        for (final problem in last.problems)
          (problem.directoryId, problem.path, problem.key),
      ],
      [(2, 'Berserk/v01.cbz', 'file_unreadable'), (3, '', 'stalled')],
    );
    final measured = last.measures!;
    expect(
      [measured.walk, measured.hash, measured.details, measured.store],
      const [
        Duration(milliseconds: 1200),
        Duration(minutes: 14, seconds: 5),
        Duration(milliseconds: 120400),
        Duration(seconds: 9),
      ],
    );
    expect(measured.threads, 4);
    expect(measured.bytesHashed, 312000000000);
    expect(
      [
        for (final book in measured.slowest)
          (book.directoryId, book.path, book.format, book.size, book.took),
      ],
      [
        (
          2,
          'Manga/Berserk Deluxe v01.cbz',
          BookFormat.cbz,
          2400000000,
          const Duration(seconds: 41),
        ),
        (
          3,
          'Pluto v01',
          BookFormat.imageComic,
          null,
          const Duration(milliseconds: 900),
        ),
      ],
    );
  });

  test('a scan that stopped early has no measures', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(status(last: finished(measures: null))),
    );

    final last = (await apiFor(server).status('session-1')).last!;

    expect(last.measures, isNull);
  });

  test('a scan that ran to its end reads as completed', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(status(last: finished(outcome: 'completed'))),
    );

    final last = (await apiFor(server).status('session-1')).last!;

    expect(last.outcome, ScanOutcome.completed);
  });

  test('a trigger this app does not know is left out', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(
        status(current: running(triggers: ['schedule', 'directory_added'])),
      ),
    );

    final scan = (await apiFor(server).status('session-1')).current!;

    expect(scan.triggers, [ScanTrigger.directoryAdded]);
  });

  test('a status that does not read as one is refused', () async {
    for (final answer in <Object?>[
      [],
      {'current': null, 'pending': null},
      status(current: running(phase: 'sleeping')),
      status(current: running(scope: 'some')),
      status(
        current: running(
          scope: {
            'folders': [7],
          },
        ),
      ),
      status(last: finished(outcome: 'paused')),
      status(current: {...running()}..remove('elapsed_seconds')),
      status(current: running(phase: 'reading')..['book'] = 7),
      status(last: {...finished()}..remove('measures')),
      status(last: finished(measures: {...measures}..remove('store_ms'))),
      status(
        last: finished(
          measures: {
            ...measures,
            'slowest': [
              {'directory_id': 2, 'relative_path': 'a.cbz', 'ms': 5},
            ],
          },
        ),
      ),
      status(
        last: {
          ...finished(),
          'failures': [
            {'directory_id': 2, 'relative_path': 'a.cbz'},
          ],
        },
      ),
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));

      await expectLater(
        apiFor(server).status('session-1'),
        throwsFormatException,
        reason: jsonEncode(answer),
      );
    }
  });

  test('scanAll asks with an empty POST and answers the status', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(
        status(
          pending: {
            'scope': 'all',
            'triggers': ['request'],
          },
        ),
        202,
      ),
    );

    final waiting = await apiFor(server).scanAll('session-1');

    expect(waiting.pending!.folders, isNull);
    final request = server.requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/scan');
    expect(request.body, isEmpty);
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('scanFolder asks for the one folder and answers the status', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(
        status(
          pending: {
            'scope': {
              'folders': ['/books/manga'],
            },
            'triggers': ['request'],
          },
        ),
        202,
      ),
    );

    final waiting = await apiFor(server).scanFolder('session-1', 7);

    expect(waiting.pending!.folders, ['/books/manga']);
    final request = server.requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/directories/7/scan');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('a scan asked for while one runs is refused with its key', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'scan_in_progress'}, 409),
    );

    await expectLater(
      apiFor(server).scanAll('session-1'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.status, 'status', 409)
            .having((error) => error.key, 'key', 'scan_in_progress'),
      ),
    );
  });
}
