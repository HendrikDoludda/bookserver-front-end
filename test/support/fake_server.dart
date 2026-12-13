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
