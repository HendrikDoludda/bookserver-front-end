import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/memory_media_server_store.dart';
import '../../support/screens.dart';

void main() {
  /// The account's media servers as stored for user [userId] of [server].
  StoredMediaServers storedFor(
    int userId,
    List<MediaServerRecord> records, {
    bool confirmed = true,
    Uri? server,
  }) => StoredMediaServers(
    server: server ?? testOrigin,
    userId: userId,
    confirmed: confirmed,
    records: records,
  );

  http.Response accountAnswer(int userId) => jsonAnswer({
    'id': userId,
    'username': 'user$userId',
    'email': 'user$userId@example.com',
    'role': 'member',
  });

  /// A book server that names user [userId], unless [answer] answers first.
  FakeServer serverFor({
    int userId = 3,
    Future<http.Response?> Function(http.Request request)? answer,
  }) => FakeServer((request) async {
    final early = await answer?.call(request);
    if (early != null) {
      return early;
    }
    return switch (request.url.path) {
      '/api/v1/account' => accountAnswer(userId),
      '/api/v1/auth/logout' => http.Response('', 204),
      _ => http.Response('', 404),
    };
  });

  /// A book server that doesn't answer.
  FakeServer offline() =>
      FakeServer((_) async => throw http.ClientException('Connection refused'));

  final controllers = <MediaServersController>[];
  tearDown(() {
    for (final controller in controllers) {
      controller.dispose();
    }
    controllers.clear();
  });

  /// The app on [server], signed in, following its account, with its media servers in [store].
  Future<(SessionController, AccountController, MediaServersController)> start(
    FakeServer server, {
    MediaServerStore? store,
    FakeMediaServers? adapters,
    Future<void> Function()? limit,
  }) async {
    final session = await signedInSession(server);
    final account = AccountController(session: session)..load();
    final media = MediaServersController(
      session: session,
      account: account,
      store: store ?? MemoryMediaServerStore(),
      connect: (adapters ?? FakeMediaServers()).connect,
      signOutLimit: limit ?? () => Completer<void>().future,
    )..load();
    controllers.add(media);
    return (session, account, media);
  }

  /// Waits until [done], for at most five seconds of real time.
  Future<void> until(bool Function() done, [String? what]) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Still waiting${what == null ? '' : ' for $what'}.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  List<String> idsOf(Iterable<MediaServerRecord> records) => [
    for (final record in records) record.id,
  ];

  test('none show while the book server is asked for the account; once it names the account, '
      'its media servers show and the device keeps its word', () async {
    final answer = Completer<http.Response>();
    final store = MemoryMediaServerStore(
      storedFor(3, [mediaRecord('a')], confirmed: false),
    );
    final (_, _, media) = await start(
      serverFor(
        answer: (request) async =>
            request.url.path == '/api/v1/account' ? answer.future : null,
      ),
      store: store,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(media.ready, isFalse);
    expect(media.servers, isEmpty);

    answer.complete(accountAnswer(3));
    await until(() => media.ready, 'the account');

    expect(idsOf(media.servers), ['a']);
    await until(() => store.stored?.confirmed == true, 'the word kept');
  });

  test("a start the book server doesn't answer shows the stored media servers only when it named "
      'their account for the session that is open', () async {
    final told = MemoryMediaServerStore(storedFor(3, [mediaRecord('a')]));
    final (_, _, confirmed) = await start(offline(), store: told);
    await until(() => confirmed.ready, 'the stored account');
    expect(idsOf(confirmed.servers), ['a']);

    final untold = MemoryMediaServerStore(
      storedFor(3, [mediaRecord('a')], confirmed: false),
    );
    final (_, _, unconfirmed) = await start(offline(), store: untold);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(unconfirmed.ready, isFalse);
    expect(unconfirmed.servers, isEmpty);
    expect(idsOf(untold.stored!.records), [
      'a',
    ], reason: 'kept for its account');
  });

  test("another account named — on this book server or another one's — signs the stored media "
      'servers out and deletes them, and starts with none', () async {
    for (final (what, stored) in [
      ('another user', storedFor(4, [mediaRecord('a', token: 't-a')])),
      (
        "another server's user 3",
        storedFor(3, [
          mediaRecord('a', token: 't-a'),
        ], server: Uri.parse('https://other.example.net')),
      ),
    ]) {
      final adapters = FakeMediaServers();
      final store = MemoryMediaServerStore(
        storedFor(stored.userId, [
          ...stored.records,
          mediaRecord('b', token: 't-b'),
          mediaRecord('c', token: null),
        ], server: stored.server),
      );

      final (_, _, media) = await start(
        serverFor(),
        store: store,
        adapters: adapters,
      );
      await until(() => media.ready, what);
      expect(media.servers, isEmpty, reason: what);
      await until(() => adapters.signedOut.length == 2, 'sign-outs: $what');

      expect(adapters.signedOut, unorderedEquals(['t-a', 't-b']), reason: what);
      expect(store.stored, isNull, reason: what);
    }
  });

  test("a session's end hides the media servers and takes the device's word with it, keeping "
      "them for the account's next sign-in", () async {
    final store = MemoryMediaServerStore(storedFor(3, [mediaRecord('a')]));
    final server = serverFor();
    final (session, _, media) = await start(server, store: store);
    await until(() => media.ready);

    await session.logOut();
    await until(() => store.stored?.confirmed == false, 'the word gone');
    expect(media.ready, isFalse);
    expect(media.servers, isEmpty);
    expect(idsOf(store.stored!.records), ['a']);

    final (_, _, offlineStart) = await start(offline(), store: store);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      offlineStart.ready,
      isFalse,
      reason: "no word for this session's account",
    );

    final (_, _, signedInAgain) = await start(server, store: store);
    await until(() => signedInAgain.ready, 'the next sign-in');
    expect(idsOf(signedInAgain.servers), ['a']);
    await until(() => store.stored?.confirmed == true, 'the word again');
  });

  test("the account's media servers are added, changed and removed, the last taking the stored "
      'item with it', () async {
    final store = MemoryMediaServerStore();
    final (_, _, media) = await start(serverFor(), store: store);
    await until(() => media.ready);
    var told = 0;
    media.addListener(() => told++);

    await media.add(mediaRecord('a'));
    expect(store.stored?.toJson(), storedFor(3, [mediaRecord('a')]).toJson());
    await media.add(mediaRecord('b'));
    await media.update(mediaRecord('a', name: 'Den'));
    await media.update(mediaRecord('z'));
    expect(
      [for (final record in store.stored!.records) (record.id, record.name)],
      [('a', 'Den'), ('b', 'Living room')],
    );
    expect(idsOf(media.servers), ['a', 'b']);

    await media.remove('a');
    await media.remove('b');
    await media.remove('b');
    expect(store.stored, isNull);
    expect(media.servers, isEmpty);
    expect(media.ready, isTrue);
    expect(told, 5, reason: 'two adds, one change, two removals');
  });

  test('nothing is added before the book server names the account', () async {
    final store = MemoryMediaServerStore();
    final (_, _, media) = await start(offline(), store: store);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(() => media.add(mediaRecord('a')), throwsStateError);
    expect(store.stored, isNull);
  });

  test('the store writes one at a time, and a write still waiting when another account is named '
      "writes none of the first account's servers", () async {
    var userId = 3;
    final store = _WatchedStore();
    final adapters = FakeMediaServers();
    final (_, account, media) = await start(
      serverFor(
        answer: (request) async => request.url.path == '/api/v1/account'
            ? accountAnswer(userId)
            : null,
      ),
      store: store,
      adapters: adapters,
    );
    await until(() => media.ready);

    store.gate = Completer<void>();
    final first = media.add(mediaRecord('a', token: 't-a'));
    await until(() => store.running == 1, 'the first write');
    final added = [first, media.add(mediaRecord('b', token: 't-b'))];
    userId = 4;
    account.reload();
    await until(() => media.servers.isEmpty, 'the next account');
    store.gate!.complete();
    await Future.wait(added);
    await until(() => adapters.signedOut.length == 2, 'the sign-outs');

    expect(store.log, ['write a', 'delete', 'delete']);
    expect(store.mostAtOnce, 1);
    expect(store.stored, isNull);
    expect(adapters.signedOut, unorderedEquals(['t-a', 't-b']));
  });

  test('signing out of them all deletes them from the device before any server is asked, then '
      'asks every server at once, past a slow one and a failing one, until the limit runs '
      'out', () async {
    final events = <String>[];
    final slow = Completer<void>();
    final limit = Completer<void>();
    final store = _WatchedStore(
      events: events,
      stored: storedFor(3, [
        mediaRecord('a', token: 't-slow'),
        mediaRecord('b', token: 't-failing'),
        mediaRecord('c', token: 't-fine'),
      ]),
    );
    final adapters = FakeMediaServers(
      answerSignOut: (record) async {
        events.add('sign out ${record.token}');
        if (record.token == 't-slow') {
          await slow.future;
        }
        if (record.token == 't-failing') {
          throw const ConnectionException('down');
        }
      },
    );
    final (_, _, media) = await start(
      serverFor(),
      store: store,
      adapters: adapters,
      limit: () => limit.future,
    );
    await until(() => media.ready);

    var done = false;
    final signingOut = media.signOutAll().then((_) => done = true);
    await until(() => events.length == 4, 'every server asked');

    expect(events, [
      'delete',
      'sign out t-slow',
      'sign out t-failing',
      'sign out t-fine',
    ]);
    expect(media.servers, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(done, isFalse, reason: 'the slow one still waits');

    limit.complete();
    await signingOut;
    expect(store.stored, isNull);
    slow.complete();
  });

  test('a token several media servers share ends once, with the last of them; a signed-out one '
      'has none to end', () async {
    final adapters = FakeMediaServers();
    final (_, _, media) = await start(serverFor(), adapters: adapters);
    await until(() => media.ready);
    for (final record in [
      mediaRecord('a', token: 'shared'),
      mediaRecord('b', token: 'shared'),
      mediaRecord('c', token: null),
      mediaRecord('d', token: 'own'),
      mediaRecord('e', token: 'twice'),
      mediaRecord('f', token: 'twice'),
    ]) {
      await media.add(record);
    }

    await media.remove('a');
    await media.remove('c');
    expect(adapters.signedOut, isEmpty);
    await media.remove('b');
    expect(adapters.signedOut, ['shared']);

    await media.signOutAll();
    expect(adapters.signedOut, unorderedEquals(['shared', 'own', 'twice']));
  });

  test(
    'signing out of them all before the account is named deletes nothing',
    () async {
      final adapters = FakeMediaServers();
      final store = MemoryMediaServerStore(
        storedFor(3, [mediaRecord('a')], confirmed: false),
      );
      final (_, _, media) = await start(
        offline(),
        store: store,
        adapters: adapters,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await media.signOutAll();

      expect(idsOf(store.stored!.records), ['a']);
      expect(adapters.signedOut, isEmpty);
    },
  );
}

/// A store that keeps what it is asked, in [log] and in [events], and holds each write while
/// [gate] is open.
class _WatchedStore implements MediaServerStore {
  _WatchedStore({this.stored, List<String>? events}) : events = events ?? [];

  StoredMediaServers? stored;
  final List<String> events;
  final log = <String>[];
  Completer<void>? gate;
  var running = 0;
  var mostAtOnce = 0;

  @override
  Future<StoredMediaServers?> read() async => stored;

  @override
  Future<void> write(StoredMediaServers servers) => _held(
    'write ${[for (final record in servers.records) record.id].join(',')}',
    () {
      stored = servers;
    },
  );

  @override
  Future<void> delete() => _held('delete', () => stored = null);

  Future<void> _held(String what, void Function() change) async {
    running++;
    mostAtOnce = running > mostAtOnce ? running : mostAtOnce;
    log.add(what);
    events.add(what);
    await gate?.future;
    change();
    running--;
  }
}
