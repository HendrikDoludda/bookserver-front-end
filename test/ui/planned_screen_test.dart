import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/planned_screen.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/downloads_server.dart';
import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  // Every test asks the same server for the same covers: none may come from a test before.
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// A series as `GET /api/v1/series/planned` sends one: on the plan, in [libraryIds].
  Map<String, Object?> plannedJson(
    int id,
    String name, {
    List<int> libraryIds = const [1],
    int bookCount = 1,
  }) => {
    'id': id,
    'name': name,
    'start_release_year': null,
    'end_release_year': null,
    'book_count': bookCount,
    'finished_count': 0,
    'score': null,
    'initial': name[0],
    'planned': true,
    'library_ids': libraryIds,
  };

  /// A server with the libraries "Manga" (1) and "Comics" (2) whose plan is [planned]: taking a
  /// series off removes it there, unless [refuse], which answers every change with a 500. A
  /// series' own answer and its books are empty, its current book volume 2 of Monster; the user
  /// is an admin, should the app ask.
  FakeServer planServer(
    List<Map<String, Object?>> planned, {
    bool refuse = false,
  }) => bookServer(
    (request) async => switch ((request.method, request.url.pathSegments)) {
      ('GET', [_, _, 'account']) => jsonAnswer({
        'id': 1,
        'username': 'alice',
        'email': 'alice@example.com',
        'email_verified': true,
        'role': 'admin',
        'created_at': 1700000000,
        'last_login': null,
      }),
      ('GET', [_, _, 'libraries']) => jsonAnswer([
        {'id': 1, 'name': 'Manga', 'series_count': 1},
        {'id': 2, 'name': 'Comics', 'series_count': 1},
      ]),
      ('GET', [_, _, 'series', 'planned']) => jsonAnswer(planned),
      ('PUT' || 'DELETE', [_, _, 'series', _, 'planned']) when refuse =>
        jsonAnswer({'error': 'internal_error'}, 500),
      ('DELETE', [_, _, 'series', final id, 'planned']) => () {
        planned.removeWhere((one) => '${one['id']}' == id);
        return http.Response('', 204);
      }(),
      ('GET', [_, _, 'series', final id]) => jsonAnswer({
        'id': int.parse(id),
        'name': 'planned',
        'book_count': 0,
        'planned': true,
      }),
      ('GET', [_, _, 'series', _, 'books']) => jsonAnswer([]),
      ('GET', [_, _, 'series', _, 'current_book']) => jsonAnswer({
        'id': 8,
        'title': 'Monster',
        'display_title': null,
        'author': 'Unknown Author',
        'format': 'cbz',
        'tags': <String>[],
        'has_description': false,
        'language': null,
        'page_count': null,
        'word_count': null,
        'series': 5,
        'volume_number': 2,
        'chapter_number': null,
        'page_number': null,
        'last_modified': null,
        'file_size': null,
        'progress': {'position': 3, 'total': 10, 'finished': false},
      }),
      _ => notFound(),
    },
  );

  /// Makes the window [width] wide; the test window is 800 wide otherwise.
  void windowWidth(WidgetTester tester, double width) {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Starts the app signed in and opens Plan to read from its card on the library grid; the user
  /// counts as no admin, unless [followAccount].
  Future<void> openPlanned(
    WidgetTester tester,
    FakeServer server, {
    bool followAccount = false,
  }) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      followAccount: followAccount,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed(english.text('home.plan_to_read')));
    await tester.pumpAndSettle();
  }

  int plannedLoads(FakeServer server) =>
      requestedPaths(server)
          .where((path) => path == '/api/v1/series/planned')
          .length;

  testWidgets(
    'lists the planned series in the order the server sends, each with its number of books',
    (tester) async {
      final server = planServer([
        plannedJson(5, 'Monster', bookCount: 18),
        plannedJson(4, 'Pluto', bookCount: 8),
      ]);

      await openPlanned(tester, server);

      expect(find.byType(PlannedScreen), findsOneWidget);
      expect(
        find.widgetWithText(AppBar, english.text('home.plan_to_read')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(cardNamed('Monster')).dx,
        lessThan(tester.getTopLeft(cardNamed('Pluto')).dx),
      );
      expect(
        find.descendant(
          of: cardNamed('Monster'),
          matching: find.text(english.plural('browse.book_count', 18)),
        ),
        findsOneWidget,
      );
      expect(plannedLoads(server), 1);
      expect(
        requestedCovers(server),
        containsAll(['/api/v1/covers/series/5', '/api/v1/covers/series/4']),
      );
    },
  );

  testWidgets('says so when no series is planned', (tester) async {
    await openPlanned(tester, planServer([]));

    expect(find.text(english.text('home.plan_empty')), findsOneWidget);
  });

  testWidgets(
    'a tap opens the series in the first of its libraries the app knows; back, the list loads again',
    (tester) async {
      windowWidth(tester, 1000);
      final server = planServer([
        plannedJson(5, 'Monster', libraryIds: [2, 1]),
      ]);
      await openPlanned(tester, server);

      await tester.tap(cardNamed('Monster'));
      await tester.pumpAndSettle();

      expect(find.byType(BooksScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Monster'), findsOneWidget);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Comics'))
            .selected,
        isTrue,
        reason: 'the first of its libraries',
      );
      expect(
        requestedPaths(server).where((path) => path == '/api/v1/libraries'),
        hasLength(1),
        reason: 'the libraries come from the grid',
      );

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(PlannedScreen), findsOneWidget);
      expect(plannedLoads(server), 2);
    },
  );

  testWidgets(
    'a series in no library the app knows loads the libraries, and says so when it is in none',
    (tester) async {
      final server = planServer([
        plannedJson(5, 'Monster', libraryIds: [7]),
      ]);
      await openPlanned(tester, server);

      await tester.tap(cardNamed('Monster'));
      await tester.pumpAndSettle();

      expect(find.byType(BooksScreen), findsNothing);
      expect(find.text(english.text('errors.not_found')), findsOneWidget);
      expect(
        requestedPaths(server).where((path) => path == '/api/v1/libraries'),
        hasLength(2),
      );
    },
  );

  testWidgets(
    'a long press takes a series off the plan, and the list loads again without it',
    (tester) async {
      final server = planServer([
        plannedJson(5, 'Monster'),
        plannedJson(4, 'Pluto'),
      ]);
      await openPlanned(tester, server);

      await tester.longPress(cardNamed('Monster'));
      await tester.pumpAndSettle();
      expect(find.text(english.text('browse.plan_add')), findsNothing);
      expect(
        find.text(english.text('manage.edit_series')),
        findsNothing,
        reason: 'no Edit for a member',
      );
      await tester.tap(find.text(english.text('browse.plan_remove')));
      await tester.pumpAndSettle();

      expect(cardNamed('Monster'), findsNothing);
      expect(cardNamed('Pluto'), findsOneWidget);
      expect(
        [
          for (final request in server.requests)
            if (request.method != 'GET')
              '${request.method} ${request.url.path}',
        ],
        ['DELETE /api/v1/series/5/planned'],
      );
      expect(plannedLoads(server), 2);
    },
  );

  testWidgets('a removal the server refuses says so and keeps the series', (
    tester,
  ) async {
    final server = planServer([plannedJson(5, 'Monster')], refuse: true);
    await openPlanned(tester, server);

    await tester.longPress(cardNamed('Monster'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('browse.plan_remove')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.plan_not_saved')), findsOneWidget);
    expect(cardNamed('Monster'), findsOneWidget);
    expect(plannedLoads(server), 1);
  });

  testWidgets("an admin's long press offers Edit as well", (tester) async {
    await openPlanned(
      tester,
      planServer([plannedJson(5, 'Monster')]),
      followAccount: true,
    );

    await tester.longPress(cardNamed('Monster'));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.plan_remove')), findsOneWidget);
    expect(find.text(english.text('manage.edit_series')), findsOneWidget);
  });

  testWidgets(
    'the sidebar beside the list marks Plan to read, and Back leads to the libraries',
    (tester) async {
      windowWidth(tester, 1000);
      await openPlanned(tester, planServer([plannedJson(5, 'Monster')]));

      final planEntry = find.widgetWithText(
        ListTile,
        english.text('home.plan_to_read'),
      );
      expect(tester.widget<ListTile>(planEntry).selected, isTrue);
      expect(
        tester
            .widget<ListTile>(
              find.widgetWithText(
                ListTile,
                english.text('home.continue_reading'),
              ),
            )
            .selected,
        isFalse,
      );

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PlannedScreen), findsNothing);
      expect(find.text(english.text('home.title')), findsOneWidget);
    },
  );

  testWidgets("a series with a downloaded book shows its mark", (tester) async {
    final downloads = await pumpAppWithDownloads(
      tester,
      catalog: english,
      server: downloadsServer(
        series: {2: 'Berserk', 4: 'Monster'},
        answer: (request) async => request.url.path == '/api/v1/series/planned'
            ? jsonAnswer([
                for (final (id, name) in [(2, 'Berserk'), (4, 'Monster')])
                  {
                    'id': id,
                    'name': name,
                    'book_count': 2,
                    'library_ids': [1],
                  },
              ])
            : null,
      ),
      root: downloadsFolder(),
    );
    await downloadNow(tester, downloads, [berserkBooks.first]);

    await tester.tap(cardNamed(english.text('home.plan_to_read')));
    await tester.pumpAndSettle();

    Finder mark(String name) => find.descendant(
      of: cardNamed(name),
      matching: find.byIcon(Icons.download_done),
    );
    expect(mark('Berserk'), findsOneWidget);
    expect(mark('Monster'), findsNothing);
  });

  testWidgets("a planned series' Continue opens the book the user is on", (
    tester,
  ) async {
    final server = planServer([plannedJson(5, 'Monster')]);
    await openPlanned(tester, server);

    await tester.tap(find.byTooltip(english.text('browse.continue_series')));
    await tester.pumpAndSettle();

    expect(find.byType(PageReader), findsOneWidget);
    expect(find.byType(BooksScreen), findsNothing);
    expect(requestedPaths(server), contains('/api/v1/series/5/current_book'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      plannedLoads(server),
      2,
      reason: 'loaded again once the reader closes',
    );
  });
}
