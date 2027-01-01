import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/jellyfin.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/media/plex.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/media_fixtures.dart';
import '../../support/media_sign_in_server.dart';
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
      jellyfinSignIn: JellyfinSignIn(
        MediaSignInServer().client,
        testMediaClient,
      ),
      plexSignIn: PlexSignIn(
        MediaSignInServer().client,
        testMediaClient,
        allowHttp: true,
      ),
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
    final adapters = FakeMediaServers();
    for (final id in ['a', 'b']) {
      adapters.contentOf(id).hold = Completer<void>().future;
    }
    final (_, _, media) = await start(
      serverFor(),
      store: store,
      adapters: adapters,
    );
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
    expect(
      told,
      8,
      reason: 'two adds and a change, each with its libraries starting to load, and two removals',
    );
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

  test('Plex servers one account added end its sign-in once, with the last of them, whatever '
      'token each server takes', () async {
    final adapters = FakeMediaServers();
    final (_, _, media) = await start(serverFor(), adapters: adapters);
    await until(() => media.ready);
    for (final record in [
      mediaRecord('a', kind: MediaServerKind.plex, accountToken: 'account'),
      mediaRecord(
        'b',
        kind: MediaServerKind.plex,
        token: 'shared-with-me',
        accountToken: 'account',
      ),
      mediaRecord('c', kind: MediaServerKind.plex, accountToken: 'other'),
    ]) {
      await media.add(record);
    }

    await media.remove('a');
    expect(adapters.signedOut, isEmpty);
    await media.remove('b');
    expect(adapters.signedOut, ['account']);

    await media.signOutAll();
    expect(adapters.signedOut, ['account', 'other']);
  });

  test('a server added again takes the place and the id of its record, whose sign-in ends; the '
      'same sign-in added again ends nothing', () async {
    final adapters = FakeMediaServers();
    final store = MemoryMediaServerStore();
    final (_, _, media) = await start(
      serverFor(),
      store: store,
      adapters: adapters,
    );
    await until(() => media.ready);
    await media.add(mediaRecord('a', token: 'old'));
    await media.add(mediaRecord('b', token: 'other'));

    await media.add(
      mediaRecord('new', serverId: 'server-a', name: 'Den', token: 'fresh'),
    );

    expect(
      [
        for (final record in media.servers)
          (record.id, record.name, record.token),
      ],
      [('a', 'Den', 'fresh'), ('b', 'Living room', 'other')],
    );
    expect(idsOf(store.stored!.records), ['a', 'b']);
    expect(adapters.signedOut, ['old']);

    await media.add(mediaRecord('again', serverId: 'server-b', token: 'other'));
    expect(idsOf(media.servers), ['a', 'b']);
    expect(adapters.signedOut, ['old'], reason: 'the sign-in is still held');

    await media.add(
      mediaRecord('plex', kind: MediaServerKind.plex, serverId: 'server-a'),
    );
    expect(idsOf(media.servers), [
      'a',
      'b',
      'plex',
    ], reason: 'another kind of server is another server');
  });

  test('signing out of one server keeps its record without the sign-in, and ends that unless '
      'another record holds it', () async {
    final adapters = FakeMediaServers();
    final store = MemoryMediaServerStore();
    final (_, _, media) = await start(
      serverFor(),
      store: store,
      adapters: adapters,
    );
    await until(() => media.ready);
    for (final record in [
      mediaRecord('a', token: 'own'),
      mediaRecord('b', kind: MediaServerKind.plex, accountToken: 'account'),
      mediaRecord(
        'c',
        kind: MediaServerKind.plex,
        token: 'token-2',
        accountToken: 'account',
      ),
    ]) {
      await media.add(record);
    }
    var told = 0;
    media.addListener(() => told++);

    await media.signOut('a');
    await media.signOut('b');

    expect(adapters.signedOut, ['own']);
    expect(
      [
        for (final record in store.stored!.records)
          (record.id, record.signedIn, record.token, record.accountToken),
      ],
      [
        ('a', false, null, null),
        ('b', false, null, null),
        ('c', true, 'token-2', 'account'),
      ],
    );
    final [signedOut, _, _] = media.servers;
    expect((signedOut.name, signedOut.serverId), ('Living room', 'server-a'));
    expect(signedOut.addresses, [Uri.parse('https://media-a.example.net')]);
    expect((signedOut.deviceId, signedOut.userId), ('device-a', 'user-a'));

    await media.signOut('c');
    expect(adapters.signedOut, ['own', 'account']);
    await media.signOut('a');
    await media.signOut('z');
    expect(adapters.signedOut, ['own', 'account']);
    expect(
      told,
      3,
      reason: 'one signed out already and an unknown one change nothing',
    );
  });

  test('a record put in place of a signed-in one ends the sign-in it replaced, unless a record '
      'holds it', () async {
    final adapters = FakeMediaServers();
    final (_, _, media) = await start(serverFor(), adapters: adapters);
    await until(() => media.ready);
    await media.add(mediaRecord('a', token: 'old'));
    await media.add(mediaRecord('b', token: 'shared'));
    await media.add(mediaRecord('c', token: 'shared'));
    await media.signOut('c');
    expect(adapters.signedOut, isEmpty);

    await media.update(mediaRecord('a', token: 'new'));
    await media.update(mediaRecord('c', token: 'again'));
    await media.update(mediaRecord('b', token: 'shared'));

    expect(adapters.signedOut, ['old']);
    expect(
      [for (final record in media.servers) record.token],
      ['new', 'shared', 'again'],
    );
  });

  test(
    "changing the book server counts and deletes the media servers kept for its account, while "
    "nobody is signed in, and ends their sessions; another server's stay",
    () async {
      final adapters = FakeMediaServers();
      final store = MemoryMediaServerStore(
        storedFor(3, [mediaRecord('a'), mediaRecord('b', token: 'token-2')]),
      );
      final (session, _, media) = await start(
        serverFor(),
        store: store,
        adapters: adapters,
      );
      await until(() => media.ready);
      await session.logOut();
      expect(media.servers, isEmpty);

      expect(await media.countOn(testOrigin), 2);
      final elsewhere = Uri.parse('https://elsewhere.example.net');
      expect(await media.countOn(elsewhere), 0);
      await media.deleteServer(elsewhere);
      expect(idsOf(store.stored!.records), ['a', 'b']);

      await media.deleteServer(testOrigin);

      expect(store.stored, isNull);
      expect(adapters.signedOut, unorderedEquals(['token-1', 'token-2']));
      expect(await media.countOn(testOrigin), 0);
    },
  );

  test(
    'the count and the deletion wait for the stored media servers to be read',
    () async {
      final store = _SlowStore(
        storedFor(3, [mediaRecord('a')], confirmed: false),
      );
      final (_, _, media) = await start(offline(), store: store);

      final count = media.countOn(testOrigin);
      final deleted = media.deleteServer(testOrigin);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      store.opened.complete();

      expect(await count, 1);
      await deleted;
      expect(store.stored, isNull);
    },
  );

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
  group('libraries', () {
    const movies = MediaLibrary(
      id: 'movies',
      name: 'Movies',
      kind: MediaLibraryKind.movies,
    );
    const shows = MediaLibrary(
      id: 'shows',
      name: 'Shows',
      kind: MediaLibraryKind.shows,
    );

    List<String> librariesCalls(FakeMediaServers adapters) => [
      for (final call in adapters.calls)
        if (call.endsWith(' libraries')) call,
    ];

    test("each signed-in server's load as the account is named, on its own: one failing or slow "
        'holds up none of the others; a signed-out one loads none', () async {
      final adapters = FakeMediaServers();
      adapters.contentOf('a').libraries = [movies, shows];
      adapters.contentOf('b').failure = const ConnectionException('refused');
      final slow = Completer<void>();
      adapters.contentOf('c').hold = slow.future;
      final (_, _, media) = await start(
        serverFor(),
        store: MemoryMediaServerStore(
          storedFor(3, [
            mediaRecord('a'),
            mediaRecord('b'),
            mediaRecord('c'),
            mediaRecord('d', token: null),
          ]),
        ),
        adapters: adapters,
      );
      expect(media.librariesOf('a').loading, isFalse);

      await until(() => media.librariesOf('a').libraries != null, 'a');
      await until(() => media.librariesOf('b').error != null, 'b');

      expect(
        [for (final library in media.librariesOf('a').libraries!) library.name],
        ['Movies', 'Shows'],
      );
      expect(media.librariesOf('a').loading, isFalse);
      expect(media.librariesOf('b').error, isA<ConnectionException>());
      expect(media.librariesOf('b').libraries, isNull);
      expect(media.librariesOf('c').loading, isTrue);
      expect(media.librariesOf('c').libraries, isNull);
      expect(media.librariesOf('d').loading, isFalse);
      expect(librariesCalls(adapters), [
        'a libraries',
        'b libraries',
        'c libraries',
      ]);

      slow.complete();
      await until(() => !media.librariesOf('c').loading, 'c');
      expect(media.librariesOf('c').libraries, isEmpty);
    });

    test('a reload keeps the libraries on show until it ends, the latest answer wins, and a reload '
        'of one server loads only that one', () async {
      final adapters = FakeMediaServers();
      adapters.contentOf('a').libraries = [movies];
      final (_, _, media) = await start(
        serverFor(),
        store: MemoryMediaServerStore(
          storedFor(3, [mediaRecord('a'), mediaRecord('b')]),
        ),
        adapters: adapters,
      );
      await until(() => media.librariesOf('a').libraries != null);
      await until(() => !media.librariesOf('b').loading);
      adapters.calls.clear();

      final first = Completer<void>();
      adapters.contentOf('a').hold = first.future;
      final firstLoad = media.loadLibraries(id: 'a');
      expect(media.librariesOf('a').loading, isTrue);
      expect(media.librariesOf('a').libraries, [movies]);
      final second = Completer<void>();
      adapters.contentOf('a').hold = second.future;
      final secondLoad = media.loadLibraries(id: 'a');
      adapters.contentOf('a').libraries = [movies, shows];
      second.complete();
      await secondLoad;
      expect(media.librariesOf('a').libraries, [movies, shows]);
      adapters.contentOf('a').failure = const ConnectionException('refused');
      first.complete();
      await firstLoad;

      expect(media.librariesOf('a').libraries, [movies, shows]);
      expect(media.librariesOf('a').error, isNull);
      expect(librariesCalls(adapters), ['a libraries', 'a libraries']);
    });

    test('a server that no longer takes its sign-in is signed out: its record kept without it, '
        'its session ended', () async {
      final adapters = FakeMediaServers();
      adapters.contentOf('a').failure = const MediaServerSignedOut();
      final store = MemoryMediaServerStore(
        storedFor(3, [mediaRecord('a', token: 'revoked'), mediaRecord('b')]),
      );
      final (_, _, media) = await start(
        serverFor(),
        store: store,
        adapters: adapters,
      );

      await until(
        () => media.servers.isNotEmpty && !media.servers.first.signedIn,
      );
      await until(() => adapters.signedOut.isNotEmpty);

      expect(
        [for (final record in store.stored!.records) (record.id, record.token)],
        [('a', null), ('b', 'token-1')],
      );
      expect(adapters.signedOut, ['revoked']);
      expect(media.librariesOf('a').loading, isFalse);
      expect(media.librariesOf('a').error, isNull);
    });

    test(
      'an answer that comes after its record was signed out, signed in again or removed, or the '
      'account changed, shows nothing; a record signed in again loads again',
      () async {
        final adapters = FakeMediaServers();
        final (_, _, media) = await start(
          serverFor(),
          store: MemoryMediaServerStore(
            storedFor(3, [mediaRecord('a'), mediaRecord('b')]),
          ),
          adapters: adapters,
        );
        await until(() => media.ready);
        await until(
          () =>
              !media.librariesOf('a').loading &&
              !media.librariesOf('b').loading,
        );
        adapters.calls.clear();

        var gate = Completer<void>();
        adapters.contentOf('a').hold = gate.future;
        adapters.contentOf('a').libraries = [movies];
        unawaited(media.loadLibraries(id: 'a'));
        await media.signOut('a');
        gate.complete();
        await until(() => adapters.calls.isNotEmpty);
        await Future<void>.delayed(Duration.zero);
        expect(media.librariesOf('a').libraries, isNull);
        expect(media.librariesOf('a').loading, isFalse);
        await media.loadLibraries();
        expect(librariesCalls(adapters), [
          'a libraries',
          'b libraries',
        ], reason: 'a signed-out record loads nothing');

        gate = Completer<void>();
        adapters.contentOf('a').hold = gate.future;
        await media.update(mediaRecord('a', token: 'token-2'));
        expect(media.librariesOf('a').loading, isTrue);
        gate.complete();
        await until(() => !media.librariesOf('a').loading);
        expect(media.librariesOf('a').libraries, [movies]);

        gate = Completer<void>();
        adapters.contentOf('b').hold = gate.future;
        unawaited(media.loadLibraries(id: 'b'));
        await media.remove('b');
        gate.complete();
        await Future<void>.delayed(Duration.zero);
        expect(media.librariesOf('b').loading, isFalse);
        expect(media.librariesOf('b').libraries, isNull);

        await media.signOutAll();
        expect(media.librariesOf('a').libraries, isNull);
      },
    );

    test("a call goes to the server with the record's sign-in as it is now; a record gone or signed "
        'out asks nothing', () async {
      final adapters = FakeMediaServers();
      adapters.contentOf('a').libraries = [movies];
      final (_, _, media) = await start(
        serverFor(),
        store: MemoryMediaServerStore(
          storedFor(3, [mediaRecord('a'), mediaRecord('b', token: null)]),
        ),
        adapters: adapters,
      );
      await until(() => media.ready);
      await media.update(mediaRecord('a', token: 'token-2'));
      await until(() => !media.librariesOf('a').loading);
      adapters.calls.clear();

      final asked = await media.ask('a', (server) async {
        final played = await server.playback(
          const MediaItem(id: 'm', kind: MediaItemKind.movie, title: 'M'),
        );
        return played.headers;
      });

      expect(asked, {'x-token': 'token-2'});
      for (final id in ['b', 'z']) {
        await expectLater(
          media.ask(id, (server) => server.libraries()),
          throwsA(isA<MediaServerSignedOut>()),
          reason: id,
        );
      }
      expect(adapters.calls, hasLength(1));
      expect((media.recordOf('a') as MediaServerRecord?)?.token, 'token-2');
      expect(media.recordOf('z'), isNull);
    });

    test('a server that refuses the sign-in a call was made with signs that record out, but not one put '
        'in its place meanwhile', () async {
      final adapters = FakeMediaServers();
      final store = MemoryMediaServerStore(
        storedFor(3, [
          mediaRecord('a', token: 'old'),
          mediaRecord('b', token: 'old-b'),
        ]),
      );
      final (_, _, media) = await start(
        serverFor(),
        store: store,
        adapters: adapters,
      );
      await until(() => media.ready);
      await until(
        () =>
            !media.librariesOf('a').loading && !media.librariesOf('b').loading,
      );
      adapters.contentOf('a').failure = const MediaServerSignedOut();

      await expectLater(
        media.ask('a', (server) => server.libraries()),
        throwsA(isA<MediaServerSignedOut>()),
      );
      await until(() => media.recordOf('a')?.signedIn == false, 'a signed out');
      await until(() => adapters.signedOut.isNotEmpty, 'its session ended');
      expect(store.stored!.records.first.token, isNull);
      expect(adapters.signedOut, ['old']);

      final gate = Completer<void>();
      adapters.contentOf('b').hold = gate.future;
      final refused = media.ask('b', (server) => server.libraries());
      await Future<void>.delayed(Duration.zero);
      adapters.contentOf('b').hold = null;
      await media.update(mediaRecord('b', token: 'new-b'));
      await until(() => !media.librariesOf('b').loading);
      adapters.contentOf('b').failure = const MediaServerSignedOut();
      gate.complete();
      await expectLater(refused, throwsA(isA<MediaServerSignedOut>()));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect((media.recordOf('b') as MediaServerRecord?)?.token, 'new-b');
      expect(
        adapters.signedOut,
        ['old', 'old-b'],
        reason: 'the update ended the old sign-in, and the refusal of it left the new one',
      );
    });

    test(
      "a server's adapter is kept while its record stays as it is",
      () async {
        final (_, _, media) = await start(
          serverFor(),
          store: MemoryMediaServerStore(storedFor(3, [mediaRecord('a')])),
        );
        await until(() => media.ready);
        final record = media.servers.single;

        expect(
          identical(media.serverOf(record), media.serverOf(record)),
          isTrue,
        );
        final before = media.serverOf(record);
        await media.update(mediaRecord('a', token: 'token-2'));
        final after = media.serverOf(media.servers.single);
        expect(identical(before, after), isFalse);
        expect(identical(after, media.serverOf(media.servers.single)), isTrue);
      },
    );
  });

  group('the book server itself', () {
    test(
      'answers as soon as someone is signed in, whoever the account is',
      () async {
        final answer = Completer<http.Response>();
        final (session, _, media) = await start(
          serverFor(
            answer: (request) async => switch (request.url.path) {
              '/api/v1/account' => await answer.future,
              '/api/v1/video/continue_watching' => jsonAnswer(
                mediaFixture('book_server', 'continue_watching'),
              ),
              _ => null,
            },
          ),
        );
        final own = media.bookServer!;

        expect(media.ready, isFalse, reason: 'the account is not known yet');
        expect(own.name, 'books.example.ts.net');
        expect((own.signedIn, own.serverId), (true, 'bookserver'));
        expect(media.recordOf(own.id), own);
        expect(
          media.serverOf(own),
          same(media.serverOf(media.bookServer!)),
          reason: 'one adapter, however often it is asked for',
        );
        final items = await media.ask(
          own.id,
          (server) => server.continueWatching(),
        );
        expect([for (final item in items) item.title], ['Heat', '']);

        answer.complete(accountAnswer(3));
        await session.logOut();
        expect(media.bookServer, isNull);
        expect(media.recordOf(own.id), isNull);
        await expectLater(
          media.ask(own.id, (server) => server.continueWatching()),
          throwsA(isA<MediaServerSignedOut>()),
        );
      },
    );

    test('is none of the added servers: not counted, stored, changed or signed out', () async {
      final adapters = FakeMediaServers();
      final store = MemoryMediaServerStore(storedFor(3, [mediaRecord('a')]));
      final (_, _, media) = await start(
        serverFor(),
        store: store,
        adapters: adapters,
      );
      await until(() => media.ready, 'the account');
      final own = media.bookServer!;

      expect(idsOf(media.servers), ['a']);
      expect(await media.countOn(testOrigin), 1);

      await media.signOut(own.id);
      await media.remove(own.id);
      await media.loadLibraries(id: own.id);
      expect(idsOf(media.servers), ['a']);
      expect(media.recordOf(own.id), own);
      expect(idsOf(store.stored!.records), ['a']);

      await media.signOutAll();
      expect(store.stored, isNull);
      expect(adapters.signedOut, ['token-1'], reason: 'the added one alone');
      expect(media.recordOf(own.id), own);
    });
  });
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

/// Keeps the media servers in memory, and reads them only once [opened] completes.
class _SlowStore extends MemoryMediaServerStore {
  _SlowStore(super.stored);

  final opened = Completer<void>();

  @override
  Future<StoredMediaServers?> read() async {
    await opened.future;
    return super.read();
  }
}
