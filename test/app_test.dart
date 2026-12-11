import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/data/auth_api.dart';
import 'package:bookserver/data/session.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/app_frame.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:bookserver/ui/update_needed_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'support/fake_routes.dart';
import 'support/fake_server.dart';
import 'support/memory_session_store.dart';
import 'support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  Future<void> start(WidgetTester tester, [StoredConnection? stored]) =>
      pumpApp(
        tester,
        catalog: english,
        store: MemorySessionStore()..connection = stored,
        server: bookServer(),
      );

  testWidgets('tries the local address again each time it is back on screen, '
      'and only then', (tester) async {
    final routes = FakeRoutes();
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: bookServer(),
      routes: routes,
    );
    void moveTo(List<AppLifecycleState> states) {
      for (final state in states) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    moveTo([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    expect(routes.triedAgain, 0);

    moveTo([
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(routes.triedAgain, 1);

    moveTo([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    expect(routes.triedAgain, 2);
  });

  testWidgets('takes its title from the catalog', (tester) async {
    await start(tester);

    expect(
      tester.widget<Title>(find.byType(Title)).title,
      english.text('app.name'),
    );
  });

  testWidgets(
    "switches to the server's catalog in the device's language once it arrives",
    (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('de', 'DE')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      final server = bookServer(
        (request) async => switch (request.url.pathSegments) {
          ['api', 'v1', 'locales'] => jsonAnswer([
            {
              'code': 'en',
              'display_name': 'English',
              'icon': null,
              'is_default': true,
            },
            {
              'code': 'de',
              'display_name': 'Deutsch',
              'icon': null,
              'is_default': false,
            },
          ]),
          ['api', 'v1', 'locales', 'de', 'translations'] => jsonAnswer({
            'app': {'name': 'Bücherserver'},
            'login': {'title': 'Willkommen zurück', 'sign_in': 'Anmelden'},
          }),
          _ => notFound(),
        },
      );

      await pumpApp(
        tester,
        catalog: english,
        store: MemorySessionStore()
          ..connection = StoredConnection(server: testOrigin),
        server: server,
        followCatalog: true,
      );
      await tester.pumpAndSettle();

      expect(find.text('Willkommen zurück'), findsOneWidget);
      expect(find.text('Anmelden'), findsOneWidget);
      expect(find.text(english.text('login.sign_in')), findsNothing);
      expect(tester.widget<Title>(find.byType(Title)).title, 'Bücherserver');
      expect(
        MaterialLocalizations.of(tester.element(find.text('Willkommen zurück')))
            .backButtonTooltip,
        'Zurück',
        reason: "Material's texts switch with the catalog",
      );
      expect(
        find.text(english.text('login.username_or_email')),
        findsOneWidget,
        reason: "a text the server's catalog lacks stays the built-in English",
      );
    },
  );

  group("Material's own texts", () {
    /// Starts the app on the address screen with a catalog in [language], and answers a context on
    /// that screen.
    Future<BuildContext> startIn(WidgetTester tester, String language) async {
      await pumpApp(
        tester,
        catalog: Catalog.fromJson(
          <String, Object?>{},
          language: language,
          fallback: english,
        ),
        store: MemorySessionStore(),
        server: bookServer(),
      );
      return tester.element(find.text(english.text('server.title')));
    }

    test(
      "follow the catalog's language where material_ui has it, else English",
      () {
        expect(materialLocaleOf('de'), const Locale('de'));
        expect(materialLocaleOf('en'), const Locale('en'));
        expect(materialLocaleOf('pt-BR'), const Locale('pt', 'BR'));
        expect(materialLocaleOf('qaa'), const Locale('en'));
      },
    );

    testWidgets('are German with a German catalog', (tester) async {
      final screen = await startIn(tester, 'de');

      expect(Localizations.localeOf(screen), const Locale('de'));
      final texts = MaterialLocalizations.of(screen);
      expect(texts.backButtonTooltip, 'Zurück');
      expect(texts.pasteButtonLabel, 'Einsetzen');
    });

    testWidgets('stay English for a language material_ui lacks', (
      tester,
    ) async {
      final screen = await startIn(tester, 'qaa');

      expect(Localizations.localeOf(screen), const Locale('en'));
      expect(MaterialLocalizations.of(screen).backButtonTooltip, 'Back');
      expect(tester.takeException(), isNull);
    });

    testWidgets('turn the layout right-to-left for Arabic', (tester) async {
      final screen = await startIn(tester, 'ar');

      expect(Directionality.of(screen), TextDirection.rtl);
    });
  });

  testWidgets('follows the platform into dark mode', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await start(tester);

    final screen = tester.element(find.text(english.text('server.title')));
    expect(Theme.of(screen).brightness, Brightness.dark);
  });

  group('opens on the screen the stored record calls for', () {
    testWidgets('nothing stored: the address screen', (tester) async {
      await start(tester);
      expect(find.text(english.text('server.title')), findsOneWidget);
    });

    testWidgets('a server: the login screen', (tester) async {
      await start(tester, StoredConnection(server: testOrigin));
      expect(
        find.text(english.text('login.username_or_email')),
        findsOneWidget,
      );
    });

    testWidgets('a server and a session: the home screen', (tester) async {
      await start(
        tester,
        StoredConnection(server: testOrigin)
            .withTokens(SessionTokens.fromJson(tokensJson())),
      );
      expect(find.text(english.text('home.title')), findsOneWidget);
    });
  });

  group("at start, a server that doesn't fit the app", () {
    Finder text(String key) => find.text(english.text(key));
    Finder tryAgain() =>
        find.widgetWithText(FilledButton, english.text('server.try_again'));

    /// Starts the app on a stored record of [testOrigin], signed in unless [signedIn] is false,
    /// on a server that serves the API versions [versions] gives, as `main()` does.
    Future<void> startOn(
      WidgetTester tester,
      (int, int)? Function() versions, {
      bool signedIn = true,
    }) async {
      final stored = StoredConnection(server: testOrigin);
      await pumpApp(
        tester,
        catalog: english,
        store: MemorySessionStore()
          ..connection = signedIn
              ? stored.withTokens(SessionTokens.fromJson(tokensJson()))
              : stored,
        server: FakeServer(
          (request) async => switch ((request.url.path, versions())) {
            ('/api/v1/server', (final current, final oldest)) =>
              serverInfoAnswer(current: current, oldest: oldest),
            ('/api/v1/server', null) => throw const SocketException(
              'Network is unreachable',
            ),
            ('/api/v1/libraries', _) => jsonAnswer([
              {'id': 3, 'name': 'Manga', 'series_count': 1},
            ]),
            _ => notFound(),
          },
        ),
        checkServer: true,
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'too old: says to update the server in place of the home screen',
      (tester) async {
        await startOn(tester, () => (apiVersion - 1, apiVersion - 1));

        expect(find.byType(UpdateNeededScreen), findsOneWidget);
        expect(text('server.update_server'), findsOneWidget);
        expect(text('home.title'), findsNothing);
        expect(find.byType(BackButton), findsNothing);
      },
    );

    testWidgets(
      'one that no longer serves it: says to update the app in place of the login',
      (tester) async {
        await startOn(
          tester,
          () => (apiVersion + 1, apiVersion + 1),
          signedIn: false,
        );

        expect(text('server.update_app'), findsOneWidget);
        expect(text('login.username_or_email'), findsNothing);
      },
    );

    testWidgets('Try again asks again, and goes on once the server fits', (
      tester,
    ) async {
      var versions = (apiVersion - 1, apiVersion - 1);
      await startOn(tester, () => versions);
      expect(text('server.update_server'), findsOneWidget);

      await tester.tap(tryAgain());
      await tester.pumpAndSettle();
      expect(text('server.update_server'), findsOneWidget);

      versions = (apiVersion, apiVersion);
      await tester.tap(tryAgain());
      await tester.pumpAndSettle();

      expect(find.byType(UpdateNeededScreen), findsNothing);
      expect(text('home.title'), findsOneWidget);
      expect(cardNamed('Manga'), findsOneWidget);
    });

    testWidgets('Try again shows that it is busy', (tester) async {
      final answer = Completer<http.Response>();
      var held = false;
      await pumpApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: FakeServer((request) async {
          if (request.url.path != '/api/v1/server') {
            return notFound();
          }
          return held
              ? answer.future
              : serverInfoAnswer(
                  current: apiVersion - 1,
                  oldest: apiVersion - 1,
                );
        }),
        checkServer: true,
      );
      await tester.pumpAndSettle();
      held = true;

      await tester.tap(tryAgain());
      await tester.pump();

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(tester.widget<FilledButton>(tryAgain()).onPressed, isNull);

      answer.complete(
        serverInfoAnswer(current: apiVersion - 1, oldest: apiVersion - 1),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.widget<FilledButton>(tryAgain()).onPressed, isNotNull);
    });

    testWidgets('out of reach: the home screen, offline as before', (
      tester,
    ) async {
      await startOn(tester, () => null);

      expect(find.byType(UpdateNeededScreen), findsNothing);
      expect(text('home.title'), findsOneWidget);
    });
  });

  testWidgets(
    'a session that ends on a pushed screen leaves only the login screen',
    (tester) async {
      final refused = jsonAnswer({'error': 'unauthorized'}, 401);
      var bookLists = 0;
      final server = bookServer(
        (request) async => switch (request.url.path) {
          '/api/v1/libraries' => jsonAnswer([
            {'id': 3, 'name': 'Manga', 'series_count': 1},
          ]),
          '/api/v1/libraries/3/series' => jsonAnswer([
            {'id': 4, 'name': 'alpha', 'book_count': 1},
          ]),
          '/api/v1/series/4' => jsonAnswer({
            'id': 4,
            'name': 'alpha',
            'book_count': 1,
          }),
          '/api/v1/series/4/books' =>
            ++bookLists == 1 ? jsonAnswer([]) : refused,
          '/api/v1/auth/refresh' => refused,
          _ => notFound(),
        },
      );
      await pumpApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: server,
      );
      await tester.pumpAndSettle();
      await tester.tap(cardNamed('Manga'));
      await tester.pumpAndSettle();
      await tester.tap(cardNamed('alpha'));
      await tester.pumpAndSettle();
      expect(find.byType(BooksScreen), findsOneWidget);

      await tester.tap(find.byTooltip(english.text('browse.reload')));
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('login.username_or_email')),
        findsOneWidget,
      );
      expect(find.text(english.text('errors.unauthorized')), findsOneWidget);
      expect(find.byType(SeriesScreen), findsNothing);
      expect(find.byType(BooksScreen), findsNothing);
      expect(
        tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
        isFalse,
      );
    },
  );
}
