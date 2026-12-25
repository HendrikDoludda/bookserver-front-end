import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/address_routes.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/data/auth_api.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:bookserver/data/session.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_routes.dart';
import '../support/fake_server.dart';
import '../support/memory_session_store.dart';

const _address = 'https://books.example.ts.net';
final _origin = Uri.parse(_address);
const _deviceId = '0b3c8f2e-6d0a-4c44-9f5e-2d8b8e1f7a10';

void main() {
  late DateTime now;
  late _BookServer server;
  late MemorySessionStore store;

  setUp(() {
    now = DateTime.utc(2026, 11, 14, 12);
    server = _BookServer(() => now);
    store = MemorySessionStore();
  });

  SessionController controller({
    bool allowHttp = true,
    bool checksApiVersion = true,
    http.Client? client,
    AddressRoutes? routes,
  }) => SessionController(
    store: store,
    client: client ?? server.client,
    routes: routes,
    clock: () => now,
    allowHttp: allowHttp,
    checksApiVersion: checksApiVersion,
    platform: 'macos',
  );

  /// Signed in as alice at 12:00, so the first session token runs out at 12:15.
  Future<SessionController> signedIn() async {
    final session = controller();
    await session.useServer(_address);
    await session.logIn('alice', 'correct horse battery');
    server.requests.clear();
    return session;
  }

  void setClockTo(Duration beforeTheFirstTokenRunsOut) => now = DateTime.utc(
    2026,
    11,
    14,
    12,
    15,
  ).subtract(beforeTheFirstTokenRunsOut);

  Future<List<Library>> libraries(SessionController session) =>
      session.authorized((api, token) => BrowseApi(api).libraries(token));

  group('load', () {
    test('without a stored connection asks for a server', () async {
      final session = controller();
      await session.load();
      expect(session.stage, isA<NeedsServer>());
    });

    test('with a server but no session asks to sign in', () async {
      store.connection = StoredConnection(server: _origin, deviceId: _deviceId);
      final session = controller();

      await session.load();

      expect(
        session.stage,
        isA<LoggedOut>()
            .having((s) => s.server, 'server', _origin)
            .having((s) => s.endedKey, 'endedKey', isNull),
      );
    });

    test('with a session is signed in', () async {
      store.connection = StoredConnection(
        server: _origin,
        deviceId: _deviceId,
        tokens: SessionTokens(
          sessionToken: 'session-1',
          sessionExpiresAt: now.add(const Duration(minutes: 15)),
          refreshToken: 'refresh-1',
          refreshExpiresAt: now.add(const Duration(days: 30)),
          deviceId: _deviceId,
        ),
      );
      final session = controller();

      await session.load();

      expect(
        session.stage,
        isA<LoggedIn>().having((s) => s.server, 'server', _origin),
      );
    });

    test('tells its listeners', () async {
      final session = controller();
      var told = 0;
      session.addListener(() => told++);

      await session.load();

      expect(told, 1);
    });

    group('checks the stored server as it would a typed one', () {
      final lan = Uri.parse('http://192.168.1.20:8080');

      test(
        'a release build drops a LAN http:// record and sends nothing there',
        () async {
          store.connection = StoredConnection(
            server: lan,
            deviceId: _deviceId,
            tokens: SessionTokens(
              sessionToken: 'session-1',
              sessionExpiresAt: now.add(const Duration(minutes: 15)),
              refreshToken: 'refresh-1',
              refreshExpiresAt: now.add(const Duration(days: 30)),
              deviceId: _deviceId,
            ),
          );
          final session = controller(allowHttp: false);

          await session.load();

          expect(session.stage, isA<NeedsServer>());
          expect(store.connection, isNull);
          await expectLater(
            libraries(session),
            throwsA(isA<SessionEndedException>()),
          );
          expect(server.requests, isEmpty);
        },
      );

      test('a debug build keeps an http:// record', () async {
        store.connection = StoredConnection(server: lan, deviceId: _deviceId);
        final session = controller(allowHttp: true);

        await session.load();

        expect(
          session.stage,
          isA<LoggedOut>().having((s) => s.server, 'server', lan),
        );
        expect(store.connection?.server, lan);
      });

      for (final address in [
        _address,
        'https://192.168.1.20:8443',
        'https://[::1]:8443',
        'http://localhost:8080',
      ]) {
        test('a release build keeps $address', () async {
          final origin = Uri.parse(address);
          store.connection = StoredConnection(
            server: origin,
            deviceId: _deviceId,
          );
          final session = controller(allowHttp: false);

          await session.load();

          expect(
            session.stage,
            isA<LoggedOut>().having((s) => s.server, 'server', origin),
          );
          expect(store.connection?.server, origin);
        });
      }

      test('drops a record whose server is more than an origin', () async {
        store.connection = StoredConnection(
          server: Uri.parse('$_address/library'),
          deviceId: _deviceId,
        );
        final session = controller();

        await session.load();

        expect(session.stage, isA<NeedsServer>());
        expect(store.connection, isNull);
      });
    });
  });

  group('useServer', () {
    test('keeps the address of a book server and asks to sign in', () async {
      final session = controller();

      await session.useServer(' books.example.ts.net ');

      expect(
        session.stage,
        isA<LoggedOut>().having((s) => s.server, 'server', _origin),
      );
      expect(store.connection?.server, _origin);
      expect(store.connection?.deviceId, isNull);
      expect(
        server.requests.single.url.toString(),
        'https://books.example.ts.net/api/v1/server',
      );
    });

    test("replaces the old server's record, its device id included", () async {
      store.connection = StoredConnection(
        server: Uri.parse('https://old.example.ts.net'),
        deviceId: 'old-device',
      );
      final session = controller();
      await session.load();

      await session.useServer(_address);

      expect(store.connection?.server, _origin);
      expect(store.connection?.deviceId, isNull);
    });

    test('refuses an invalid address without asking the network', () async {
      final session = controller();

      await expectLater(
        session.useServer('not a server'),
        throwsA(_addressProblem(AddressProblem.invalid)),
      );

      expect(server.requests, isEmpty);
      expect(store.connection, isNull);
      expect(session.stage, isA<NeedsServer>());
    });

    test('refuses http:// to another device in a release build', () async {
      await expectLater(
        controller(allowHttp: false).useServer('http://192.168.1.20:8080'),
        throwsA(_addressProblem(AddressProblem.insecure)),
      );
      expect(server.requests, isEmpty);
    });

    test('takes http:// to this device in a release build', () async {
      final session = controller(allowHttp: false);

      await session.useServer('http://localhost:8080');

      final local = Uri.parse('http://localhost:8080');
      expect(
        session.stage,
        isA<LoggedOut>().having((s) => s.server, 'server', local),
      );
      expect(store.connection?.server, local);
      expect(
        server.requests.single.url.toString(),
        'http://localhost:8080/api/v1/server',
      );
    });

    test('refuses an address where no book server answers', () async {
      final elsewhere = FakeServer(
        (_) async => http.Response('Not found', 404),
      );

      await expectLater(
        controller(client: elsewhere.client).useServer(_address),
        throwsA(_addressProblem(AddressProblem.notABookserver)),
      );

      expect(store.connection, isNull);
    });

    test('passes on that nothing answers', () async {
      server.offline = true;
      final session = controller();

      await expectLater(
        session.useServer(_address),
        throwsA(isA<ConnectionException>()),
      );

      expect(store.connection, isNull);
      expect(session.stage, isA<NeedsServer>());
    });

    group('refuses a server whose API versions this app was not built for', () {
      Future<void> expectRefused(AddressProblem problem) async {
        final session = controller();

        await expectLater(
          session.useServer(_address),
          throwsA(_addressProblem(problem)),
        );

        expect(store.connection, isNull);
        expect(session.stage, isA<NeedsServer>());
      }

      test('a server too old for this app', () async {
        server.current = apiVersion - 1;
        server.oldest = apiVersion - 1;
        await expectRefused(AddressProblem.serverTooOld);
      });

      test('a server that no longer serves this app', () async {
        server.current = apiVersion + 2;
        server.oldest = apiVersion + 1;
        await expectRefused(AddressProblem.appTooOld);
      });

      test('a server from before the check', () async {
        server.beforeVersions = true;
        await expectRefused(AddressProblem.serverTooOld);
        expect(
          [for (final request in server.requests) request.url.path],
          ['/api/v1/server', '/health'],
        );
      });
    });

    test(
      'takes the oldest and the newest server that serve this app',
      () async {
        for (final (current, oldest) in [
          (apiVersion, apiVersion - 1),
          (apiVersion + 1, apiVersion),
        ]) {
          server.current = current;
          server.oldest = oldest;
          final session = controller();

          await session.useServer(_address);

          expect(session.stage, isA<LoggedOut>(), reason: '$current $oldest');
        }
      },
    );

    test('without the version check, takes any book server', () async {
      for (final (current, beforeVersions) in [
        (apiVersion - 1, false),
        (apiVersion, true),
      ]) {
        server.current = current;
        server.oldest = current;
        server.beforeVersions = beforeVersions;
        final session = controller(checksApiVersion: false);

        await session.useServer(_address);

        expect(session.stage, isA<LoggedOut>(), reason: '$current');
      }
    });

    test('without the version check, still refuses what is none', () async {
      final elsewhere = FakeServer(
        (_) async => http.Response('Not found', 404),
      );

      await expectLater(
        controller(
          client: elsewhere.client,
          checksApiVersion: false,
        ).useServer(_address),
        throwsA(_addressProblem(AddressProblem.notABookserver)),
      );
    });
  });

  group('checkServer', () {
    SessionTokens firstTokens() => SessionTokens(
      sessionToken: 'session-1',
      sessionExpiresAt: now.add(const Duration(minutes: 15)),
      refreshToken: 'refresh-1',
      refreshExpiresAt: now.add(const Duration(days: 30)),
      deviceId: _deviceId,
    );

    /// A controller loaded from a record of [_origin], signed in unless [signedIn] is false.
    Future<SessionController> loaded({
      bool signedIn = true,
      bool checksApiVersion = true,
      http.Client? client,
    }) async {
      store.connection = StoredConnection(
        server: _origin,
        deviceId: _deviceId,
        tokens: signedIn ? firstTokens() : null,
      );
      final session = controller(
        checksApiVersion: checksApiVersion,
        client: client,
      );
      await session.load();
      return session;
    }

    void serverTooOld() {
      server.current = apiVersion - 1;
      server.oldest = apiVersion - 1;
    }

    void serverFits() {
      server.current = apiVersion;
      server.oldest = apiVersion;
    }

    Matcher updateNeeded(AddressProblem problem) => isA<UpdateNeeded>()
        .having((s) => s.server, 'server', _origin)
        .having((s) => s.problem, 'problem', problem);

    test('a server that serves this app changes nothing', () async {
      final session = await loaded();
      var told = 0;
      session.addListener(() => told++);

      await session.checkServer();

      expect(session.stage, isA<LoggedIn>());
      expect(told, 0);
      final request = server.requests.single;
      expect(request.url.path, '/api/v1/server');
      expect(request.headers.containsKey('authorization'), isFalse);
    });

    test('a server too old needs an update in place of the signed-in app, keeping the session', () async {
      serverTooOld();
      final session = await loaded();
      var told = 0;
      session.addListener(() => told++);

      await session.checkServer();

      expect(session.stage, updateNeeded(AddressProblem.serverTooOld));
      expect(told, 1);
      expect(store.connection?.server, _origin);
      expect(store.connection?.deviceId, _deviceId);
      expect(store.connection?.tokens?.refreshToken, 'refresh-1');
    });

    test('an app too old needs an update in place of the login', () async {
      server.current = apiVersion + 1;
      server.oldest = apiVersion + 1;
      final session = await loaded(signedIn: false);

      await session.checkServer();

      expect(session.stage, updateNeeded(AddressProblem.appTooOld));
      expect(store.connection?.server, _origin);
      expect(store.connection?.tokens, isNull);
    });

    test('a server from before the check is too old', () async {
      server.beforeVersions = true;
      final session = await loaded();

      await session.checkServer();

      expect(session.stage, updateNeeded(AddressProblem.serverTooOld));
    });

    test('once the server fits again, the stage the record says', () async {
      serverTooOld();
      final signedIn = await loaded();
      await signedIn.checkServer();
      expect(signedIn.stage, isA<UpdateNeeded>());

      serverFits();
      await signedIn.checkServer();

      expect(
        signedIn.stage,
        isA<LoggedIn>().having((s) => s.server, 'server', _origin),
      );
      expect(store.connection?.tokens?.refreshToken, 'refresh-1');

      serverTooOld();
      final signedOut = await loaded(signedIn: false);
      await signedOut.checkServer();
      serverFits();
      await signedOut.checkServer();

      expect(
        signedOut.stage,
        isA<LoggedOut>()
            .having((s) => s.server, 'server', _origin)
            .having((s) => s.endedKey, 'endedKey', isNull),
      );
    });

    test('a server out of reach changes nothing', () async {
      server.offline = true;
      final session = await loaded();

      await session.checkServer();

      expect(session.stage, isA<LoggedIn>());

      server.offline = false;
      serverTooOld();
      await session.checkServer();
      server.offline = true;
      await session.checkServer();

      expect(session.stage, updateNeeded(AddressProblem.serverTooOld));
    });

    test('anything else answering there changes nothing', () async {
      final elsewhere = FakeServer(
        (_) async => http.Response('Not found', 404),
      );
      final session = await loaded(client: elsewhere.client);

      await session.checkServer();

      expect(session.stage, isA<LoggedIn>());
    });

    test('asks nothing without a server', () async {
      final session = controller();
      await session.load();

      await session.checkServer();

      expect(session.stage, isA<NeedsServer>());
      expect(server.requests, isEmpty);
    });

    test('asks nothing without the version check', () async {
      serverTooOld();
      final session = await loaded(checksApiVersion: false);

      await session.checkServer();

      expect(session.stage, isA<LoggedIn>());
      expect(server.requests, isEmpty);
    });

    test('drops the answer for a server no longer kept', () async {
      serverTooOld();
      final session = await loaded();
      server.serverInfoArrives = Completer();

      final checking = session.checkServer();
      await pumpEventQueue();
      await session.forgetServer();
      server.serverInfoArrives!.complete();
      await checking;

      expect(session.stage, isA<NeedsServer>());
    });

    test(
      'a sign-in while the check is on its way still needs the update',
      () async {
        serverTooOld();
        final session = await loaded(signedIn: false);
        server.serverInfoArrives = Completer();

        final checking = session.checkServer();
        await pumpEventQueue();
        await session.logIn('alice', 'correct horse battery');
        expect(session.stage, isA<LoggedIn>());
        server.serverInfoArrives!.complete();
        await checking;

        expect(session.stage, updateNeeded(AddressProblem.serverTooOld));
      },
    );
  });

  group('logIn', () {
    test('keeps the tokens and the device id, and is signed in', () async {
      final session = controller();
      await session.useServer(_address);

      final result = await session.logIn('alice', 'correct horse battery');

      expect(result, isA<LoginOk>());
      expect(
        session.stage,
        isA<LoggedIn>().having((s) => s.server, 'server', _origin),
      );
      expect(store.connection?.tokens?.sessionToken, 'session-1');
      expect(store.connection?.deviceId, _deviceId);
      expect(jsonDecode(server.requests.last.body), {
        'username_or_email': 'alice',
        'password': 'correct horse battery',
        'device_name': 'macOS',
        'platform': 'macos',
      });
    });

    test('a browser is the platform web, its device named Web', () async {
      final session = SessionController(
        store: store,
        client: server.client,
        clock: () => now,
        platform: 'web',
      );
      await session.useServer(_address);

      await session.logIn('alice', 'correct horse battery');

      final body = jsonDecode(server.requests.last.body);
      expect(body['device_name'], 'Web');
      expect(body['platform'], 'web');
    });

    test("sends the device's own name, trimmed, at login", () async {
      final session = SessionController(
        store: store,
        client: server.client,
        clock: () => now,
        platform: 'macos',
        readDeviceName: () async => "  Alice's MacBook Pro ",
      );
      await session.useServer(_address);

      await session.logIn('alice', 'correct horse battery');

      final body = jsonDecode(server.requests.last.body);
      expect(body['device_name'], "Alice's MacBook Pro");
      expect(body['platform'], 'macos');
    });

    test('keeps the system\'s name for no name, a blank one, or one that fails to read', () async {
      for (final read in <Future<String?> Function()>[
        () async => null,
        () async => '   ',
        () async => throw const FileSystemException('no device info'),
      ]) {
        final session = SessionController(
          store: MemorySessionStore(),
          client: server.client,
          clock: () => now,
          platform: 'macos',
          readDeviceName: read,
        );
        await session.useServer(_address);

        await session.logIn('alice', 'correct horse battery');

        expect(jsonDecode(server.requests.last.body)['device_name'], 'macOS');
      }
    });

    test('sends back the device id at the next login', () async {
      final session = await signedIn();
      await session.logOut();

      await session.logIn('alice', 'correct horse battery');

      final login = server.requests.lastWhere(
        (request) => request.url.path == '/api/v1/auth/login',
      );
      expect(jsonDecode(login.body)['device_id'], _deviceId);
    });

    test('keeps nothing when the account needs a second factor', () async {
      server.loginAnswer = jsonAnswer({
        'status': 'totp_required',
        'challenge_token': 'challenge-1',
        'challenge_expires_at': 1700000000,
      });
      final session = controller();
      await session.useServer(_address);

      final result = await session.logIn('alice', 'correct horse battery');

      expect(result, isA<LoginTotpRequired>());
      expect(store.connection?.tokens, isNull);
      expect(session.stage, isA<LoggedOut>());
    });

    test('keeps nothing when the server refuses', () async {
      server.loginAnswer = jsonAnswer({'error': 'incorrect_credentials'}, 401);
      final session = controller();
      await session.useServer(_address);

      await expectLater(
        session.logIn('alice', 'wrong password'),
        throwsA(isA<ApiException>()),
      );

      expect(store.connection?.tokens, isNull);
      expect(session.stage, isA<LoggedOut>());
    });
  });

  group('logInWithCode', () {
    final challenge = LoginTotpRequired(
      challengeToken: 'challenge-1',
      challengeExpiresAt: DateTime.utc(2026, 11, 14, 12, 5),
    );

    Future<SessionController> atTheCodeStep() async {
      final session = controller();
      await session.useServer(_address);
      return session;
    }

    test('keeps the session an authenticator code opens', () async {
      final session = await atTheCodeStep();

      await session.logInWithCode(challenge, '123456');

      expect(server.bearersOf('/api/v1/auth/login/totp'), ['challenge-1']);
      expect(store.connection?.tokens?.sessionToken, 'session-1');
      expect(session.stage, isA<LoggedIn>());
    });

    test('a recovery code goes to its own route', () async {
      final session = await atTheCodeStep();

      await session.logInWithCode(
        challenge,
        'ABCD-EFGH-JKMN-PQRS',
        recoveryCode: true,
      );

      expect(server.countOf('/api/v1/auth/login/recovery_code'), 1);
      expect(server.countOf('/api/v1/auth/login/totp'), 0);
      expect(session.stage, isA<LoggedIn>());
    });

    test('keeps nothing when the server refuses the code', () async {
      final session = await atTheCodeStep();

      await expectLater(
        session.logInWithCode(challenge, '000000'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.key,
            'key',
            'invalid_or_expired_code',
          ),
        ),
      );

      expect(store.connection?.tokens, isNull);
      expect(session.stage, isA<LoggedOut>());
    });
  });

  group('logOut', () {
    test('passes a notice on to the login screen', () async {
      final session = await signedIn();

      await session.logOut(noticeKey: 'two_factor.off_done');

      expect(
        session.stage,
        isA<LoggedOut>()
            .having((s) => s.noticeKey, 'noticeKey', 'two_factor.off_done')
            .having((s) => s.endedKey, 'endedKey', isNull),
      );
    });

    test(
      'signs out here and tells the server with the refresh token',
      () async {
        final session = await signedIn();

        await session.logOut();

        expect(
          session.stage,
          isA<LoggedOut>().having((s) => s.endedKey, 'endedKey', isNull),
        );
        expect(store.connection?.tokens, isNull);
        expect(store.connection?.server, _origin);
        expect(store.connection?.deviceId, _deviceId);
        expect(server.bearersOf('/api/v1/auth/logout'), ['refresh-1']);
        expect(server.liveSession, isNull);
      },
    );

    test("still signs out here when the server can't be reached", () async {
      final session = await signedIn();
      server.offline = true;

      await session.logOut();

      expect(session.stage, isA<LoggedOut>());
      expect(store.connection?.tokens, isNull);
    });
  });

  group('a local address', () {
    final local = Uri.parse('https://192.168.1.20:8080');
    final elsewhere = Uri.parse('https://books.example.org');
    late FakeRoutes routes;
    setUp(() => routes = FakeRoutes());

    Future<SessionController> signedInWithLocal() async {
      final session = controller(routes: routes);
      await session.useServer(_address, typedLocal: '$local');
      await session.logIn('alice', 'correct horse battery');
      server.requests.clear();
      routes
        ..asked.clear()
        ..used.clear();
      return session;
    }

    Matcher localProblem(AddressProblem problem) => isA<AddressException>()
        .having((e) => e.problem, 'problem', problem)
        .having((e) => e.local, 'local', isTrue);

    test('kept is told to the routes at load', () async {
      store.connection = StoredConnection(server: _origin, local: local);

      final session = controller(routes: routes);
      await session.load();

      expect(routes.used, [(_origin, local)]);
      expect(session.localAddress, local);
    });

    test('is kept beside the server, which is checked by way of it', () async {
      final session = controller(routes: routes);
      int? checksWhenRouted;
      routes.onUse = (_, _) =>
          checksWhenRouted ??= server.countOf('/api/v1/server');

      await session.useServer(_address, typedLocal: ' 192.168.1.20:8080 ');

      expect(routes.asked, [(_origin, local)]);
      expect(checksWhenRouted, 0);
      expect(server.countOf('/api/v1/server'), 1);
      expect(store.connection?.server, _origin);
      expect(store.connection?.local, local);
      expect(routes.used.last, (_origin, local));
      expect(session.stage, isA<LoggedOut>());
    });

    test(
      'where another server answers is refused, and nothing is kept',
      () async {
        routes.answer = LocalAnswer.otherServer;

        await expectLater(
          controller(routes: routes).useServer(_address, typedLocal: '$local'),
          throwsA(localProblem(AddressProblem.localNotTheServer)),
        );

        expect(store.connection, isNull);
        expect(routes.used, isEmpty);
        expect(server.requests, isEmpty);
      },
    );

    test('that does not answer now is kept all the same', () async {
      routes.answer = LocalAnswer.noAnswer;

      await controller(routes: routes)
          .useServer(_address, typedLocal: '$local');

      expect(store.connection?.local, local);
    });

    test('is let go of when nothing answers at either address', () async {
      server.offline = true;

      await expectLater(
        controller(routes: routes).useServer(_address, typedLocal: '$local'),
        throwsA(isA<ConnectionException>()),
      );

      expect(routes.used, [(_origin, local), (null, null)]);
      expect(store.connection, isNull);
    });

    test('is let go of when the server is refused', () async {
      server
        ..current = apiVersion - 1
        ..oldest = apiVersion - 1;

      await expectLater(
        controller(routes: routes).useServer(_address, typedLocal: '$local'),
        throwsA(isA<AddressException>()),
      );

      expect(routes.used.last, (null, null));
      expect(store.connection, isNull);
    });

    test('alone is the server, and asks the routes nothing', () async {
      await controller(routes: routes).useServer('', typedLocal: '$local');

      expect(store.connection?.server, local);
      expect(store.connection?.local, isNull);
      expect(routes.asked, isEmpty);
    });

    test('changes while signed in, checked first; blank removes it', () async {
      final session = await signedInWithLocal();
      final moved = Uri.parse('https://192.168.1.30:8443');

      await session.setLocalAddress('192.168.1.30:8443');

      expect(routes.asked, [(_origin, moved)]);
      expect(store.connection?.local, moved);
      expect(routes.used.last, (_origin, moved));
      expect(store.connection?.tokens, isNotNull);
      expect(session.stage, isA<LoggedIn>());

      await session.setLocalAddress('  ');

      expect(store.connection?.local, isNull);
      expect(routes.used.last, (_origin, null));
      expect(session.stage, isA<LoggedIn>());
    });

    test(
      'a change where another server answers keeps the one before',
      () async {
        final session = await signedInWithLocal();
        routes.answer = LocalAnswer.otherServer;

        await expectLater(
          session.setLocalAddress('192.168.1.30:8443'),
          throwsA(localProblem(AddressProblem.localNotTheServer)),
        );

        expect(store.connection?.local, local);
        expect(routes.used, isEmpty);
      },
    );

    test('a change to http:// is refused', () async {
      final session = await signedInWithLocal();

      await expectLater(
        session.setLocalAddress('http://192.168.1.30:8080'),
        throwsA(localProblem(AddressProblem.insecure)),
      );
      expect(store.connection?.local, local);
    });

    test('rules out an http:// public address beside it', () async {
      final session = await signedInWithLocal();

      expect(
        () => session.publicAddressFrom('http://books.example.org'),
        throwsA(localProblem(AddressProblem.localNeedsHttps)),
      );
      expect(session.publicAddressFrom('books.example.org'), elsewhere);
    });

    test('stays when the public address changes, which ends the session there first', () async {
      final session = await signedInWithLocal();
      int? signOutsWhenMoved;
      routes.onUse = (public, _) {
        if (public == elsewhere) {
          signOutsWhenMoved = server.countOf('/api/v1/auth/logout');
        }
      };

      await session.changePublicAddress('books.example.org');

      expect(signOutsWhenMoved, 1);
      final signOut = server.requests.singleWhere(
        (request) => request.url.path == '/api/v1/auth/logout',
      );
      expect(signOut.url.origin, _address);
      expect(server.liveSession, isNull);
      expect(
        session.stage,
        isA<LoggedOut>()
            .having((s) => s.server, 'server', elsewhere)
            .having(
              (s) => s.noticeKey,
              'noticeKey',
              'settings.address_changed',
            ),
      );
      expect(store.connection?.server, elsewhere);
      expect(store.connection?.local, local);
      expect(store.connection?.tokens, isNull);
      expect(store.connection?.deviceId, isNull);
      expect(routes.used.last, (elsewhere, local));
    });

    test('a public address it cannot use changes nothing', () async {
      final session = await signedInWithLocal();

      await expectLater(
        session.changePublicAddress('not an address'),
        throwsA(isA<AddressException>()),
      );

      expect(session.stage, isA<LoggedIn>());
      expect(server.requests, isEmpty);
      expect(store.connection?.server, _origin);
    });

    test('is forgotten with the server', () async {
      final session = await signedInWithLocal();

      await session.forgetServer();

      expect(routes.used.last, (null, null));
      expect(session.localAddress, isNull);
    });

    test('in use, and its changes, come from the routes', () async {
      final session = controller(routes: routes);
      var heard = 0;
      session.routeChanges.addListener(() => heard++);
      expect(session.usesLocal, isFalse);

      routes.usesLocal = true;

      expect(session.usesLocal, isTrue);
      expect(heard, 1);
    });

    test('is tried again when asked', () {
      controller(routes: routes).tryLocalAgain();

      expect(routes.triedAgain, 1);
    });

    test('without routes is kept, and never in use', () async {
      final session = controller();

      await session.useServer(_address, typedLocal: '$local');
      session.tryLocalAgain();

      expect(store.connection?.local, local);
      expect(session.usesLocal, isFalse);
    });
  });

  test('forgetServer deletes the record and asks for a server', () async {
    final session = controller();
    await session.useServer(_address);

    await session.forgetServer();

    expect(store.connection, isNull);
    expect(session.stage, isA<NeedsServer>());
  });

  test(
    'forgetServer while signed in signs out first, and tells the server',
    () async {
      final session = await signedIn();
      final stages = <Type>[];
      session.addListener(() => stages.add(session.stage.runtimeType));

      await session.forgetServer();
      await pumpEventQueue();

      expect(stages, [LoggedOut, NeedsServer]);
      expect(store.connection, isNull);
      expect(server.bearersOf('/api/v1/auth/logout'), ['refresh-1']);
    },
  );

  group('authorized', () {
    test(
      'calls with the session token while more than a minute is left',
      () async {
        final session = await signedIn();
        setClockTo(const Duration(seconds: 61));

        await libraries(session);

        expect(server.countOf('/api/v1/auth/refresh'), 0);
        expect(server.bearersOf('/api/v1/libraries'), ['session-1']);
      },
    );

    test('refreshes first when less than a minute is left', () async {
      final session = await signedIn();
      setClockTo(const Duration(seconds: 59));

      await libraries(session);

      expect(server.bearersOf('/api/v1/auth/refresh'), ['refresh-1']);
      expect(server.bearersOf('/api/v1/libraries'), ['session-2']);
      expect(store.connection?.tokens?.sessionToken, 'session-2');
    });

    test('refreshes once after a 401 and calls again', () async {
      final session = await signedIn();
      server.liveSession = 'forgotten';

      await libraries(session);

      expect(server.countOf('/api/v1/auth/refresh'), 1);
      expect(server.bearersOf('/api/v1/libraries'), ['session-1', 'session-2']);
    });

    test('passes any other refusal on without refreshing', () async {
      final session = await signedIn();

      await expectLater(
        session.authorized<void>(
          (api, token) async => throw const ApiException(403, 'forbidden'),
        ),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
      );

      expect(server.countOf('/api/v1/auth/refresh'), 0);
      expect(session.stage, isA<LoggedIn>());
    });

    test('a refusal because of the role tells refusals, and still reaches the caller', () async {
      final session = await signedIn();
      var told = 0;
      session.refusals.addListener(() => told++);

      await expectLater(
        session.authorized<void>(
          (api, token) async => throw const ApiException(403, 'forbidden'),
        ),
        throwsA(isA<ApiException>().having((e) => e.key, 'key', 'forbidden')),
      );

      expect(told, 1);
    });

    test('a refusal of the call repeated after a 401 tells refusals', () async {
      final session = await signedIn();
      var told = 0;
      session.refusals.addListener(() => told++);
      var calls = 0;

      await expectLater(
        session.authorized<void>(
          (api, token) async => throw ++calls == 1
              ? const ApiException(401, 'unauthorized')
              : const ApiException(403, 'forbidden'),
        ),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
      );

      expect(server.countOf('/api/v1/auth/refresh'), 1);
      expect(told, 1);
    });

    test('no other answer tells refusals', () async {
      final session = await signedIn();
      var told = 0;
      session.refusals.addListener(() => told++);

      for (final refusal in const [
        ApiException(403, 'email_not_verified'),
        ApiException(404, 'forbidden'),
        ApiException(409, 'last_admin'),
      ]) {
        await expectLater(
          session.authorized<void>((api, token) async => throw refusal),
          throwsA(refusal),
        );
      }
      await libraries(session);

      expect(told, 0);
    });

    test('a second 401 ends the session', () async {
      final session = await signedIn();
      server.refuseSessionTokens = true;

      await expectLater(
        libraries(session),
        throwsA(isA<SessionEndedException>()),
      );

      expect(
        session.stage,
        isA<LoggedOut>().having(
          (s) => s.endedKey,
          'endedKey',
          'errors.unauthorized',
        ),
      );
      expect(store.connection?.tokens, isNull);
      expect(store.connection?.deviceId, _deviceId);
      expect(server.countOf('/api/v1/auth/refresh'), 1);
    });

    test('a refused refresh ends the session', () async {
      final session = await signedIn();
      server.liveRefresh = 'revoked';
      setClockTo(const Duration(seconds: 30));

      await expectLater(
        libraries(session),
        throwsA(isA<SessionEndedException>()),
      );

      expect(
        session.stage,
        isA<LoggedOut>().having(
          (s) => s.endedKey,
          'endedKey',
          'errors.unauthorized',
        ),
      );
      expect(store.connection?.tokens, isNull);
      expect(server.countOf('/api/v1/libraries'), 0);
    });

    test("a refresh that can't reach the server keeps the session", () async {
      final session = await signedIn();
      server.offline = true;
      setClockTo(const Duration(seconds: 30));

      await expectLater(
        libraries(session),
        throwsA(isA<ConnectionException>()),
      );

      expect(session.stage, isA<LoggedIn>());
      expect(store.connection?.tokens?.sessionToken, 'session-1');
    });

    test('parallel calls share one refresh', () async {
      final session = await signedIn();
      setClockTo(const Duration(seconds: 30));

      await Future.wait([
        libraries(session),
        libraries(session),
        libraries(session),
      ]);

      expect(server.countOf('/api/v1/auth/refresh'), 1);
      expect(server.bearersOf('/api/v1/libraries'), [
        'session-2',
        'session-2',
        'session-2',
      ]);
    });

    test('a 401 on a token another call already replaced retries without a second refresh', () async {
      final session = await signedIn();
      server.liveSession = 'forgotten';
      final secondCallMayHearBack = Completer<void>();
      var librariesRequests = 0;
      server.beforeLibraries = () async {
        librariesRequests++;
        if (librariesRequests == 2) {
          await secondCallMayHearBack.future;
        }
      };

      final first = libraries(session);
      final second = libraries(session);
      await first;
      secondCallMayHearBack.complete();
      await second;

      expect(server.countOf('/api/v1/auth/refresh'), 1);
      expect(server.bearersOf('/api/v1/libraries'), [
        'session-1',
        'session-1',
        'session-2',
        'session-2',
      ]);
    });

    test('a refresh answered after sign-out keeps nothing and ends the renewed session', () async {
      final session = await signedIn();
      server.refreshAnswers = Completer<void>();
      setClockTo(const Duration(seconds: 30));

      final call = libraries(session);
      await server.refreshRotated.future;
      await session.logOut();
      server.refreshAnswers!.complete();

      await expectLater(call, throwsA(isA<SessionEndedException>()));
      expect(
        session.stage,
        isA<LoggedOut>().having((s) => s.endedKey, 'endedKey', isNull),
      );
      expect(store.connection?.tokens, isNull);
      expect(server.bearersOf('/api/v1/auth/logout'), [
        'refresh-1',
        'refresh-2',
      ]);
      expect(server.liveSession, isNull);
    });

    test(
      'a refresh refused after sign-out does not say the session ended',
      () async {
        final session = await signedIn();
        server.refreshArrives = Completer<void>();
        setClockTo(const Duration(seconds: 30));

        final call = libraries(session);
        await server.refreshReceived.future;
        await session.logOut();
        server.refreshArrives!.complete();

        await expectLater(call, throwsA(isA<SessionEndedException>()));
        expect(
          session.stage,
          isA<LoggedOut>().having((s) => s.endedKey, 'endedKey', isNull),
        );
      },
    );

    test('without a session nothing is sent', () async {
      final session = controller();
      await session.useServer(_address);
      server.requests.clear();

      await expectLater(
        libraries(session),
        throwsA(isA<SessionEndedException>()),
      );

      expect(server.requests, isEmpty);
    });
  });

  group('signUp', () {
    Future<SignUpResult> signUpAlice(SessionController session) =>
        session.signUp(
          email: 'alice@example.com',
          username: 'alice',
          password: 'correct horse battery',
          passwordRepeat: 'correct horse battery',
          setupCode: 'ABCD2345',
          locale: 'de',
        );

    test('keeps the session of an account ready at once', () async {
      final session = controller();
      await session.useServer(_address);

      final result = await signUpAlice(session);

      expect(result, isA<SignedUp>());
      expect(store.connection?.tokens?.sessionToken, 'session-1');
      expect(session.stage, isA<LoggedIn>());
      final body = jsonDecode(
        server.requests
            .lastWhere((r) => r.url.path == '/api/v1/auth/register')
            .body,
      );
      expect(body['device_name'], 'macOS');
      expect(body['platform'], 'macos');
      expect(body['setup_code'], 'ABCD2345');
      expect(body['locale'], 'de');
    });

    test('keeps nothing for an account that waits for its code', () async {
      server.signUpAnswer = jsonAnswer({'verification_required': true}, 202);
      final session = controller();
      await session.useServer(_address);

      final result = await signUpAlice(session);

      expect(result, isA<VerificationRequired>());
      expect(store.connection?.tokens, isNull);
      expect(session.stage, isA<LoggedOut>());
    });
  });

  test('verifyEmail keeps the session the code opens', () async {
    final session = controller();
    await session.useServer(_address);

    final result = await session.verifyEmail(
      'alice@example.com',
      'correct horse battery',
      'ABCD2345',
    );

    expect(result, isA<LoginOk>());
    expect(store.connection?.tokens?.sessionToken, 'session-1');
    expect(session.stage, isA<LoggedIn>());
    final body = jsonDecode(
      server.requests
          .lastWhere((r) => r.url.path == '/api/v1/auth/verify_email')
          .body,
    );
    expect(body['code'], 'ABCD2345');
    expect(body['platform'], 'macos');
  });

  test("resendVerificationCode asks the session's server", () async {
    final session = controller();
    await session.useServer(_address);

    await session.resendVerificationCode('alice');

    expect(server.countOf('/api/v1/auth/verify_email/resend'), 1);
    expect(session.stage, isA<LoggedOut>());
  });

  test('a password reset asks the server and signs nobody in', () async {
    final session = controller();
    await session.useServer(_address);

    await session.requestPasswordReset('alice@example.com');
    await session.resetPassword(
      email: 'alice@example.com',
      code: 'ABCD2345',
      newPassword: 'a new password 123',
      newPasswordRepeat: 'a new password 123',
    );

    expect(server.countOf('/api/v1/auth/password_reset'), 1);
    expect(server.countOf('/api/v1/auth/password_reset/confirm'), 1);
    expect(store.connection?.tokens, isNull);
    expect(session.stage, isA<LoggedOut>());
  });
}

Matcher _addressProblem(AddressProblem problem) =>
    isA<AddressException>().having((e) => e.problem, 'problem', problem);

/// A book server with the real one's session rules: every login and refresh issues the next
/// pair of tokens, and only the newest pair works. Its switches and gates set up the
/// situations a test needs.
class _BookServer {
  _BookServer(this._clock);

  final DateTime Function() _clock;
  final requests = <http.Request>[];
  late final http.Client client = MockClient(_answer);

  String? liveSession;
  String? liveRefresh;
  var _issued = 0;

  bool offline = false;
  bool refuseSessionTokens = false;

  /// The API versions `GET /api/v1/server` answers, unless [beforeVersions]: then it answers 404,
  /// as a server from before that route does.
  int current = apiVersion;
  int oldest = apiVersion;
  bool beforeVersions = false;

  /// Holds the answer to `GET /api/v1/server`.
  Completer<void>? serverInfoArrives;
  http.Response? loginAnswer;
  http.Response? signUpAnswer;
  Future<void> Function()? beforeLibraries;

  /// Holds a refresh before the server looks at it.
  Completer<void>? refreshArrives;

  /// Holds a refresh's answer after the server has already issued the new tokens.
  Completer<void>? refreshAnswers;
  final refreshReceived = Completer<void>();
  final refreshRotated = Completer<void>();

  int countOf(String path) => bearersOf(path).length;

  List<String?> bearersOf(String path) => [
    for (final request in requests)
      if (request.url.path == path) _bearer(request),
  ];

  Future<http.Response> _answer(http.Request request) async {
    requests.add(request);
    if (offline) {
      throw const SocketException('Network is unreachable');
    }
    switch (request.url.path) {
      case '/api/v1/server':
        await serverInfoArrives?.future;
        return beforeVersions
            ? jsonAnswer({'error': 'not_found'}, 404)
            : serverInfoAnswer(current: current, oldest: oldest);
      case '/health':
        return http.Response('pong', 200);
      case '/api/v1/auth/login':
        return loginAnswer ?? jsonAnswer({'status': 'ok', ..._issue()});
      case '/api/v1/auth/register':
        return signUpAnswer ?? jsonAnswer({'status': 'ok', ..._issue()});
      case '/api/v1/auth/verify_email':
        return jsonAnswer({'status': 'ok', ..._issue()});
      case '/api/v1/auth/verify_email/resend' || '/api/v1/auth/password_reset':
        return http.Response('', 202);
      case '/api/v1/auth/password_reset/confirm':
        return http.Response('', 200);
      case '/api/v1/auth/login/totp' || '/api/v1/auth/login/recovery_code':
        if (_bearer(request) != 'challenge-1') {
          return jsonAnswer({'error': 'unauthorized'}, 401);
        }
        final code = jsonDecode(request.body)['code'];
        if (code != '123456' && code != 'ABCD-EFGH-JKMN-PQRS') {
          return jsonAnswer({'error': 'invalid_or_expired_code'}, 400);
        }
        return jsonAnswer({'status': 'ok', ..._issue()});
      case '/api/v1/auth/refresh':
        if (!refreshReceived.isCompleted) {
          refreshReceived.complete();
        }
        await refreshArrives?.future;
        if (_bearer(request) != liveRefresh) {
          return jsonAnswer({'error': 'unauthorized'}, 401);
        }
        final tokens = _issue();
        if (!refreshRotated.isCompleted) {
          refreshRotated.complete();
        }
        await refreshAnswers?.future;
        return jsonAnswer(tokens);
      case '/api/v1/auth/logout':
        final token = _bearer(request);
        if (token == liveSession || token == liveRefresh) {
          liveSession = null;
          liveRefresh = null;
        }
        return http.Response('', 204);
      case '/api/v1/libraries':
        await beforeLibraries?.call();
        if (refuseSessionTokens || _bearer(request) != liveSession) {
          return jsonAnswer({'error': 'unauthorized'}, 401);
        }
        return jsonAnswer([]);
      default:
        return jsonAnswer({'error': 'not_found'}, 404);
    }
  }

  Map<String, Object?> _issue() {
    _issued++;
    liveSession = 'session-$_issued';
    liveRefresh = 'refresh-$_issued';
    final issuedAt = _clock();
    return {
      'session_token': liveSession,
      'session_expires_at': _seconds(issuedAt.add(const Duration(minutes: 15))),
      'refresh_token': liveRefresh,
      'refresh_expires_at': _seconds(issuedAt.add(const Duration(days: 30))),
      'device_id': _deviceId,
    };
  }
}

String? _bearer(http.Request request) =>
    request.headers['authorization']?.replaceFirst('Bearer ', '');

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
