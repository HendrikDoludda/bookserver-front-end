import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/media/book_server_video.dart';
import 'package:bookserver/data/media/jellyfin.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/media/plex.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';

/// What the app last loaded of a media server's libraries.
@immutable
class MediaLibraries {
  const MediaLibraries({this.libraries, this.error, this.loading = false});

  /// What the last load gave; null before one did and after one failed. A reload keeps them until
  /// it ends.
  final List<MediaLibrary>? libraries;

  /// Why the last load failed; null unless it did.
  final Exception? error;

  final bool loading;
}

/// The media servers the signed-in account added on this device. They follow the session and the
/// account as the downloads do: none show before the book server names the account — or, when it
/// doesn't answer, before the stored ones say it named their account for the session that's open —
/// and another account named signs them out and deletes them. The libraries of each one shown
/// signed in load as it shows, and again as asked.
///
/// The book server itself answers among them as [bookServer], for its own movies and shows. It is
/// none of the [servers]: nothing of it is stored, signed out or removed here.
class MediaServersController extends ChangeNotifier {
  MediaServersController({
    required this._session,
    required this._account,
    required this._store,
    required this._connect,
    required this.jellyfinSignIn,
    required this.plexSignIn,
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

  /// Signs in to Jellyfin and Emby servers, for the records [add] and [update] take.
  final JellyfinSignIn jellyfinSignIn;

  /// Signs in to Plex accounts, for the records [add] and [update] take.
  final PlexSignIn plexSignIn;

  /// How long sign-outs on the servers may keep their caller waiting: until this completes.
  final Future<void> Function() _signOutLimit;

  /// What the store holds, as this controller last read or changed it.
  StoredMediaServers? _stored;
  var _loaded = false;
  var _disposed = false;

  /// Whose media servers show: the book server and the account's id there; null shows none.
  ({Uri server, int userId})? _owner;

  Future<void> _storing = Future.value();

  /// Each shown record's adapter, kept while the record stays as it is: a Plex server keeps the
  /// connection it chose.
  final _adapters = <String, (MediaServerRecord, MediaServer)>{};

  /// What the app last loaded of each shown record's libraries, by record id.
  final _libraries = <String, MediaLibraries>{};

  /// The load each record's libraries wait for, by record id: any other's answer is out of date.
  final _libraryLoads = <String, int>{};
  var _lastLibraryLoad = 0;

  /// Whether the signed-in account's media servers are known: until then the app offers none.
  bool get ready => _owner != null;

  /// The most bits a second the player asks a server for, from any server until the app closes;
  /// null asks for the original, converted only where the device can't play it.
  int? maxBitrate;

  /// The signed-in account's media servers.
  List<MediaServerRecord> get servers =>
      _owner == null ? const [] : _stored?.records ?? const [];

  /// The book server as a media server; null while no one is signed in to it.
  BookServerEntry? get bookServer => switch (_session.stage) {
    LoggedIn(:final server) => BookServerEntry(server),
    _ => null,
  };

  /// The adapter for [bookServer], and the entry it was made for.
  (BookServerEntry, MediaServer)? _ownVideo;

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

  /// Adds [record] to the account's media servers. A record of the same server already there gives
  /// it its place and its id, and its session ends unless [record] holds the same sign-in. Throws
  /// [StateError] before the account is known.
  Future<void> add(MediaServerRecord record) async {
    final owner =
        _owner ?? (throw StateError('No account to add a media server to.'));
    final replaced = [
      for (final kept in servers)
        if (kept.kind == record.kind && kept.serverId == record.serverId) kept,
    ];
    final added = replaced.isEmpty ? record : record.withId(replaced.first.id);
    final records = [
      for (final kept in servers)
        if (kept == replaced.firstOrNull)
          added
        else if (!replaced.contains(kept))
          kept,
      if (replaced.isEmpty) added,
    ];
    _stored = StoredMediaServers(
      server: owner.server,
      userId: owner.userId,
      confirmed: true,
      records: records,
    );
    _notify();
    if (added.signedIn) {
      _unattended(() => _loadLibrariesOf(added));
    }
    await _save();
    await _endSessions(replaced, keeping: records);
  }

  /// Puts [record] in place of the account's record with its id, whose session then ends unless a
  /// record holds the same sign-in.
  Future<void> update(MediaServerRecord record) async {
    final stored = _stored;
    final replaced = stored?.records
        .where((kept) => kept.id == record.id)
        .firstOrNull;
    if (_owner == null || stored == null || replaced == null) {
      return;
    }
    final records = [
      for (final kept in stored.records) kept.id == record.id ? record : kept,
    ];
    _stored = stored.copyWith(records: records);
    _notify();
    if (record.signedIn) {
      _unattended(() => _loadLibrariesOf(record));
    } else {
      _forget(record.id);
    }
    await _save();
    await _endSessions([replaced], keeping: records);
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
    _forget(id);
    _notify();
    await _save();
    await _endSessions([removed], keeping: rest);
  }

  /// Keeps the account's record [id] without its sign-in, then ends its session on its server unless
  /// another record holds the same sign-in.
  Future<void> signOut(String id) async {
    final stored = _stored;
    final record = stored?.records.where((kept) => kept.id == id).firstOrNull;
    if (_owner == null ||
        stored == null ||
        record == null ||
        record.token == null && record.accountToken == null) {
      return;
    }
    final records = [
      for (final kept in stored.records)
        kept.id == id ? record.signedOut() : kept,
    ];
    _stored = stored.copyWith(records: records);
    _forget(id);
    _notify();
    await _save();
    await _endSessions([record], keeping: records);
  }

  /// How many media servers the device keeps for an account on the book server [server], shown or
  /// not.
  Future<int> countOn(Uri server) => _onStore(() async {
    final stored = _stored;
    return stored != null && stored.server == server
        ? stored.records.length
        : 0;
  });

  /// Deletes the media servers the device keeps for an account on the book server [server], shown
  /// or not, then ends their sessions as [signOutAll] does.
  Future<void> deleteServer(Uri server) async {
    // The stored ones are read at start, on the store's turn.
    await _onStore(() async {});
    final stored = _stored;
    if (stored == null || stored.server != server) {
      return;
    }
    _stored = null;
    _forgetAll();
    _notify();
    await _save();
    await _endSessions(stored.records);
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
    _forgetAll();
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
    _forgetAll();
    _notify();
    if (owner != null) {
      _unattended(loadLibraries);
    }
  }

  /// The adapter that talks to [entry]'s server with its sign-in.
  MediaServer serverOf(MediaServerEntry entry) => switch (entry) {
    final MediaServerRecord record => _addedServer(record),
    final BookServerEntry own => _bookServerVideo(own),
  };

  MediaServer _bookServerVideo(BookServerEntry entry) {
    if (_ownVideo case (final kept, final adapter) when kept == entry) {
      return adapter;
    }
    final adapter = BookServerVideo(_session, entry.server);
    _ownVideo = (entry, adapter);
    return adapter;
  }

  MediaServer _addedServer(MediaServerRecord record) {
    if (_adapters[record.id] case (final kept, final adapter)
        when identical(kept, record)) {
      return adapter;
    }
    final adapter = _connect(record);
    _adapters[record.id] = (record, adapter);
    return adapter;
  }

  /// What the app last loaded of record [id]'s libraries.
  MediaLibraries librariesOf(String id) =>
      _libraries[id] ?? const MediaLibraries();

  /// Loads the libraries of every media server shown signed in — or of record [id] alone — each on
  /// its own, so one that fails or is slow holds up none of the others. A server that no longer
  /// takes its sign-in is signed out.
  Future<void> loadLibraries({String? id}) => Future.wait([
    for (final record in servers)
      if (record.signedIn && (id == null || record.id == id))
        _loadLibrariesOf(record),
  ]);

  Future<void> _loadLibrariesOf(MediaServerRecord record) async {
    final load = ++_lastLibraryLoad;
    _libraryLoads[record.id] = load;
    _libraries[record.id] = MediaLibraries(
      libraries: _libraries[record.id]?.libraries,
      loading: true,
    );
    _notify();
    bool latest() =>
        _libraryLoads[record.id] == load &&
        servers.any((shown) => shown.id == record.id);
    try {
      final libraries = await serverOf(record).libraries();
      if (latest()) {
        _libraries[record.id] = MediaLibraries(
          libraries: List.unmodifiable(libraries),
        );
        _notify();
      }
    } on MediaServerSignedOut {
      if (latest()) {
        try {
          await _signOutRefused(record);
        } on Exception {
          // The store failed: the record stays signed in until the next load finds it out.
        }
      }
    } on Exception catch (error) {
      if (latest()) {
        _libraries[record.id] = MediaLibraries(error: error);
        _notify();
      }
    }
  }

  /// The server with the id [id] as it is now — the account's record, or the book server; null once
  /// it is gone.
  MediaServerEntry? recordOf(String id) => switch (bookServer) {
    final own? when own.id == id => own,
    _ => servers.where((record) => record.id == id).firstOrNull,
  };

  /// The adapter for the server with the id [id], for what the server can do; null once it is gone
  /// or signed out.
  MediaServer? serverWith(String id) => switch (recordOf(id)) {
    final record? when record.signedIn => serverOf(record),
    _ => null,
  };

  /// Runs [call] on the server with the id [id] as its record is now: its sign-in may have changed
  /// since a screen opened. A record gone or signed out throws [MediaServerSignedOut], and a server
  /// that no longer takes the sign-in signs the record out.
  Future<T> ask<T>(
    String id,
    Future<T> Function(MediaServer server) call,
  ) async {
    final record = recordOf(id);
    if (record == null || !record.signedIn) {
      throw const MediaServerSignedOut();
    }
    try {
      return await call(serverOf(record));
    } on MediaServerSignedOut {
      if (record is MediaServerRecord) {
        _unattended(() => _signOutRefused(record));
      }
      rethrow;
    }
  }

  /// Signs [record] out after its server refused its sign-in, unless another sign-in took its place
  /// meanwhile: that one is still good.
  Future<void> _signOutRefused(MediaServerRecord record) async {
    if (servers.any((shown) => identical(shown, record))) {
      await signOut(record.id);
    }
  }

  /// Drops what the app loaded for record [id], and its adapter.
  void _forget(String id) {
    _libraries.remove(id);
    _libraryLoads.remove(id);
    _adapters.remove(id);
  }

  void _forgetAll() {
    _libraries.clear();
    _libraryLoads.clear();
    _adapters.clear();
  }

  /// Ends the sessions of [going] on their servers — once per sign-in, and not those a record in
  /// [keeping] still holds — all at once, giving up on any still waiting when the limit runs out.
  Future<void> _endSessions(
    List<MediaServerRecord> going, {
    List<MediaServerRecord> keeping = const [],
  }) async {
    final held = {for (final record in keeping) _signIn(record)};
    final ending = <String, MediaServerRecord>{
      for (final record in going)
        if (_signIn(record) case final token? when !held.contains(token))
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

  /// What signing [record] out ends: a Plex account's sign-in, which every server it added shares,
  /// else the record's own.
  static String? _signIn(MediaServerRecord record) =>
      record.accountToken ?? record.token;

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
