import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/address_routes.dart';
import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/fake_routes.dart';
import '../support/fake_server.dart';
import '../support/memory_session_store.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  Finder addressField() => find.byType(TextField).first;
  Finder localField() => find.byType(TextField).last;
  Finder connectButton() =>
      find.widgetWithText(FilledButton, english.text('server.connect'));
  Finder loginScreen() => find.text(english.text('login.username_or_email'));

  testWidgets('a book server leads on to the login screen', (tester) async {
    final store = MemorySessionStore();
    await pumpApp(tester, catalog: english, store: store, server: bookServer());

    await tester.enterText(addressField(), 'books.example.ts.net');
    await tester.tap(connectButton());
    await tester.pumpAndSettle();

    expect(loginScreen(), findsOneWidget);
    expect(store.connection?.server, testOrigin);
  });

  testWidgets('Enter in the field connects', (tester) async {
    await pumpApp(
      tester,
      catalog: english,
      store: MemorySessionStore(),
      server: bookServer(),
    );

    await tester.enterText(addressField(), testAddress);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();

    expect(loginScreen(), findsOneWidget);
  });

  testWidgets('shows that it is busy while it checks the address', (
    tester,
  ) async {
    final answer = Completer<http.Response>();
    await pumpApp(
      tester,
      catalog: english,
      store: MemorySessionStore(),
      server: FakeServer((_) => answer.future),
    );

    await tester.enterText(addressField(), testAddress);
    await tester.tap(connectButton());
    await tester.pump();

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.widget<FilledButton>(connectButton()).onPressed, isNull);
    expect(tester.widget<TextField>(addressField()).enabled, isFalse);

    answer.complete(serverInfoAnswer());
    await tester.pumpAndSettle();

    expect(loginScreen(), findsOneWidget);
  });

  group('says why it refused an address', () {
    Future<void> tryAddress(
      WidgetTester tester,
      String address, {
      FakeServer? server,
      bool allowHttp = true,
    }) async {
      await pumpApp(
        tester,
        catalog: english,
        store: MemorySessionStore(),
        server: server ?? bookServer(),
        allowHttp: allowHttp,
      );
      await tester.enterText(addressField(), address);
      await tester.tap(connectButton());
      await tester.pumpAndSettle();
    }

    void expectRefusal(WidgetTester tester, String key) {
      expect(find.text(english.text(key)), findsOneWidget);
      expect(find.text(english.text('server.title')), findsOneWidget);
      expect(tester.widget<TextField>(addressField()).enabled, isTrue);
      expect(tester.widget<FilledButton>(connectButton()).onPressed, isNotNull);
    }

    testWidgets('an address that is none', (tester) async {
      await tryAddress(tester, 'not a server');
      expectRefusal(tester, 'server.invalid_address');
    });

    testWidgets('http:// to another device in a release build', (tester) async {
      await tryAddress(tester, 'http://192.168.1.20:8080', allowHttp: false);
      expectRefusal(tester, 'server.insecure_address');
    });

    testWidgets('an address where no book server answers', (tester) async {
      await tryAddress(
        tester,
        testAddress,
        server: FakeServer((_) async => http.Response('Not found', 404)),
      );
      expectRefusal(tester, 'server.not_a_bookserver');
    });

    testWidgets('an address where nothing answers', (tester) async {
      await tryAddress(
        tester,
        testAddress,
        server: FakeServer(
          (_) async => throw const SocketException('Connection refused'),
        ),
      );
      expectRefusal(tester, 'connection.unreachable');
    });

    testWidgets('a server too old for this app', (tester) async {
      await tryAddress(
        tester,
        testAddress,
        server: FakeServer(
          (_) async =>
              serverInfoAnswer(current: apiVersion - 1, oldest: apiVersion - 1),
        ),
      );
      expectRefusal(tester, 'server.update_server');
    });

    testWidgets('a server from before the version check', (tester) async {
      await tryAddress(
        tester,
        testAddress,
        server: FakeServer(
          (request) async => request.url.path == '/health'
              ? http.Response('pong', 200)
              : notFound(),
        ),
      );
      expectRefusal(tester, 'server.update_server');
    });

    testWidgets('a server that no longer serves this app', (tester) async {
      await tryAddress(
        tester,
        testAddress,
        server: FakeServer(
          (_) async =>
              serverInfoAnswer(current: apiVersion + 1, oldest: apiVersion + 1),
        ),
      );
      expectRefusal(tester, 'server.update_app');
    });
  });

  group('a local address', () {
    const local = 'https://192.168.1.20:8080';

    Future<(MemorySessionStore, FakeRoutes)> connect(
      WidgetTester tester, {
      String address = testAddress,
      String localAddress = local,
      LocalAnswer answer = LocalAnswer.sameServer,
    }) async {
      final store = MemorySessionStore();
      final routes = FakeRoutes(answer: answer);
      await pumpApp(
        tester,
        catalog: english,
        store: store,
        server: bookServer(),
        routes: routes,
      );
      await tester.enterText(addressField(), address);
      await tester.enterText(localField(), localAddress);
      await tester.tap(connectButton());
      await tester.pumpAndSettle();
      return (store, routes);
    }

    void expectRefusedLocal(WidgetTester tester, String key) {
      expect(
        find.descendant(
          of: localField(),
          matching: find.text(english.text(key)),
        ),
        findsOneWidget,
      );
      expect(find.text(english.text('server.title')), findsOneWidget);
    }

    testWidgets('is offered, and explained', (tester) async {
      await pumpApp(
        tester,
        catalog: english,
        store: MemorySessionStore(),
        server: bookServer(),
      );

      expect(find.text(english.text('server.local_label')), findsOneWidget);
      expect(
        find.text(english.text('server.local_explanation')),
        findsOneWidget,
      );
    });

    testWidgets('is kept beside the address, checked against its name', (
      tester,
    ) async {
      final (store, routes) = await connect(tester);

      expect(loginScreen(), findsOneWidget);
      expect(store.connection?.server, testOrigin);
      expect(store.connection?.local, Uri.parse(local));
      expect(routes.asked, [(testOrigin, Uri.parse(local))]);
      expect(routes.used.last, (testOrigin, Uri.parse(local)));
    });

    testWidgets('that does not answer now is kept all the same', (
      tester,
    ) async {
      final (store, _) = await connect(tester, answer: LocalAnswer.noAnswer);

      expect(loginScreen(), findsOneWidget);
      expect(store.connection?.local, Uri.parse(local));
    });

    testWidgets('alone is the server address, as a single one is', (
      tester,
    ) async {
      final (store, routes) = await connect(tester, address: '');

      expect(loginScreen(), findsOneWidget);
      expect(store.connection?.server, Uri.parse(local));
      expect(store.connection?.local, isNull);
      expect(routes.asked, isEmpty);
    });

    testWidgets('where another device answers is refused under its field', (
      tester,
    ) async {
      final (store, routes) = await connect(
        tester,
        answer: LocalAnswer.otherServer,
      );

      expectRefusedLocal(tester, 'server.local_not_the_server');
      expect(store.connection, isNull);
      expect(routes.used, isNot(contains((testOrigin, Uri.parse(local)))));
    });

    testWidgets('beside an http:// address is refused under its field', (
      tester,
    ) async {
      final (store, _) = await connect(
        tester,
        address: 'http://books.example.ts.net:8080',
      );

      expectRefusedLocal(tester, 'server.local_needs_https');
      expect(store.connection, isNull);
    });

    testWidgets('with http:// is refused under its field', (tester) async {
      final (store, _) = await connect(
        tester,
        localAddress: 'http://192.168.1.20:8080',
      );

      expectRefusedLocal(tester, 'server.insecure_address');
      expect(store.connection, isNull);
    });
  });
}
