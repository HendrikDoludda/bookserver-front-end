import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/api_client.dart';
import 'package:http/http.dart' as http;

/// Sends a media server's API requests, all to its [origin]: a redirect is never followed, and a
/// request gives up after [timeout].
class MediaHttp {
  MediaHttp(
    this._client,
    this.origin, {
    this.timeout = ApiClient.defaultTimeout,
  });

  final http.Client _client;
  final Uri origin;
  final Duration timeout;

  /// Sends [method] to [path] — a path on [origin], with or without a query — adding [query] to
  /// it, and answers the server's answer, whatever its status, unless it is a redirect. Throws
  /// [FormatException] for a path elsewhere and for a redirect, and [ConnectionException] when
  /// the server doesn't answer or a proxy in front of it says it is down.
  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
    Object? json,
  }) async {
    final request = http.Request(method, _url(path, query))
      // A media server's API answers where it is asked: a redirect means something else
      // answered, such as a Wi-Fi login page, and following one would take the token along.
      ..followRedirects = false
      ..headers.addAll(headers);
    if (json != null) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(json));
    }
    final response = await _guarded(() => _exchange(request).timeout(timeout));
    final status = response.statusCode;
    if (status >= 300 && status < 400) {
      throw FormatException('HTTP $status, a redirect');
    }
    if (const {502, 503, 504}.contains(status)) {
      throw ConnectionException('HTTP $status from a proxy');
    }
    return response;
  }

  /// [path] on [origin] with [query] added; a path that would leave [origin] throws.
  Uri _url(String path, Map<String, String> query) {
    Uri? url;
    if (path.startsWith('/') && !path.startsWith('//')) {
      try {
        url = origin.resolve(path);
      } on FormatException {
        // Thrown again below, without the path in it.
      }
    }
    if (url == null ||
        url.scheme != origin.scheme ||
        url.host != origin.host ||
        url.port != origin.port) {
      throw const FormatException('Not a path on the media server');
    }
    return query.isEmpty
        ? url
        : url.replace(queryParameters: {...url.queryParameters, ...query});
  }

  Future<http.Response> _exchange(http.Request request) async =>
      http.Response.fromStream(await _client.send(request));
}

/// Runs [exchange], turning a failed connection or a timeout into a [ConnectionException] that
/// names no URL: one a server hands out can carry a key.
Future<T> _guarded<T>(Future<T> Function() exchange) async {
  try {
    return await exchange();
  } on http.ClientException catch (error) {
    throw ConnectionException(http.ClientException(error.message));
  } on IOException catch (error) {
    throw ConnectionException(error);
  } on TimeoutException catch (error) {
    throw ConnectionException(error);
  }
}
