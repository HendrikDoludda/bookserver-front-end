import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://media.example.net:8920');

  FakeServer answering(http.Response response) =>
      FakeServer((_) async => response);

  test('a request goes to the path on the origin, with its query, headers and JSON body, and '
      'follows no redirect', () async {
    final server = answering(jsonAnswer({'ok': true}));

    final response = await MediaHttp(server.client, origin).send(
      'POST',
      '/Users/AuthenticateByName',
      query: {'format': 'json'},
      headers: {'authorization': 'MediaBrowser Client="x"'},
      json: {'Username': 'jo'},
    );

    final request = server.requests.single;
    expect(
      request.url.toString(),
      'https://media.example.net:8920/Users/AuthenticateByName?format=json',
    );
    expect(request.followRedirects, isFalse);
    expect(request.headers['authorization'], 'MediaBrowser Client="x"');
    expect(request.headers['content-type'], startsWith('application/json'));
    expect(jsonDecode(request.body), {'Username': 'jo'});
    expect(response.statusCode, 200);
  });

  test("a path's own query stays, the query given joins it", () async {
    final server = answering(http.Response('', 200));

    await MediaHttp(server.client, origin).send(
      'GET',
      '/library/sections/2/all?type=1',
      query: {'X-Plex-Container-Start': '0'},
    );

    expect(server.requests.single.url.queryParameters, {
      'type': '1',
      'X-Plex-Container-Start': '0',
    });
  });

  test('a path that leaves the origin is refused before anything is sent, and the refusal '
      'names no path', () async {
    final server = answering(http.Response('', 200));
    final media = MediaHttp(server.client, origin);

    for (final path in [
      'https://elsewhere.example/thumb?key=secret',
      '//elsewhere.example/thumb?key=secret',
      'http://media.example.net:8920/thumb?key=secret',
      'thumb?key=secret',
      '',
      // Dart reads a backslash after the scheme as a slash, as a browser does.
      r'/\elsewhere.example/thumb?key=secret',
    ]) {
      await expectLater(
        media.send('GET', path),
        throwsA(
          isA<FormatException>().having(
            (error) => '$error',
            'text',
            isNot(contains('secret')),
          ),
        ),
        reason: path,
      );
    }
    expect(server.requests, isEmpty);
  });

  test('every status but a redirect is the caller to read', () async {
    for (final status in [200, 204, 400, 401, 403, 404, 500]) {
      final response = await MediaHttp(
        answering(http.Response('', status)).client,
        origin,
      ).send('GET', '/System/Info/Public');

      expect(response.statusCode, status);
    }
  });

  test('a redirect is refused, its target never asked', () async {
    for (final status in [301, 302, 303, 307, 308]) {
      final server = answering(
        http.Response(
          '',
          status,
          headers: {'location': 'http://elsewhere.example/'},
        ),
      );

      await expectLater(
        MediaHttp(server.client, origin).send('GET', '/System/Info/Public'),
        throwsFormatException,
        reason: '$status',
      );
      expect(server.requests, hasLength(1));
    }
  });

  test("a proxy's 502, 503 or 504 means the server didn't answer", () async {
    for (final status in [502, 503, 504]) {
      await expectLater(
        MediaHttp(
          answering(http.Response('Bad gateway', status)).client,
          origin,
        ).send('GET', '/System/Info/Public'),
        throwsA(isA<ConnectionException>()),
        reason: '$status',
      );
    }
  });

  test('a failed connection or a timeout is a ConnectionException that names no URL', () async {
    final secretUrl = origin.resolve('/Videos/1/master.m3u8?ApiKey=secret');
    for (final (what, failure) in [
      (
        'a client failure',
        http.ClientException('Connection refused', secretUrl),
      ),
      ('a socket failure', const SocketException('Connection reset')),
      ('a TLS failure', const HandshakeException('Bad certificate')),
    ]) {
      final server = FakeServer((_) async => throw failure);

      await expectLater(
        MediaHttp(server.client, origin).send('GET', '/Videos/1/master.m3u8'),
        throwsA(
          isA<ConnectionException>().having(
            (error) => '$error',
            'text',
            isNot(anyOf(contains('secret'), contains('/Videos'))),
          ),
        ),
        reason: what,
      );
    }

    final silent = FakeServer((_) => Completer<http.Response>().future);
    await expectLater(
      MediaHttp(
        silent.client,
        origin,
        timeout: const Duration(milliseconds: 10),
      ).send('GET', '/System/Info/Public'),
      throwsA(
        isA<ConnectionException>().having(
          (error) => error.cause,
          'cause',
          isA<TimeoutException>(),
        ),
      ),
    );
  });
  group('open', () {
    test('sends a GET or a HEAD to the path with its headers, follows no redirect, and answers '
        'as soon as the body starts', () async {
      final body = StreamController<List<int>>();
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(
          body.stream,
          206,
          headers: {'content-range': 'bytes 0-3/10'},
        ),
      );

      final response = await MediaHttp(server.client, origin).open(
        'GET',
        '/Videos/1/stream?static=true',
        headers: {'range': 'bytes=0-3'},
      );

      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(
        request.url.toString(),
        'https://media.example.net:8920/Videos/1/stream?static=true',
      );
      expect(request.followRedirects, isFalse);
      expect(request.headers['range'], 'bytes=0-3');
      expect(response.statusCode, 206);
      expect(response.headers['content-range'], 'bytes 0-3/10');
      final chunks = response.stream.toList();
      body
        ..add([1, 2])
        ..add([3, 4]);
      await body.close();
      expect(await chunks, [
        [1, 2],
        [3, 4],
      ]);

      await MediaHttp(server.client, origin).open('HEAD', '/Videos/1/stream');
      expect(server.requests.last.method, 'HEAD');
    });

    test('refuses another method, and a path that leaves the origin, before anything is '
        'sent', () async {
      final server = StreamingFakeServer(
        (_) async => http.StreamedResponse(const Stream.empty(), 200),
      );
      final media = MediaHttp(server.client, origin);

      await expectLater(
        media.open('POST', '/Sessions/Playing'),
        throwsArgumentError,
      );
      for (final path in [
        'https://elsewhere.example/x',
        '//elsewhere.example/x',
        'x',
      ]) {
        await expectLater(
          media.open('GET', path),
          throwsFormatException,
          reason: path,
        );
      }
      expect(server.requests, isEmpty);
    });

    test("a redirect, or a proxy's 502, 503 or 504, throws and its body is dropped unread", () async {
      var dropped = 0;
      for (final (status, matcher) in [
        (302, throwsFormatException),
        (307, throwsFormatException),
        (502, throwsA(isA<ConnectionException>())),
        (504, throwsA(isA<ConnectionException>())),
      ]) {
        final body = StreamController<List<int>>(onCancel: () => dropped++);
        final server = StreamingFakeServer(
          (_) async => http.StreamedResponse(
            body.stream,
            status,
            headers: {'location': 'https://elsewhere.example/'},
          ),
        );

        await expectLater(
          MediaHttp(server.client, origin).open('GET', '/Videos/1/stream'),
          matcher,
          reason: '$status',
        );
        expect(server.requests, hasLength(1), reason: '$status');
      }
      await pumpEventQueue();
      expect(dropped, 4);
    });

    test('the timeout counts until the answer starts: a body slower than it still arrives, an '
        'answer that never starts is a ConnectionException', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final release = Completer<void>();
      server.listen((request) async {
        try {
          if (request.uri.path == '/silent') {
            await release.future;
          } else {
            request.response.write('first');
            await request.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 700));
            request.response.write(' last');
          }
          await request.response.close();
        } on Exception {
          // The app went away.
        }
      });
      final media = MediaHttp(
        IOClient(HttpClient()),
        Uri.parse('http://127.0.0.1:${server.port}'),
        timeout: const Duration(milliseconds: 300),
      );

      final slow = await media.open('GET', '/slow');
      expect(await slow.stream.bytesToString(), 'first last');

      await expectLater(
        media.open('GET', '/silent'),
        throwsA(isA<ConnectionException>()),
      );
      release.complete();
    });

    test(
      'completing abort drops the body on its way, which closes the connection',
      () async {
        // A raw socket sees its connection close; a dart:io server's response ignores writes to a
        // closed one without a word.
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        final dropped = Completer<void>();
        server.listen((socket) async {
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

        final response = await MediaHttp(
          IOClient(HttpClient()),
          Uri.parse('http://127.0.0.1:${server.port}'),
        ).open('GET', '/stream', abort: abort.future);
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
        expect(errors, [isA<http.RequestAbortedException>()]);
      },
    );
  });
}
