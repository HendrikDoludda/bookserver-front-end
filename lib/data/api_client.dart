import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// The server refused with `{"error": key}`; the app shows the text `errors.<key>`.
class ApiException implements Exception {
  const ApiException(this.status, this.key);

  final int status;
  final String key;

  @override
  String toString() => 'ApiException($status, $key)';
}

/// The server didn't answer: no connection, a timeout, or a proxy that can't reach it.
class ConnectionException implements Exception {
  const ConnectionException(this.cause);

  final Object cause;

  @override
  String toString() => 'ConnectionException($cause)';
}

/// An upload was stopped by its caller before it ended.
class UploadCancelled implements Exception {
  const UploadCancelled();

  @override
  String toString() => 'UploadCancelled()';
}

/// A download was stopped by its caller before it ended.
class DownloadCancelled implements Exception {
  const DownloadCancelled();

  @override
  String toString() => 'DownloadCancelled()';
}

/// Sends requests to the server at [origin].
class ApiClient {
  ApiClient(this._http, this.origin, {this.timeout = defaultTimeout});

  // Long enough for a slow mobile connection, short enough that a server that's gone doesn't
  // leave a screen waiting.
  static const defaultTimeout = Duration(seconds: 15);

  final http.Client _http;
  final Uri origin;
  final Duration timeout;

  /// The same server and connection, giving up after [timeout] instead.
  ApiClient withTimeout(Duration timeout) =>
      ApiClient(_http, origin, timeout: timeout);

  Future<String> getText(String path) async {
    final response = await _send('GET', path);
    return utf8.decode(response.bodyBytes);
  }

  /// The answer's body as it came, such as an image.
  Future<Uint8List> getBytes(String path, {String? bearer}) async {
    final response = await _send('GET', path, bearer: bearer);
    return response.bodyBytes;
  }

  Future<Object?> getJson(String path, {String? bearer}) =>
      _json('GET', path, bearer: bearer);

  Future<Object?> postJson(String path, {Object? body, String? bearer}) =>
      _json('POST', path, body: body, bearer: bearer);

  Future<Object?> putJson(String path, {Object? body, String? bearer}) =>
      _json('PUT', path, body: body, bearer: bearer);

  Future<Object?> patchJson(String path, {Object? body, String? bearer}) =>
      _json('PATCH', path, body: body, bearer: bearer);

  Future<Object?> deleteJson(String path, {String? bearer}) =>
      _json('DELETE', path, bearer: bearer);

  /// A PUT as [putJson] sends it, answering the success's status instead of its body, for a route
  /// whose 2xx statuses mean different things. A refusal throws as [putJson]'s does.
  Future<int> putForStatus(String path, {Object? body, String? bearer}) async {
    final response = await _send(
      'PUT',
      path,
      body: body,
      bearer: bearer,
      acceptJson: true,
    );
    return response.statusCode;
  }

  /// The answer to a GET for [path] that names [etag] in `If-None-Match`: a 304 while the copy
  /// [etag] names is still current, else the 2xx with its whole body. Any other status throws as
  /// [getJson] does.
  Future<http.Response> revalidate(String path, {String? etag}) async {
    final request = _request(
      'GET',
      path,
      acceptJson: true,
      headers: {'if-none-match': ?etag},
    );
    final response = await _guarded(() => _exchange(request).timeout(timeout));
    if (_succeeded(response.statusCode) || response.statusCode == 304) {
      return response;
    }
    throw _refusal(response);
  }

  /// Sends a GET — or a HEAD, as [method] says — for [path] with [headers], such as a `Range`, and
  /// answers once the answer's head has arrived, for a caller that reads the body itself. A 2xx or
  /// a 304 is an answer; any other status throws as [getJson] does. [timeout] covers the wait for
  /// the answer and each gap between two chunks of the body, except while the caller pauses it;
  /// a lost connection is a [ConnectionException], and so is the end [abort] puts to the request
  /// by completing.
  Future<http.StreamedResponse> stream(
    String path, {
    String method = 'GET',
    String? bearer,
    Map<String, String> headers = const {},
    Future<void>? abort,
  }) async {
    final request = _request(method, path, bearer: bearer, abort: abort);
    for (final MapEntry(:key, :value) in headers.entries) {
      request.headers.putIfAbsent(key, () => value);
    }
    final response = await _guarded(() => _http.send(request).timeout(timeout));
    if (!_succeeded(response.statusCode) && response.statusCode != 304) {
      throw _refusal(
        await _guarded(
          () => http.Response.fromStream(response).timeout(timeout),
        ),
      );
    }
    return http.StreamedResponse(
      response.stream
          .timeout(timeout)
          .handleError(
            (Object error) => throw ConnectionException(error),
            test: _isConnectionFailure,
          ),
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  /// Streams the answer to [path] into [target], telling [onProgress] the bytes received so far
  /// and the total the server announced, if it did. [timeout] covers the wait for the answer and
  /// each gap between two chunks, never the whole download. [cancel] completing before the
  /// download ends stops it with [DownloadCancelled] and aborts its request. A download that fails
  /// or stops leaves no file at [target] — unless it may [resume]: then what arrived stays, with
  /// `<target>.resume` beside it until it is whole, and the next download into [target] asks only
  /// for the rest, or for all of it again once the server's file has changed.
  Future<void> download(
    String path,
    File target, {
    String? bearer,
    void Function(int received, int? total)? onProgress,
    Future<void>? cancel,
    bool resume = false,
  }) async {
    final abort = Completer<void>();
    final stopped = Completer<Never>();
    // A stop while what was kept is read is thrown below before anything waits on [stopped];
    // marked, its error isn't reported as uncaught.
    stopped.future.ignore();
    var ended = false;
    var cancelled = false;
    unawaited(
      cancel?.then((_) {
        if (ended) {
          return;
        }
        cancelled = true;
        // Failing the wait before the abort: the aborted request's own error comes later and
        // never reads as a lost connection.
        stopped.completeError(const DownloadCancelled());
        abort.complete();
      }),
    );
    final sidecar = File('${target.path}.resume');
    StreamIterator<List<int>>? chunks;
    RandomAccessFile? file;
    String? etag;
    var received = 0;
    try {
      var kept = resume ? await _keptAt(target, sidecar) : null;
      while (true) {
        if (cancelled) {
          throw const DownloadCancelled();
        }
        final request = http.AbortableRequest(
          'GET',
          _url(path),
          abortTrigger: abort.future,
        )..followRedirects = false;
        if (bearer != null) {
          request.headers['authorization'] = 'Bearer $bearer';
        }
        if (kept != null) {
          // Not `If-Range`: the server's file service ignores it, and would add the rest of a
          // changed file to the start of the old one.
          request.headers['range'] = 'bytes=${kept.length}-';
          request.headers['if-match'] = kept.etag;
        }
        final response = await Future.any([
          _guarded(() => _http.send(request).timeout(timeout)),
          stopped.future,
        ]);
        final status = response.statusCode;
        final range = _contentRange(response);
        if (kept != null &&
            (status == 412 ||
                status == 416 ||
                (status == 206 && range?.start != kept.length))) {
          await response.stream.listen(null).cancel();
          await _deleteIfThere(target);
          await _deleteIfThere(sidecar);
          kept = null;
          continue;
        }
        if (!_succeeded(status)) {
          throw _refusal(
            await _guarded(
              () => http.Response.fromStream(response).timeout(timeout),
            ),
          );
        }
        final appending = kept != null && status == 206;
        received = appending ? kept.length : 0;
        final total = appending ? range?.length : response.contentLength;
        if (resume) {
          etag = _strongEtag(response);
          await _writeSidecar(sidecar, etag, received);
        }
        // Only the reads from the server are guarded: a file that can't be written, such as on a
        // full disk, is no connection problem.
        final opened = file = await target.open(
          mode: appending ? FileMode.append : FileMode.write,
        );
        final body = chunks = StreamIterator(response.stream.timeout(timeout));
        var unkept = 0;
        while (await Future.any([_guarded(body.moveNext), stopped.future])) {
          if (cancelled) {
            throw const DownloadCancelled();
          }
          await opened.writeFrom(body.current);
          received += body.current.length;
          onProgress?.call(received, total);
          unkept += body.current.length;
          if (etag != null && unkept >= _keptEvery) {
            await opened.flush();
            await _writeSidecar(sidecar, etag, received);
            unkept = 0;
          }
        }
        if (cancelled) {
          throw const DownloadCancelled();
        }
        if (resume) {
          await opened.flush();
          await opened.close();
          await _deleteIfThere(sidecar);
        } else {
          await opened.close();
        }
        return;
      }
    } on Object {
      await chunks?.cancel();
      if (resume) {
        await _keepQuietly(file, sidecar, etag, received);
      } else {
        await _discard(file, target);
      }
      rethrow;
    } finally {
      ended = true;
    }
  }

  // At most this much is fetched again after a power loss cut a download off; a flush for every
  // chunk would slow a fast connection down to the disk's syncs.
  static const _keptEvery = 8 * 1024 * 1024;

  /// Sends [length] bytes read from [body] — a file, never JSON — as a PUT to [path], telling
  /// [onProgress] the bytes the connection has taken so far, and answers the JSON answer. [timeout]
  /// covers each gap between two chunks taken and the wait for the answer after the last, never the
  /// whole upload: a stall is a [ConnectionException]. [cancel] completing while the upload runs
  /// stops it with [UploadCancelled]; a body that can't be read throws its [FileSystemException].
  /// A stopped upload's request is aborted, so the server drops what arrived of it.
  Future<Object?> upload(
    String path,
    Stream<List<int>> body,
    int length, {
    String? bearer,
    void Function(int sent)? onProgress,
    Future<void>? cancel,
  }) async {
    final abort = Completer<void>();
    final stopped = Completer<Never>();
    Timer? watch;
    var ended = false;
    void stop(Exception reason) {
      if (ended) {
        return;
      }
      watch?.cancel();
      if (!stopped.isCompleted) {
        stopped.completeError(reason);
      }
      if (!abort.isCompleted) {
        abort.complete();
      }
    }

    void rewatch() {
      watch?.cancel();
      watch = Timer(
        timeout,
        () =>
            stop(ConnectionException(TimeoutException('No progress', timeout))),
      );
    }

    var sent = 0;
    final request =
        _Upload(
            _url(path),
            body.map((chunk) {
              sent += chunk.length;
              rewatch();
              onProgress?.call(sent);
              return chunk;
            }),
            abortTrigger: abort.future,
          )
          ..followRedirects = false
          ..contentLength = length
          ..headers['accept'] = 'application/json'
          ..headers['content-type'] = 'application/octet-stream';
    if (bearer != null) {
      request.headers['authorization'] = 'Bearer $bearer';
    }
    unawaited(cancel?.then((_) => stop(const UploadCancelled())));
    rewatch();
    try {
      // Aborting stops a real connection; racing [stopped] also ends a client that ignores it.
      final response = await Future.any([_http.send(request), stopped.future]);
      rewatch();
      final answer = await Future.any([
        http.Response.fromStream(response),
        stopped.future,
      ]);
      if (!_succeeded(answer.statusCode)) {
        throw _refusal(answer);
      }
      if (answer.bodyBytes.isEmpty) {
        return null;
      }
      return jsonDecode(utf8.decode(answer.bodyBytes));
    } on FileSystemException {
      if (!abort.isCompleted) {
        abort.complete();
      }
      rethrow;
    } on Object catch (error) {
      if (_isConnectionFailure(error)) {
        throw ConnectionException(error);
      }
      rethrow;
    } finally {
      ended = true;
      watch?.cancel();
    }
  }

  Future<Object?> _json(
    String method,
    String path, {
    Object? body,
    String? bearer,
  }) async {
    final response = await _send(
      method,
      path,
      body: body,
      bearer: bearer,
      acceptJson: true,
    );
    if (response.bodyBytes.isEmpty) {
      return null;
    }
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Object? body,
    String? bearer,
    bool acceptJson = false,
  }) async {
    final request = _request(
      method,
      path,
      body: body,
      bearer: bearer,
      acceptJson: acceptJson,
    );
    final response = await _guarded(() => _exchange(request).timeout(timeout));
    if (_succeeded(response.statusCode)) {
      return response;
    }
    throw _refusal(response);
  }

  /// [path] on [origin]; one that names another server, as `//host/` does, throws before anything
  /// is sent: the session's token would go there.
  Uri _url(String path) {
    final url = origin.resolve(path);
    if (url.scheme != origin.scheme ||
        url.host != origin.host ||
        url.port != origin.port) {
      throw const FormatException('Not a path on the server');
    }
    return url;
  }

  http.Request _request(
    String method,
    String path, {
    Object? body,
    String? bearer,
    bool acceptJson = false,
    Map<String, String> headers = const {},
    Future<void>? abort,
  }) {
    final url = _url(path);
    final request =
        (abort == null
              ? http.Request(method, url)
              : http.AbortableRequest(method, url, abortTrigger: abort))
          // The server never redirects: a redirect means something else answered, such as a Wi-Fi
          // login page.
          ..followRedirects = false
          ..headers.addAll(headers);
    if (acceptJson) {
      request.headers['accept'] = 'application/json';
    }
    if (bearer != null) {
      request.headers['authorization'] = 'Bearer $bearer';
    }
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    return request;
  }

  Future<http.Response> _exchange(http.Request request) async =>
      http.Response.fromStream(await _http.send(request));
}

/// An upload's PUT, whose body is the file's own stream, read as the connection takes it.
// Unlike `AbortableStreamedRequest`, nothing has to be piped into a sink and closed beside the send.
class _Upload extends http.BaseRequest with http.Abortable {
  _Upload(Uri url, this._body, {required this.abortTrigger})
    : super('PUT', url);

  final Stream<List<int>> _body;

  @override
  final Future<void> abortTrigger;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_body);
  }
}

/// Runs [exchange], turning a failed connection or a timeout into a [ConnectionException].
Future<T> _guarded<T>(Future<T> Function() exchange) async {
  try {
    return await exchange();
  } on Object catch (error) {
    if (_isConnectionFailure(error)) {
      throw ConnectionException(error);
    }
    rethrow;
  }
}

/// A lost connection or a timeout, the way `package:http` and `dart:io` report them.
bool _isConnectionFailure(Object? error) =>
    error is http.ClientException ||
    error is IOException ||
    error is TimeoutException;

bool _succeeded(int status) => status >= 200 && status < 300;

/// What a download broken off before left at [target]: the server's ETag of the file, and how many
/// of its first bytes [sidecar] says reached the disk, the file cut to them. Null when nothing of it
/// can be resumed, with both files deleted.
Future<({String etag, int length})?> _keptAt(File target, File sidecar) async {
  try {
    final json = jsonDecode(await sidecar.readAsString());
    if (json case {'etag': final String etag, 'length': final int length}) {
      final file = await target.open(mode: FileMode.append);
      try {
        if (await file.length() >= length) {
          await file.truncate(length);
          return (etag: etag, length: length);
        }
      } finally {
        await file.close();
      }
    }
  } on Exception {
    // No sidecar, or one that isn't what this method writes: nothing to resume.
  }
  await _deleteIfThere(target);
  await _deleteIfThere(sidecar);
  return null;
}

/// Notes in [sidecar] that the first [length] bytes of its file reached the disk, from the server's
/// file [etag] names; a null [etag] marks a file that is not whole and can't be resumed.
Future<void> _writeSidecar(File sidecar, String? etag, int length) async {
  final temporary = File('${sidecar.path}.tmp');
  await temporary.writeAsString(
    jsonEncode({'etag': etag, 'length': length}),
    flush: true,
  );
  await temporary.rename(sidecar.path);
}

/// Keeps what a download that failed wrote: its file flushed and closed, and [received] noted in
/// [sidecar] while it can be resumed. Nothing it can't do fails the download a second time.
Future<void> _keepQuietly(
  RandomAccessFile? file,
  File sidecar,
  String? etag,
  int received,
) async {
  if (file == null) {
    return;
  }
  try {
    await file.flush();
    if (etag != null) {
      await _writeSidecar(sidecar, etag, received);
    }
  } on Exception {
    // The sidecar keeps its last length, which never counts more than reached the disk.
  }
  try {
    await file.close();
  } on Exception {
    // The download has failed already; closing its file can only fail for the same reason.
  }
}

/// The answer's ETag, if it is a strong one: a weak one doesn't promise the same bytes.
String? _strongEtag(http.BaseResponse response) =>
    switch (response.headers['etag']) {
      final etag? when !etag.startsWith('W/') => etag,
      _ => null,
    };

/// The first byte a 206's `Content-Range` names, and the whole file's length.
({int start, int length})? _contentRange(http.BaseResponse response) {
  final match = RegExp(r'^bytes (\d+)-\d+/(\d+)$')
      .firstMatch(response.headers['content-range'] ?? '');
  return match == null
      ? null
      : (start: int.parse(match[1]!), length: int.parse(match[2]!));
}

Future<void> _deleteIfThere(File file) async {
  try {
    await file.delete();
  } on FileSystemException {
    // Not there.
  }
}

/// Throws away a download that failed: its open file, and whatever of it reached the disk.
Future<void> _discard(RandomAccessFile? file, File target) async {
  try {
    await file?.close();
  } on Exception {
    // The download has failed already; closing its file can only fail for the same reason.
  }
  try {
    await target.delete();
  } on FileSystemException {
    // Nothing reached the disk.
  }
}

Exception _refusal(http.Response response) {
  final key = _errorKey(response.bodyBytes);
  if (key != null) {
    return ApiException(response.statusCode, key);
  }
  // A proxy in front of the server, like `tailscale serve`, answers these without a key when the
  // server behind it is down.
  if (const {502, 503, 504}.contains(response.statusCode)) {
    return ConnectionException('HTTP ${response.statusCode} from a proxy');
  }
  return FormatException('HTTP ${response.statusCode} without an error key');
}

String? _errorKey(List<int> body) {
  try {
    if (jsonDecode(utf8.decode(body)) case {'error': String key}) {
      return key;
    }
  } on FormatException {
    // Not JSON, so no key.
  }
  return null;
}
