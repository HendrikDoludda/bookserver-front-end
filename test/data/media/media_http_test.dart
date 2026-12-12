import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_http.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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
}
