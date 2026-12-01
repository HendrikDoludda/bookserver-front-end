import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/settings_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/fake_server.dart';
import '../support/memory_preferences_store.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  // Every test asks the same server for the same covers: none may come from a test before.
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// A book exactly as `GET /api/v1/series/{id}/books` sends one, with the user's [progress] in
  /// it.
  Map<String, Object?> bookJson(
    int id, {
    String title = 'Alpha',
    int? volume,
    num? chapter,
    String format = 'cbz',
    bool hasDescription = false,
    Map<String, Object?> progress = const {
      'position': null,
      'total': null,
      'finished': false,
    },
  }) => {
    'id': id,
    'title': title,
    'author': 'Unknown Author',
    'format': format,
    'tags': <String>[],
    'has_description': hasDescription,
    'language': null,
    'page_count': null,
    'series': 4,
    'volume_number': volume,
    'chapter_number': chapter,
    'page_number': null,
    'last_modified': 1767225600,
    'file_size': 1024,
    'progress': progress,
  };

  /// A server with the library "Manga" (id 3), its one series "alpha" (id 4), and that series'
  /// books from [answer]; a book marked read or unread goes to [mark], and book 7's own answer
  /// comes from [details]. Nothing has a cover.
  FakeServer alphaServer(
    Future<http.Response> Function() answer, {
    Future<http.Response> Function(http.Request request)? mark,
    Future<http.Response> Function()? details,
  }) => bookServer(
    (request) => switch (request.url.path) {
      '/api/v1/libraries' => Future.value(
        jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
      ),
      '/api/v1/libraries/3/series' => Future.value(
        jsonAnswer([
          {'id': 4, 'name': 'alpha', 'book_count': 1},
        ]),
      ),
      '/api/v1/series/4' => Future.value(
        jsonAnswer({'id': 4, 'name': 'alpha', 'book_count': 1}),
      ),
      '/api/v1/series/4/books' => answer(),
      '/api/v1/books/7' when details != null => details(),
      final path when mark != null && path.endsWith('/progress') => mark(
        request,
      ),
      _ => Future.value(notFound()),
    },
  );

  String volume(int number) =>
      english.text('browse.volume', {'number': number});

  /// The books list's loads [server] got.
  int bookLoads(FakeServer server) => server.requests
      .where((request) => request.url.path == '/api/v1/series/4/books')
      .length;

  Finder onCard(String name, Finder finder) =>
      find.descendant(of: cardNamed(name), matching: finder);

  /// Starts the app signed in, on the device's [preferences], opens the library "Manga" and taps
  /// its series "alpha".
  Future<void> openAlpha(
    WidgetTester tester,
    FakeServer server, {
    Catalog? catalog,
    PreferencesController? preferences,
  }) async {
    await pumpApp(
      tester,
      catalog: catalog ?? english,
      store: signedInStore(),
      server: server,
      preferences: preferences,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Manga'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('alpha'));
  }

  VoidCallback? reloadAction(WidgetTester tester) => tester
      .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.refresh))
      .onPressed;

  testWidgets('a decimal chapter is named as the language writes numbers', (
    tester,
  ) async {
    final german = Catalog.fromJson(
      {
        'browse': {'chapter': 'Kapitel {number}'},
      },
      language: 'de',
      fallback: english,
    );
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, chapter: 1.5)]),
    );

    await openAlpha(tester, server, catalog: german);
    await tester.pumpAndSettle();

    expect(find.text('Kapitel 1,5'), findsOneWidget);
  });

  testWidgets(
    'names each book by its volume and chapter, in the order the server sends',
    (tester) async {
      final server = alphaServer(
        () async => jsonAnswer([
          bookJson(7, volume: 1),
          bookJson(8, volume: 2, chapter: 13),
          bookJson(9, chapter: 12),
          bookJson(10, title: 'Extras'),
        ]),
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      final names = [
        english.text('browse.volume', {'number': 1}),
        english.text('browse.volume_chapter', {'volume': 2, 'chapter': 13}),
        english.text('browse.chapter', {'number': 12}),
        'Extras',
      ];
      final places = [
        for (final name in names) tester.getTopLeft(find.text(name)),
      ];
      for (final (index, place) in places.indexed.skip(1)) {
        final before = places[index - 1];
        expect(
          place.dy > before.dy ||
              (place.dy == before.dy && place.dx > before.dx),
          isTrue,
          reason: '"${names[index]}" comes after "${names[index - 1]}"',
        );
      }
      expect(find.widgetWithText(AppBar, 'alpha'), findsOneWidget);
      final request = server.requests.singleWhere(
        (request) => request.url.path == '/api/v1/series/4/books',
      );
      expect(request.method, 'GET');
      expect(request.headers['authorization'], 'Bearer session-1');
    },
  );

  testWidgets("shows each book's cover", (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1), bookJson(8, volume: 2)]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    expect(
      requestedCovers(server),
      containsAll(['/api/v1/covers/book/7', '/api/v1/covers/book/8']),
    );
  });

  testWidgets("a book's card has nothing under its name", (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1)]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    Finder onBooksScreen(Type type) => find.descendant(
      of: find.byType(BooksScreen),
      matching: find.byType(type),
    );
    expect(tester.widget<CoverCard>(onBooksScreen(CoverCard)).detail, isNull);
    expect(
      tester.widget<CoverGrid>(onBooksScreen(CoverGrid)).withDetail,
      isFalse,
      reason: 'no room kept for a line that never shows',
    );
  });

  testWidgets('says so when the series has no books', (tester) async {
    await openAlpha(tester, alphaServer(() async => jsonAnswer([])));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.books_empty')), findsOneWidget);
  });

  testWidgets('shows progress while the books load', (tester) async {
    final answer = Completer<http.Response>();
    await openAlpha(tester, alphaServer(() => answer.future));
    await finishTransition(tester);

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(reloadAction(tester), isNull, reason: 'one load at a time');

    answer.complete(jsonAnswer([bookJson(7, volume: 1)]));
    await tester.pumpAndSettle();

    expect(
      find.text(english.text('browse.volume', {'number': 1})),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(reloadAction(tester), isNotNull);
  });

  testWidgets(
    'shows the reason the server gives for refusing, with Reload under it',
    (tester) async {
      var calls = 0;
      final server = alphaServer(
        () async => ++calls == 1
            ? jsonAnswer({'error': 'internal_error'}, 500)
            : jsonAnswer([bookJson(7, volume: 1)]),
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      expect(find.text(english.text('errors.internal_error')), findsOneWidget);

      await tester.tap(
        find.widgetWithText(FilledButton, english.text('browse.reload')),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('browse.volume', {'number': 1})),
        findsOneWidget,
      );
      expect(find.text(english.text('errors.internal_error')), findsNothing);
    },
  );

  testWidgets('Reload at the top loads the books again', (tester) async {
    var calls = 0;
    final server = alphaServer(
      () async => jsonAnswer([
        bookJson(7, volume: 1),
        if (++calls > 1) bookJson(8, volume: 2),
      ]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();
    final volume2 = find.text(english.text('browse.volume', {'number': 2}));
    expect(volume2, findsNothing);

    await tester.tap(find.byTooltip(english.text('browse.reload')));
    await tester.pumpAndSettle();

    expect(volume2, findsOneWidget);
  });

  testWidgets('the user menu opens Settings and signs out', (tester) async {
    await openAlpha(tester, alphaServer(() async => jsonAnswer([])));
    await tester.pumpAndSettle();

    await chooseInUserMenu(tester, english, 'menu.settings');
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(BooksScreen), findsOneWidget);

    await chooseInUserMenu(tester, english, 'menu.sign_out');
    await tester.pumpAndSettle();
    expect(find.text(english.text('login.username_or_email')), findsOneWidget);
  });

  testWidgets('a tap on a book opens it in the reader for its format', (
    tester,
  ) async {
    await openAlpha(
      tester,
      alphaServer(
        () async => jsonAnswer([
          bookJson(7, volume: 1),
          bookJson(8, volume: 2, format: 'mobi'),
        ]),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(cardNamed(english.text('browse.volume', {'number': 2})));
    await tester.pumpAndSettle();
    expect(find.text(english.text('reader.unsupported')), findsOneWidget);
    expect(find.byType(BooksScreen), findsOneWidget, reason: 'nothing opened');

    await tester.tap(cardNamed(english.text('browse.volume', {'number': 1})));
    await tester.pumpAndSettle();
    expect(find.byType(PageReader), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Alpha'), findsOneWidget);
  });

  testWidgets('a started book shows a bar, a finished one a check', (
    tester,
  ) async {
    await openAlpha(
      tester,
      alphaServer(
        () async => jsonAnswer([
          bookJson(
            7,
            volume: 1,
            progress: {'position': 3, 'total': 10, 'finished': false},
          ),
          bookJson(
            8,
            volume: 2,
            progress: {'position': 9, 'total': 10, 'finished': true},
          ),
          bookJson(9, volume: 3),
        ]),
      ),
    );
    await tester.pumpAndSettle();

    final bar = find.byType(LinearProgressIndicator);
    final check = find.byIcon(Icons.check_circle);
    expect(
      tester.widget<LinearProgressIndicator>(onCard(volume(1), bar)).value,
      0.4,
      reason: 'page 4 of 10 on screen',
    );
    expect(onCard(volume(1), check), findsNothing);
    expect(onCard(volume(2), check), findsOneWidget);
    expect(onCard(volume(2), bar), findsNothing);
    expect(onCard(volume(3), bar), findsNothing);
    expect(onCard(volume(3), check), findsNothing);
  });

  testWidgets(
    'a long press marks a book read, and the list shows it, kept on screen',
    (tester) async {
      var finished = false;
      final marked = Completer<http.Response>();
      final marks = <http.Request>[];
      final server = alphaServer(
        () async => jsonAnswer([
          bookJson(
            7,
            volume: 1,
            progress: {'position': 3, 'total': 10, 'finished': finished},
          ),
        ]),
        mark: (request) {
          marks.add(request);
          return marked.future;
        },
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      await tester.longPress(cardNamed(volume(1)));
      await tester.pumpAndSettle();
      expect(find.text(english.text('browse.mark_unread')), findsNothing);
      await tester.tap(find.text(english.text('browse.mark_read')));
      await tester.pumpAndSettle();

      final request = marks.single;
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/books/7/progress');
      expect(jsonDecode(request.body), {'finished': true});
      finished = true;
      marked.complete(
        jsonAnswer({'position': 3, 'total': 10, 'finished': true}),
      );
      await tester.pump();
      expect(cardNamed(volume(1)), findsOneWidget, reason: 'while it reloads');
      await tester.pumpAndSettle();

      expect(bookLoads(server), 2);
      expect(
        onCard(volume(1), find.byIcon(Icons.check_circle)),
        findsOneWidget,
      );
    },
  );

  /// Book 7's own answer, described by [description].
  http.Response detailsOf(String? description) => jsonAnswer({
    ...bookJson(7, title: 'Berserk', volume: 3, hasDescription: true),
    'description': description,
    'reading_mode': 'rtl',
  });

  testWidgets(
    'a book with a description offers Info, whose sheet shows its title, volume and description',
    (tester) async {
      final server = alphaServer(
        () async => jsonAnswer([
          bookJson(7, title: 'Berserk', volume: 3, hasDescription: true),
          bookJson(8, title: 'Berserk', volume: 4),
        ]),
        details: () async => detailsOf('Guts returns to the Band.'),
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      await tester.longPress(cardNamed(volume(4)));
      await tester.pumpAndSettle();
      expect(
        find.text(english.text('browse.info')),
        findsNothing,
        reason: 'a book without a description has none to show',
      );
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await tester.longPress(cardNamed(volume(3)));
      await tester.pumpAndSettle();
      expect(find.text(english.text('browse.mark_read')), findsOneWidget);
      await tester.tap(find.text(english.text('browse.info')));
      await tester.pumpAndSettle();

      final sheet = find.byType(BottomSheet);
      for (final text in ['Berserk', volume(3), 'Guts returns to the Band.']) {
        expect(
          find.descendant(of: sheet, matching: find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
      expect(
        server.requests.where(
          (request) => request.url.path == '/api/v1/books/7',
        ),
        hasLength(1),
        reason: 'the list carries no description: the sheet asks the book',
      );
    },
  );

  /// Opens Info on book 7, whose own answer is [answer], and answers the sheet.
  Future<Finder> infoOf(WidgetTester tester, http.Response answer) async {
    final server = alphaServer(
      () async => jsonAnswer([
        bookJson(7, title: 'Berserk', volume: 3, hasDescription: true),
      ]),
      details: () async => answer,
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();
    await tester.longPress(cardNamed(volume(3)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('browse.info')));
    await tester.pumpAndSettle();
    return find.byType(BottomSheet);
  }

  testWidgets('an Info sheet whose description fails to load says why', (
    tester,
  ) async {
    final sheet = await infoOf(
      tester,
      jsonAnswer({'error': 'internal_error'}, 500),
    );

    expect(
      find.descendant(
        of: sheet,
        matching: find.text(english.text('errors.internal_error')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an Info sheet whose description is gone since says so', (
    tester,
  ) async {
    final sheet = await infoOf(tester, detailsOf(null));

    expect(
      find.descendant(
        of: sheet,
        matching: find.text(english.text('browse.no_description')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a finished book offers to mark it unread', (tester) async {
    final marks = <Object?>[];
    final server = alphaServer(
      () async => jsonAnswer([
        bookJson(
          7,
          volume: 1,
          progress: {'position': 9, 'total': 10, 'finished': true},
        ),
      ]),
      mark: (request) async {
        marks.add(jsonDecode(request.body));
        return jsonAnswer({'position': 9, 'total': 10, 'finished': false});
      },
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.tap(cardNamed(volume(1)), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text(english.text('browse.mark_read')), findsNothing);
    await tester.tap(find.text(english.text('browse.mark_unread')));
    await tester.pumpAndSettle();

    expect(marks, [
      {'finished': false},
    ]);
  });

  testWidgets('a mark the server refuses says so, and loads nothing again', (
    tester,
  ) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1)]),
      mark: (_) async => jsonAnswer({'error': 'internal_error'}, 500),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.longPress(cardNamed(volume(1)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('browse.mark_read')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.mark_not_saved')), findsOneWidget);
    expect(bookLoads(server), 1);
  });

  testWidgets('the books load again when the reader closes', (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1)]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.tap(cardNamed(volume(1)));
    await tester.pumpAndSettle();
    expect(find.byType(PageReader), findsOneWidget);
    expect(bookLoads(server), 1);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(BooksScreen), findsOneWidget);
    expect(bookLoads(server), 2);
  });

  /// A server like [alphaServer] whose series "alpha" has, in its own answer, [description], the
  /// years [start] to [end], [score], [authors] and [tags]; it holds [books], or those [booksFor]
  /// gives for the query a books list asks with.
  FakeServer describedServer({
    String? description,
    int? start,
    int? end,
    int? score,
    String? metadataProvider,
    List<String> authors = const [],
    List<String> tags = const [],
    List<Map<String, Object?>> books = const [],
    List<Map<String, Object?>> Function(Map<String, String> query)? booksFor,
  }) => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/libraries' => jsonAnswer([
        {'id': 3, 'name': 'Manga', 'series_count': 1},
      ]),
      '/api/v1/libraries/3/series' => jsonAnswer([
        {'id': 4, 'name': 'alpha', 'book_count': books.length},
      ]),
      '/api/v1/series/4' => jsonAnswer({
        'id': 4,
        'name': 'alpha',
        'description': description,
        'start_release_year': start,
        'end_release_year': end,
        'book_count': books.length,
        'finished_count': 0,
        'score': score,
        'metadata_provider': metadataProvider,
        'authors': authors,
        'tags': tags,
      }),
      '/api/v1/series/4/books' => jsonAnswer(
        booksFor?.call(request.url.queryParameters) ?? books,
      ),
      _ => notFound(),
    },
  );

  Map<String, Object?> writtenBy(
    int id,
    String author, [
    List<String> tags = const [],
  ]) => {...bookJson(id, volume: id), 'author': author, 'tags': tags};

  testWidgets(
    "above its books, a series shows its years, score, authors, description and tags from its own answer",
    (tester) async {
      final server = describedServer(
        description: 'His name is Guts, the Black Swordsman.',
        start: 1989,
        end: 2021,
        score: 93,
        authors: ['Kentarou Miura', 'Studio Gaga'],
        tags: ['Action', 'Seinen', 'Drama'],
        books: [
          writtenBy(1, 'Someone Else', ['Horror']),
          writtenBy(2, 'Kentarou Miura'),
        ],
      );

      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      final description = find.text('His name is Guts, the Black Swordsman.');
      expect(
        find.text(
          english.text('browse.years', {'start': '1989', 'end': '2021'}),
        ),
        findsOneWidget,
      );
      expect(
        find.text(english.text('browse.score', {'score': '93'})),
        findsOneWidget,
      );
      expect(find.text('Kentarou Miura, Studio Gaga'), findsOneWidget);
      expect(
        find.textContaining('Someone Else'),
        findsNothing,
        reason: "its own answer's authors, not its books'",
      );
      expect(description, findsOneWidget);
      expect(
        find.text(english.text('browse.more')),
        findsNothing,
        reason: 'a short description shows whole',
      );
      expect([
        for (final chip in tester.widgetList<Chip>(find.byType(Chip)))
          chip.label,
      ], isA<List<Widget>>().having((labels) => labels.length, 'length', 3));
      for (final tag in ['Action', 'Seinen', 'Drama']) {
        expect(find.widgetWithText(Chip, tag), findsOneWidget, reason: tag);
      }
      expect(
        tester.getBottomLeft(description).dy,
        lessThan(tester.getTopLeft(cardNamed(volume(1))).dy),
        reason: 'above the books',
      );
    },
  );

  testWidgets(
    'a long description shows its first lines until More, and Less cuts it again',
    (tester) async {
      final long = List.filled(
        40,
        'His name is Guts, the Black Swordsman, and he hunts demons.',
      ).join(' ');
      final server = describedServer(
        description: long,
        books: [writtenBy(1, 'Kentarou Miura')],
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();
      int? linesShown() => tester.widget<Text>(find.text(long)).maxLines;

      expect(linesShown(), 4);
      await tester.tap(find.text(english.text('browse.more')));
      await tester.pumpAndSettle();
      expect(linesShown(), isNull);
      // Below the whole text, which runs past the test's window.
      await tester.ensureVisible(find.text(english.text('browse.less')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('browse.less')));
      await tester.pumpAndSettle();
      expect(linesShown(), 4);
    },
  );

  testWidgets(
    'a series its own answer knows nothing about shows its books alone, whatever they name',
    (tester) async {
      final server = describedServer(
        books: [
          writtenBy(1, 'Kentarou Miura', ['Action']),
        ],
      );

      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      expect(find.byType(SeriesDetails), findsNothing);
      expect(cardNamed(volume(1)), findsOneWidget);
    },
  );

  testWidgets('a series credits the online source its details came from', (
    tester,
  ) async {
    await openAlpha(
      tester,
      describedServer(
        description: 'His name is Guts.',
        metadataProvider: 'mangaupdates',
        books: [writtenBy(1, 'Miura Kentaro')],
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        english.text('browse.details_from', {'provider': 'MangaUpdates'}),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a series known only by its score shows that above its books', (
    tester,
  ) async {
    final server = describedServer(
      score: 0,
      books: [writtenBy(1, 'Unknown Author')],
    );

    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    expect(find.byType(SeriesDetails), findsOneWidget);
    expect(
      find.text(english.text('browse.score', {'score': '0'})),
      findsOneWidget,
      reason: 'a score of 0 is a score',
    );
  });

  /// The query strings of the books list's loads [server] got.
  List<Map<String, String>> bookQueries(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path == '/api/v1/series/4/books')
        request.url.queryParameters,
  ];

  /// Opens the sort and filter sheet and taps its chip [label].
  Future<void> chooseInSheet(WidgetTester tester, String label) async {
    if (find.byType(BottomSheet).evaluate().isEmpty) {
      await tester.tap(find.byTooltip(english.text('browse.sort_and_filter')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(ChoiceChip, label));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'the books come in the order chosen, which the device keeps, and through the filter chosen',
    (tester) async {
      final store = MemoryPreferencesStore();
      final server = alphaServer(
        () async => jsonAnswer([bookJson(1, volume: 1)]),
      );
      await openAlpha(
        tester,
        server,
        preferences: PreferencesController(store: store),
      );
      await tester.pumpAndSettle();

      await chooseInSheet(tester, english.text('browse.sort_title'));
      await chooseInSheet(tester, english.text('browse.show_unfinished'));

      expect(bookQueries(server), [
        <String, String>{},
        {'sort': 'title'},
        {'sort': 'title', 'finished': 'false'},
      ]);
      expect(store.preferences?.bookOrder, BookOrder.title);
    },
  );

  testWidgets('a series opens in the order the device keeps', (tester) async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(bookOrder: BookOrder.added),
    );
    await preferences.load();
    final server = alphaServer(() async => jsonAnswer([bookJson(1)]));

    await openAlpha(tester, server, preferences: preferences);
    await tester.pumpAndSettle();

    expect(bookQueries(server), [
      {'sort': 'added'},
    ]);
  });

  testWidgets(
    'a filter that leaves no books says so, and Clear filters shows them all again',
    (tester) async {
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
            request.url.queryParameters.containsKey('finished')
                ? jsonAnswer([])
                : jsonAnswer([bookJson(1, volume: 1)]),
          _ => notFound(),
        },
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      await chooseInSheet(tester, english.text('browse.show_finished'));
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('browse.books_none_match')),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(TextButton, english.text('browse.clear_filters')),
      );
      await tester.pumpAndSettle();

      expect(cardNamed(volume(1)), findsOneWidget);
      expect(bookQueries(server).last, isEmpty);
    },
  );

  testWidgets('the header stays whole while a filter leaves only some books', (
    tester,
  ) async {
    final server = describedServer(
      authors: ['Kentarou Miura'],
      tags: ['Action', 'Drama'],
      booksFor: (query) => [
        if (!query.containsKey('finished'))
          writtenBy(1, 'Kentarou Miura', ['Action']),
        writtenBy(2, 'Kentarou Miura', ['Drama']),
      ],
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await chooseInSheet(tester, english.text('browse.show_unfinished'));
    await tester.tapAt(const Offset(400, 20));
    await tester.pumpAndSettle();

    expect(cardNamed(volume(1)), findsNothing);
    expect(cardNamed(volume(2)), findsOneWidget);
    for (final tag in ['Action', 'Drama']) {
      expect(find.widgetWithText(Chip, tag), findsOneWidget, reason: tag);
    }
  });

  testWidgets("a series that doesn't load says why, with Reload under it", (
    tester,
  ) async {
    var seriesLoads = 0;
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
        '/api/v1/libraries/3/series' => jsonAnswer([
          {'id': 4, 'name': 'alpha', 'book_count': 1},
        ]),
        '/api/v1/series/4' =>
          ++seriesLoads == 1
              ? http.Response('', 503)
              : jsonAnswer({'id': 4, 'name': 'alpha', 'book_count': 1}),
        '/api/v1/series/4/books' => jsonAnswer([bookJson(1, volume: 1)]),
        _ => notFound(),
      },
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    expect(find.text(english.text('connection.unreachable')), findsOneWidget);
    expect(cardNamed(volume(1)), findsNothing);

    await tester.tap(
      find.widgetWithText(FilledButton, english.text('browse.reload')),
    );
    await tester.pumpAndSettle();

    expect(cardNamed(volume(1)), findsOneWidget);
    expect(find.text(english.text('connection.unreachable')), findsNothing);
  });
}
