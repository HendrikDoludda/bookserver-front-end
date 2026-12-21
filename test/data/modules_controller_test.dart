import 'package:bookserver/data/modules_api.dart';
import 'package:bookserver/data/modules_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  /// A server that signs in and out, and answers its modules with [answer].
  FakeServer modulesServer(Future<http.Response> Function() answer) =>
      FakeServer(
        (request) async => switch (request.url.path) {
          '/api/v1/auth/login' => jsonAnswer({'status': 'ok', ...tokensJson()}),
          '/api/v1/auth/logout' => http.Response('', 204),
          '/api/v1/modules' => answer(),
          _ => notFound(),
        },
      );

  http.Response modules({bool video = true}) => jsonAnswer([
    {'name': 'books', 'enabled': true},
    {'name': 'video', 'enabled': video},
  ]);

  /// A session signed in to [server], and a controller following it.
  Future<(SessionController, ModulesController)> following(
    FakeServer server,
  ) async {
    final session = SessionController(
      store: signedInStore(),
      client: server.client,
      platform: 'macos',
    );
    await session.load();
    final controller = ModulesController(session: session);
    addTearDown(controller.dispose);
    controller.load();
    return (session, controller);
  }

  int modulesRequests(FakeServer server) => server.requests
      .where((request) => request.url.path == '/api/v1/modules')
      .length;

  test('signed in, it asks once, with the session; a module off, or not in the server, is not on', () async {
    final server = modulesServer(() async => modules(video: false));

    final (_, controller) = await following(server);
    expect(controller.isOn('video'), isTrue, reason: 'on before the answer');
    await pumpEventQueue();

    expect(controller.isOn('books'), isTrue);
    expect(controller.isOn('video'), isFalse);
    expect(controller.isOn('music'), isFalse, reason: 'not compiled in');
    final request = server.requests.single;
    expect(request.url.path, '/api/v1/modules');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('a failed ask leaves every module on', () async {
    for (final failure in [
      () async => jsonAnswer({'error': 'internal_error'}, 500),
      // A server from before the modules.
      () async => notFound(),
    ]) {
      final (_, controller) = await following(modulesServer(failure));
      await pumpEventQueue();

      expect(controller.modules, isNull);
      expect(controller.isOn('video'), isTrue);
    }
  });

  test(
    'signing out makes every module on again; signing in again asks again',
    () async {
      final server = modulesServer(() async => modules(video: false));
      final (session, controller) = await following(server);
      await pumpEventQueue();
      expect(controller.isOn('video'), isFalse);

      await session.logOut();
      expect(controller.isOn('video'), isTrue);
      expect(controller.modules, isNull);

      await session.logIn('bob', 'correct horse battery');
      await pumpEventQueue();
      expect(controller.isOn('video'), isFalse);
      expect(modulesRequests(server), 2);
    },
  );

  test(
    "an admin's switch counts at once, and one before any answer is dropped",
    () async {
      var answered = false;
      final server = modulesServer(() async {
        answered = true;
        return modules();
      });
      final (_, controller) = await following(server);
      var told = 0;
      controller.addListener(() => told++);

      controller.changed(const ServerModule(name: 'video', enabled: false));
      expect(
        controller.isOn('video'),
        isTrue,
        reason: 'nothing known to change',
      );
      await pumpEventQueue();
      expect(answered, isTrue);
      told = 0;

      controller.changed(const ServerModule(name: 'video', enabled: false));

      expect(controller.isOn('video'), isFalse);
      expect(controller.isOn('books'), isTrue);
      expect(told, 1);
    },
  );
}
