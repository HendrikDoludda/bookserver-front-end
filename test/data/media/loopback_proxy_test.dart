import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:bookserver/data/media/media_http.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';

/// A media server on this device: answers each request with [answer] and keeps what it was asked.
class _Upstream {
  _Upstream._(this._server, this.answer);

  final HttpServer _server;
  final Future<void> Function(HttpRequest request) answer;
  final requests = <({String method, String target, HttpHeaders headers})>[];

  static Future<_Upstream> start(
    Future<void> Function(HttpRequest request) answer,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final upstream = _Upstream._(server, answer);
    server.listen((request) {
      upstream.requests.add((
        method: request.method,
        target: '${request.uri}',
        headers: request.headers,
      ));
      unawaited(upstream.answer(request));
    });
    return upstream;
  }

  Uri get origin => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> close() => _server.close(force: true);
}

/// What the player got for [url].
Future<({int status, HttpHeaders headers, String body})> _ask(
  String url, {
  String method = 'GET',
  Map<String, String> headers = const {},
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse(url));
    headers.forEach(request.headers.set);
    final response = await request.close();
    return (
      status: response.statusCode,
      headers: response.headers,
      body: await utf8.decodeStream(response),
    );
  } finally {
    client.close(force: true);
  }
}

Future<void> _text(HttpRequest request, String text, {int status = 200}) async {
  final body = utf8.encode(text);
  request.response
    ..statusCode = status
    ..contentLength = body.length
    ..headers.contentType = ContentType('video', 'mp4')
    ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
    ..headers.set(HttpHeaders.setCookieHeader, 'session=s1')
    ..add(body);
  await request.response.close();
}

void main() {
  late _Upstream upstream;
  late LoopbackProxy proxy;
  final failures = <Exception>[];

  Future<void> start(Future<void> Function(HttpRequest request) answer) async {
    upstream = await _Upstream.start(answer);
    addTearDown(upstream.close);
    final playback = Playback(
      itemId: '1',
      origin: upstream.origin,
      path: '/Videos/1/stream?static=true',
      headers: const {'x-emby-token': 'token-1'},
      transcoding: false,
      sessionId: 'session-1',
    );
    final client = IOClient(HttpClient());
    proxy = await LoopbackProxy.start((
      method,
      path, {
      String? range,
      Future<void>? abort,
    }) async {
      try {
        return await openPlayback(
          client,
          playback,
          method,
          path,
          range: range,
          abort: abort,
        );
      } on Exception catch (error) {
        failures.add(error);
        rethrow;
      }
    });
    addTearDown(proxy.close);
  }

  setUp(failures.clear);

  test('a GET goes to the media server with the session\'s sign-in, and its answer streams '
      'back with what the player reads of it', () async {
    await start((request) => _text(request, 'hello'));

    final answer = await _ask(
      proxy.url('/Videos/1/stream?static=true&tag=a%2Fb'),
      headers: {'cookie': 'mine=1', 'authorization': 'not the session'},
    );

    expect(answer.status, 200);
    expect(answer.body, 'hello');
    expect(answer.headers.contentType?.mimeType, 'video/mp4');
    expect(answer.headers.contentLength, 5);
    expect(answer.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
    expect(answer.headers.value(HttpHeaders.setCookieHeader), isNull);
    final asked = upstream.requests.single;
    expect(asked.method, 'GET');
    expect(asked.target, '/Videos/1/stream?static=true&tag=a%2Fb');
    expect(asked.headers.value('x-emby-token'), 'token-1');
    for (final name in [
      'cookie',
      'authorization',
      'forwarded',
      'x-forwarded-for',
      'via',
    ]) {
      expect(asked.headers.value(name), isNull, reason: name);
    }
  });

  test(
    'the range the player asks for goes on, and the part comes back',
    () async {
      await start((request) async {
        expect(request.headers.value(HttpHeaders.rangeHeader), 'bytes=2-3');
        request.response
          ..statusCode = HttpStatus.partialContent
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 2-3/5')
          ..write('ll');
        await request.response.close();
      });

      final answer = await _ask(
        proxy.url('/Videos/1/stream'),
        headers: {'range': 'bytes=2-3'},
      );

      expect(answer.status, HttpStatus.partialContent);
      expect(
        answer.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 2-3/5',
      );
      expect(answer.body, 'll');
    },
  );

  test('an answer the server packs for a client that takes gzip, as Emby packs a playlist, comes '
      'whole and at the length it states', () async {
    final playlist = [
      '#EXTM3U',
      for (var segment = 0; segment < 40; segment++) ...[
        '#EXTINF:3.000000, nocache',
        'hls1/main/$segment.ts',
      ],
    ].join('\n');
    await start((request) async {
      final packed =
          request.headers
              .value(HttpHeaders.acceptEncodingHeader)
              ?.contains('gzip') ??
          false;
      final body = utf8.encode(playlist);
      final sent = packed ? gzip.encode(body) : body;
      request.response
        ..contentLength = sent.length
        ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
      if (packed) {
        request.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      }
      request.response.add(sent);
      await request.response.close();
    });

    final answer = await _ask(proxy.url('/Videos/1/master.m3u8'));

    expect(answer.status, 200);
    expect(answer.body, playlist);
    expect(answer.headers.contentLength, utf8.encode(playlist).length);
    expect(
      upstream.requests.single.headers.value(HttpHeaders.acceptEncodingHeader),
      'identity',
    );
    expect(failures, isEmpty);
  });

  test(
    'a HEAD goes on as one, and its length comes back without a body',
    () async {
      await start((request) async {
        request.response.contentLength = 1234;
        await request.response.close();
      });

      final answer = await _ask(proxy.url('/Videos/1/stream'), method: 'HEAD');

      expect(upstream.requests.single.method, 'HEAD');
      expect(answer.status, 200);
      expect(answer.headers.contentLength, 1234);
      expect(answer.body, isEmpty);
    },
  );

  test(
    'outside the secret path, or other than a GET or a HEAD, nothing goes on',
    () async {
      await start((request) => _text(request, 'hello'));
      final url = Uri.parse(proxy.url('/Videos/1/stream'));

      final guessed = await _ask(
        url.replace(path: '/0123456789abcdef/Videos/1/stream').toString(),
      );
      final bare = await _ask(url.replace(path: '/Videos/1/stream').toString());
      final posted = await _ask(url.toString(), method: 'POST');

      expect(guessed.status, HttpStatus.notFound);
      expect(bare.status, HttpStatus.notFound);
      expect(posted.status, HttpStatus.methodNotAllowed);
      expect(upstream.requests, isEmpty);
    },
  );

  test('a path that would leave the media server is refused before anything is sent', () async {
    await start((request) => _text(request, 'hello'));

    final answer = await _ask(proxy.url('//elsewhere.example/stream'));

    expect(answer.status, HttpStatus.badGateway);
    expect(upstream.requests, isEmpty);
    expect(failures.single, isA<FormatException>());
    expect(() => proxy.url('Videos/1/stream'), throwsArgumentError);
  });

  test('a redirect is not followed: the player gets a 502, the target is never asked', () async {
    await start((request) async {
      if (request.uri.path == '/elsewhere') {
        return _text(request, 'moved');
      }
      request.response
        ..statusCode = HttpStatus.found
        ..headers.set(HttpHeaders.locationHeader, '/elsewhere');
      await request.response.close();
    });

    final answer = await _ask(proxy.url('/Videos/1/stream'));

    expect(answer.status, HttpStatus.badGateway);
    expect(upstream.requests.map((request) => request.target), [
      '/Videos/1/stream',
    ]);
    expect(failures.single, isA<FormatException>());
  });

  test('a sign-in the server refuses is a 502 for the player and MediaServerSignedOut for the '
      'app', () async {
    await start((request) => _text(request, 'no', status: 401));

    final answer = await _ask(proxy.url('/Videos/1/stream'));

    expect(answer.status, HttpStatus.badGateway);
    expect(failures.single, isA<MediaServerSignedOut>());
  });

  test('a status the server answers that is neither a redirect nor a refused sign-in goes back '
      'as it is', () async {
    await start((request) => _text(request, 'gone', status: 404));

    final answer = await _ask(proxy.url('/Videos/1/stream'));

    expect(answer.status, HttpStatus.notFound);
    expect(failures, isEmpty);
  });

  test('the player going away, as it does to seek, drops the request on the server', () async {
    // A raw socket sees its connection close; a dart:io server's response ignores writes to a
    // closed one without a word.
    final media = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(media.close);
    final dropped = Completer<void>();
    media.listen((socket) async {
      void drop([Object? _]) {
        if (!dropped.isCompleted) {
          dropped.complete();
        }
      }

      socket.listen((_) {}, onDone: drop, onError: drop);
      socket.write(
        'HTTP/1.1 200 OK\r\nContent-Length: ${1 << 30}\r\n'
        'Content-Type: video/mp4\r\n\r\n',
      );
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
    final playback = Playback(
      itemId: '1',
      origin: Uri.parse('http://127.0.0.1:${media.port}'),
      path: '/Videos/1/stream',
      headers: const {'x-emby-token': 'token-1'},
      transcoding: false,
      sessionId: 'session-1',
    );
    final client = IOClient(HttpClient());
    final proxy = await LoopbackProxy.start(
      (method, path, {String? range, Future<void>? abort}) => openPlayback(
        client,
        playback,
        method,
        path,
        range: range,
        abort: abort,
      ),
    );
    addTearDown(proxy.close);
    final url = Uri.parse(proxy.url('/Videos/1/stream'));
    final player = await Socket.connect(url.host, url.port);
    player.write(
      'GET ${url.path} HTTP/1.1\r\nHost: ${url.host}\r\nConnection: close\r\n\r\n',
    );
    final received = Completer<void>();
    final listening = player.listen((_) {
      if (!received.isCompleted) {
        received.complete();
      }
    }, onError: (Object _) {});
    await received.future;

    player.destroy();

    await dropped.future.timeout(const Duration(seconds: 10));
    await listening.cancel();
  });

  test('once closed, it answers nothing', () async {
    await start((request) => _text(request, 'hello'));
    final url = proxy.url('/Videos/1/stream');

    await proxy.close();

    await expectLater(_ask(url), throwsA(isA<SocketException>()));
    expect(upstream.requests, isEmpty);
  });
}
