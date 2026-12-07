import 'dart:convert';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/started_screen.dart';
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

  /// The servers' one library: without a library the grid shows no Continue reading card.
  const manga = <String, Object?>{'id': 1, 'name': 'Manga', 'series_count': 1};

  /// A started book as `GET /api/v1/books/started` sends one: volume [volume] of [seriesName], at
  /// page [position] of 10.
  Map<String, Object?> startedJson(
    int id, {
    required int? volume,
    String? seriesName,
    String? displayTitle,
    int position = 3,
    bool hasDescription = false,
  }) => {
    'id': id,
    'title': 'Berserk',
    'display_title': displayTitle,
    'author': 'Kentaro Miura',
    'format': 'cbz',
    'tags': <String>[],
    'has_description': hasDescription,
    'language': null,
    'page_count': null,
    'series': seriesName == null ? null : 4,
    'volume_number': volume,
    'chapter_number': null,
    'page_number': null,
    'last_modified': null,
    'file_size': null,
    'series_name': seriesName,
    'progress': {'position': position, 'total': 10, 'finished': false},
  };

  /// A server with the library [manga] whose started books come from [started]; a book marked
  /// read or unread goes to [mark], and book 7's own answer is [details].
  FakeServer startedServer(
    List<Map<String, Object?>> Function() started, {
    Future<http.Response> Function(http.Request request)? mark,
    Map<String, Object?>? details,
  }) => bookServer(
    (request) => switch (request.url.path) {
      '/api/v1/libraries' => Future.value(jsonAnswer([manga])),
      '/api/v1/books/started' => Future.value(jsonAnswer(started())),
      '/api/v1/books/7' when details != null => Future.value(
        jsonAnswer(details),
      ),
      final path when mark != null && path.endsWith('/progress') => mark(
        request,
      ),
      _ => Future.value(notFound()),
    },
  );

  /// Starts the app signed in and opens Continue reading from its card on the library grid.
  Future<void> openStarted(WidgetTester tester, FakeServer server) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed(english.text('home.continue_reading')));
    await tester.pumpAndSettle();
  }

  String volume(int number) =>
      english.text('browse.volume', {'number': number});

  int startedLoads(FakeServer server) =>
      requestedPaths(server)
          .where((path) => path == '/api/v1/books/started')
          .length;

  testWidgets(
    'lists the started books in the order the server sends, each with its series under it',
    (tester) async {
      final server = startedServer(
        () => [
          startedJson(8, volume: 3, seriesName: 'Monster', position: 4),
          startedJson(7, volume: 1, seriesName: 'Berserk'),
          startedJson(9, volume: 2),
        ],
      );

      await openStarted(tester, server);

      expect(find.byType(StartedScreen), findsOneWidget);
      final places = [
        for (final name in [volume(3), volume(1), volume(2)])
          tester.getTopLeft(cardNamed(name)),
      ];
      for (final (index, place) in places.indexed.skip(1)) {
        final before = places[index - 1];
        expect(
          place.dy > before.dy ||
              (place.dy == before.dy && place.dx > before.dx),
          isTrue,
          reason: 'card $index comes after card ${index - 1}',
        );
      }
      expect(
        find.descendant(
          of: cardNamed(volume(3)),
          matching: find.text('Monster'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.descendant(
                of: cardNamed(volume(3)),
                matching: find.byType(LinearProgressIndicator),
              ),
            )
            .value,
        0.5,
        reason: 'page 5 of 10',
      );
    },
  );

  testWidgets('says so when no book is started', (tester) async {
    await openStarted(tester, startedServer(() => []));

    expect(find.text(english.text('home.continue_empty')), findsOneWidget);
  });

  testWidgets(
    'a tap reads on, and the list loads again once the reader closes',
    (tester) async {
      final server = startedServer(
        () => [startedJson(7, volume: 1, seriesName: 'Berserk')],
      );
      await openStarted(tester, server);

      await tester.tap(cardNamed(volume(1)));
      await tester.pumpAndSettle();
      expect(find.byType(PageReader), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(StartedScreen), findsOneWidget);
      expect(startedLoads(server), 2);
    },
  );

  testWidgets('a book marked read by a long press leaves the list', (
    tester,
  ) async {
    var marked = false;
    final marks = <Object?>[];
    final server = startedServer(
      () => [if (!marked) startedJson(7, volume: 1, seriesName: 'Berserk')],
      mark: (request) async {
        marks.add(jsonDecode(request.body));
        marked = true;
        return jsonAnswer({'position': 3, 'total': 10, 'finished': true});
      },
    );
    await openStarted(tester, server);

    await tester.longPress(cardNamed(volume(1)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('browse.mark_read')));
    await tester.pumpAndSettle();

    expect(marks, [
      {'finished': true},
    ]);
    expect(find.text(english.text('home.continue_empty')), findsOneWidget);
  });

  testWidgets(
    "an admin's long press on a started book offers Edit, and the list loads again once it saved",
    (tester) async {
      final started = startedJson(7, volume: 3, seriesName: 'Berserk');
      final server = bookServer(
        (request) async => switch ((request.method, request.url.path)) {
          ('GET', '/api/v1/account') => jsonAnswer({
            'id': 1,
            'username': 'alice',
            'email': 'alice@example.com',
            'email_verified': true,
            'role': 'admin',
            'created_at': 1700000000,
            'last_login': null,
          }),
          ('GET', '/api/v1/libraries') => jsonAnswer([manga]),
          ('GET', '/api/v1/books/started') => jsonAnswer([started]),
          ('GET' || 'PATCH', '/api/v1/books/7') => jsonAnswer({
            ...started,
            'reading_mode': 'rtl',
          }),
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
      await tester.tap(cardNamed(english.text('home.continue_reading')));
      await tester.pumpAndSettle();

      await tester.longPress(cardNamed(volume(3)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('manage.edit_book')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, english.text('manage.display_title')),
        'The Golden Age',
      );
      await tester.tap(
        find.widgetWithText(TextButton, english.text('manage.save')),
      );
      await tester.pumpAndSettle();

      expect(
        [
          for (final request in server.requests)
            if (request.method == 'PATCH') request.body,
        ],
        ['{"display_title":"The Golden Age"}'],
      );
      expect(startedLoads(server), 2);
    },
  );

  testWidgets('a started book offers Info there too', (tester) async {
    final described = startedJson(
      7,
      volume: 3,
      seriesName: 'Berserk',
      hasDescription: true,
    );
    final server = startedServer(
      () => [described],
      details: {
        ...described,
        'description': 'Guts returns to the Band.',
        'reading_mode': 'rtl',
      },
    );
    await openStarted(tester, server);

    await tester.longPress(cardNamed(volume(3)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('browse.info')));
    await tester.pumpAndSettle();

    expect(find.text('Guts returns to the Band.'), findsOneWidget);
  });

  testWidgets(
    "a started book without a number shows its display title, its series' name under it",
    (tester) async {
      final server = startedServer(
        () => [
          startedJson(
            7,
            volume: null,
            seriesName: 'Harry Potter',
            displayTitle: 'The Tales of Beedle the Bard',
          ),
          startedJson(
            8,
            volume: 1,
            seriesName: 'Harry Potter',
            displayTitle: "Harry Potter and the Philosopher's Stone",
          ),
        ],
      );

      await openStarted(tester, server);

      expect(
        find.descendant(
          of: cardNamed('The Tales of Beedle the Bard'),
          matching: find.text('Harry Potter'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cardNamed(volume(1)),
          matching: find.text('Harry Potter'),
        ),
        findsOneWidget,
        reason: 'a numbered book keeps its volume, and its series under it',
      );
    },
  );

  testWidgets("a downloaded book's card shows its mark", (tester) async {
    final downloads = await pumpAppWithDownloads(
      tester,
      catalog: english,
      server: downloadsServer(
        answer: (request) async => request.url.path == '/api/v1/books/started'
            ? jsonAnswer([
                for (final book in berserkBooks)
                  {...book.listed, 'series_name': 'Berserk'},
              ])
            : null,
      ),
      root: downloadsFolder(),
    );
    await downloadNow(tester, downloads, [berserkBooks.first]);

    await tester.tap(cardNamed(english.text('home.continue_reading')));
    await tester.pumpAndSettle();

    Finder mark(int volume) => find.descendant(
      of: cardNamed(english.text('browse.volume', {'number': volume})),
      matching: find.byIcon(Icons.download_done),
    );
    expect(mark(1), findsOneWidget);
    expect(mark(2), findsNothing);
  });
}
