import 'dart:async';
import 'dart:convert';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/manage/library_form_screen.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/downloads_server.dart';
import '../support/fake_server.dart';
import '../support/manage_server.dart';
import '../support/memory_session_store.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  // Every test asks the same server for the same covers: none may come from a test before.
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// Libraries numbered from 1, each with one series unless [seriesCounts] names its number, and
  /// with the books and finished books [bookCounts] and [finishedCounts] name, else none.
  http.Response libraries(
    List<String> names, {
    Map<String, int> seriesCounts = const {},
    Map<String, int> bookCounts = const {},
    Map<String, int> finishedCounts = const {},
  }) => jsonAnswer([
    for (final (index, name) in names.indexed)
      {
        'id': index + 1,
        'name': name,
        'series_count': seriesCounts[name] ?? 1,
        'book_count': bookCounts[name] ?? 0,
        'finished_count': finishedCounts[name] ?? 0,
      },
  ]);

  VoidCallback? reloadAction(WidgetTester tester) => tester
      .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.refresh))
      .onPressed;

  Future<void> start(
    WidgetTester tester,
    FakeServer server, [
    MemorySessionStore? store,
    bool followModules = false,
  ]) => pumpApp(
    tester,
    catalog: english,
    store: store ?? signedInStore(),
    server: server,
    followModules: followModules,
  );

  testWidgets("a music library shows with its icon in place of a cover and no series count; another module's "
      'is left out', (tester) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => jsonAnswer([
          {'id': 1, 'name': 'Manga', 'series_count': 3},
          {'id': 2, 'name': 'Albums', 'library_type': 'music'},
          {'id': 3, 'name': 'Clips', 'library_type': 'video'},
        ]),
        _ => notFound(),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    expect(find.text('Manga'), findsOneWidget);
    expect(find.text('Clips'), findsNothing);
    final albums = cardNamed('Albums');
    expect(albums, findsOneWidget);
    expect(
      find.descendant(of: albums, matching: find.byIcon(Icons.library_music)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: albums, matching: find.byType(Cover)),
      findsNothing,
    );
    expect(tester.widget<CoverCard>(albums).detail, isNull);
    expect(requestedCovers(server), [
      '/api/v1/covers/library/1',
    ], reason: 'the server keeps no cover for a music library');
  });

  testWidgets(
    'Playlists is a shortcut while music is switched on, Continue reading and Plan to read while '
    'books is, Plan to watch while video is; Downloads always',
    (tester) async {
      Future<List<String>> shortcutsWith({
        bool books = true,
        bool video = false,
        required bool music,
      }) async {
        final server = bookServer(
          (request) async => switch (request.url.path) {
            '/api/v1/libraries' => libraries(['Manga']),
            '/api/v1/modules' => jsonAnswer([
              {'name': 'books', 'enabled': books},
              {'name': 'music', 'enabled': music},
              {'name': 'video', 'enabled': video},
            ]),
            _ => notFound(),
          },
        );
        await start(tester, server, null, true);
        await tester.pumpAndSettle();
        return [
          for (final card in tester.widgetList<CoverCard>(
            find.byType(CoverCard),
          ))
            card.name,
        ];
      }

      expect(await shortcutsWith(music: true), [
        english.text('home.continue_reading'),
        english.text('home.plan_to_read'),
        english.text('home.downloads'),
        english.text('music.playlists'),
        'Manga',
      ]);
      expect(
        find.descendant(
          of: cardNamed(english.text('music.playlists')),
          matching: find.byIcon(Icons.queue_music),
        ),
        findsOneWidget,
      );
      expect(await shortcutsWith(music: false), [
        english.text('home.continue_reading'),
        english.text('home.plan_to_read'),
        english.text('home.downloads'),
        'Manga',
      ]);
      expect(await shortcutsWith(books: false, music: true), [
        english.text('home.downloads'),
        english.text('music.playlists'),
        'Manga',
      ]);
      expect(await shortcutsWith(music: false, video: true), [
        english.text('home.continue_reading'),
        english.text('home.plan_to_read'),
        english.text('home.plan_to_watch'),
        english.text('home.downloads'),
        'Manga',
      ]);
      expect(await shortcutsWith(books: false, music: false), [
        english.text('home.downloads'),
        'Manga',
      ]);
    },
  );

  testWidgets('lists the libraries by name', (tester) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => libraries(['Manga', 'Comics']),
        _ => notFound(),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    expect(find.text('Manga'), findsOneWidget);
    expect(find.text('Comics'), findsOneWidget);
    expect(requestedPaths(server), ['/api/v1/libraries']);
    final request = server.requests.first;
    expect(request.method, 'GET');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  testWidgets('shows how many series each library holds under its name', (
    tester,
  ) async {
    final counts = {'Manga': 1, 'Comics': 0, 'Novels': 3};
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => libraries([
          ...counts.keys,
        ], seriesCounts: counts),
        _ => notFound(),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    for (final MapEntry(key: name, value: count) in counts.entries) {
      expect(
        find.descendant(
          of: cardNamed(name),
          matching: find.text(english.plural('browse.series_count', count)),
        ),
        findsOneWidget,
        reason: name,
      );
    }
  });

  testWidgets("shows each library's cover, loaded with the session", (
    tester,
  ) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => libraries(['Manga', 'Comics']),
        _ => notFound(),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    expect(
      requestedCovers(server),
      unorderedEquals(['/api/v1/covers/library/1', '/api/v1/covers/library/2']),
    );
    for (final request in server.requests) {
      expect(request.headers['authorization'], 'Bearer session-1');
    }
  });

  testWidgets('says so when there are no libraries', (tester) async {
    await start(tester, bookServer((_) async => libraries([])));
    await tester.pumpAndSettle();

    expect(find.text(english.text('home.empty')), findsOneWidget);
  });

  testWidgets('shows progress while the libraries load', (tester) async {
    final answer = Completer<http.Response>();
    await start(
      tester,
      bookServer(
        (request) => switch (request.url.path) {
          '/api/v1/libraries' => answer.future,
          _ => Future.value(notFound()),
        },
      ),
    );
    await tester.pump();

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(reloadAction(tester), isNull, reason: 'one load at a time');

    answer.complete(libraries(['Manga']));
    await tester.pumpAndSettle();

    expect(find.text('Manga'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(reloadAction(tester), isNotNull);
  });

  testWidgets('Reload loads the list again and shows the old one meanwhile', (
    tester,
  ) async {
    final second = Completer<http.Response>();
    var calls = 0;
    final server = bookServer(
      (request) => switch (request.url.path) {
        '/api/v1/libraries' =>
          ++calls == 1 ? Future.value(libraries(['Manga'])) : second.future,
        _ => Future.value(notFound()),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(english.text('home.reload')));
    await tester.pump();

    expect(find.text('Manga'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(reloadAction(tester), isNull, reason: 'one load at a time');

    second.complete(libraries(['Manga', 'Comics']));
    await tester.pumpAndSettle();

    expect(find.text('Comics'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(requestedPaths(server), ['/api/v1/libraries', '/api/v1/libraries']);
  });

  testWidgets('says why the libraries didn\'t load, with Reload under it', (
    tester,
  ) async {
    var calls = 0;
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' =>
          ++calls == 1 ? http.Response('', 503) : libraries(['Manga']),
        _ => notFound(),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    expect(find.text(english.text('connection.unreachable')), findsOneWidget);
    expect(find.text('Manga'), findsNothing);

    await tester.tap(
      find.widgetWithText(FilledButton, english.text('home.reload')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Manga'), findsOneWidget);
    expect(find.text(english.text('connection.unreachable')), findsNothing);
    expect(requestedPaths(server), hasLength(2));
  });

  testWidgets('shows the reason the server gives for refusing', (tester) async {
    await start(
      tester,
      bookServer((_) async => jsonAnswer({'error': 'internal_error'}, 500)),
    );
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.internal_error')), findsOneWidget);
  });

  testWidgets('renews a session token about to run out before loading', (
    tester,
  ) async {
    final store = signedInStore(sessionLasts: const Duration(seconds: 30));
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/auth/refresh' => jsonAnswer(
          tokensJson(session: 'session-2', refresh: 'refresh-2'),
        ),
        '/api/v1/libraries' => libraries(['Manga']),
        _ => notFound(),
      },
    );
    await start(tester, server, store);
    await tester.pumpAndSettle();

    expect(find.text('Manga'), findsOneWidget);
    expect(requestedPaths(server), [
      '/api/v1/auth/refresh',
      '/api/v1/libraries',
    ]);
    expect(server.requests.first.headers['authorization'], 'Bearer refresh-1');
    expect(server.requests[1].headers['authorization'], 'Bearer session-2');
    expect(store.connection?.tokens?.sessionToken, 'session-2');
  });

  testWidgets('a session the server ended leads to the login screen', (
    tester,
  ) async {
    final store = signedInStore();
    final server = bookServer(
      (_) async => jsonAnswer({'error': 'unauthorized'}, 401),
    );
    await start(tester, server, store);
    await tester.pumpAndSettle();

    expect(find.text(english.text('login.username_or_email')), findsOneWidget);
    expect(find.text(english.text('errors.unauthorized')), findsOneWidget);
    expect(requestedPaths(server), [
      '/api/v1/libraries',
      '/api/v1/auth/refresh',
    ]);
    expect(store.connection?.tokens, isNull);
  });

  testWidgets('signing out leads back to the login screen', (tester) async {
    final store = signedInStore();
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => libraries(['Manga']),
        '/api/v1/auth/logout' => http.Response('', 204),
        _ => notFound(),
      },
    );
    await start(tester, server, store);
    await tester.pumpAndSettle();
    expect(find.text(english.text('home.title')), findsOneWidget);

    await chooseInUserMenu(tester, english, 'menu.sign_out');
    await tester.pumpAndSettle();

    expect(find.text(english.text('login.username_or_email')), findsOneWidget);
    expect(store.connection?.tokens, isNull);
    expect(store.connection?.deviceId, 'device-1');
    expect(requestedPaths(server), [
      '/api/v1/libraries',
      '/api/v1/auth/logout',
    ]);
    expect(server.requests.last.headers['authorization'], 'Bearer refresh-1');
  });

  testWidgets('a list that arrives after signing out is dropped', (
    tester,
  ) async {
    final answer = Completer<http.Response>();
    final server = bookServer(
      (request) => switch (request.url.path) {
        '/api/v1/libraries' => answer.future,
        _ => Future.value(http.Response('', 204)),
      },
    );
    await start(tester, server);
    await tester.pump();

    await chooseInUserMenu(tester, english, 'menu.sign_out');
    await tester.pumpAndSettle();
    answer.complete(libraries(['Manga']));
    await tester.pumpAndSettle();

    expect(find.text(english.text('login.username_or_email')), findsOneWidget);
    expect(find.text('Manga'), findsNothing);
  });

  testWidgets("a tap on a library opens its series under the library's name", (
    tester,
  ) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => libraries(['Manga', 'Comics']),
        '/api/v1/libraries/2/series' => jsonAnswer([]),
        _ => notFound(),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    await tester.tap(cardNamed('Comics'));
    await tester.pumpAndSettle();

    expect(find.byType(SeriesScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Comics'), findsOneWidget);
    expect(requestedPaths(server), [
      '/api/v1/libraries',
      '/api/v1/libraries/2/tags',
      '/api/v1/libraries/2/series',
    ]);
  });

  testWidgets(
    'a library shows the share of its books read as a bar, a check once all are',
    (tester) async {
      final server = bookServer(
        (request) async => switch (request.url.path) {
          '/api/v1/libraries' => libraries(
            ['Manga', 'Comics', 'Fresh', 'Empty'],
            bookCounts: {'Manga': 10, 'Comics': 4, 'Fresh': 3},
            finishedCounts: {'Manga': 4, 'Comics': 4},
          ),
          _ => notFound(),
        },
      );
      await start(tester, server);
      await tester.pumpAndSettle();

      Finder onCard(String name, Finder finder) =>
          find.descendant(of: cardNamed(name), matching: finder);
      final bar = find.byType(LinearProgressIndicator);
      final check = find.byIcon(Icons.check);
      expect(
        tester.widget<LinearProgressIndicator>(onCard('Manga', bar)).value,
        0.4,
      );
      expect(onCard('Comics', check), findsOneWidget);
      expect(onCard('Comics', bar), findsNothing);
      for (final unread in ['Fresh', 'Empty']) {
        expect(onCard(unread, bar), findsNothing, reason: unread);
        expect(onCard(unread, check), findsNothing, reason: unread);
      }
    },
  );

  testWidgets('Continue reading is the first card and Plan to read the second, each its icon in place of a '
      'cover, and the top bar has no Continue reading', (tester) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => libraries(['Manga', 'Comics']),
        _ => notFound(),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    final continueReading = cardNamed(english.text('home.continue_reading'));
    final planToRead = cardNamed(english.text('home.plan_to_read'));
    expect(continueReading, findsOneWidget);
    expect(planToRead, findsOneWidget);
    final first = tester.getTopLeft(continueReading);
    final second = tester.getTopLeft(planToRead);
    expect(first.dy, second.dy, reason: 'in the first row');
    expect(first.dx, lessThan(second.dx));
    expect(
      [
        for (final card in tester.widgetList<CoverCard>(find.byType(CoverCard)))
          card.name,
      ].indexOf('Manga'),
      greaterThan(1),
      reason: 'before the libraries',
    );
    expect(
      find.descendant(of: planToRead, matching: find.byIcon(Icons.bookmark)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: planToRead, matching: find.byType(Cover)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: continueReading,
        matching: find.byType(ShortcutCover),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: continueReading, matching: find.byType(Cover)),
      findsNothing,
    );
    expect(
      requestedCovers(server),
      unorderedEquals(['/api/v1/covers/library/1', '/api/v1/covers/library/2']),
      reason: 'a shortcut asks the server for no cover',
    );
    expect(find.byTooltip(english.text('home.continue_reading')), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byIcon(Icons.auto_stories),
      ),
      findsNothing,
    );
    expect(requestedPaths(server), ['/api/v1/libraries']);
  });

  testWidgets('Downloads is the fourth card, after the two plans and before the libraries, and opens '
      'the downloaded books without asking the server', (tester) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => libraries(['Manga']),
        _ => notFound(),
      },
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    expect(
      [
        for (final card in tester.widgetList<CoverCard>(find.byType(CoverCard)))
          card.name,
      ],
      [
        english.text('home.continue_reading'),
        english.text('home.plan_to_read'),
        english.text('home.plan_to_watch'),
        english.text('home.downloads'),
        english.text('music.playlists'),
        'Manga',
      ],
    );
    final downloads = cardNamed(english.text('home.downloads'));
    expect(
      find.descendant(
        of: downloads,
        matching: find.byIcon(Icons.download_for_offline),
      ),
      findsOneWidget,
    );

    await tester.tap(downloads);
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(AppBar, english.text('home.downloads')),
      findsOneWidget,
    );
    expect(find.text(english.text('home.downloads_empty')), findsOneWidget);
    expect(requestedPaths(server), ['/api/v1/libraries']);
  });

  testWidgets(
    'Continue reading opens the started books with the sidebar; back, the libraries load again',
    (tester) async {
      final server = bookServer(
        (request) async => switch (request.url.path) {
          '/api/v1/libraries' => libraries(['Manga']),
          '/api/v1/books/started' => jsonAnswer([]),
          _ => notFound(),
        },
      );
      int loads(String path) =>
          requestedPaths(server).where((asked) => asked == path).length;
      await start(tester, server);
      await tester.pumpAndSettle();

      await tester.tap(cardNamed(english.text('home.continue_reading')));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AppBar, english.text('home.continue_reading')),
        findsOneWidget,
      );
      expect(loads('/api/v1/books/started'), 1);
      expect(find.byType(BackButton), findsOneWidget);

      await tester.tap(find.byTooltip(english.text('menu.libraries')));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(ListTile, 'Manga'),
        findsOneWidget,
        reason: 'the libraries the grid loaded',
      );
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.text('Manga'), findsOneWidget);
      expect(loads('/api/v1/libraries'), 2);
    },
  );

  /// Starts the app signed in as [server]'s admin, the libraries on screen.
  Future<void> startAsAdmin(WidgetTester tester, ManageServer server) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server.fake,
      followAccount: true,
    );
    await tester.pumpAndSettle();
  }

  /// Long-presses the card [name] and chooses Edit in its menu.
  Future<void> edit(WidgetTester tester, String name) async {
    await tester.longPress(cardNamed(name));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('manage.edit_library')));
    await tester.pumpAndSettle();
  }

  Finder inSnackBar(String text) =>
      find.descendant(of: find.byType(SnackBar), matching: find.text(text));

  testWidgets(
    "an admin's long press on a library offers its reading modes and Edit, which opens its form",
    (tester) async {
      await startAsAdmin(
        tester,
        ManageServer(libraries: [libraryJson(1, 'Manga', type: 'manga')]),
      );
      await tester.longPress(cardNamed('Manga'));
      await tester.pumpAndSettle();
      expect(find.text(english.text('reader.mode_rtl')), findsOneWidget);

      await tester.tap(find.text(english.text('manage.edit_library')));
      await tester.pumpAndSettle();

      expect(find.byType(LibraryFormScreen), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Manga'), findsOneWidget);
    },
  );

  testWidgets("a member's long press on a library offers its reading modes, "
      'without Edit', (tester) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/account' => jsonAnswer({
          'id': 2,
          'username': 'bob',
          'email': 'bob@example.com',
          'email_verified': true,
          'role': 'member',
          'created_at': 1700000000,
          'last_login': null,
        }),
        '/api/v1/libraries' => libraries(['Manga']),
        _ => notFound(),
      },
    );
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      followAccount: true,
    );
    await tester.pumpAndSettle();

    await tester.longPress(cardNamed('Manga'));
    await tester.pumpAndSettle();

    for (final key in [
      'reader.mode',
      'reader.mode_rtl',
      'reader.mode_ltr',
      'reader.mode_continuous',
      'reader.mode_default',
    ]) {
      expect(find.text(english.text(key)), findsOneWidget, reason: key);
    }
    expect(find.text(english.text('manage.edit_library')), findsNothing);
  });

  /// A server whose libraries "Manga" (1) and "Comics" (2) carry the modes stored for them, which
  /// PUT and DELETE on their reading mode change — unless [refusal] answers those instead.
  FakeServer modesServer({
    Map<int, String> modes = const {},
    http.Response? refusal,
  }) {
    final stored = {...modes};
    return bookServer((request) async {
      final path = request.url.path;
      if (path == '/api/v1/libraries') {
        return jsonAnswer([
          for (final (id, name) in [(1, 'Manga'), (2, 'Comics')])
            {
              'id': id,
              'name': name,
              'series_count': 1,
              'reading_mode': stored[id],
            },
        ]);
      }
      final match = RegExp(r'^/api/v1/libraries/(\d+)/reading_mode$')
          .firstMatch(path);
      if (match == null) {
        return notFound();
      }
      if (refusal != null) {
        return refusal;
      }
      final id = int.parse(match[1]!);
      if (request.method == 'DELETE') {
        stored.remove(id);
        return http.Response('', 204);
      }
      final body = jsonDecode(request.body) as Map<String, Object?>;
      stored[id] = body['mode']! as String;
      return jsonAnswer(body);
    });
  }

  /// The labels of the open menu's ticked entries.
  List<String> ticked(WidgetTester tester) => [
    for (final item in tester.widgetList<CheckedPopupMenuItem<Object?>>(
      find.byWidgetPredicate(
        (widget) => widget is CheckedPopupMenuItem && widget.checked,
      ),
    ))
      (item.child! as Text).data!,
  ];

  /// Long-presses the card [name], so its menu opens.
  Future<void> openMenu(WidgetTester tester, String name) async {
    // The shortcuts push the libraries down, where a snack bar can lie over them.
    await tester.ensureVisible(cardNamed(name));
    await tester.pumpAndSettle();
    await tester.longPress(cardNamed(name));
    await tester.pumpAndSettle();
  }

  /// Chooses the entry [key] names in the open menu.
  Future<void> choose(WidgetTester tester, String key) async {
    await tester.tap(find.text(english.text(key)));
    await tester.pumpAndSettle();
  }

  List<String> modeRequests(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path.endsWith('/reading_mode'))
        '${request.method} ${request.url.path} ${request.body}'.trim(),
  ];

  testWidgets(
    "a library's own mode is ticked in its menu, and Default while it has none",
    (tester) async {
      await start(tester, modesServer(modes: {1: 'rtl'}));
      await tester.pumpAndSettle();

      await openMenu(tester, 'Manga');
      expect(ticked(tester), [english.text('reader.mode_rtl')]);
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();

      await openMenu(tester, 'Comics');
      expect(ticked(tester), [english.text('reader.mode_default')]);
    },
  );

  testWidgets('a mode chosen is saved for the library and then ticked; Default takes it off, and the tick '
      'chosen already sends nothing', (tester) async {
    final server = modesServer();
    await start(tester, server);
    await tester.pumpAndSettle();

    await openMenu(tester, 'Manga');
    await choose(tester, 'reader.mode_continuous');
    await openMenu(tester, 'Manga');
    expect(ticked(tester), [english.text('reader.mode_continuous')]);
    await choose(tester, 'reader.mode_default');
    await openMenu(tester, 'Manga');
    expect(ticked(tester), [english.text('reader.mode_default')]);
    await choose(tester, 'reader.mode_default');

    expect(modeRequests(server), [
      'PUT /api/v1/libraries/1/reading_mode {"mode":"continuous"}',
      'DELETE /api/v1/libraries/1/reading_mode',
    ]);
  });

  testWidgets('a mode the server refuses says so, and the tick stays', (
    tester,
  ) async {
    final server = modesServer(
      refusal: jsonAnswer({'error': 'internal_error'}, 500),
    );
    await start(tester, server);
    await tester.pumpAndSettle();

    await openMenu(tester, 'Manga');
    await choose(tester, 'reader.mode_rtl');

    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(english.text('reader.mode_not_saved')),
      ),
      findsOneWidget,
    );
    await openMenu(tester, 'Manga');
    expect(ticked(tester), [english.text('reader.mode_default')]);
  });

  testWidgets(
    'a library gone since the list loaded says so, and the libraries load again',
    (tester) async {
      final server = ManageServer(
        libraries: [libraryJson(1, 'Manga'), libraryJson(2, 'Comics')],
      );
      await startAsAdmin(tester, server);
      server.libraries.removeWhere((one) => one['id'] == 1);

      await edit(tester, 'Manga');

      expect(inSnackBar(english.text('errors.not_found')), findsOneWidget);
      expect(find.byType(LibraryFormScreen), findsNothing);
      expect(cardNamed('Manga'), findsNothing);
      expect(cardNamed('Comics'), findsOneWidget);
    },
  );

  testWidgets("a library that can't be fetched for its form says why", (
    tester,
  ) async {
    final server = ManageServer(libraries: [libraryJson(1, 'Manga')]);
    await startAsAdmin(tester, server);
    server.refuse = (request) =>
        request.url.path == '/api/v1/libraries' ? http.Response('', 503) : null;

    await edit(tester, 'Manga');

    expect(inSnackBar(english.text('connection.unreachable')), findsOneWidget);
    expect(find.byType(LibraryFormScreen), findsNothing);
  });

  group('offline', () {
    var offline = false;
    setUp(() => offline = false);

    /// [downloadsServer], which can't be reached while [offline].
    FakeServer server() => downloadsServer(
      answer: (request) async {
        if (offline) {
          throw http.ClientException('Connection refused');
        }
        return null;
      },
    );

    /// Loads the libraries again, now that the server can't be reached.
    Future<void> goOffline(WidgetTester tester) async {
      offline = true;
      await tester.tap(find.byTooltip(english.text('home.reload')));
      await tester.pumpAndSettle();
    }

    /// The Reload button under why the libraries didn't load.
    Finder reload() =>
        find.widgetWithText(FilledButton, english.text('home.reload'));

    testWidgets(
      'with nothing downloaded it says why, with Reload under it and no card',
      (tester) async {
        await pumpAppWithDownloads(
          tester,
          catalog: english,
          server: server(),
          root: downloadsFolder(),
        );
        await goOffline(tester);

        expect(
          find.text(english.text('connection.unreachable')),
          findsOneWidget,
        );
        expect(reload(), findsOneWidget);
        expect(find.byType(CoverCard), findsNothing);
      },
    );

    testWidgets('with books downloaded, the Downloads card lies under why and Reload, and opens them with no '
        'sidebar, asking the server nothing', (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final served = server();
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: served,
        root: downloadsFolder(),
      );
      await downloadNow(tester, downloads, [berserkBooks.first]);
      await goOffline(tester);

      final why = find.text(english.text('connection.unreachable'));
      final card = cardNamed(english.text('home.downloads'));
      expect(
        [
          for (final card in tester.widgetList<CoverCard>(
            find.byType(CoverCard),
          ))
            card.name,
        ],
        [english.text('home.downloads')],
      );
      expect(
        tester.getBottomLeft(why).dy,
        lessThan(tester.getTopLeft(reload()).dy),
      );
      expect(
        tester.getBottomLeft(reload()).dy,
        lessThan(tester.getTopLeft(card).dy),
      );
      expect(
        find.descendant(
          of: card,
          matching: find.byIcon(Icons.download_for_offline),
        ),
        findsOneWidget,
      );

      final asked = served.requests.length;
      await tester.tap(card);
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(AppBar, english.text('home.downloads')),
        findsOneWidget,
      );
      expect(cardNamed('Berserk'), findsOneWidget);
      expect(find.byType(LibrarySidebar), findsNothing);
      expect(find.byTooltip(english.text('menu.libraries')), findsNothing);
      expect(served.requests.skip(asked), isEmpty);
    });

    testWidgets('once the libraries load again, a place reached offline goes to the server with when it was '
        'reached', (tester) async {
      final served = server();
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: served,
        root: downloadsFolder(),
      );
      await downloadNow(tester, downloads, [berserkBooks.first]);
      await goOffline(tester);
      final reached = DateTime.utc(2026, 12, 1, 9);
      downloads.reached(7, (position: 2, total: 2), at: reached);
      await tester.pumpAndSettle();
      bool sent(http.Request request) =>
          request.url.path == '/api/v1/books/7/progress';
      expect(served.requests.where(sent), isEmpty);

      offline = false;
      await tester.tap(reload());
      await tester.pumpAndSettle();

      expect(cardNamed('Manga'), findsOneWidget);
      final paths = requestedPaths(served);
      expect(
        paths.indexOf('/api/v1/books/7/progress'),
        greaterThan(paths.lastIndexOf('/api/v1/libraries')),
      );
      final send = served.requests.singleWhere(sent);
      expect(send.method, 'PATCH');
      expect(jsonDecode(send.body), {
        'position': 2,
        'total': 2,
        'read_at': reached.millisecondsSinceEpoch ~/ 1000,
      });
      expect(downloads.progressOf(7).place, (position: 2, total: 2));
      await runFilesUntil(tester, () => false);
    });
  });
}
