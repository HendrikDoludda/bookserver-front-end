import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/search_screen.dart';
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
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// A series as a search finds it, in the libraries [libraryIds].
  Map<String, Object?> seriesJson(
    int id,
    String name, {
    List<int> libraryIds = const [3],
    int bookCount = 3,
  }) => {
    'id': id,
    'name': name,
    'start_release_year': null,
    'end_release_year': null,
    'book_count': bookCount,
    'finished_count': 0,
    'score': null,
    'initial': name[0],
    'library_ids': libraryIds,
  };

  /// A book as a search finds it: volume [volume] of [seriesName].
  Map<String, Object?> bookJson(int id, int volume, String seriesName) => {
    'id': id,
    'title': seriesName,
    'display_title': null,
    'author': 'Unknown Author',
    'format': 'cbz',
    'tags': <String>[],
    'has_description': false,
    'language': null,
    'page_count': null,
    'word_count': null,
    'series': 5,
    'volume_number': volume,
    'chapter_number': null,
    'page_number': null,
    'last_modified': null,
    'file_size': null,
    'series_name': seriesName,
    'progress': {'position': null, 'total': null, 'finished': false},
  };

  http.Response found({
    List<Map<String, Object?>> series = const [],
    List<Map<String, Object?>> books = const [],
  }) => jsonAnswer({'series': series, 'books': books});

  /// A server whose library "Manga" (id 3) holds Berserk (id 4), at volume 2 for the user, and
  /// whose searches [answer] answers by their query.
  FakeServer searchServer(
    Future<http.Response> Function(String query) answer,
  ) => bookServer(
    (request) => switch (request.url.path) {
      '/api/v1/libraries' => Future.value(
        jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
      ),
      '/api/v1/libraries/3/series' => Future.value(
        jsonAnswer([
          {'id': 4, 'name': 'Berserk', 'book_count': 3},
        ]),
      ),
      '/api/v1/series/4' => Future.value(
        jsonAnswer({'id': 4, 'name': 'Berserk', 'book_count': 3}),
      ),
      '/api/v1/series/4/books' => Future.value(jsonAnswer([])),
      '/api/v1/series/4/current_book' => Future.value(
        jsonAnswer({
          'id': 8,
          'title': 'Berserk',
          'display_title': null,
          'author': 'Unknown Author',
          'format': 'cbz',
          'tags': <String>[],
          'has_description': false,
          'language': null,
          'page_count': null,
          'word_count': null,
          'series': 4,
          'volume_number': 2,
          'chapter_number': null,
          'page_number': null,
          'last_modified': null,
          'file_size': null,
          'progress': {'position': 3, 'total': 10, 'finished': false},
        }),
      ),
      '/api/v1/search' => answer(request.url.queryParameters['query']!),
      _ => Future.value(notFound()),
    },
  );

  List<String> searched(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path == '/api/v1/search')
        request.url.queryParameters['query']!,
  ];

  /// Starts the app signed in and opens Search from the libraries' top bar.
  Future<void> openSearch(WidgetTester tester, FakeServer server) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(english.text('browse.search')));
    await tester.pumpAndSettle();
  }

  /// Types [query] and lets the pause pass, which searches it.
  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  String volume(int number) =>
      english.text('browse.volume', {'number': number});

  testWidgets('the libraries open Search, its field ready to type in', (
    tester,
  ) async {
    await openSearch(tester, searchServer((_) async => found()));

    expect(find.byType(SearchScreen), findsOneWidget);
    expect(find.text(english.text('browse.search_field')), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).autofocus, isTrue);
  });

  testWidgets('a search waits for a pause in typing and asks once', (
    tester,
  ) async {
    final server = searchServer((_) async => found());
    await openSearch(tester, server);

    await tester.enterText(find.byType(TextField), 'ber');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextField), ' berserk ');
    await tester.pump(const Duration(milliseconds: 200));
    expect(searched(server), isEmpty, reason: 'still typing');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(searched(server), ['berserk']);
  });

  testWidgets(
    'the series and the books it found show under their headings, a book with its series',
    (tester) async {
      await openSearch(
        tester,
        searchServer(
          (_) async => found(
            series: [seriesJson(4, 'Berserk')],
            books: [bookJson(7, 4, 'Harry Potter')],
          ),
        ),
      );

      await search(tester, 'miura');

      for (final text in [
        english.text('browse.search_series'),
        english.text('browse.search_books'),
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(
        find.descendant(
          of: cardNamed('Berserk'),
          matching: find.text(english.plural('browse.book_count', 3)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cardNamed(volume(4)),
          matching: find.text('Harry Potter'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.text(english.text('browse.search_series'))).dy,
        lessThan(
          tester.getTopLeft(find.text(english.text('browse.search_books'))).dy,
        ),
      );
    },
  );

  testWidgets('a section without anything found is left out', (tester) async {
    await openSearch(
      tester,
      searchServer((_) async => found(books: [bookJson(7, 4, 'Harry Potter')])),
    );

    await search(tester, 'goblet');

    expect(find.text(english.text('browse.search_series')), findsNothing);
    expect(find.text(english.text('browse.search_books')), findsOneWidget);
  });

  testWidgets('a search that finds nothing says so', (tester) async {
    await openSearch(tester, searchServer((_) async => found()));

    await search(tester, 'zzz');

    expect(find.text(english.text('browse.search_none')), findsOneWidget);
  });

  testWidgets('the answer to an older search is dropped', (tester) async {
    final older = Completer<http.Response>();
    await openSearch(
      tester,
      searchServer(
        (query) => query == 'ber'
            ? older.future
            : Future.value(found(series: [seriesJson(4, 'Berserk')])),
      ),
    );

    await tester.enterText(find.byType(TextField), 'ber');
    await tester.pump(const Duration(milliseconds: 300));
    await search(tester, 'berserk');
    older.complete(found(series: [seriesJson(9, 'Bernard')]));
    await tester.pumpAndSettle();

    expect(cardNamed('Berserk'), findsOneWidget);
    expect(cardNamed('Bernard'), findsNothing);
  });

  testWidgets('emptying the field takes the results away and asks nothing', (
    tester,
  ) async {
    final server = searchServer(
      (_) async => found(series: [seriesJson(4, 'Berserk')]),
    );
    await openSearch(tester, server);
    await search(tester, 'berserk');

    await search(tester, '   ');

    expect(cardNamed('Berserk'), findsNothing);
    expect(find.text(english.text('browse.search_none')), findsNothing);
    expect(searched(server), ['berserk']);
  });

  testWidgets('a search that fails says why', (tester) async {
    await openSearch(
      tester,
      searchServer((_) async => jsonAnswer({'error': 'internal_error'}, 500)),
    );

    await search(tester, 'berserk');

    expect(find.text(english.text('errors.internal_error')), findsOneWidget);
  });

  testWidgets(
    'a series opens in the first of its libraries the app knows, and the search runs again after',
    (tester) async {
      final server = searchServer(
        (_) async => found(
          series: [
            seriesJson(4, 'Berserk', libraryIds: [8, 3]),
          ],
        ),
      );
      await openSearch(tester, server);
      await search(tester, 'berserk');

      await tester.tap(cardNamed('Berserk'));
      await tester.pumpAndSettle();

      final books = tester.widget<BooksScreen>(find.byType(BooksScreen));
      expect((books.library.id, books.series.id), (3, 4));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(searched(server), ['berserk', 'berserk']);
    },
  );

  testWidgets('a series in no library the app knows says so', (tester) async {
    await openSearch(
      tester,
      searchServer(
        (_) async => found(
          series: [
            seriesJson(4, 'Berserk', libraryIds: [8]),
          ],
        ),
      ),
    );
    await search(tester, 'berserk');

    await tester.tap(cardNamed('Berserk'));
    await tester.pumpAndSettle();

    expect(find.byType(BooksScreen), findsNothing);
    expect(find.text(english.text('errors.not_found')), findsOneWidget);
  });

  testWidgets("a found series' Continue opens the book the user is on, and the search runs "
      'again once the reader closes', (tester) async {
    final server = searchServer(
      (_) async => found(series: [seriesJson(4, 'Berserk')]),
    );
    await openSearch(tester, server);
    await search(tester, 'berserk');

    await tester.tap(find.byTooltip(english.text('browse.continue_series')));
    await tester.pumpAndSettle();

    expect(find.byType(PageReader), findsOneWidget);
    expect(requestedPaths(server), contains('/api/v1/series/4/current_book'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(searched(server), ['berserk', 'berserk']);
  });

  testWidgets('a book opens in its reader', (tester) async {
    await openSearch(
      tester,
      searchServer((_) async => found(books: [bookJson(7, 4, 'Harry Potter')])),
    );
    await search(tester, 'goblet');

    await tester.tap(cardNamed(volume(4)));
    await tester.pumpAndSettle();

    expect(find.byType(PageReader), findsOneWidget);
  });

  testWidgets(
    "a library's series open Search too, and it opens a series in their library without asking for the libraries",
    (tester) async {
      final server = searchServer(
        (_) async => found(series: [seriesJson(4, 'Berserk')]),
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
      int libraryLoads() => server.requests
          .where((request) => request.url.path == '/api/v1/libraries')
          .length;
      final before = libraryLoads();

      await tester.tap(find.byTooltip(english.text('browse.search')));
      await tester.pumpAndSettle();
      await search(tester, 'berserk');
      await tester.tap(cardNamed('Berserk'));
      await tester.pumpAndSettle();

      expect(find.byType(BooksScreen), findsOneWidget);
      expect(libraryLoads(), before);
    },
  );

  testWidgets(
    "a member's long press on a found series puts it on the plan, and the search runs again",
    (tester) async {
      final server = bookServer(
        (request) async => switch ((request.method, request.url.path)) {
          ('GET', '/api/v1/libraries') => jsonAnswer([
            {'id': 3, 'name': 'Manga', 'series_count': 1},
          ]),
          ('GET', '/api/v1/search') => found(
            series: [
              {...seriesJson(4, 'Berserk'), 'planned': false},
            ],
          ),
          ('PUT', '/api/v1/series/4/planned') => http.Response('', 204),
          _ => notFound(),
        },
      );
      await openSearch(tester, server);
      await search(tester, 'berserk');

      await tester.longPress(cardNamed('Berserk'));
      await tester.pumpAndSettle();
      expect(find.text(english.text('manage.edit_series')), findsNothing);
      await tester.tap(find.text(english.text('browse.plan_add')));
      await tester.pumpAndSettle();

      expect(
        [
          for (final request in server.requests)
            if (request.method != 'GET')
              '${request.method} ${request.url.path}',
        ],
        ['PUT /api/v1/series/4/planned'],
      );
      expect(searched(server), ['berserk', 'berserk']);
    },
  );

  testWidgets(
    'a downloaded book and its series show their marks among the results',
    (tester) async {
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: downloadsServer(
          answer: (request) async => request.url.path == '/api/v1/search'
              ? found(
                  series: [
                    seriesJson(2, 'Berserk', libraryIds: [1]),
                  ],
                  books: [
                    for (final book in berserkBooks)
                      {...book.listed, 'series_name': 'Berserk'},
                  ],
                )
              : null,
        ),
        root: downloadsFolder(),
      );
      await downloadNow(tester, downloads, [berserkBooks.first]);

      await tester.tap(find.byTooltip(english.text('browse.search')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'berserk');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // Each book's card says its series' name too.
      Finder mark(String name) => find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is CoverCard && widget.name == name,
        ),
        matching: find.byIcon(Icons.download_done),
      );
      expect(mark('Berserk'), findsOneWidget);
      expect(
        mark(english.text('browse.volume', {'number': 1})),
        findsOneWidget,
      );
      expect(mark(english.text('browse.volume', {'number': 2})), findsNothing);
    },
  );
}
