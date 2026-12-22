import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/session.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/login_code_screen.dart';
import 'package:bookserver/ui/login_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/downloads_server.dart';
import '../support/fake_media_servers.dart';
import '../support/fake_server.dart';
import '../support/memory_catalog_store.dart';
import '../support/memory_media_server_store.dart';
import '../support/memory_session_store.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late MemorySessionStore store;
  setUp(() {
    store = MemorySessionStore()
      ..connection = StoredConnection(server: testOrigin);
  });

  Finder nameField() =>
      find.widgetWithText(TextField, english.text('login.username_or_email'));
  Finder passwordField() =>
      find.widgetWithText(TextField, english.text('login.password'));
  Finder signInButton() =>
      find.widgetWithText(FilledButton, english.text('login.sign_in'));
  Finder homeScreen() => find.text(english.text('home.title'));

  /// The login screen of a server that answers the login with [login].
  Future<void> atLogin(
    WidgetTester tester,
    Future<http.Response> Function() login,
  ) => pumpApp(
    tester,
    catalog: english,
    store: store,
    server: bookServer((request) => login()),
  );

  Future<void> fillIn(WidgetTester tester) async {
    await tester.enterText(nameField(), ' alice ');
    await tester.enterText(passwordField(), 'correct horse battery');
    // The sign-in button enables itself on the next frame, as it would for a person typing.
    await tester.pump();
  }

  testWidgets('signs in and shows the home screen', (tester) async {
    await atLogin(
      tester,
      () async => jsonAnswer({'status': 'ok', ...tokensJson()}),
    );

    await fillIn(tester);
    await tester.tap(signInButton());
    await tester.pumpAndSettle();

    expect(homeScreen(), findsOneWidget);
    expect(store.connection?.tokens?.sessionToken, 'session-1');
  });

  testWidgets('sends the name without the spaces around it', (tester) async {
    final server = bookServer(
      (_) async => jsonAnswer({'status': 'ok', ...tokensJson()}),
    );
    await pumpApp(tester, catalog: english, store: store, server: server);

    await fillIn(tester);
    await tester.tap(signInButton());
    await tester.pumpAndSettle();

    final login = server.requests.singleWhere(
      (request) => request.url.path == '/api/v1/auth/login',
    );
    expect(login.body, contains('"username_or_email":"alice"'));
  });

  testWidgets('Enter in the password field signs in', (tester) async {
    await atLogin(
      tester,
      () async => jsonAnswer({'status': 'ok', ...tokensJson()}),
    );

    await fillIn(tester);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(homeScreen(), findsOneWidget);
  });

  testWidgets('the sign-in button waits for a name and a password', (
    tester,
  ) async {
    await atLogin(
      tester,
      () async => jsonAnswer({'status': 'ok', ...tokensJson()}),
    );
    VoidCallback? onPressed() =>
        tester.widget<FilledButton>(signInButton()).onPressed;

    expect(onPressed(), isNull);
    await tester.enterText(nameField(), 'alice');
    await tester.pump();
    expect(onPressed(), isNull);
    await tester.enterText(passwordField(), 'correct horse battery');
    await tester.pump();
    expect(onPressed(), isNotNull);
  });

  testWidgets('hides the password and offers autofill', (tester) async {
    await atLogin(
      tester,
      () async => jsonAnswer({'status': 'ok', ...tokensJson()}),
    );

    final name = tester.widget<TextField>(nameField());
    final password = tester.widget<TextField>(passwordField());
    expect(password.obscureText, isTrue);
    expect(password.autofillHints, contains(AutofillHints.password));
    expect(name.autofillHints, contains(AutofillHints.username));
    expect(
      find.ancestor(of: passwordField(), matching: find.byType(AutofillGroup)),
      findsOneWidget,
    );
  });

  testWidgets('shows the server it signs in to', (tester) async {
    await atLogin(
      tester,
      () async => jsonAnswer({'status': 'ok', ...tokensJson()}),
    );

    expect(find.text('books.example.ts.net'), findsOneWidget);
  });

  testWidgets('says why the server refused', (tester) async {
    final cases = {
      (401, 'incorrect_credentials'): 'errors.incorrect_credentials',
      (429, 'too_many_attempts'): 'errors.too_many_attempts',
      (403, 'forbidden'): 'errors.forbidden',
      (403, 'account_disabled'): 'errors.account_disabled',
      (400, 'a_key_this_app_does_not_know'): 'connection.unexpected_answer',
    };
    for (final MapEntry(key: (status, serverKey), value: textKey)
        in cases.entries) {
      await tester.pumpWidget(const SizedBox());
      store.connection = StoredConnection(server: testOrigin);
      await atLogin(
        tester,
        () async => jsonAnswer({'error': serverKey}, status),
      );

      await fillIn(tester);
      await tester.tap(signInButton());
      await tester.pumpAndSettle();

      expect(
        find.text(english.text(textKey)),
        findsOneWidget,
        reason: serverKey,
      );
      expect(store.connection?.tokens, isNull, reason: serverKey);
    }
  });

  testWidgets('says that nothing answers', (tester) async {
    await atLogin(
      tester,
      () async => throw const SocketException('Connection refused'),
    );

    await fillIn(tester);
    await tester.tap(signInButton());
    await tester.pumpAndSettle();

    expect(find.text(english.text('connection.unreachable')), findsOneWidget);
  });

  testWidgets('goes on to the code step for an account with two-factor', (
    tester,
  ) async {
    await atLogin(
      tester,
      () async => jsonAnswer({
        'status': 'totp_required',
        'challenge_token': 'challenge-1',
        'challenge_expires_at': 1700000000,
      }),
    );

    await fillIn(tester);
    await tester.tap(signInButton());
    await tester.pumpAndSettle();

    expect(find.byType(LoginCodeScreen), findsOneWidget);
    expect(find.text(english.text('login_code.title')), findsOneWidget);
  });

  testWidgets('shows why the last session ended until the next try', (
    tester,
  ) async {
    final server = bookServer(
      (_) async => jsonAnswer({'error': 'incorrect_credentials'}, 401),
    );
    final session = SessionController(
      store: store,
      client: server.client,
      platform: 'macos',
    );
    await session.load();
    await pumpScreen(
      tester,
      catalog: english,
      screen: LoginScreen(
        session: session,
        catalogs: CatalogController(
          builtIn: english,
          store: MemoryCatalogStore(),
          client: server.client,
          session: session,
        ),
        server: testOrigin,
        endedKey: 'errors.unauthorized',
      ),
    );

    expect(find.text(english.text('errors.unauthorized')), findsOneWidget);

    await fillIn(tester);
    await tester.tap(signInButton());
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.unauthorized')), findsNothing);
    expect(
      find.text(english.text('errors.incorrect_credentials')),
      findsOneWidget,
    );
  });

  testWidgets('shows that it is busy while signing in', (tester) async {
    final login = Completer<http.Response>();
    await atLogin(tester, () => login.future);

    await fillIn(tester);
    await tester.tap(signInButton());
    await tester.pump();

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.widget<FilledButton>(signInButton()).onPressed, isNull);
    expect(tester.widget<TextField>(passwordField()).enabled, isFalse);

    login.complete(jsonAnswer({'status': 'ok', ...tokensJson()}));
    await tester.pumpAndSettle();

    expect(homeScreen(), findsOneWidget);
  });

  testWidgets('"Change server" goes back to the address screen', (
    tester,
  ) async {
    await atLogin(
      tester,
      () async => jsonAnswer({'status': 'ok', ...tokensJson()}),
    );

    await tester.tap(find.text(english.text('login.change_server')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('server.title')), findsOneWidget);
    expect(store.connection, isNull);
  });

  testWidgets('Change server, while books from the server are on the device, asks with how many '
      'go: Cancel stays, Change server deletes them', (tester) async {
    final root = downloadsFolder();
    var refused = false;
    final server = downloadsServer(
      answer: (request) async =>
          refused ? jsonAnswer({'error': 'unauthorized'}, 401) : null,
    );
    final downloads = await pumpAppWithDownloads(
      tester,
      catalog: english,
      server: server,
      root: root,
    );
    await downloadNow(tester, downloads, [berserkBooks.first]);
    refused = true;
    final session = sessionOf(tester);
    await expectLater(
      session.authorized((api, token) => BrowseApi(api).libraries(token)),
      throwsA(isA<SessionEndedException>()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(downloadedBooks(root), hasLength(1), reason: 'kept by the end');

    Finder question() => find.byType(AlertDialog);
    Finder inQuestion(String text) =>
        find.descendant(of: question(), matching: find.text(text));
    Future<void> changeServer() async {
      await tester.tap(find.text(english.text('login.change_server')));
      await runFilesUntil(tester, () => question().evaluate().isNotEmpty);
      await tester.pumpAndSettle();
    }

    await changeServer();
    expect(
      inQuestion(english.text('login.change_server_title')),
      findsOneWidget,
    );
    expect(
      inQuestion(english.plural('login.change_server_downloads', 1)),
      findsOneWidget,
    );
    expect(
      inQuestion(english.text('login.change_server_explanation')),
      findsOneWidget,
    );
    await tester.tap(inQuestion(english.text('manage.cancel')));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(downloadedBooks(root), hasLength(1));

    await changeServer();
    await tester.tap(inQuestion(english.text('login.change_server')));
    await runFilesUntil(
      tester,
      () => find.text(english.text('server.title')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    expect(find.text(english.text('server.title')), findsOneWidget);
    expect(downloadedBooks(root), isEmpty);
  });

  testWidgets('Change server, with only a playlist from the server on the device, asks too, and '
      'deletes it', (tester) async {
    final root = downloadsFolder();
    var refused = false;
    final server = downloadsServer(
      answer: (request) async =>
          refused ? jsonAnswer({'error': 'unauthorized'}, 401) : null,
    );
    final downloads = await pumpAppWithDownloads(
      tester,
      catalog: english,
      server: server,
      root: root,
    );
    await downloadMusicNow(tester, downloads, playlist: true);
    refused = true;
    await expectLater(
      sessionOf(tester)
          .authorized((api, token) => BrowseApi(api).libraries(token)),
      throwsA(isA<SessionEndedException>()),
    );
    await tester.pumpAndSettle();
    expect(downloadedMusicLists(root), hasLength(1), reason: 'kept by the end');

    Finder question() => find.byType(AlertDialog);
    await tester.tap(find.text(english.text('login.change_server')));
    await runFilesUntil(tester, () => question().evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: question(),
        matching: find.text(english.plural('login.change_server_downloads', 1)),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: question(),
        matching: find.text(english.text('login.change_server')),
      ),
    );
    await runFilesUntil(
      tester,
      () => find.text(english.text('server.title')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    expect(find.text(english.text('server.title')), findsOneWidget);
    expect(downloadedMusicLists(root), isEmpty);
  });

  testWidgets(
    'Change server, while media servers added with an account on it are on the '
    'device, asks with how many go, then signs out of them and deletes them; '
    "another server's stay",
    (tester) async {
      final media = MemoryMediaServerStore(
        StoredMediaServers(
          server: testOrigin,
          userId: 1,
          confirmed: false,
          records: [
            mediaRecord('a'),
            mediaRecord('b', token: 'token-2'),
          ],
        ),
      );
      final adapters = FakeMediaServers();
      await pumpApp(
        tester,
        catalog: english,
        store: store,
        server: bookServer(),
        downloadsRoot: downloadsFolder(),
        mediaStore: media,
        mediaAdapters: adapters,
      );
      await tester.pumpAndSettle();

      Finder inQuestion(String text) => find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(text),
      );
      await tester.tap(find.text(english.text('login.change_server')));
      await runFilesUntil(
        tester,
        () => find.byType(AlertDialog).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(
        inQuestion(english.text('login.change_server_title')),
        findsOneWidget,
      );
      expect(
        inQuestion(english.plural('login.change_server_media', 2)),
        findsOneWidget,
      );
      expect(
        inQuestion(english.text('login.change_server_explanation')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Text),
        ),
        findsNWidgets(5),
        reason: 'the title, two lines and two buttons: no line for downloads',
      );
      await tester.tap(inQuestion(english.text('manage.cancel')));
      await tester.pumpAndSettle();
      expect(media.stored?.records, hasLength(2));

      await tester.tap(find.text(english.text('login.change_server')));
      await runFilesUntil(
        tester,
        () => find.byType(AlertDialog).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      await tester.tap(inQuestion(english.text('login.change_server')));
      await runFilesUntil(
        tester,
        () => find.text(english.text('server.title')).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.text(english.text('server.title')), findsOneWidget);
      expect(media.stored, isNull);
      expect(adapters.signedOut, unorderedEquals(['token-1', 'token-2']));
    },
  );

  testWidgets('Change server leaves media servers kept for another server, and asks nothing for '
      'them', (tester) async {
    final elsewhere = StoredMediaServers(
      server: Uri.parse('https://books.example.org'),
      userId: 1,
      confirmed: false,
      records: [mediaRecord('a')],
    );
    final media = MemoryMediaServerStore(elsewhere);
    final adapters = FakeMediaServers();
    await pumpApp(
      tester,
      catalog: english,
      store: store,
      server: bookServer(),
      mediaStore: media,
      mediaAdapters: adapters,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(english.text('login.change_server')));
    await runFilesUntil(
      tester,
      () => find.text(english.text('server.title')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(media.stored, same(elsewhere));
    expect(adapters.signedOut, isEmpty);
  });

  testWidgets(
    'Change server with nothing downloaded from the server asks nothing',
    (tester) async {
      await pumpApp(
        tester,
        catalog: english,
        store: store,
        server: bookServer(),
        downloadsRoot: downloadsFolder(),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(english.text('login.change_server')));
      await runFilesUntil(
        tester,
        () => find.text(english.text('server.title')).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(english.text('server.title')), findsOneWidget);
    },
  );
}
