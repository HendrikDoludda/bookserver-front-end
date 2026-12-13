import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/media/media_server.dart';
import 'package:http/http.dart' as http;

/// How the proxy has a request of the player's answered: a GET or a HEAD of [path] — a path on
/// the media server, with its query — for the [range] of bytes asked; completing [abort] drops
/// it.
typedef PlayerFetch = Future<http.StreamedResponse> Function(
  String method,
  String path, {
  String? range,
  Future<void>? abort,
});

/// A server on the device's loopback address that the player plays from: a request under its
/// secret path goes on through a [PlayerFetch], and the answer streams back. The player thus
/// connects to nothing beyond the device and never holds a sign-in.
class LoopbackProxy {
  LoopbackProxy._(this._server, this._fetch) : _prefix = '/${newMediaId()}/';

  final HttpServer _server;
  final PlayerFetch _fetch;

  /// The secret path: another app on the device can reach the port, but can't guess this.
  final String _prefix;

  /// What the player reads of an answer; nothing else of it goes back.
  static const _passed = [
    HttpHeaders.contentTypeHeader,
    HttpHeaders.contentRangeHeader,
    HttpHeaders.acceptRangesHeader,
  ];

  /// Starts a proxy that has each request answered by [fetch].
  static Future<LoopbackProxy> start(PlayerFetch fetch) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = LoopbackProxy._(server, fetch);
    server.listen(proxy._answer);
    return proxy;
  }

  /// Where the player asks for [path], a path on the media server with its query.
  String url(String path) {
    if (!path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'Not a path');
    }
    return 'http://127.0.0.1:${_server.port}$_prefix${path.substring(1)}';
  }

  /// Stops answering; requests on their way break off.
  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.path;
    if (!path.startsWith(_prefix)) {
      return _refuse(response, HttpStatus.notFound);
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      return _refuse(response, HttpStatus.methodNotAllowed);
    }
    final query = request.uri.hasQuery ? '?${request.uri.query}' : '';
    // The player closing its connection, as it does to seek, drops the request on the server.
    final closed = Completer<void>();
    unawaited(
      response.done
          .then<void>((_) {}, onError: (Object _) {})
          .whenComplete(closed.complete),
    );
    final http.StreamedResponse answer;
    try {
      answer = await _fetch(
        request.method,
        '/${path.substring(_prefix.length)}$query',
        range: request.headers.value(HttpHeaders.rangeHeader),
        abort: closed.future,
      );
    } on Exception {
      return _refuse(response, HttpStatus.badGateway);
    }
    try {
      response.statusCode = answer.statusCode;
      for (final name in _passed) {
        if (answer.headers[name] case final value?) {
          response.headers.set(name, value);
        }
      }
      if (answer.contentLength case final length?) {
        response.contentLength = length;
      }
      await response.addStream(answer.stream);
      await response.close();
    } on Exception {
      // The player went away, or the server's answer broke off: the connection ends unfinished,
      // which the player notices, as a length it was told never arrives.
      unawaited(response.close().then<void>((_) {}, onError: (Object _) {}));
    }
  }

  Future<void> _refuse(HttpResponse response, int status) async {
    try {
      response.statusCode = status;
      await response.close();
    } on Exception {
      // The player went away already.
    }
  }
}
