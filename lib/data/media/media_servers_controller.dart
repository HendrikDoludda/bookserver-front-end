import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';

/// The media servers the signed-in account added on this device. They follow the session and the
/// account as the downloads do: none show before the book server names the account — or, when it
/// doesn't answer, before the stored ones say it named their account for the session that's open —
/// and another account named signs them out and deletes them.
class MediaServersController extends ChangeNotifier {
  MediaServersController({
    required this._session,
    required this._account,
    required this._store,
    required this._connect,
    this._signOutLimit = _fewSeconds,
  });

  // Long enough for a server on the home network to answer, short enough that signing out of the
  // book server doesn't keep the user waiting on one that's gone.
  static Future<void> _fewSeconds() =>
      Future<void>.delayed(const Duration(seconds: 5));

  final SessionController _session;
  final AccountController _account;
  final MediaServerStore _store;

  /// The adapter for a record's kind of server.
  final MediaServer Function(MediaServerRecord record) _connect;

  /// How long sign-outs on the servers may keep their caller waiting: until this completes.
  final Future<void> Function() _signOutLimit;

  /// What the store holds, as this controller last read or changed it.
  StoredMediaServers? _stored;
  var _loaded = false;
  var _disposed = false;

  /// Whose media servers show: the book server and the account's id there; null shows none.
  ({Uri server, int userId})? _owner;

  Future<void> _storing = Future.value();

  /// Whether the signed-in account's media servers are known: until then the app offers none.
  bool get ready => _owner != null;

  /// The signed-in account's media servers.
  List<MediaServerRecord> get servers =>
      _owner == null ? const [] : _stored?.records ?? const [];

  /// Reads the stored media servers, then follows the session and the account from now on.
  void load() {
    _session.addListener(_follow);
    _account.addListener(_follow);
    _unattended(
      () => _onStore(() async {
        _stored = await _store.read();
        _loaded = true;
        _follow();
      }),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_follow);
    _account.removeListener(_follow);
    super.dispose();
  }

  /// Adds [record] to the account's media servers. Throws [StateError] before the account is known.
  Future<void> add(MediaServerRecord record) {
    final owner =
        _owner ?? (throw StateError('No account to add a media server to.'));
    _stored = StoredMediaServers(
      server: owner.server,
      userId: owner.userId,
      confirmed: true,
      records: [...servers, record],
    );
    _notify();
    return _save();
  }

  /// Puts [record] in place of the account's record with its id.
  Future<void> update(MediaServerRecord record) async {
    final stored = _stored;
    if (_owner == null ||
        stored == null ||
        !stored.records.any((kept) => kept.id == record.id)) {
      return;
    }
    _stored = stored.copyWith(
      records: [
        for (final kept in stored.records) kept.id == record.id ? record : kept,
      ],
    );
    _notify();
    await _save();
  }

  /// Deletes the account's record [id], then ends its session on its server unless another record
  /// holds its token.
  Future<void> remove(String id) async {
    final stored = _stored;
    final removed = stored?.records.where((kept) => kept.id == id).firstOrNull;
    if (_owner == null || stored == null || removed == null) {
      return;
    }
    final rest = [...stored.records.where((kept) => kept.id != id)];
    _stored = rest.isEmpty ? null : stored.copyWith(records: rest);
    _notify();
    await _save();
    await _endSessions([removed], keeping: rest);
  }

  /// Deletes the account's media servers from the device, then ends their sessions on their
  /// servers: all at once, giving up on any still waiting after a few seconds.
  Future<void> signOutAll() async {
    final stored = _stored;
    if (_owner == null || stored == null) {
      return;
    }
    // Gone from the device before any server is asked: an app closed meanwhile keeps no token.
    _stored = null;
    _notify();
    await _save();
    await _endSessions(stored.records);
  }

  void _follow() {
    if (!_loaded || _disposed) {
      return;
    }
    final stage = _session.stage;
    if (stage is! LoggedIn) {
      _show(null);
      if (stage is LoggedOut) {
        _unconfirm();
      }
      return;
    }
    final server = stage.server;
    final account = _account.account;
    switch (_account.status) {
      case AccountStatus.admin || AccountStatus.member when account != null:
        _named(server, account.id);
      case AccountStatus.failed when _owner?.server != server:
        _unnamed(server);
      case AccountStatus.asking when _owner?.server != server:
        _show(null);
      default:
    }
  }

  /// Shows the media servers of the account the book server just named; another account's are
  /// signed out and deleted.
  void _named(Uri server, int userId) {
    final owner = (server: server, userId: userId);
    final stored = _stored;
    if (stored != null &&
        (stored.server != server || stored.userId != userId)) {
      _stored = null;
      _unattended(() async {
        await _save();
        await _endSessions(stored.records);
      });
    } else if (stored != null && !stored.confirmed) {
      _stored = stored.copyWith(confirmed: true);
      _unattended(_save);
    }
    _show(owner);
  }

  /// Shows the stored media servers when the book server doesn't answer, if it named their account
  /// for the session that's open.
  void _unnamed(Uri server) {
    final stored = _stored;
    _show(
      stored != null && stored.server == server && stored.confirmed
          ? (server: server, userId: stored.userId)
          : null,
    );
  }

  /// A session that ends takes the book server's word for the account with it.
  void _unconfirm() {
    final stored = _stored;
    if (stored != null && stored.confirmed) {
      _stored = stored.copyWith(confirmed: false);
      _unattended(_save);
    }
  }

  void _show(({Uri server, int userId})? owner) {
    if (owner == _owner) {
      return;
    }
    _owner = owner;
    _notify();
  }

  /// Ends the sessions of [going] on their servers — once per token, and not those a record in
  /// [keeping] still holds — all at once, giving up on any still waiting when the limit runs out.
  Future<void> _endSessions(
    List<MediaServerRecord> going, {
    List<MediaServerRecord> keeping = const [],
  }) async {
    final held = {for (final record in keeping) record.token};
    final ending = <String, MediaServerRecord>{
      for (final record in going)
        if (record.token case final token? when !held.contains(token))
          token: record,
    };
    if (ending.isEmpty) {
      return;
    }
    await Future.any([
      Future.wait([for (final record in ending.values) _endQuietly(record)]),
      _signOutLimit(),
    ]);
  }

  Future<void> _endQuietly(MediaServerRecord record) async {
    try {
      await _connect(record).signOut();
    } on Exception {
      // A server out of reach keeps the session until it ends there; the device keeps nothing.
    }
  }

  /// Writes what [_stored] holds by the time the store gets to it: a write asked for an account
  /// since replaced writes the replacement, never that account's servers.
  Future<void> _save() => _onStore(() async {
    final stored = _stored;
    if (stored == null) {
      await _store.delete();
    } else {
      await _store.write(stored);
    }
  });

  /// Runs [work] after the store work asked for before it; a failure of one never stops the next.
  Future<T> _onStore<T>(Future<T> Function() work) {
    final done = _storing.then((_) => work());
    _storing = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  /// Runs [work] with no one waiting for it.
  void _unattended(Future<void> Function() work) => unawaited(
    work().catchError((Object _) {}, test: (error) => error is Exception),
  );

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}
