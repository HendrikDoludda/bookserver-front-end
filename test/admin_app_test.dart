import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/manage_libraries_screen.dart';
import 'package:bookserver/ui/settings_screen.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'support/fake_server.dart';
import 'support/memory_session_store.dart';
import 'support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// The account `GET /api/v1/account` answers, with [role].
  http.Response accountOf(String role) => jsonAnswer({
    'id': 1,
    'username': 'alice',
    'email': 'alice@example.com',
    'email_verified': true,
    'role': role,
    'created_at': 1700000000,
    'last_login': null,
  });

  /// A book server whose signed-in user has the role [role] gives.
  FakeServer serverFor(String Function() role) => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/auth/login' => jsonAnswer({'status': 'ok', ...tokensJson()}),
      '/api/v1/auth/logout' => http.Response('', 204),
      '/api/v1/account' => accountOf(role()),
      _ => notFound(),
    },
  );

  int accountRequests(FakeServer server) => server.requests
      .where((request) => request.url.path == '/api/v1/account')
      .length;

  Finder text(String key, [Map<String, Object> values = const {}]) =>
      find.text(english.text(key, values));

  Finder manage() => find.widgetWithText(AppBar, english.text('manage.title'));

  testWidgets(
    'signs in at its own address, offering no other server and no new account',
    (tester) async {
      final server = serverFor(() => 'admin');
      await pumpAdminApp(
        tester,
        catalog: english,
        store: MemorySessionStore(),
        server: server,
      );
      await tester.pumpAndSettle();

      expect(
        server.requests.single.url,
        testOrigin.replace(path: '/api/v1/server'),
      );
      expect(find.text(testOrigin.authority), findsOneWidget);
      expect(text('login.forgot_password'), findsOneWidget);
      expect(text('login.change_server'), findsNothing);
      expect(text('login.create_account'), findsNothing);

      await tester.enterText(
        find.widgetWithText(TextField, english.text('login.username_or_email')),
        'alice',
      );
      await tester.enterText(
        find.widgetWithText(TextField, english.text('login.password')),
        'correct horse battery',
      );
      // The sign-in button enables itself on the next frame, as it would for a person typing.
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('login.sign_in')),
      );
      await tester.pumpAndSettle();

      expect(manage(), findsOneWidget);
    },
  );

  testWidgets('at localhost, http:// is its address in a release build too', (
    tester,
  ) async {
    final server = serverFor(() => 'admin');
    await pumpAdminApp(
      tester,
      catalog: english,
      store: MemorySessionStore(),
      server: server,
      origin: 'http://localhost:8080',
    );
    await tester.pumpAndSettle();

    expect(
      server.requests.single.url,
      Uri.parse('http://localhost:8080/api/v1/server'),
    );
    expect(find.text('localhost:8080'), findsOneWidget);
  });

  testWidgets(
    "at another device's http:// address it says to use https://, asking nothing",
    (tester) async {
      final server = serverFor(() => 'admin');
      await pumpAdminApp(
        tester,
        catalog: english,
        store: MemorySessionStore(),
        server: server,
        origin: 'http://192.168.1.20:8080',
      );
      await tester.pumpAndSettle();

      expect(text('admin_page.insecure_address'), findsOneWidget);
      expect(text('admin_page.retry'), findsOneWidget);
      expect(server.requests, isEmpty);
    },
  );

  testWidgets('a server it can not reach says so, and Try again checks again', (
    tester,
  ) async {
    var reachable = false;
    final server = FakeServer((request) async {
      if (!reachable) {
        throw http.ClientException('offline');
      }
      return request.url.path == '/api/v1/server'
          ? serverInfoAnswer()
          : notFound();
    });
    await pumpAdminApp(
      tester,
      catalog: english,
      store: MemorySessionStore(),
      server: server,
    );
    await tester.pumpAndSettle();
    expect(text('connection.unreachable'), findsOneWidget);

    reachable = true;
    await tester.tap(text('admin_page.retry'));
    await tester.pumpAndSettle();

    expect(find.text(testOrigin.authority), findsOneWidget);
    expect(text('connection.unreachable'), findsNothing);
  });

  testWidgets('takes its own server whatever API versions that serves', (
    tester,
  ) async {
    final server = FakeServer(
      (request) async => request.url.path == '/api/v1/server'
          ? serverInfoAnswer(current: apiVersion - 1, oldest: apiVersion - 1)
          : notFound(),
    );
    final session = await pumpAdminApp(
      tester,
      catalog: english,
      store: MemorySessionStore(),
      server: server,
    );
    await tester.pumpAndSettle();

    expect(find.text(testOrigin.authority), findsOneWidget);
    expect(text('server.update_server'), findsNothing);

    await session.checkServer();
    await tester.pumpAndSettle();

    expect(find.text(testOrigin.authority), findsOneWidget);
    expect(server.requests, hasLength(1));
  });

  testWidgets('its title names the page', (tester) async {
    await pumpAdminApp(
      tester,
      catalog: english,
      store: MemorySessionStore(),
      server: serverFor(() => 'admin'),
    );

    expect(
      tester.widget<Title>(find.byType(Title)).title,
      english.text('admin_page.title', {'name': english.text('app.name')}),
    );
  });

  testWidgets(
    'a member is told the page is for admins, and signs out from there',
    (tester) async {
      await pumpAdminApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: serverFor(() => 'member'),
      );
      await tester.pumpAndSettle();

      expect(text('admin_page.admins_only'), findsOneWidget);
      expect(
        text('admin_page.admins_only_explanation', {'username': 'alice'}),
        findsOneWidget,
      );
      expect(manage(), findsNothing);

      await tester.tap(text('menu.sign_out'));
      await tester.pumpAndSettle();

      expect(text('login.forgot_password'), findsOneWidget);
      expect(text('login.change_server'), findsNothing);
    },
  );

  testWidgets(
    'an admin gets Manage as its first screen, with Settings and Sign out in its menu',
    (tester) async {
      await pumpAdminApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: serverFor(() => 'admin'),
      );
      await tester.pumpAndSettle();

      expect(manage(), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);

      await tester.tap(find.byTooltip(english.text('menu.user')));
      await tester.pumpAndSettle();
      // Manage's own title says Manage too, so only the menu's entries count.
      Finder entry(String key) => find.ancestor(
        of: text(key),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      );
      expect(entry('menu.settings'), findsOneWidget);
      expect(entry('menu.sign_out'), findsOneWidget);
      expect(entry('menu.manage'), findsNothing);
      expect(
        tester.widget<UserMenu>(find.byType(UserMenu)).mediaServers,
        isNull,
        reason:
            'the web page plays no video, so its Settings has no media servers',
      );

      await tester.tap(text('menu.settings'));
      await finishTransition(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
    },
  );

  testWidgets(
    'a later refusal by role tells why, closing the screens over Manage',
    (tester) async {
      var role = 'admin';
      final server = bookServer(
        (request) async => switch (request.url.path) {
          '/api/v1/account' => accountOf(role),
          '/api/v1/libraries' => jsonAnswer({'error': 'forbidden'}, 403),
          _ => notFound(),
        },
      );
      await pumpAdminApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: server,
      );
      await tester.pumpAndSettle();
      role = 'member';

      await tester.tap(text('manage.libraries'));
      await tester.pumpAndSettle();

      expect(text('admin_page.admins_only'), findsOneWidget);
      expect(find.byType(ManageLibrariesScreen), findsNothing);
      expect(accountRequests(server), 2);
    },
  );

  testWidgets(
    'a failed ask for the account says why, and Try again asks again',
    (tester) async {
      var fail = true;
      final server = bookServer(
        (request) async => switch (request.url.path) {
          '/api/v1/account' =>
            fail
                ? jsonAnswer({'error': 'internal_error'}, 500)
                : accountOf('admin'),
          _ => notFound(),
        },
      );
      await pumpAdminApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: server,
      );
      await tester.pumpAndSettle();
      expect(text('errors.internal_error'), findsOneWidget);
      expect(text('menu.sign_out'), findsOneWidget);

      fail = false;
      await tester.tap(text('admin_page.retry'));
      await tester.pumpAndSettle();

      expect(manage(), findsOneWidget);
    },
  );
}
