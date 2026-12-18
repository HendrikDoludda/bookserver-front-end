import 'dart:convert';

import 'package:bookserver/data/api_version.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Stands in for the server: answers each request with [answer] and keeps every request it got. A
/// request [streamed] answers gets that answer instead, its body arriving as the test sends it,
/// as an event stream's does.
class FakeServer {
  FakeServer(this.answer, {this.streamed});

  final Future<http.Response> Function(http.Request request) answer;
  final Future<http.StreamedResponse>? Function(http.Request request)? streamed;
  final requests = <http.Request>[];

  late final http.Client client = switch (streamed) {
    null => _answers,
    final streamed => _WithStreams(_answers, (request) {
      final answer = streamed(request);
      if (answer != null) {
        requests.add(request);
      }
      return answer;
    }),
  };

  late final _answers = MockClient((request) {
    requests.add(request);
    return answer(request);
  });
}

/// Sends a request [streamed] answers to it, and every other to [_inner].
class _WithStreams extends http.BaseClient {
  _WithStreams(this._inner, this._streamed);

  final http.Client _inner;
  final Future<http.StreamedResponse>? Function(http.Request request) _streamed;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      (request is http.Request ? _streamed(request) : null) ??
      _inner.send(request);
}

/// Stands in for the server with answers whose body arrives in chunks, as a download's does.
class StreamingFakeServer {
  StreamingFakeServer(this.answer);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) answer;
  final requests = <http.BaseRequest>[];

  late final http.Client client = MockClient.streaming((request, _) {
    requests.add(request);
    return answer(request);
  });
}

/// Stands in for the server reading a request's body as it streams in, as an upload's: [answer]
/// reads the body as it likes — at its own pace, or not at all.
class ReceivingFakeServer {
  ReceivingFakeServer(this.answer);

  final Future<http.StreamedResponse> Function(
    http.BaseRequest request,
    http.ByteStream body,
  )
  answer;
  final requests = <http.BaseRequest>[];

  late final http.Client client = MockClient.streaming((request, body) {
    requests.add(request);
    return answer(request, body);
  });
}

/// [file] as the server's file service answers [request] for it, under the ETag [etag]: from the
/// byte a `Range` asks for, else whole; 412 to an `If-Match` naming another ETag, 416 to a range
/// past its end. With [breakAfter], its body breaks off as a lost connection does once that byte
/// of the file is reached.
http.StreamedResponse rangedFile(
  http.BaseRequest request,
  String file, {
  String etag = '"1"',
  int? breakAfter,
}) {
  final bytes = utf8.encode(file);
  if (request.headers['if-match'] case final named? when named != etag) {
    return http.StreamedResponse(const Stream.empty(), 412);
  }
  final range = RegExp(r'^bytes=(\d+)-$')
      .firstMatch(request.headers['range'] ?? '');
  final start = range == null ? 0 : int.parse(range[1]!);
  if (start >= bytes.length && range != null) {
    return http.StreamedResponse(
      const Stream.empty(),
      416,
      headers: {'content-range': 'bytes */${bytes.length}'},
    );
  }
  final end = breakAfter == null
      ? bytes.length
      : breakAfter.clamp(start, bytes.length);
  Stream<List<int>> body() async* {
    if (end > start) {
      yield bytes.sublist(start, end);
    }
    if (breakAfter != null) {
      throw http.ClientException('Connection reset by peer');
    }
  }

  return http.StreamedResponse(
    body(),
    range == null ? 200 : 206,
    contentLength: bytes.length - start,
    headers: {
      'etag': etag,
      if (range != null)
        'content-range': 'bytes $start-${bytes.length - 1}/${bytes.length}',
    },
  );
}

/// The answer to `GET /api/v1/server` of a book server serving the API versions from [oldest] to
/// [current]: by default only the one the app was built for.
http.Response serverInfoAnswer({
  int current = apiVersion,
  int oldest = apiVersion,
}) => jsonAnswer({
  'name': 'bookserver',
  'api': {'current': current, 'oldest': oldest},
});

/// A JSON answer as the server sends one: `application/json` without a charset.
http.Response jsonAnswer(Object? body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);
