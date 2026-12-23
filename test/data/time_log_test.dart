import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/json_file.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/time_log.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/recording_time_log.dart';
import '../support/screens.dart';

void main() {
  const minute = Duration(minutes: 1);
  const book = (kind: TimedKind.book, id: 7);
  const track = (kind: TimedKind.track, id: 9);
  final noon = DateTime(2026, 3, 1, 12);

  group('kept until sent', () {
    late Directory folder;
    late List<_TrackedFile> files;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('time_log');
      files = [];
    });

    /// Waits until everything the logs asked to write is on disk.
    Future<void> written() =>
        Future.wait([for (final file in files) file.last]);

    tearDown(() => folder.deleteSync(recursive: true));

    /// What the server answers a POST of sessions; the account it names, null while unreachable.
    late http.Response Function() answer;
    late int? user;
    setUp(() {
      answer = () => http.Response('', 204);
      user = 1;
    });

    FakeServer server() => bookServer((request) async {
      if (request.url.path == '/api/v1/account') {
        final id = user;
        return id == null
            ? throw http.ClientException('Connection refused')
            : jsonAnswer({
                'id': id,
                'username': 'alice',
                'email': 'alice@example.com',
                'role': 'member',
              });
      }
      if (request.url.path == '/api/v1/auth/logout') {
        return http.Response('', 204);
      }
      return answer();
    });

    Future<(TimeLog, SessionController)> start(FakeServer server) async {
      final session = await signedInSession(server);
      final account = AccountController(session: session)..load();
      // Saves still queued when a test ends must fail, not land in the next test's folder.
      final own = folder;
      final file = _TrackedFile(
        'time_log.json',
        folder: () async => own.existsSync()
            ? own
            : throw const FileSystemException('The test is over'),
      );
      files.add(file);
      final log = TimeLog(session: session, account: account, file: file);
      addTearDown(log.dispose);
      await log.load();
      await pumpEventQueue();
      return (log, session);
    }

    /// Each request of sessions [server] got: its path, and the seconds sent.
    List<(String, List<Object?>)> sent(FakeServer server) => [
      for (final request in server.requests)
        if (request.url.path.endsWith('_sessions'))
          (
            request.url.path,
            [
              for (final one
                  in (jsonDecode(request.body) as Map)['sessions'] as List)
                (one as Map)['seconds'],
            ],
          ),
    ];

    test('a stretch goes at once, as the server takes it', () async {
      final fake = server();
      final (log, _) = await start(fake);

      log
        ..add(book, noon, minute)
        ..add(book, noon, const Duration(milliseconds: 900));
      await pumpEventQueue();

      final request = fake.requests.last;
      expect(request.url.path, '/api/v1/reading_sessions');
      expect(jsonDecode(request.body), {
        'sessions': [
          {
            'id': matches(RegExp(r'^[0-9a-f]{32}$')),
            'book_id': 7,
            'started_at': noon.millisecondsSinceEpoch ~/ 1000,
            'seconds': 60,
            'utc_offset': noon.timeZoneOffset.inMinutes,
          },
        ],
      });
      await log.send();
      expect(sent(fake), hasLength(1), reason: 'sent once');
    });

    test(
      'offline it waits, through a restart, and goes with the same id',
      () async {
        user = null;
        answer = () => throw http.ClientException('Connection refused');
        final offline = server();
        user = 1;
        final (first, _) = await start(offline);
        first
          ..add(book, noon, minute)
          ..add(track, noon, minute * 2);
        await pumpEventQueue();
        await written();
        first.dispose();

        // Neither does the next start reach it: the device knows the account.
        user = null;
        final still = server();
        final (second, _) = await start(still);
        second.add(book, noon, minute * 3);
        await pumpEventQueue();
        answer = () => http.Response('', 204);
        await second.send();

        final [(books, read), (music, heard)] = sent(still)
            .sublist(sent(still).length - 2);
        expect(
          (books, music),
          ('/api/v1/reading_sessions', '/api/v1/music/listening_sessions'),
        );
        expect(read, [60, 180]);
        expect(heard, [120]);
        String idIn(http.Request request) =>
            ((jsonDecode(request.body) as Map)['sessions'] as List).first['id']
                as String;
        final requests = [
          for (final request in [...offline.requests, ...still.requests])
            if (request.url.path == '/api/v1/reading_sessions') request,
        ];
        expect({for (final request in requests) idIn(request)}, hasLength(1));
      },
    );

    test(
      'music refused while its module is off waits, and books go on',
      () async {
        final fake = bookServer(
          (request) async => switch (request.url.path) {
            '/api/v1/account' => jsonAnswer({
              'id': 1,
              'username': 'alice',
              'email': 'alice@example.com',
              'role': 'member',
            }),
            '/api/v1/reading_sessions' => http.Response('', 204),
            _ => notFound(),
          },
        );
        final (log, _) = await start(fake);
        log
          ..add(track, noon, minute)
          ..add(book, noon, minute);
        await pumpEventQueue();
        await log.send();

        final paths = [for (final (path, _) in sent(fake)) path];
        expect(paths.where((path) => path.contains('reading')), hasLength(1));
        expect(paths.where((path) => path.contains('music')), isNotEmpty);
      },
    );

    test('a batch the server refuses for good is dropped', () async {
      answer = () => jsonAnswer({'error': 'invalid_request'}, 400);
      final fake = server();
      final (log, _) = await start(fake);
      log.add(book, noon, minute);
      await pumpEventQueue();
      await log.send();
      expect(sent(fake), hasLength(1));
    });

    test('at most 500 go at once', () async {
      answer = () => throw http.ClientException('Connection refused');
      final fake = server();
      final (log, _) = await start(fake);
      for (var i = 0; i < 501; i++) {
        log.add(book, noon, minute);
      }
      await pumpEventQueue();
      final before = sent(fake).length;
      answer = () => http.Response('', 204);
      await log.send();
      expect(
        [for (final (_, seconds) in sent(fake).skip(before)) seconds.length],
        [500, 1],
      );
    });

    test("what one account left waiting never goes as another's", () async {
      answer = () => throw http.ClientException('Connection refused');
      final (alices, _) = await start(server());
      alices.add(book, noon, minute);
      await pumpEventQueue();
      await written();
      alices.dispose();

      answer = () => http.Response('', 204);
      user = 2;
      final fake = server();
      final (bobs, _) = await start(fake);
      await bobs.send();
      expect(sent(fake), isEmpty);
      await written();
      bobs.dispose();

      user = 1;
      final again = server();
      await start(again);
      expect(sent(again), hasLength(1));
    });

    test('what a sign-out closes still counts, at the next sign-in', () async {
      final fake = server();
      final (log, session) = await start(fake);
      await session.logOut();
      log.add(book, noon, minute);
      await pumpEventQueue();
      await written();
      expect(sent(fake), isEmpty);
      log.dispose();

      final next = server();
      await start(next);
      expect(sent(next), hasLength(1));
    });
  });

  group('reading', () {
    late RecordingTimeLog log;
    late ReadingTime reading;
    setUp(() {
      log = RecordingTimeLog();
      reading = ReadingTime(log);
    });

    /// Lets [time] pass on the log's clock and the test's, a minute at a time.
    Future<void> pass(WidgetTester tester, Duration time) async {
      for (var left = time; left > Duration.zero; left -= minute) {
        log.pass(minute);
        await tester.pump(minute);
      }
    }

    List<int> minutes() => [for (final (_, time) in log.added) time.inMinutes];

    testWidgets('counts from the page shown to the close', (tester) async {
      reading.moved();
      await pass(tester, minute * 2);
      reading.shown(7);
      await pass(tester, minute * 3);
      reading.moved();
      await pass(tester, minute);
      reading.closed();
      reading.moved();
      await pass(tester, minute * 10);
      expect(log.added, [(book, minute * 4)]);
    });

    testWidgets('stops at the last move once idle, and goes on with the next', (
      tester,
    ) async {
      reading.shown(7);
      await pass(tester, minute * 2);
      reading.moved();
      await pass(tester, minute * 30);
      expect(minutes(), [2]);
      reading.moved();
      await pass(tester, minute);
      reading.closed();
      expect(minutes(), [2, 1]);
    });

    testWidgets('a device asleep meanwhile counts as idle', (tester) async {
      reading.shown(7);
      await pass(tester, minute);
      reading.moved();
      log.pass(const Duration(hours: 8));
      reading.closed();
      expect(minutes(), [1]);
    });

    testWidgets('pauses while the app is hidden', (tester) async {
      reading.shown(7);
      await pass(tester, minute);
      reading.hidden();
      reading.moved();
      await pass(tester, minute * 3);
      reading.visible();
      await pass(tester, minute * 2);
      reading.closed();
      expect(minutes(), [1, 2]);
    });

    testWidgets('hands over every 10 minutes, losing none', (tester) async {
      reading.shown(7);
      for (var i = 0; i < 25; i++) {
        await pass(tester, minute);
        reading.moved();
      }
      expect(log.added, isNotEmpty);
      expect(minutes().every((one) => one <= 10), isTrue);
      reading.closed();
      expect(minutes().reduce((sum, one) => sum + one), 25);
    });

    testWidgets("the next book's time is its own", (tester) async {
      reading.shown(7);
      await pass(tester, minute);
      reading.shown(8);
      await pass(tester, minute * 2);
      reading.closed();
      expect(log.added, [
        (book, minute),
        ((kind: TimedKind.book, id: 8), minute * 2),
      ]);
    });
  });

  testWidgets('listening is handed over every 10 minutes too', (tester) async {
    final log = RecordingTimeLog();
    final listening = ListeningTime(log)..playing(track);
    log.pass(longestStretch);
    await tester.pump(longestStretch);
    listening.playing(track);
    log.pass(minute);
    listening.playing(null);
    expect(log.added, [(track, longestStretch), (track, minute)]);
  });
}

/// A [JsonFile] that keeps its last write, for a test to wait for.
class _TrackedFile extends JsonFile {
  _TrackedFile(super.name, {super.folder});

  /// Done once every write asked for so far is: they run one after another.
  Future<void> last = Future.value();

  @override
  Future<void> write(Object? json) => last = super.write(json);
}
