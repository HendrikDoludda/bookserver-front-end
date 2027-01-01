import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');

  ApiClient clientFor(
    FakeServer server, {
    Duration timeout = const Duration(seconds: 15),
  }) => ApiClient(server.client, origin, timeout: timeout);

  group('a request', () {
    test('goes to the origin with its JSON body and Bearer token', () async {
      final server = FakeServer((_) async => jsonAnswer({'ok': true}));

      await clientFor(server).postJson(
        '/api/v1/auth/login',
        body: {'name': 'Jörg'},
        bearer: 'token-1',
      );

      final request = server.requests.single;
      expect(request.method, 'POST');
      expect(
        request.url.toString(),
        'https://books.example.ts.net/api/v1/auth/login',
      );
      expect(request.headers['authorization'], 'Bearer token-1');
      expect(request.headers['content-type'], 'application/json');
      expect(request.headers['accept'], 'application/json');
      expect(utf8.decode(request.bodyBytes), '{"name":"Jörg"}');
      expect(request.followRedirects, isFalse);
    });

    test('putJson sends a PUT the same way', () async {
      final server = FakeServer((_) async => jsonAnswer({'locale': null}));

      final answer = await clientFor(server).putJson(
        '/api/v1/account/settings',
        body: {'locale': null},
        bearer: 'token-1',
      );

      final request = server.requests.single;
      expect(request.method, 'PUT');
      expect(request.url.path, '/api/v1/account/settings');
      expect(request.headers['authorization'], 'Bearer token-1');
      expect(request.headers['content-type'], 'application/json');
      expect(utf8.decode(request.bodyBytes), '{"locale":null}');
      expect(answer, {'locale': null});
    });

    test('patchJson sends a PATCH the same way', () async {
      final server = FakeServer((_) async => jsonAnswer({'id': 3}));

      final answer = await clientFor(server).patchJson(
        '/api/v1/libraries/3',
        body: {'description': null},
        bearer: 'token-1',
      );

      final request = server.requests.single;
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/libraries/3');
      expect(request.headers['authorization'], 'Bearer token-1');
      expect(request.headers['content-type'], 'application/json');
      expect(utf8.decode(request.bodyBytes), '{"description":null}');
      expect(answer, {'id': 3});
    });

    test(
      'deleteJson sends a DELETE without a body; a 204 answers null',
      () async {
        final server = FakeServer((_) async => http.Response('', 204));

        final answer = await clientFor(server)
            .deleteJson('/api/v1/series/4', bearer: 'token-1');

        final request = server.requests.single;
        expect(request.method, 'DELETE');
        expect(request.url.path, '/api/v1/series/4');
        expect(request.headers['authorization'], 'Bearer token-1');
        expect(request.headers.containsKey('content-type'), isFalse);
        expect(request.bodyBytes, isEmpty);
        expect(answer, isNull);
      },
    );

    test('without a token or a body sends neither', () async {
      final server = FakeServer((_) async => jsonAnswer([]));

      await clientFor(server).getJson('/api/v1/libraries');

      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.headers.containsKey('authorization'), isFalse);
      expect(request.headers.containsKey('content-type'), isFalse);
      expect(request.bodyBytes, isEmpty);
    });
  });

  group('a path that names another address', () {
    const elsewhere = [
      '//evil.example/x',
      'https://evil.example/x',
      'http://books.example.ts.net/x',
      'https://books.example.ts.net:8443/x',
    ];
    final calls =
        <String, Future<Object?> Function(ApiClient client, String path)>{
          'getJson': (client, path) => client.getJson(path, bearer: 'token-1'),
          'postJson': (client, path) =>
              client.postJson(path, body: 'secret', bearer: 'token-1'),
          'stream': (client, path) => client.stream(path, bearer: 'token-1'),
          'revalidate': (client, path) => client.revalidate(path),
          'download': (client, path) => client.download(
            path,
            File('${Directory.systemTemp.path}/bookserver-never-written'),
            bearer: 'token-1',
          ),
          'upload': (client, path) =>
              client.upload(path, Stream.value([1]), 1, bearer: 'token-1'),
        };

    for (final MapEntry(key: name, value: call) in calls.entries) {
      test('is refused by $name before anything is sent', () async {
        final server = FakeServer((_) async => jsonAnswer({}));

        for (final path in elsewhere) {
          await expectLater(
            call(clientFor(server), path),
            throwsFormatException,
            reason: path,
          );
        }

        expect(server.requests, isEmpty);
      });
    }

    test('is one only when it leaves the server: a double slash further on goes out', () async {
      final server = FakeServer((_) async => jsonAnswer({}));

      await clientFor(server).getJson('/api//x?next=//evil.example');

      expect(server.requests.single.url.host, 'books.example.ts.net');
    });
  });

  group('a 2xx answer', () {
    test('is read as UTF-8 JSON, whatever its content type says', () async {
      for (final contentType in [
        'application/json',
        'text/plain',
        'application/octet-stream',
      ]) {
        final server = FakeServer(
          (_) async => http.Response.bytes(
            utf8.encode('{"text":"Prüfe"}'),
            200,
            headers: {'content-type': contentType},
          ),
        );
        expect(await clientFor(server).getJson('/x'), {
          'text': 'Prüfe',
        }, reason: contentType);
      }
    });

    test('without a body is null', () async {
      for (final status in [200, 204]) {
        final server = FakeServer((_) async => http.Response('', status));
        expect(
          await clientFor(server).postJson('/x'),
          isNull,
          reason: '$status',
        );
      }
    });

    test('that is not JSON is a FormatException', () async {
      final server = FakeServer((_) async => http.Response('<html>', 200));
      await expectLater(clientFor(server).getJson('/x'), throwsFormatException);
    });

    test('to putForStatus answers its status, the body unread', () async {
      for (final status in [200, 202, 204]) {
        final server = FakeServer(
          (_) async => http.Response(status == 204 ? '' : '<html>', status),
        );

        final answer = await clientFor(server).putForStatus(
          '/api/v1/account/email',
          body: {'new_email': 'a@example.com'},
          bearer: 'token-1',
        );

        expect(answer, status);
        final request = server.requests.single;
        expect(request.method, 'PUT');
        expect(request.headers['authorization'], 'Bearer token-1');
        expect(request.headers['content-type'], 'application/json');
        expect(utf8.decode(request.bodyBytes), '{"new_email":"a@example.com"}');
      }
    });
  });

  group('a refusal', () {
    test(
      'with an error key is an ApiException with its status and key',
      () async {
        for (final (status, key) in [
          (400, 'invalid_request'),
          (401, 'unauthorized'),
          (429, 'too_many_attempts'),
          (503, 'email_not_configured'),
        ]) {
          final server = FakeServer(
            (_) async => jsonAnswer({'error': key}, status),
          );
          await expectLater(
            clientFor(server).getJson('/x'),
            throwsA(
              isA<ApiException>()
                  .having((e) => e.status, 'status', status)
                  .having((e) => e.key, 'key', key),
            ),
          );
        }
      },
    );

    test('without a key is a FormatException, a redirect included', () async {
      for (final answer in [
        http.Response('<html>Not found</html>', 404),
        http.Response(
          '',
          302,
          headers: {'location': 'https://wifi.example/login'},
        ),
        jsonAnswer({'message': 'no'}, 400),
      ]) {
        final server = FakeServer((_) async => answer);
        await expectLater(
          clientFor(server).getJson('/x'),
          throwsFormatException,
          reason: '${answer.statusCode}',
        );
      }
    });

    test(
      "a proxy's 502, 503 or 504 without a key is a ConnectionException",
      () async {
        for (final status in [502, 503, 504]) {
          final server = FakeServer(
            (_) async => http.Response('Bad Gateway', status),
          );
          await expectLater(
            clientFor(server).getJson('/x'),
            throwsA(isA<ConnectionException>()),
            reason: '$status',
          );
        }
      },
    );

    test('to putForStatus throws as to the JSON calls', () async {
      final keyed = FakeServer(
        (_) async => jsonAnswer({'error': 'email_taken'}, 409),
      );
      await expectLater(
        clientFor(keyed).putForStatus('/x'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.key, 'key', 'email_taken'),
        ),
      );
      final proxy = FakeServer((_) async => http.Response('Bad Gateway', 502));
      await expectLater(
        clientFor(proxy).putForStatus('/x'),
        throwsA(isA<ConnectionException>()),
      );
      final keyless = FakeServer((_) async => http.Response('', 404));
      await expectLater(
        clientFor(keyless).putForStatus('/x'),
        throwsFormatException,
      );
    });
  });

  group('no answer', () {
    test('a socket, TLS or client error is a ConnectionException', () async {
      for (final error in <Object>[
        const SocketException('Connection refused'),
        HandshakeException('certificate unknown'),
        http.ClientException('Connection closed'),
      ]) {
        final server = FakeServer((_) async => throw error);
        await expectLater(
          clientFor(server).getJson('/x'),
          throwsA(
            isA<ConnectionException>().having((e) => e.cause, 'cause', error),
          ),
        );
      }
    });

    test(
      'an answer slower than the timeout is a ConnectionException',
      () async {
        final server = FakeServer((_) => Completer<http.Response>().future);
        await expectLater(
          clientFor(
            server,
            timeout: const Duration(milliseconds: 10),
          ).getJson('/x'),
          throwsA(isA<ConnectionException>()),
        );
      },
    );
  });

  test(
    'getBytes answers the body as it came and refuses like the JSON calls',
    () async {
      final png = [0x89, 0x50, 0x4e, 0x47, 0xff, 0x00];
      final server = FakeServer(
        (_) async => http.Response.bytes(
          png,
          200,
          headers: {'content-type': 'image/png'},
        ),
      );
      expect(
        await clientFor(server)
            .getBytes('/api/v1/covers/book/1', bearer: 'token-1'),
        png,
      );
      final request = server.requests.single;
      expect(request.headers['authorization'], 'Bearer token-1');
      expect(request.headers.containsKey('accept'), isFalse);
      expect(request.followRedirects, isFalse);

      final missing = FakeServer(
        (_) async => jsonAnswer({'error': 'not_found'}, 404),
      );
      await expectLater(
        clientFor(missing).getBytes('/api/v1/covers/book/2'),
        throwsA(isA<ApiException>().having((e) => e.key, 'key', 'not_found')),
      );
    },
  );

  group('a download', () {
    late Directory folder;
    setUp(
      () => folder = Directory.systemTemp.createTempSync('bookserver-test-'),
    );
    tearDown(() => folder.deleteSync(recursive: true));

    File target() => File('${folder.path}/book.pdf');

    ApiClient downloaderFor(
      StreamingFakeServer server, {
      Duration timeout = const Duration(seconds: 15),
    }) => ApiClient(server.client, origin, timeout: timeout);

    /// [parts] as the chunks of an answer's body, each [gap] after the one before.
    Stream<List<int>> chunks(
      List<String> parts, {
      Duration gap = Duration.zero,
    }) async* {
      for (final part in parts) {
        await Future<void>.delayed(gap);
        yield utf8.encode(part);
      }
    }

    test('writes the body to the file and reports every step', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(
          chunks(['%PDF', '-1.7', ' tiny']),
          200,
          contentLength: 13,
        ),
      );
      final progress = <(int, int?)>[];

      await downloaderFor(server).download(
        '/api/v1/books/1/file',
        target(),
        bearer: 'token-1',
        onProgress: (received, total) => progress.add((received, total)),
      );

      expect(target().readAsStringSync(), '%PDF-1.7 tiny');
      expect(progress, [(4, 13), (8, 13), (13, 13)]);
      final request = server.requests.single;
      expect(
        request.url.toString(),
        'https://books.example.ts.net/api/v1/books/1/file',
      );
      expect(request.headers['authorization'], 'Bearer token-1');
      expect(request.followRedirects, isFalse);
    });

    test('without an announced length reports no total', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(chunks(['ab', 'c']), 200),
      );
      final progress = <(int, int?)>[];

      await downloaderFor(server).download(
        '/x',
        target(),
        onProgress: (received, total) => progress.add((received, total)),
      );

      expect(progress, [(2, null), (3, null)]);
    });

    test(
      'times out on a gap between chunks, never on the whole download',
      () async {
        // Each gap is far below the timeout, all of them together far above it.
        final steady = StreamingFakeServer(
          (_) async => http.StreamedResponse(
            chunks([
              'a',
              'b',
              'c',
              'd',
              'e',
              'f',
            ], gap: const Duration(milliseconds: 40)),
            200,
          ),
        );
        await downloaderFor(
          steady,
          timeout: const Duration(milliseconds: 150),
        ).download('/x', target());
        expect(target().readAsStringSync(), 'abcdef');

        final stalled = StreamController<List<int>>()..add(utf8.encode('half'));
        addTearDown(stalled.close);
        final stalling = StreamingFakeServer(
          (_) async => http.StreamedResponse(stalled.stream, 200),
        );
        await expectLater(
          downloaderFor(
            stalling,
            timeout: const Duration(milliseconds: 50),
          ).download('/x', target()),
          throwsA(isA<ConnectionException>()),
        );
        expect(target().existsSync(), isFalse, reason: 'the half is gone');
      },
    );

    test('a connection lost midway leaves no file', () async {
      Stream<List<int>> broken() async* {
        yield utf8.encode('half');
        throw http.ClientException('Connection reset by peer');
      }

      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(broken(), 200),
      );
      await expectLater(
        downloaderFor(server).download('/x', target()),
        throwsA(isA<ConnectionException>()),
      );
      expect(target().existsSync(), isFalse);
    });

    test('a refusal is an ApiException and makes no file', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(
          Stream.value(utf8.encode('{"error":"unauthorized"}')),
          401,
        ),
      );
      await expectLater(
        downloaderFor(server).download('/x', target()),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.key, 'key', 'unauthorized'),
        ),
      );
      expect(target().existsSync(), isFalse);
    });

    test('a file that cannot be written is a FileSystemException, not a lost connection', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(chunks(['%PDF']), 200),
      );
      final nowhere = File('${folder.path}/no-such-folder/book.pdf');

      await expectLater(
        downloaderFor(server).download('/x', nowhere),
        throwsA(isA<FileSystemException>()),
      );
      expect(nowhere.existsSync(), isFalse);
    });

    /// Whether the client was told to abort [request].
    Future<bool> aborted(http.BaseRequest request) async {
      final trigger = (request as http.Abortable).abortTrigger!;
      return trigger
          .then((_) => true)
          .timeout(const Duration(seconds: 1), onTimeout: () => false);
    }

    test('stopped midway, it aborts its request and leaves no file', () async {
      final rest = StreamController<List<int>>();
      addTearDown(rest.close);
      Stream<List<int>> halfThenRest() async* {
        yield utf8.encode('half');
        yield* rest.stream;
      }

      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(halfThenRest(), 200),
      );
      final cancel = Completer<void>();
      final arrived = Completer<int>();

      final download = downloaderFor(server).download(
        '/x',
        target(),
        onProgress: (received, _) => arrived.complete(received),
        cancel: cancel.future,
      );
      expect(await arrived.future, 4);
      cancel.complete();

      await expectLater(download, throwsA(isA<DownloadCancelled>()));
      expect(target().existsSync(), isFalse);
      expect(await aborted(server.requests.single), isTrue);
    });

    test('stopped before the answer came, it leaves no file', () async {
      final answer = Completer<http.StreamedResponse>();
      final server = StreamingFakeServer((_) => answer.future);
      final cancel = Completer<void>();

      final download = downloaderFor(server)
          .download('/x', target(), cancel: cancel.future);
      await Future<void>.delayed(Duration.zero);
      cancel.complete();

      await expectLater(download, throwsA(isA<DownloadCancelled>()));
      expect(target().existsSync(), isFalse);
      expect(await aborted(server.requests.single), isTrue);
      answer.complete(http.StreamedResponse(chunks(['late']), 200));
    });

    test('a stop after it ended keeps the file and aborts nothing', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(chunks(['%PDF']), 200),
      );
      final cancel = Completer<void>();

      await downloaderFor(server)
          .download('/x', target(), cancel: cancel.future);
      cancel.complete();
      await Future<void>.delayed(Duration.zero);

      expect(target().readAsStringSync(), '%PDF');
      expect(await aborted(server.requests.single), isFalse);
    });

    test('a connection lost while it could be stopped is still a ConnectionException', () async {
      Stream<List<int>> broken() async* {
        yield utf8.encode('half');
        throw http.ClientException('Connection reset by peer');
      }

      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(broken(), 200),
      );

      await expectLater(
        downloaderFor(server)
            .download('/x', target(), cancel: Completer<void>().future),
        throwsA(isA<ConnectionException>()),
      );
      expect(target().existsSync(), isFalse);
    });

    group('that may resume', () {
      File sidecar() => File('${target().path}.resume');
      Object? noted() => jsonDecode(sidecar().readAsStringSync());

      /// A file of [length] bytes cut off before an earlier download got it whole: [kept] of it,
      /// noted as the first [length] bytes of the server's file `"e1"`.
      void broken(String kept, {int? length, String? etag = '"e1"'}) {
        target().writeAsStringSync(kept);
        sidecar().writeAsStringSync(
          jsonEncode({'etag': etag, 'length': length ?? kept.length}),
        );
      }

      Stream<List<int>> breaking(String part) async* {
        yield utf8.encode(part);
        throw http.ClientException('Connection reset by peer');
      }

      http.StreamedResponse whole(String body, {String? etag = '"e2"'}) =>
          http.StreamedResponse(
            Stream.value(utf8.encode(body)),
            200,
            contentLength: body.length,
            headers: {'etag': ?etag},
          );

      test('a break keeps what arrived, and the next one asks only for the rest of the same file', () async {
        final server = StreamingFakeServer(
          (request) async => request.headers['range'] == null
              ? http.StreamedResponse(
                  breaking('abcd'),
                  200,
                  contentLength: 8,
                  headers: {'etag': '"e1"'},
                )
              : http.StreamedResponse(
                  chunks(['ef', 'gh']),
                  206,
                  contentLength: 4,
                  headers: {'etag': '"e1"', 'content-range': 'bytes 4-7/8'},
                ),
        );
        await expectLater(
          downloaderFor(server).download('/x', target(), resume: true),
          throwsA(isA<ConnectionException>()),
        );
        expect(target().readAsStringSync(), 'abcd');
        expect(noted(), {'etag': '"e1"', 'length': 4});

        final progress = <(int, int?)>[];
        await downloaderFor(server).download(
          '/x',
          target(),
          resume: true,
          onProgress: (received, total) => progress.add((received, total)),
        );

        expect(target().readAsStringSync(), 'abcdefgh');
        expect(sidecar().existsSync(), isFalse);
        expect(progress, [(6, 8), (8, 8)]);
        final retry = server.requests.last;
        expect(retry.headers['range'], 'bytes=4-');
        expect(retry.headers['if-match'], '"e1"');
      });

      test('bytes past what the sidecar counts are cut off before the rest is added', () async {
        broken('abcdXY', length: 4);
        final server = StreamingFakeServer(
          (_) async => http.StreamedResponse(
            chunks(['efgh']),
            206,
            headers: {'content-range': 'bytes 4-7/8'},
          ),
        );

        await downloaderFor(server).download('/x', target(), resume: true);

        expect(target().readAsStringSync(), 'abcdefgh');
      });

      for (final (name, refusal) in [
        (
          'a file changed on the server',
          () => http.StreamedResponse(const Stream.empty(), 412),
        ),
        (
          'a range past its end',
          () => http.StreamedResponse(const Stream.empty(), 416),
        ),
        (
          'a range from elsewhere',
          () => http.StreamedResponse(
            chunks(['ABCDEFGH']),
            206,
            headers: {'content-range': 'bytes 0-7/8'},
          ),
        ),
        (
          'a range it doesn\'t name',
          () => http.StreamedResponse(chunks(['efgh']), 206),
        ),
      ]) {
        test('$name starts over once, with all of it', () async {
          broken('abcd');
          final server = StreamingFakeServer(
            (request) async => request.headers['range'] == null
                ? whole('ABCDEFGH')
                : refusal(),
          );
          final progress = <(int, int?)>[];

          await downloaderFor(server).download(
            '/x',
            target(),
            resume: true,
            onProgress: (received, total) => progress.add((received, total)),
          );

          expect(target().readAsStringSync(), 'ABCDEFGH');
          expect(sidecar().existsSync(), isFalse);
          expect(progress, [(8, 8)]);
          expect(server.requests, hasLength(2));
          expect(server.requests.last.headers['if-match'], isNull);
        });
      }

      test('a file changed on the server, then the connection lost, leaves nothing that looks whole', () async {
        broken('abcd');
        final server = StreamingFakeServer(
          (request) async => request.headers['range'] == null
              ? throw http.ClientException('Connection refused')
              : http.StreamedResponse(const Stream.empty(), 412),
        );

        await expectLater(
          downloaderFor(server).download('/x', target(), resume: true),
          throwsA(isA<ConnectionException>()),
        );

        expect(target().existsSync(), isFalse);
        expect(sidecar().existsSync(), isFalse);
      });

      test('the body of a range it turns away is left unread', () async {
        broken('abcd');
        var dropped = false;
        final turnedAway = StreamController<List<int>>(
          onCancel: () => dropped = true,
        );
        addTearDown(turnedAway.close);
        final server = StreamingFakeServer(
          (request) async => request.headers['range'] == null
              ? whole('ABCDEFGH')
              : http.StreamedResponse(
                  turnedAway.stream,
                  206,
                  headers: {'content-range': 'bytes 0-7/8'},
                ),
        );

        await downloaderFor(server).download('/x', target(), resume: true);

        expect(dropped, isTrue);
        expect(target().readAsStringSync(), 'ABCDEFGH');
      });

      test('a server that ignores the range sends all of it again', () async {
        broken('abcd');
        final server = StreamingFakeServer((_) async => whole('ABCDEFGH'));

        await downloaderFor(server).download('/x', target(), resume: true);

        expect(target().readAsStringSync(), 'ABCDEFGH');
        expect(server.requests, hasLength(1));
      });

      for (final etag in [null, 'W/"e1"']) {
        test(
          'a file without a strong ETag ($etag) is kept but asked for whole again',
          () async {
            final server = StreamingFakeServer(
              (_) async => http.StreamedResponse(
                breaking('abcd'),
                200,
                headers: {'etag': ?etag},
              ),
            );
            await expectLater(
              downloaderFor(server).download('/x', target(), resume: true),
              throwsA(isA<ConnectionException>()),
            );
            expect(target().readAsStringSync(), 'abcd');
            expect(noted(), {'etag': null, 'length': 0});

            final again = StreamingFakeServer((_) async => whole('abcdefgh'));
            await downloaderFor(again).download('/x', target(), resume: true);

            expect(target().readAsStringSync(), 'abcdefgh');
            expect(again.requests.single.headers['range'], isNull);
          },
        );
      }

      for (final (name, setUpFiles) in [
        (
          'a sidecar that isn\'t JSON',
          () {
            target().writeAsStringSync('abcd');
            sidecar().writeAsStringSync('{"etag');
          },
        ),
        (
          'a file shorter than its sidecar counts',
          () => broken('abcd', length: 6),
        ),
        (
          'a sidecar without its file',
          () {
            broken('abcd');
            target().deleteSync();
          },
        ),
        (
          'a file without its sidecar',
          () => target().writeAsStringSync('abcd'),
        ),
        ('a sidecar with a negative length', () => broken('abcd', length: -1)),
      ]) {
        test('$name is asked for whole', () async {
          setUpFiles();
          final server = StreamingFakeServer((_) async => whole('ABCDEFGH'));

          await downloaderFor(server).download('/x', target(), resume: true);

          expect(target().readAsStringSync(), 'ABCDEFGH');
          expect(server.requests.single.headers['range'], isNull);
          expect(sidecar().existsSync(), isFalse);
        });
      }

      test(
        'a refusal of the rest keeps what arrived for the next time',
        () async {
          broken('abcd');
          final server = StreamingFakeServer(
            (_) async => http.StreamedResponse(
              Stream.value(utf8.encode('{"error":"internal"}')),
              500,
            ),
          );

          await expectLater(
            downloaderFor(server).download('/x', target(), resume: true),
            throwsA(isA<ApiException>()),
          );

          expect(target().readAsStringSync(), 'abcd');
          expect(noted(), {'etag': '"e1"', 'length': 4});
        },
      );

      test('stopped midway, it keeps what arrived', () async {
        final rest = StreamController<List<int>>();
        addTearDown(rest.close);
        Stream<List<int>> halfThenRest() async* {
          yield utf8.encode('half');
          yield* rest.stream;
        }

        final server = StreamingFakeServer(
          (_) async => http.StreamedResponse(
            halfThenRest(),
            200,
            headers: {'etag': '"e1"'},
          ),
        );
        final cancel = Completer<void>();
        final arrived = Completer<void>();
        final download = downloaderFor(server).download(
          '/x',
          target(),
          resume: true,
          onProgress: (_, _) => arrived.complete(),
          cancel: cancel.future,
        );
        await arrived.future;
        cancel.complete();

        await expectLater(download, throwsA(isA<DownloadCancelled>()));
        expect(target().readAsStringSync(), 'half');
        expect(noted(), {'etag': '"e1"', 'length': 4});
      });

      test('stopped while it reads what was kept, it asks nothing and keeps it, with no uncaught '
          'error', () async {
        broken('abcdXX', length: 4);
        final server = StreamingFakeServer(
          (request) async => rangedFile(request, 'abcdefgh', etag: '"e1"'),
        );

        await expectLater(
          downloaderFor(server)
              .download('/x', target(), resume: true, cancel: Future.value()),
          throwsA(isA<DownloadCancelled>()),
        );
        expect(server.requests, isEmpty);
        expect(target().readAsStringSync(), 'abcd');
        expect(noted(), {'etag': '"e1"', 'length': 4});
      });

      test('stopped while it turns a changed file away, it asks nothing more and leaves '
          'nothing', () async {
        broken('abcd');
        final cancel = Completer<void>();
        final turnedAway = StreamController<List<int>>(
          onCancel: () => cancel.complete(),
        );
        addTearDown(turnedAway.close);
        final server = StreamingFakeServer(
          (request) async => request.headers['range'] == null
              ? whole('ABCDEFGH')
              : http.StreamedResponse(turnedAway.stream, 412),
        );

        await expectLater(
          downloaderFor(server)
              .download('/x', target(), resume: true, cancel: cancel.future),
          throwsA(isA<DownloadCancelled>()),
        );
        expect(server.requests, hasLength(1));
        expect(target().existsSync(), isFalse);
        expect(sidecar().existsSync(), isFalse);
      });

      test(
        'notes what reached the disk once every 8 MiB while it runs',
        () async {
          const mebibytes8 = 8 * 1024 * 1024;
          final rest = StreamController<List<int>>();
          Stream<List<int>> body() async* {
            yield List.filled(mebibytes8, 0x25);
            yield* rest.stream;
          }

          Future<void> until(bool Function() done) async {
            for (var tries = 0; tries < 500 && !done(); tries++) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
            expect(done(), isTrue);
          }

          final server = StreamingFakeServer(
            (_) async =>
                http.StreamedResponse(body(), 200, headers: {'etag': '"e1"'}),
          );
          var received = 0;
          final download = downloaderFor(server).download(
            '/x',
            target(),
            resume: true,
            onProgress: (count, _) => received = count,
          );
          await until(
            () => switch (sidecar().existsSync() ? noted() : null) {
              {'length': final int length} => length == mebibytes8,
              _ => false,
            },
          );
          rest.add([0x25]);
          await until(() => received == mebibytes8 + 1);
          expect(noted(), {'etag': '"e1"', 'length': mebibytes8});
          await rest.close();
          await download;

          expect(target().lengthSync(), mebibytes8 + 1);
          expect(sidecar().existsSync(), isFalse);
        },
      );
    });
  });

  group('an upload', () {
    ApiClient uploaderFor(
      ReceivingFakeServer server, {
      Duration timeout = const Duration(seconds: 15),
    }) => ApiClient(server.client, origin, timeout: timeout);

    /// [parts] as the chunks of a file, each [gap] after the one before.
    Stream<List<int>> file(
      List<String> parts, {
      Duration gap = Duration.zero,
    }) async* {
      for (final part in parts) {
        await Future<void>.delayed(gap);
        yield utf8.encode(part);
      }
    }

    /// A file whose first 4 bytes come at once and the rest only as [rest] sends them.
    Stream<List<int>> halfThen(StreamController<List<int>> rest) async* {
      yield utf8.encode('half');
      yield* rest.stream;
    }

    /// The server's answer to a stored file.
    Future<http.StreamedResponse> stored(String path) async =>
        http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'path': path}))),
          201,
          headers: {'content-type': 'application/json'},
        );

    /// Whether the client was told to abort [request].
    Future<bool> aborted(http.BaseRequest request) async {
      final trigger = (request as http.Abortable).abortTrigger!;
      return trigger
          .then((_) => true)
          .timeout(const Duration(seconds: 1), onTimeout: () => false);
    }

    test('sends the file as it is, with its length, its type and the token, and answers the JSON', () async {
      late List<int> received;
      final server = ReceivingFakeServer((_, body) async {
        received = await body.toBytes();
        return stored('Berserk/Berserk v01.pdf');
      });

      final answer = await uploaderFor(server).upload(
        '/api/v1/directories/3/files/Berserk/Berserk%20v01.pdf',
        file(['%PDF', '-1.7']),
        8,
        bearer: 'token-1',
      );

      expect(answer, {'path': 'Berserk/Berserk v01.pdf'});
      expect(utf8.decode(received), '%PDF-1.7');
      final request = server.requests.single;
      expect(request.method, 'PUT');
      expect(
        request.url.toString(),
        'https://books.example.ts.net/api/v1/directories/3/files/Berserk/Berserk%20v01.pdf',
      );
      expect(request.contentLength, 8);
      expect(request.headers['content-type'], 'application/octet-stream');
      expect(request.headers['accept'], 'application/json');
      expect(request.headers['authorization'], 'Bearer token-1');
      expect(request.followRedirects, isFalse);
    });

    test(
      'reports the bytes the connection has taken after each chunk',
      () async {
        final server = ReceivingFakeServer((_, body) async {
          await body.drain<void>();
          return stored('a.pdf');
        });
        final progress = <int>[];

        await uploaderFor(server).upload(
          '/x',
          file(['%PDF', '-1.7', ' tiny']),
          13,
          onProgress: progress.add,
        );

        expect(progress, [4, 8, 13]);
      },
    );

    test(
      'times out on a gap between chunks taken, never on the whole upload',
      () async {
        // Each gap is far below the timeout, all of them together far above it.
        final steady = ReceivingFakeServer((_, body) async {
          await body.drain<void>();
          return stored('a.pdf');
        });
        await uploaderFor(
          steady,
          timeout: const Duration(milliseconds: 150),
        ).upload(
          '/x',
          file([
            'a',
            'b',
            'c',
            'd',
            'e',
            'f',
          ], gap: const Duration(milliseconds: 40)),
          6,
        );

        final rest = StreamController<List<int>>();
        addTearDown(rest.close);
        final stalling = ReceivingFakeServer((_, body) async {
          await body.drain<void>();
          return stored('a.pdf');
        });
        await expectLater(
          uploaderFor(
            stalling,
            timeout: const Duration(milliseconds: 50),
          ).upload('/x', halfThen(rest), 8),
          throwsA(
            isA<ConnectionException>().having(
              (e) => e.cause,
              'cause',
              isA<TimeoutException>(),
            ),
          ),
        );
        expect(await aborted(stalling.requests.single), isTrue);
      },
    );

    test('a server that takes no bytes is a ConnectionException', () async {
      final server = ReceivingFakeServer(
        (_, _) => Completer<http.StreamedResponse>().future,
      );
      await expectLater(
        uploaderFor(
          server,
          timeout: const Duration(milliseconds: 50),
        ).upload('/x', file(['%PDF']), 4),
        throwsA(isA<ConnectionException>()),
      );
      expect(await aborted(server.requests.single), isTrue);
    });

    test(
      'the wait for the answer after the last chunk has the timeout too',
      () async {
        final server = ReceivingFakeServer((_, body) async {
          await body.drain<void>();
          return Completer<http.StreamedResponse>().future;
        });
        await expectLater(
          uploaderFor(
            server,
            timeout: const Duration(milliseconds: 50),
          ).upload('/x', file(['%PDF']), 4),
          throwsA(isA<ConnectionException>()),
        );
      },
    );

    test("the answer's head starts the wait for its body afresh", () async {
      // The head and the body each come within the timeout, both together after it.
      Stream<List<int>> slowBody() async* {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        yield utf8.encode(jsonEncode({'path': 'a.pdf'}));
      }

      final server = ReceivingFakeServer((_, body) async {
        await body.drain<void>();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.StreamedResponse(slowBody(), 201);
      });

      final answer = await uploaderFor(
        server,
        timeout: const Duration(milliseconds: 150),
      ).upload('/x', file(['%PDF']), 4);

      expect(answer, {'path': 'a.pdf'});
    });

    test('a refusal is an ApiException, a proxy without a key a ConnectionException', () async {
      final taken = ReceivingFakeServer((_, body) async {
        await body.drain<void>();
        return http.StreamedResponse(
          Stream.value(utf8.encode('{"error":"file_taken"}')),
          409,
        );
      });
      await expectLater(
        uploaderFor(taken).upload('/x', file(['%PDF']), 4),
        throwsA(
          isA<ApiException>()
              .having((e) => e.status, 'status', 409)
              .having((e) => e.key, 'key', 'file_taken'),
        ),
      );

      final proxy = ReceivingFakeServer(
        (_, _) async => http.StreamedResponse(const Stream.empty(), 502),
      );
      await expectLater(
        uploaderFor(proxy).upload('/x', file(['%PDF']), 4),
        throwsA(isA<ConnectionException>()),
      );
    });

    test('a connection lost midway is a ConnectionException', () async {
      final server = ReceivingFakeServer((_, body) async {
        await body.first;
        throw http.ClientException('Connection reset by peer');
      });
      await expectLater(
        uploaderFor(server).upload('/x', file(['%PDF', '-1.7']), 8),
        throwsA(
          isA<ConnectionException>().having(
            (e) => e.cause,
            'cause',
            isA<http.ClientException>(),
          ),
        ),
      );
    });

    test('a file that cannot be read is a FileSystemException, not a lost connection', () async {
      final server = ReceivingFakeServer((_, body) async {
        await body.drain<void>();
        return stored('a.pdf');
      });
      await expectLater(
        uploaderFor(server).upload(
          '/x',
          Stream.error(const FileSystemException('Gone', '/cache/a.pdf')),
          4,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await aborted(server.requests.single), isTrue);
    });

    test('cancelling stops it and aborts the request', () async {
      final rest = StreamController<List<int>>();
      addTearDown(rest.close);
      final server = ReceivingFakeServer((_, body) async {
        await body.drain<void>();
        return stored('a.pdf');
      });
      final cancel = Completer<void>();
      final progress = <int>[];

      final upload = uploaderFor(server).upload(
        '/x',
        halfThen(rest),
        8,
        onProgress: progress.add,
        cancel: cancel.future,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(progress, [4]);
      cancel.complete();

      await expectLater(upload, throwsA(isA<UploadCancelled>()));
      expect(await aborted(server.requests.single), isTrue);
    });

    test('an upload that ended is not aborted after it', () async {
      final server = ReceivingFakeServer((_, body) async {
        await body.drain<void>();
        return stored('a.pdf');
      });
      final cancel = Completer<void>();

      await uploaderFor(server)
          .upload('/x', file(['%PDF']), 4, cancel: cancel.future);
      cancel.complete();

      expect(await aborted(server.requests.single), isFalse);
    });
  });

  group('a stream', () {
    ApiClient streamerFor(
      StreamingFakeServer server, {
      Duration timeout = ApiClient.defaultTimeout,
    }) => ApiClient(server.client, origin, timeout: timeout);

    Stream<List<int>> body(String text) => Stream.value(utf8.encode(text));

    test(
      'answers a 206 with its head and body, sending the token and the Range',
      () async {
        final server = StreamingFakeServer(
          (_) async => http.StreamedResponse(
            body('%PDF'),
            206,
            contentLength: 4,
            headers: {'content-range': 'bytes 0-3/1000'},
          ),
        );

        final response = await streamerFor(server).stream(
          '/api/v1/books/7/file',
          bearer: 'token-1',
          headers: {'Range': 'bytes=0-3'},
        );

        expect(response.statusCode, 206);
        expect(response.contentLength, 4);
        expect(response.headers['content-range'], 'bytes 0-3/1000');
        expect(await response.stream.bytesToString(), '%PDF');
        final request = server.requests.single;
        expect(request.method, 'GET');
        expect(
          request.url.toString(),
          'https://books.example.ts.net/api/v1/books/7/file',
        );
        expect(request.headers['authorization'], 'Bearer token-1');
        expect(request.headers['range'], 'bytes=0-3');
        expect(request.followRedirects, isFalse);
      },
    );

    test('sends a HEAD when asked for one', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(body(''), 200, contentLength: 9),
      );

      final response = await streamerFor(server).stream('/x', method: 'HEAD');

      expect(server.requests.single.method, 'HEAD');
      expect(response.contentLength, 9);
    });

    group('from a real server', () {
      late HttpServer server;
      late http.Client client;
      setUp(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        client = http.Client();
      });
      tearDown(() async {
        client.close();
        await server.close(force: true);
      });
      ApiClient clientWith(Duration timeout) => ApiClient(
        client,
        Uri.parse('http://127.0.0.1:${server.port}'),
        timeout: timeout,
      );

      test('completing abort ends a request nothing answers', () async {
        server.listen((_) {});
        final abort = Completer<void>();

        final unanswered = clientWith(const Duration(seconds: 10))
            .stream('/silent', abort: abort.future);
        abort.complete();

        await expectLater(unanswered, throwsA(isA<ConnectionException>()));
      });

      test('completing abort drops the body on its way, which closes the connection', () async {
        // A raw socket sees its connection close; a dart:io server's response ignores writes to a
        // closed one without a word.
        final socketServer = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(socketServer.close);
        final dropped = Completer<void>();
        socketServer.listen((socket) async {
          void drop([Object? _]) {
            if (!dropped.isCompleted) {
              dropped.complete();
            }
          }

          socket.listen((_) {}, onDone: drop, onError: drop);
          socket.write('HTTP/1.1 200 OK\r\nContent-Length: ${1 << 30}\r\n\r\n');
          final chunk = List.filled(16 * 1024, 0);
          try {
            while (!dropped.isCompleted) {
              socket.add(chunk);
              await socket.flush();
            }
          } on Exception catch (error) {
            drop(error);
          }
          socket.destroy();
        });
        final abort = Completer<void>();

        final response = await ApiClient(
          client,
          Uri.parse('http://127.0.0.1:${socketServer.port}'),
        ).stream('/film', abort: abort.future);
        final started = Completer<void>();
        final errors = <Object>[];
        response.stream.listen((_) {
          if (!started.isCompleted) {
            started.complete();
          }
        }, onError: errors.add);
        await started.future;
        abort.complete();

        await dropped.future.timeout(const Duration(seconds: 10));
        expect(errors, [isA<ConnectionException>()]);
      });

      test(
        'a body its reader pauses for longer than the timeout goes on',
        () async {
          final rest = Completer<void>();
          server.listen((request) async {
            final response = request.response..bufferOutput = false;
            response.add(utf8.encode('first '));
            await rest.future;
            response.add(utf8.encode('rest'));
            await response.close();
          });
          const timeout = Duration(milliseconds: 200);

          final response = await clientWith(timeout).stream('/x');
          final read = StringBuffer();
          final first = Completer<void>();
          final done = Completer<void>();
          final subscription = response.stream.listen(
            (chunk) {
              read.write(utf8.decode(chunk));
              if (!first.isCompleted) {
                first.complete();
              }
            },
            onError: done.completeError,
            onDone: done.complete,
          );
          await first.future;
          subscription.pause();
          await Future<void>.delayed(timeout * 3);
          rest.complete();
          subscription.resume();

          await done.future;
          expect(read.toString(), 'first rest');
        },
      );
    });

    test('keeps its own token over one in the headers', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(body(''), 200),
      );

      await streamerFor(server).stream(
        '/x',
        bearer: 'token-1',
        headers: {'Authorization': 'Bearer other'},
      );

      expect(server.requests.single.headers['authorization'], 'Bearer token-1');
    });

    test('answers a 304 as it is', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(body(''), 304),
      );

      final response = await streamerFor(server)
          .stream('/x', headers: {'If-None-Match': '"v1"'});

      expect(response.statusCode, 304);
      expect(server.requests.single.headers['if-none-match'], '"v1"');
    });

    test('a refusal throws what the other calls throw', () async {
      final refusals = <(int, String, Matcher)>[
        (
          401,
          '{"error":"unauthorized"}',
          isA<ApiException>()
              .having((e) => e.status, 'status', 401)
              .having((e) => e.key, 'key', 'unauthorized'),
        ),
        (
          404,
          '{"error":"not_found"}',
          isA<ApiException>().having((e) => e.key, 'key', 'not_found'),
        ),
        (502, '', isA<ConnectionException>()),
        (500, '', isA<FormatException>()),
      ];
      for (final (status, text, matcher) in refusals) {
        final server = StreamingFakeServer(
          (_) async => http.StreamedResponse(body(text), status),
        );
        await expectLater(
          streamerFor(server).stream('/x'),
          throwsA(matcher),
          reason: '$status $text',
        );
      }
    });

    test('no answer is a ConnectionException', () async {
      final server = StreamingFakeServer(
        (_) async => throw http.ClientException('Connection refused'),
      );

      await expectLater(
        streamerFor(server).stream('/x'),
        throwsA(isA<ConnectionException>()),
      );
    });

    test('a body that stalls ends in a ConnectionException', () async {
      final stalled = StreamController<List<int>>()..add(utf8.encode('half'));
      addTearDown(stalled.close);
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(stalled.stream, 206),
      );

      final response = await streamerFor(
        server,
        timeout: const Duration(milliseconds: 50),
      ).stream('/x');

      await expectLater(
        response.stream.toList(),
        throwsA(isA<ConnectionException>()),
      );
    });
  });

  group('revalidate', () {
    test('names the ETag it has in If-None-Match, and asks for JSON', () async {
      final server = FakeServer((_) async => jsonAnswer({'ok': true}));

      await clientFor(server)
          .revalidate('/api/v1/locales/de/translations', etag: '"v1"');
      await clientFor(server).revalidate('/api/v1/locales/de/translations');

      final [withTag, without] = server.requests;
      expect(withTag.method, 'GET');
      expect(withTag.url, origin.resolve('/api/v1/locales/de/translations'));
      expect(withTag.headers['if-none-match'], '"v1"');
      expect(withTag.headers['accept'], 'application/json');
      expect(without.headers.containsKey('if-none-match'), isFalse);
    });

    test('a 304 is an answer, and so is a 2xx with its whole body', () async {
      final server = FakeServer(
        (request) async => request.headers['if-none-match'] == '"v1"'
            ? http.Response('', 304)
            : http.Response('{"a": 1}', 200, headers: {'etag': '"v2"'}),
      );

      final unchanged = await clientFor(server).revalidate('/x', etag: '"v1"');
      expect(unchanged.statusCode, 304);

      final changed = await clientFor(server).revalidate('/x', etag: '"v0"');
      expect(changed.statusCode, 200);
      expect(changed.body, '{"a": 1}');
      expect(changed.headers['etag'], '"v2"');
    });

    test('refuses like the JSON calls', () async {
      final refused = FakeServer(
        (_) async => jsonAnswer({'error': 'not_found'}, 404),
      );
      await expectLater(
        clientFor(refused).revalidate('/x'),
        throwsA(isA<ApiException>().having((e) => e.key, 'key', 'not_found')),
      );

      final down = FakeServer(
        (_) async => throw http.ClientException('Connection refused'),
      );
      await expectLater(
        clientFor(down).revalidate('/x'),
        throwsA(isA<ConnectionException>()),
      );
    });
  });

  test('getText answers the body and refuses like the JSON calls', () async {
    final pong = FakeServer(
      (_) async =>
          http.Response('pong', 200, headers: {'content-type': 'text/plain'}),
    );
    expect(await clientFor(pong).getText('/health'), 'pong');
    expect(pong.requests.single.headers.containsKey('accept'), isFalse);

    final missing = FakeServer((_) async => http.Response('', 404));
    await expectLater(
      clientFor(missing).getText('/health'),
      throwsFormatException,
    );
  });
}
