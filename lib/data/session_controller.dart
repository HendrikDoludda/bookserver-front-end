import 'dart:async';
import 'dart:io' show Platform;

import 'package:bookserver/data/address_routes.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/data/auth_api.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:bookserver/data/session.dart';
import 'package:bookserver/data/session_store.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Where the app stands with its server; the root shows one screen for each.
sealed class SessionStage {
  const SessionStage();
}

final class NeedsServer extends SessionStage {
  const NeedsServer();
}

final class LoggedOut extends SessionStage {
  const LoggedOut(this.server, {this.endedKey, this.noticeKey});

  final Uri server;

  /// When the server ended the session: the text key that says so.
  final String? endedKey;

  /// When the user's own change signed them out: the text key that says why.
  final String? noticeKey;
}

final class LoggedIn extends SessionStage {
  const LoggedIn(this.server);

  final Uri server;
}

/// The kept server doesn't serve the API version this app was built for; [problem] says which of
/// the two needs an update. The stored record stays as it is.
final class UpdateNeeded extends SessionStage {
  const UpdateNeeded(this.server, this.problem);

  final Uri server;
  final AddressProblem problem;
}

/// No session is left for a call; the app is back at the login screen.
class SessionEndedException implements Exception {
  const SessionEndedException();

  @override
  String toString() => 'SessionEndedException';
}

/// The app's connection to its server: its stage, signing in and out, and the session token
/// that every call needing a session gets through [authorized].
class SessionController extends ChangeNotifier {
  SessionController({
    required this._store,
    required this._client,
    this._routes,
    this._clock = DateTime.now,
    this._allowHttp = kDebugMode,
    this._checksApiVersion = true,
    this._readDeviceName = _noDeviceName,
    String? platform,
  }) : _platform = platform ?? (kIsWeb ? 'web' : Platform.operatingSystem);

  // A minute's margin, so a token doesn't run out on its way to the server.
  static const _refreshMargin = Duration(minutes: 1);
  static const _sessionEndedKey = 'errors.unauthorized';
  static const _forbiddenKey = 'forbidden';
  static const _addressChangedKey = 'settings.address_changed';

  final SessionStore _store;
  final http.Client _client;

  /// Where [_client]'s requests go: the server's local or public address. Null on the web page,
  /// which talks to the server that served it.
  final AddressRoutes? _routes;
  final DateTime Function() _clock;
  final bool _allowHttp;

  /// Off for the web page: its server serves it, built from the same release.
  final bool _checksApiVersion;
  final String _platform;

  /// The device's own name, sent at sign-in so the user's list of devices tells them apart; null,
  /// a failure or a blank name keeps the system's name.
  final Future<String?> Function() _readDeviceName;

  StoredConnection? _connection;
  SessionStage _stage = const NeedsServer();
  Future<SessionTokens>? _refreshing;
  final _refusals = _Signal();

  SessionStage get stage => _stage;

  /// Whether an `http://` address counts beyond the device's own, as in a debug build.
  bool get allowHttp => _allowHttp;

  /// Tells its listeners whenever the server refuses a call because of the user's role
  /// (403 `forbidden`): an admin may have been made a member since signing in.
  Listenable get refusals => _refusals;

  /// The server's local address, kept beside its public one.
  Uri? get localAddress => _connection?.local;

  /// Whether requests go to [localAddress] at the moment; [routeChanges] tells when that changes.
  bool get usesLocal => _routes?.usesLocal ?? false;

  Listenable get routeChanges => _routes ?? const _Unchanging();

  /// Tries the local address again: the device may have changed networks.
  void tryLocalAgain() => _routes?.tryAgain();

  /// Takes up what the app kept from its last run, unless this build may not use its server.
  Future<void> load() async {
    var connection = await _store.read();
    if (connection != null && !_mayUse(connection.server)) {
      // Not even a sign-out request goes to that address: it would carry the refresh token.
      await _store.delete();
      connection = null;
    }
    _connection = connection;
    _routes?.use(connection?.server, connection?.local);
    _show(_stageOf(connection));
  }

  /// Asks the kept server whether it serves the API version this app was built for. While it
  /// doesn't, the stage is [UpdateNeeded] in place of the login or the signed-in app; once it does
  /// again, the stage the record says. A server out of reach, or anything else answering, changes
  /// nothing.
  Future<void> checkServer() async {
    final asked = _connection;
    if (asked == null || !_checksApiVersion) {
      return;
    }
    final AddressProblem? problem;
    try {
      problem = await _problemWith(asked.server);
    } on ConnectionException {
      return;
    }
    final connection = _connection;
    if (connection == null || connection.server != asked.server) {
      return;
    }
    if (problem == null) {
      if (_stage is UpdateNeeded) {
        _show(_stageOf(connection));
      }
    } else if (problem != AddressProblem.notABookserver) {
      _show(UpdateNeeded(connection.server, problem));
    }
  }

  /// Checks the typed addresses and keeps them in place of any earlier server: [typed], and the
  /// server's local address [typedLocal] beside it; either alone is the server's only address.
  /// Throws an [AddressException] when an address can't be used — the local one if the server
  /// at the public one isn't what answers there — or the server doesn't serve this app's API
  /// version, a [ConnectionException] when nothing answers.
  Future<void> useServer(String typed, {String typedLocal = ''}) async {
    final (server, local) = _addresses(typed, typedLocal);
    if (local != null) {
      await _checkLocal(server, local);
    }
    // At home, the router may not reach its own public address: the check goes by the local one.
    _routes?.use(server, local);
    final AddressProblem? problem;
    try {
      problem = await _problemWith(server);
    } on Exception {
      _routes?.use(_connection?.server, _connection?.local);
      rethrow;
    }
    if (problem != null) {
      _routes?.use(_connection?.server, _connection?.local);
      throw AddressException(problem);
    }
    await _save(StoredConnection(server: server, local: local));
    _show(LoggedOut(server));
  }

  (Uri, Uri?) _addresses(String typed, String typedLocal) {
    if (typed.trim().isEmpty && typedLocal.trim().isNotEmpty) {
      try {
        return (parseServerAddress(typedLocal, allowHttp: _allowHttp), null);
      } on AddressException catch (error) {
        throw AddressException(error.problem, local: true);
      }
    }
    final server = parseServerAddress(typed, allowHttp: _allowHttp);
    if (typedLocal.trim().isEmpty) {
      return (server, null);
    }
    return (server, parseLocalAddress(typedLocal, public: server));
  }

  /// Refuses [local] when what answers there has no certificate for [server]'s name; one that
  /// doesn't answer may simply be on another network.
  Future<void> _checkLocal(Uri server, Uri local) async {
    if (await _routes?.ask(server, local) == LocalAnswer.otherServer) {
      throw const AddressException(
        AddressProblem.localNotTheServer,
        local: true,
      );
    }
  }

  /// Keeps [typed] as the server's local address, or none when it is blank. Throws an
  /// [AddressException] when it can't be one, or something other than the server answers there.
  Future<void> setLocalAddress(String typed) async {
    final asked = _connection ?? (throw StateError('No server.'));
    final local = typed.trim().isEmpty
        ? null
        : parseLocalAddress(typed, public: asked.server);
    if (local != null) {
      await _checkLocal(asked.server, local);
    }
    final connection = _connection;
    if (connection != null && connection.server == asked.server) {
      await _save(connection.withLocal(local));
    }
  }

  /// The public address [typed] would make, beside the kept local address. Throws an
  /// [AddressException] when it can't be one.
  Uri publicAddressFrom(String typed) {
    final server = parseServerAddress(typed, allowHttp: _allowHttp);
    if (localAddress case final local?) {
      parseLocalAddress(local.toString(), public: server);
    }
    return server;
  }

  /// Changes the server's public address to [typed], keeping the local one: ends the session on
  /// the server first, while the old address still leads there, then asks for a sign-in at the
  /// new one. Throws an [AddressException] when [typed] can't be the public address.
  Future<void> changePublicAddress(String typed) async {
    final connection =
        _connection ?? (throw StateError('No server to change.'));
    final server = publicAddressFrom(typed);
    if (connection.tokens case final tokens?) {
      await _endOnServer(connection.server, tokens);
    }
    await _save(StoredConnection(server: server, local: connection.local));
    _show(LoggedOut(server, noticeKey: _addressChangedKey));
    unawaited(checkServer());
  }

  /// Why this app can't use [server], or null when it can. Nothing answering throws a
  /// [ConnectionException].
  Future<AddressProblem?> _problemWith(Uri server) async {
    final kind = await _auth(server).serverInfo();
    if (!_checksApiVersion) {
      return kind is NotABookserver ? AddressProblem.notABookserver : null;
    }
    return serverProblem(kind);
  }

  Future<LoginResult> logIn(String usernameOrEmail, String password) async {
    final connection =
        _connection ?? (throw StateError('No server to log in to.'));
    final result = await _auth(connection.server).logIn(
      usernameOrEmail: usernameOrEmail,
      password: password,
      deviceName: await _deviceName(),
      platform: _platform,
      deviceId: connection.deviceId,
    );
    if (result case LoginOk(:final tokens)) {
      await _signIn(connection, tokens);
    }
    return result;
  }

  /// Finishes the login [challenge] with a code from the authenticator app or, when
  /// [recoveryCode], one of the recovery codes.
  Future<void> logInWithCode(
    LoginTotpRequired challenge,
    String code, {
    bool recoveryCode = false,
  }) async {
    final connection =
        _connection ?? (throw StateError('No server to log in to.'));
    final tokens = await _auth(
      connection.server,
    ).logInWithCode(challenge.challengeToken, code, recoveryCode: recoveryCode);
    await _signIn(connection, tokens);
  }

  /// Creates an account, and signs in to it when the server has it ready at once.
  Future<SignUpResult> signUp({
    required String email,
    required String username,
    required String password,
    required String passwordRepeat,
    String? setupCode,
    String? inviteCode,
    String? locale,
  }) async {
    final connection =
        _connection ?? (throw StateError('No server to sign up on.'));
    final result = await _auth(connection.server).signUp(
      email: email,
      username: username,
      password: password,
      passwordRepeat: passwordRepeat,
      deviceName: await _deviceName(),
      platform: _platform,
      deviceId: connection.deviceId,
      setupCode: setupCode,
      inviteCode: inviteCode,
      locale: locale,
    );
    if (result case SignedUp(:final tokens)) {
      await _signIn(connection, tokens);
    }
    return result;
  }

  /// Confirms the account's email address with the mailed [code], and signs in as [logIn] does.
  Future<LoginResult> verifyEmail(
    String usernameOrEmail,
    String password,
    String code,
  ) async {
    final connection =
        _connection ?? (throw StateError('No server to sign in to.'));
    final result = await _auth(connection.server).verifyEmail(
      usernameOrEmail: usernameOrEmail,
      password: password,
      code: code,
      deviceName: await _deviceName(),
      platform: _platform,
      deviceId: connection.deviceId,
    );
    if (result case LoginOk(:final tokens)) {
      await _signIn(connection, tokens);
    }
    return result;
  }

  /// Asks the server to mail a new code to an account that waits for its email confirmation.
  Future<void> resendVerificationCode(String usernameOrEmail) {
    final connection = _connection ?? (throw StateError('No server to ask.'));
    return _auth(connection.server).resendVerification(usernameOrEmail);
  }

  /// Asks the server to mail a password-reset code to [email].
  Future<void> requestPasswordReset(String email) {
    final connection = _connection ?? (throw StateError('No server to ask.'));
    return _auth(connection.server).requestPasswordReset(email);
  }

  /// Sets a new password with the mailed [code]. It signs nobody in: the login comes after.
  Future<void> resetPassword({
    required String email,
    required String code,
    required String newPassword,
    required String newPasswordRepeat,
  }) {
    final connection = _connection ?? (throw StateError('No server to ask.'));
    return _auth(connection.server).resetPassword(
      email: email,
      code: code,
      newPassword: newPassword,
      newPasswordRepeat: newPasswordRepeat,
    );
  }

  Future<void> _signIn(
    StoredConnection connection,
    SessionTokens tokens,
  ) async {
    await _save(connection.withTokens(tokens));
    _show(LoggedIn(connection.server));
  }

  /// Signs out here at once, then tells the server. The login screen shows [noticeKey]'s text,
  /// such as why a change of the user's signed them out.
  Future<void> logOut({String? noticeKey}) async {
    final connection = _connection;
    final tokens = connection?.tokens;
    if (connection == null || tokens == null) {
      return;
    }
    await _save(connection.withoutTokens());
    _show(LoggedOut(connection.server, noticeKey: noticeKey));
    await _endOnServer(connection.server, tokens);
  }

  /// Forgets the server, so the app asks for one again. A session still running is signed out
  /// first, and the server told meanwhile: one that doesn't answer holds nothing up.
  Future<void> forgetServer() async {
    final forgotten = _connection;
    _connection = null;
    _routes?.use(null, null);
    await _store.delete();
    if (forgotten case StoredConnection(:final server, :final tokens?)) {
      // What follows the session lets go of an account only when it is signed out.
      _show(LoggedOut(server));
      unawaited(_endOnServer(server, tokens));
    }
    _show(const NeedsServer());
  }

  /// Runs [call] with a live session token: refreshed first when it's about to run out, and
  /// once more when the server answers 401. Throws [SessionEndedException] once the session
  /// is over; a refusal because of the user's role also tells [refusals].
  Future<T> authorized<T>(
    Future<T> Function(ApiClient api, String sessionToken) call,
  ) async {
    try {
      return await _withSession(call);
    } on ApiException catch (error) {
      if (error.status == 403 && error.key == _forbiddenKey) {
        _refusals.tell();
      }
      rethrow;
    }
  }

  Future<T> _withSession<T>(
    Future<T> Function(ApiClient api, String sessionToken) call,
  ) async {
    var (server, tokens) = _session();
    if (tokens.sessionExpiresAt.difference(_clock()) < _refreshMargin) {
      tokens = await _freshTokens(tokens);
    }
    final api = ApiClient(_client, server);
    try {
      return await call(api, tokens.sessionToken);
    } on ApiException catch (error) {
      if (error.status != 401) {
        rethrow;
      }
    }
    final retryWith = await _freshTokens(tokens);
    try {
      return await call(api, retryWith.sessionToken);
    } on ApiException catch (error) {
      if (error.status != 401) {
        rethrow;
      }
      await _end(retryWith);
      throw const SessionEndedException();
    }
  }

  /// Tokens newer than [used]: the running refresh's, those another call already got, or a
  /// new refresh's — never two refreshes at once, since the server lets only the first through.
  Future<SessionTokens> _freshTokens(SessionTokens used) async {
    final running = _refreshing;
    if (running != null) {
      return running;
    }
    final (_, current) = _session();
    if (!identical(current, used)) {
      return current;
    }
    return _refreshing = _refresh(used).whenComplete(() => _refreshing = null);
  }

  Future<SessionTokens> _refresh(SessionTokens used) async {
    final (server, _) = _session();
    final SessionTokens tokens;
    try {
      tokens = await _auth(server).refresh(used.refreshToken);
    } on ApiException catch (error) {
      if (error.status != 401) {
        rethrow;
      }
      await _end(used);
      throw const SessionEndedException();
    }
    final connection = _connection;
    if (connection == null || !identical(connection.tokens, used)) {
      // Signed out while this refresh was on its way: end the session it renewed, too.
      await _endOnServer(server, tokens);
      throw const SessionEndedException();
    }
    await _save(connection.withTokens(tokens));
    return tokens;
  }

  /// Ends the session the server refused, unless the user has signed out in the meantime.
  Future<void> _end(SessionTokens refused) async {
    final connection = _connection;
    if (connection == null || !identical(connection.tokens, refused)) {
      return;
    }
    await _save(connection.withoutTokens());
    _show(LoggedOut(connection.server, endedKey: _sessionEndedKey));
  }

  Future<void> _endOnServer(Uri server, SessionTokens tokens) async {
    try {
      await _auth(server).logOut(tokens.refreshToken);
    } on Exception {
      // Signed out here either way; a session the server keeps runs out with its refresh token.
    }
  }

  (Uri, SessionTokens) _session() {
    if (_connection case StoredConnection(:final server, :final tokens?)) {
      return (server, tokens);
    }
    throw const SessionEndedException();
  }

  Future<void> _save(StoredConnection connection) async {
    _connection = connection;
    _routes?.use(connection.server, connection.local);
    await _store.write(connection);
  }

  SessionStage _stageOf(StoredConnection? connection) => switch (connection) {
    null => const NeedsServer(),
    StoredConnection(:final server, tokens: null) => LoggedOut(server),
    StoredConnection(:final server) => LoggedIn(server),
  };

  void _show(SessionStage stage) {
    _stage = stage;
    notifyListeners();
  }

  bool _mayUse(Uri server) {
    try {
      parseServerAddress(server.toString(), allowHttp: _allowHttp);
      return true;
    } on AddressException {
      return false;
    }
  }

  AuthApi _auth(Uri server) => AuthApi(ApiClient(_client, server));

  Future<String> _deviceName() async {
    try {
      if (await _readDeviceName() case final name?
          when name.trim().isNotEmpty) {
        return name.trim();
      }
    } on Exception {
      // The system's name below.
    }
    return switch (_platform) {
      'ios' => 'iOS',
      'android' => 'Android',
      'macos' => 'macOS',
      'windows' => 'Windows',
      'linux' => 'Linux',
      'web' => 'Web',
      _ => _platform,
    };
  }
}

Future<String?> _noDeviceName() async => null;

class _Signal extends ChangeNotifier {
  void tell() => notifyListeners();
}

class _Unchanging implements Listenable {
  const _Unchanging();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
