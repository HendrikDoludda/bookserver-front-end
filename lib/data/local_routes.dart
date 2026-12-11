import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/address_routes.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

enum _Local { none, trying, answers, silent }

/// [AddressRoutes] on a device. Its [client] sends a request for the public address over a TLS
/// connection to the local address, checked against the public name, while the local one answers;
/// the URL keeps the public name, so a different device at the local address gets no request.
class LocalRoutes extends ChangeNotifier implements AddressRoutes {
  LocalRoutes({this._context, this.timeout = const Duration(seconds: 2)});

  /// The certificates trusted; null trusts the system's.
  final SecurityContext? _context;

  /// How long the local address gets to answer.
  final Duration timeout;

  late var _http = _newHttpClient();
  late var _io = IOClient(_http);

  /// The client the app sends its requests with.
  late final http.Client client = _RoutedClient(this);

  Uri? _public;
  Uri? _local;
  var _state = _Local.none;
  Future<LocalAnswer>? _trying;

  @override
  bool get usesLocal => _state == _Local.answers;

  @override
  void use(Uri? public, Uri? local) {
    if (public == _public && local == _local) {
      return;
    }
    _public = public;
    _local = local;
    _renew();
    if (_routed == null) {
      _trying = null;
      _set(_Local.none);
    } else {
      _tryLocal();
    }
  }

  @override
  void tryAgain() {
    if (_routed == null) {
      return;
    }
    _renew();
    _tryLocal();
  }

  @override
  Future<LocalAnswer> ask(Uri public, Uri local) async {
    var finished = false;
    RawSocket? socket;
    Future<LocalAnswer> answer() async {
      final connected = await RawSocket.connect(
        local.host,
        local.port,
        timeout: timeout,
      );
      if (finished) {
        unawaited(connected.close());
        return LocalAnswer.noAnswer;
      }
      socket = connected;
      final secure = await RawSecureSocket.secure(
        connected,
        host: public.host,
        context: _context,
      );
      socket = null;
      unawaited(secure.close());
      return LocalAnswer.sameServer;
    }

    final attempt = answer();
    try {
      return await attempt.timeout(timeout);
    } on TimeoutException {
      attempt.ignore();
      return LocalAnswer.noAnswer;
    } on TlsException {
      return LocalAnswer.otherServer;
    } on SocketException {
      return LocalAnswer.noAnswer;
    } finally {
      finished = true;
      // A raw socket closed under its handshake ends the handshake too.
      unawaited(socket?.close());
    }
  }

  /// The public and the local address while requests may go to the local one.
  (Uri, Uri)? get _routed => switch ((_public, _local)) {
    (final public?, final local?) when public.isScheme('https') => (
      public,
      local,
    ),
    _ => null,
  };

  bool _stillRouting(Uri public, Uri local) =>
      _public == public && _local == local;

  Future<LocalAnswer> _tryLocal() {
    final (public, local) = _routed!;
    final trying = ask(public, local);
    _trying = trying;
    _set(_Local.trying);
    unawaited(
      trying.then((answer) {
        if (identical(_trying, trying)) {
          _trying = null;
          _set(
            answer == LocalAnswer.sameServer ? _Local.answers : _Local.silent,
          );
        }
      }),
    );
    return trying;
  }

  void _set(_Local state) {
    if (_state != state) {
      _state = state;
      notifyListeners();
    }
  }

  /// Starts a new pool of connections, so none kept from the route before is used again: one to
  /// the local address may hang once the device has left its network. The old pool's requests
  /// on their way still finish.
  void _renew() {
    final old = _http;
    _http = _newHttpClient();
    _io = IOClient(_http);
    old.close();
  }

  HttpClient _newHttpClient() =>
      HttpClient(context: _context)..connectionFactory = _connect;

  Future<ConnectionTask<Socket>> _connect(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (proxyHost != null && proxyPort != null) {
      // Through a proxy, HttpClient opens the tunnel and its TLS itself.
      return Socket.startConnect(proxyHost, proxyPort);
    }
    final routed = _routed;
    if (routed == null || !_sameOrigin(uri, routed.$1)) {
      return uri.isScheme('https')
          ? SecureSocket.startConnect(uri.host, uri.port, context: _context)
          : Socket.startConnect(uri.host, uri.port);
    }
    final (public, local) = routed;
    if (_trying case final trying?) {
      return _race(public, local, trying);
    }
    return ConnectionTask.fromSocket(
      _state == _Local.answers
          ? _localFirst(public, local)
          : _publicFirst(public, local),
      () {},
    );
  }

  /// A connection to the public address at once, and to the local one beside it once that
  /// answers: whichever comes first is used, the other dropped.
  ConnectionTask<Socket> _race(
    Uri public,
    Uri local,
    Future<LocalAnswer> trying,
  ) {
    final toPublic = SecureSocket.startConnect(
      public.host,
      public.port,
      context: _context,
    );
    void dropPublic() {
      unawaited(toPublic.then((task) => task.cancel(), onError: (_) {}));
    }

    final toLocal = trying.then(
      (answer) => answer == LocalAnswer.sameServer
          ? _viaLocal(public, local)
          : throw SocketException('No server at $local'),
    );
    final first = Completer<Socket>();
    Object? publicError;
    StackTrace? publicTrace;
    var failures = 0;
    void arrived(Socket socket, {required bool public}) {
      if (first.isCompleted) {
        socket.destroy();
        return;
      }
      first.complete(socket);
      if (!public) {
        dropPublic();
      }
    }

    void failed(Object error, StackTrace trace, {required bool public}) {
      if (public) {
        publicError = error;
        publicTrace = trace;
      }
      if (++failures == 2) {
        // Both failed: the public address's failure says more than the local one's.
        first.completeError(publicError ?? error, publicTrace ?? trace);
      }
    }

    toPublic
        .then((task) => task.socket)
        .then(
          (socket) => arrived(socket, public: true),
          onError: (Object error, StackTrace trace) =>
              failed(error, trace, public: true),
        );
    toLocal.then(
      (socket) => arrived(socket, public: false),
      onError: (Object error, StackTrace trace) =>
          failed(error, trace, public: false),
    );
    return ConnectionTask.fromSocket(first.future, dropPublic);
  }

  /// The local address, and the public one once that fails: the device has left the network.
  Future<Socket> _localFirst(Uri public, Uri local) async {
    try {
      return await _viaLocal(public, local);
    } on Exception {
      if (_stillRouting(public, local) && _state == _Local.answers) {
        _set(_Local.silent);
      }
      return _viaPublic(public);
    }
  }

  /// The public address, and the local one once that fails and the local one answers: a router
  /// that can't reach its own public address from inside (no NAT loopback) fails here at home.
  Future<Socket> _publicFirst(Uri public, Uri local) async {
    try {
      return await _viaPublic(public);
    } on Exception {
      if (!_stillRouting(public, local)) {
        rethrow;
      }
      if (await (_trying ?? _tryLocal()) != LocalAnswer.sameServer) {
        rethrow;
      }
      return _viaLocal(public, local);
    }
  }

  Future<Socket> _viaPublic(Uri public) =>
      SecureSocket.connect(public.host, public.port, context: _context);

  /// A TLS connection to [local], its certificate checked against [public]'s name.
  Future<Socket> _viaLocal(Uri public, Uri local) async {
    final socket = await Socket.connect(
      local.host,
      local.port,
      timeout: timeout,
    );
    final securing = SecureSocket.secure(
      socket,
      host: public.host,
      context: _context,
    );
    try {
      return await securing.timeout(timeout);
    } on TimeoutException {
      unawaited(securing.then((socket) => socket.destroy(), onError: (_) {}));
      rethrow;
    }
  }

  static bool _sameOrigin(Uri uri, Uri origin) =>
      uri.scheme == origin.scheme &&
      uri.host == origin.host &&
      uri.port == origin.port;
}

/// The routes' client: every request goes through their current pool of connections.
class _RoutedClient extends http.BaseClient {
  _RoutedClient(this._routes);

  final LocalRoutes _routes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _routes._io.send(request);

  @override
  void close() => _routes._http.close(force: true);
}
