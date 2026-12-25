import 'dart:async';

import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:bookserver/data/session.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/update_needed_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/fake_media_servers.dart';
import '../support/fake_server.dart';
import '../support/memory_media_server_store.dart';
import '../support/memory_session_store.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  Finder text(String key) => find.text(english.text(key));

  /// Starts the app on a server that serves the API version [version] alone and never answers a
  /// sign-out.
  Future<FakeServer> start(
    WidgetTester tester, {
    required MemorySessionStore store,
    required int version,
    MemoryMediaServerStore? media,
    FakeMediaServers? adapters,
  }) async {
    final server = FakeServer(
      (request) async => switch (request.url.path) {
        '/api/v1/server' => serverInfoAnswer(current: version, oldest: version),
        '/api/v1/auth/logout' => await Completer<http.Response>().future,
        _ => notFound(),
      },
    );
    await pumpApp(
      tester,
      catalog: english,
      store: store,
      server: server,
      checkServer: true,
      mediaStore: media,
      mediaAdapters: adapters,
    );
    await tester.pumpAndSettle();
    expect(find.byType(UpdateNeededScreen), findsOneWidget);
    return server;
  }

  /// Lets the time for the sign-out's answer run out.
  Future<void> giveUp(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 20));

  testWidgets('Change server signs out of a server too old, without waiting for its answer, and '
      'asks for another', (tester) async {
    final store = signedInStore();
    final refreshToken = store.connection!.tokens!.refreshToken;
    final server = await start(tester, store: store, version: apiVersion - 1);

    await tester.tap(text('login.change_server'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(text('server.title'), findsOneWidget);
    expect(store.connection, isNull);
    final signOut = server.requests.singleWhere(
      (request) => request.url.path == '/api/v1/auth/logout',
    );
    expect(signOut.headers['authorization'], 'Bearer $refreshToken');

    await giveUp(tester);
    expect(text('server.title'), findsOneWidget);
  });

  testWidgets(
    'Change server is there for an app too old as well, and signed out',
    (tester) async {
      final store = MemorySessionStore()
        ..connection = StoredConnection(server: testOrigin);
      final server = await start(tester, store: store, version: apiVersion + 1);
      expect(text('server.update_app'), findsOneWidget);

      await tester.tap(text('login.change_server'));
      await tester.pumpAndSettle();

      expect(text('server.title'), findsOneWidget);
      expect(store.connection, isNull);
      expect(
        server.requests.where(
          (request) => request.url.path == '/api/v1/auth/logout',
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'Change server asks before it deletes what belongs to the server: Cancel keeps all',
    (tester) async {
      final store = signedInStore();
      final media = MemoryMediaServerStore(
        StoredMediaServers(
          server: testOrigin,
          userId: 1,
          confirmed: false,
          records: [mediaRecord('a')],
        ),
      );
      final adapters = FakeMediaServers();
      await start(
        tester,
        store: store,
        version: apiVersion - 1,
        media: media,
        adapters: adapters,
      );
      Finder inQuestion(String text) => find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(text),
      );

      await tester.tap(text('login.change_server'));
      await tester.pumpAndSettle();
      expect(
        inQuestion(english.plural('login.change_server_media', 1)),
        findsOneWidget,
      );
      await tester.tap(inQuestion(english.text('manage.cancel')));
      await tester.pumpAndSettle();
      expect(find.byType(UpdateNeededScreen), findsOneWidget);
      expect(store.connection?.tokens, isNotNull);
      expect(media.stored?.records, hasLength(1));

      await tester.tap(text('login.change_server'));
      await tester.pumpAndSettle();
      await tester.tap(inQuestion(english.text('login.change_server')));
      await tester.pumpAndSettle();
      expect(text('server.title'), findsOneWidget);
      expect(store.connection, isNull);
      expect(media.stored, isNull);
      expect(adapters.signedOut, ['token-1']);
      await giveUp(tester);
    },
  );

  testWidgets(
    'without a server to change from, as on the web page, only Try again is there',
    (tester) async {
      await pumpScreen(
        tester,
        catalog: english,
        screen: UpdateNeededScreen(
          session: await signedInSession(bookServer()),
          problem: AddressProblem.serverTooOld,
        ),
      );

      expect(text('server.try_again'), findsOneWidget);
      expect(text('login.change_server'), findsNothing);
    },
  );
}
