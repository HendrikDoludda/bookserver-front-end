import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/address_routes.dart';
import 'package:bookserver/data/local_routes.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/tls.dart';

/// An HTTPS server on this device, answering every request with its [name].
class _Server {
  _Server._(this.name, this._server) {
    _server.listen((request) {
      paths.add(request.uri.path);
      request.response
        ..write(name)
        ..close();
    });
  }

  static Future<_Server> start(
    String name,
    SecurityContext certificate, {
    int port = 0,
  }) async => _Server._(
    name,
    await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      port,
      certificate,
    ),
  );

  final String name;
  final HttpServer _server;
  final paths = <String>[];

  int get port => _server.port;

  Future<void> close() => _server.close(force: true);
}

/// A port nothing listens on: connections to it are refused.
Future<int> _closedPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// Something that takes connections and never says a word, as a device that hangs would.
class _Silent {
  _Silent._(this._socket) {
    _socket.listen(_taken.add);
  }

  static Future<_Silent> start() async =>
      _Silent._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

  final ServerSocket _socket;
  final _taken = <Socket>[];

  int get port => _socket.port;

  Future<void> close() async {
    for (final socket in _taken) {
      socket.destroy();
    }
    await _socket.close();
  }
}

Uri _publicAt(int port) => Uri.parse('https://localhost:$port');
Uri _localAt(int port) => Uri.parse('https://127.0.0.1:$port');

void main() {
  late TestCertificates certificates;
  setUpAll(() async => certificates = await TestCertificates.make());
  tearDownAll(() => certificates.delete());

  final cleanUp = <Future<void> Function()>[];
  tearDown(() async {
    for (final step in cleanUp.reversed) {
      await step();
    }
    cleanUp.clear();
  });

  Future<_Silent> silent() async {
    final started = await _Silent.start();
    cleanUp.add(started.close);
    return started;
  }

  Future<_Server> server(
    String name,
    SecurityContext certificate, {
    int port = 0,
  }) async {
    final started = await _Server.start(name, certificate, port: port);
    cleanUp.add(started.close);
    return started;
  }

  LocalRoutes routes({Duration timeout = const Duration(seconds: 2)}) {
    final made = LocalRoutes(
      context: certificates.trusting(),
      timeout: timeout,
    );
    cleanUp.add(() async => made.client.close());
    return made;
  }

  /// Waits for [routes]' next change: the answer of the try a [LocalRoutes.use] just started.
  Future<void> tried(LocalRoutes routes) {
    final changed = Completer<void>();
    void heard() {
      routes.removeListener(heard);
      changed.complete();
    }

    routes.addListener(heard);
    return changed.future.timeout(const Duration(seconds: 10));
  }

  Future<String> get(LocalRoutes routes, Uri origin) async {
    final response = await routes.client.get(origin.resolve('/health'));
    return response.body;
  }

  group('ask', () {
    test('the server at the public name answers as itself', () async {
      final local = await server('local', certificates.localhostServer());

      final answer = await routes().ask(
        _publicAt(await _closedPort()),
        _localAt(local.port),
      );

      expect(answer, LocalAnswer.sameServer);
      expect(local.paths, isEmpty);
    });

    test(
      'another device answers as another server, and gets no request',
      () async {
        final device = await server('device', certificates.otherServer());

        final answer = await routes().ask(
          _publicAt(await _closedPort()),
          _localAt(device.port),
        );

        expect(answer, LocalAnswer.otherServer);
        expect(device.paths, isEmpty);
      },
    );

    test('a refused connection is no answer', () async {
      final answer = await routes().ask(
        _publicAt(await _closedPort()),
        _localAt(await _closedPort()),
      );

      expect(answer, LocalAnswer.noAnswer);
    });

    test('a device that never answers is given up on in time', () async {
      final device = await silent();
      final watch = Stopwatch()..start();

      final answer = await routes(timeout: const Duration(milliseconds: 300))
          .ask(_publicAt(await _closedPort()), _localAt(device.port));

      expect(answer, LocalAnswer.noAnswer);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('requests', () {
    test('without a local address go where their URL says', () async {
      final public = await server('public', certificates.localhostServer());
      final made = routes()..use(_publicAt(public.port), null);

      expect(await get(made, _publicAt(public.port)), 'public');
      expect(made.usesLocal, isFalse);
    });

    test(
      'go to the local address once it answers, the URL unchanged',
      () async {
        final public = await server('public', certificates.localhostServer());
        final local = await server('local', certificates.localhostServer());
        final made = routes()
          ..use(_publicAt(public.port), _localAt(local.port));
        await tried(made);

        expect(made.usesLocal, isTrue);
        expect(await get(made, _publicAt(public.port)), 'local');
        expect(local.paths, ['/health']);
        expect(public.paths, isEmpty);
      },
    );

    test(
      'reach the local address while the public one fails, from the start',
      () async {
        final local = await server('local', certificates.localhostServer());
        final public = _publicAt(await _closedPort());
        final made = routes()..use(public, _localAt(local.port));

        expect(await get(made, public), 'local');
      },
    );

    test(
      'reach the local address while the public one never answers',
      () async {
        final local = await server('local', certificates.localhostServer());
        final hanging = await silent();
        final public = _publicAt(hanging.port);
        final made = routes()..use(public, _localAt(local.port));

        expect(await get(made, public), 'local');
      },
    );

    test(
      'go to the public address at once while the local one is silent',
      () async {
        final public = await server('public', certificates.localhostServer());
        final device = await silent();
        final made = routes(timeout: const Duration(seconds: 30))
          ..use(_publicAt(public.port), _localAt(device.port));
        final watch = Stopwatch()..start();

        expect(await get(made, _publicAt(public.port)), 'public');
        expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      },
    );

    test('never reach another device at the local address', () async {
      final public = await server('public', certificates.localhostServer());
      final device = await server('device', certificates.otherServer());
      final made = routes()..use(_publicAt(public.port), _localAt(device.port));
      await tried(made);

      expect(made.usesLocal, isFalse);
      expect(await get(made, _publicAt(public.port)), 'public');
      expect(await get(made, _publicAt(public.port)), 'public');
      expect(device.paths, isEmpty);
    });

    test('move to the public address once the local one stops answering', () async {
      final public = await server('public', certificates.localhostServer());
      final local = await server('local', certificates.localhostServer());
      final made = routes()..use(_publicAt(public.port), _localAt(local.port));
      await tried(made);
      expect(await get(made, _publicAt(public.port)), 'local');

      await local.close();
      // The connection it kept open closes on this side once the close arrives.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final left = tried(made);

      expect(await get(made, _publicAt(public.port)), 'public');
      await left;
      expect(made.usesLocal, isFalse);
    });

    test('try the local address again after the public one fails', () async {
      final public = _publicAt(await _closedPort());
      final localPort = await _closedPort();
      final made = routes()..use(public, _localAt(localPort));
      await tried(made);
      expect(made.usesLocal, isFalse);

      await expectLater(get(made, public), throwsA(isA<SocketException>()));

      await server('local', certificates.localhostServer(), port: localPort);
      expect(await get(made, public), 'local');
      expect(made.usesLocal, isTrue);
    });

    test('to an http:// address never go to the local one', () async {
      final plain = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      cleanUp.add(() => plain.close(force: true));
      plain.listen(
        (request) => request.response
          ..write('plain')
          ..close(),
      );
      final local = await server('local', certificates.localhostServer());
      final public = Uri.parse('http://localhost:${plain.port}');
      final made = routes()..use(public, _localAt(local.port));

      expect(await get(made, public), 'plain');
      expect(made.usesLocal, isFalse);
      expect(local.paths, isEmpty);
    });

    test('to another server are left alone', () async {
      final public = await server('public', certificates.localhostServer());
      final local = await server('local', certificates.localhostServer());
      final elsewhere = await server(
        'elsewhere',
        certificates.localhostServer(),
      );
      final made = routes()..use(_publicAt(public.port), _localAt(local.port));
      await tried(made);

      expect(await get(made, _publicAt(elsewhere.port)), 'elsewhere');
      expect(local.paths, isEmpty);
    });

    test('go where their URL says once the local address is dropped', () async {
      final public = await server('public', certificates.localhostServer());
      final local = await server('local', certificates.localhostServer());
      final made = routes()..use(_publicAt(public.port), _localAt(local.port));
      await tried(made);

      made.use(_publicAt(public.port), null);

      expect(made.usesLocal, isFalse);
      expect(await get(made, _publicAt(public.port)), 'public');
      expect(local.paths, isEmpty);
    });
  });

  test('the same addresses again change nothing', () async {
    final local = await server('local', certificates.localhostServer());
    final public = _publicAt(await _closedPort());
    final made = routes()..use(public, _localAt(local.port));
    await tried(made);
    var changes = 0;
    made.addListener(() => changes++);

    made.use(public, _localAt(local.port));

    expect(changes, 0);
    expect(made.usesLocal, isTrue);
  });

  group('tryAgain', () {
    test('asks the local address again, and uses it once it answers', () async {
      final public = await server('public', certificates.localhostServer());
      final local = await server('local', certificates.localhostServer());
      final made = routes()..use(_publicAt(public.port), _localAt(local.port));
      await tried(made);

      made.tryAgain();
      expect(made.usesLocal, isFalse);
      await tried(made);

      expect(made.usesLocal, isTrue);
      expect(await get(made, _publicAt(public.port)), 'local');
    });

    test('changes nothing without a local address', () async {
      var changes = 0;
      final made = routes()
        ..use(_publicAt(await _closedPort()), null)
        ..addListener(() => changes++);

      made.tryAgain();

      expect(changes, 0);
    });
  });
}
