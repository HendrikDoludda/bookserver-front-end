import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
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

  /// Opens [path] for the player: a GET or a HEAD whose answer comes back as soon as it starts,
  /// its body still on its way. As with [send], a redirect throws `FormatException`, and a
  /// proxy's 502–504 or a failed connection a [ConnectionException]; [timeout] counts only until
  /// the answer starts. Completing [abort] drops the request, or the body still arriving.
  Future<http.StreamedResponse> open(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Future<void>? abort,
  }) async {
    if (method != 'GET' && method != 'HEAD') {
      throw ArgumentError.value(method, 'method', 'Not GET or HEAD');
    }
    final timedOut = Completer<void>();
    final request =
        http.AbortableRequest(
            method,
            _url(path, const {}),
            abortTrigger: Future.any([timedOut.future, ?abort]),
          )
          ..followRedirects = false
          ..headers.addAll(headers);
    final timer = Timer(timeout, timedOut.complete);
    final http.StreamedResponse response;
    try {
      response = await _guarded(() => _client.send(request));
    } finally {
      timer.cancel();
    }
    final status = response.statusCode;
    if (status >= 300 && status < 400) {
      _discard(response);
      throw FormatException('HTTP $status, a redirect');
    }
    if (const {502, 503, 504}.contains(status)) {
      _discard(response);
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

/// Throws for a status other than a success: [MediaServerSignedOut] for a 401 once [signedIn], as
/// the server no longer takes the record's sign-in, and `FormatException` for any other.
void checkMediaStatus(http.Response response, {bool signedIn = true}) {
  final status = response.statusCode;
  if (status == 401 && signedIn) {
    throw const MediaServerSignedOut();
  }
  if (status < 200 || status >= 300) {
    throw FormatException('HTTP $status');
  }
}

/// Opens [path] of [playback] — its stream, or a file beside it such as a subtitle — through
/// [client], with the session's headers and the [range] of bytes asked for, never packed. Throws
/// [MediaServerSignedOut] for a 401, and otherwise as [MediaHttp.open] does.
Future<http.StreamedResponse> openPlayback(
  http.Client client,
  Playback playback,
  String method,
  String path, {
  String? range,
  Future<void>? abort,
}) async {
  final response = await MediaHttp(client, playback.origin).open(
    method,
    path,
    headers: {
      ...playback.headers,
      // The proxy hands the player the length the server states, which a gzipped answer would
      // run past once the client unpacks it, as Emby's playlists and Plex's subtitles are.
      'accept-encoding': 'identity',
      'range': ?range,
    },
    abort: abort,
  );
  if (response.statusCode == 401) {
    _discard(response);
    throw const MediaServerSignedOut();
  }
  return response;
}

/// Drops [response]'s body unread, which closes its connection.
void _discard(http.StreamedResponse response) {
  unawaited(response.stream.listen(null, onError: (_) {}).cancel());
}

/// The JSON a media server answered; throws `FormatException` for anything else.
Object? mediaJson(http.Response response) =>
    jsonDecode(utf8.decode(response.bodyBytes));

/// [mediaJson], or null for an answer that isn't JSON.
Object? mediaJsonOrNull(http.Response response) {
  try {
    return mediaJson(response);
  } on FormatException {
    return null;
  }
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
