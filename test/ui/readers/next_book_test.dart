import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/readers/next_book.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// A book as `GET /api/v1/books/{id}/next` sends it.
  http.Response bookAnswer(int id, {int? volume, num? chapter}) => jsonAnswer({
    'id': id,
    'title': 'Berserk',
    'format': 'cbz',
    'volume_number': volume,
    'chapter_number': chapter,
  });

  /// A server that answers book 7's next book with [next].
  FakeServer nextServer(Future<http.Response> Function() next) => bookServer(
    (request) => switch (request.url.path) {
      '/api/v1/books/7/next' => next(),
      _ => Future.value(notFound()),
    },
  );

  List<http.Request> nextAskedFor(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path == '/api/v1/books/7/next') request,
  ];

  String nextBook(String name) =>
      english.text('reader.next_book', {'name': name});

  /// Shows the button for book 7, at its end while [atEnd] says so; the books it opens go to
  /// [opened].
  Future<void> showButton(
    WidgetTester tester,
    FakeServer server, {
    required ValueNotifier<bool> atEnd,
    List<Book>? opened,
  }) async {
    final session = await signedInSession(server);
    await pumpScreen(
      tester,
      catalog: english,
      screen: Scaffold(
        body: Center(
          child: NextBookButton(
            session: session,
            bookId: 7,
            atEnd: atEnd,
            onOpen: (book) => opened?.add(book),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('asks once as the book opens, shows the next book only at the end, and names it as its '
      'card does', (tester) async {
    final server = nextServer(() async => bookAnswer(8, volume: 2));
    final atEnd = ValueNotifier(false);
    addTearDown(atEnd.dispose);
    await showButton(tester, server, atEnd: atEnd);

    final asked = nextAskedFor(server).single;
    expect(asked.headers['authorization'], 'Bearer session-1');
    expect(find.byType(FloatingActionButton), findsNothing);

    atEnd.value = true;
    await tester.pumpAndSettle();
    expect(find.text(nextBook('Volume 2')), findsOneWidget);

    atEnd.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsNothing);

    atEnd.value = true;
    await tester.pumpAndSettle();
    expect(find.text(nextBook('Volume 2')), findsOneWidget);
    expect(nextAskedFor(server), hasLength(1));
  });

  testWidgets('a book opened at its end shows the next one at once', (
    tester,
  ) async {
    final server = nextServer(() async => bookAnswer(8, volume: 2));
    final atEnd = ValueNotifier(true);
    addTearDown(atEnd.dispose);

    await showButton(tester, server, atEnd: atEnd);

    expect(nextAskedFor(server), hasLength(1));
    expect(find.text(nextBook('Volume 2')), findsOneWidget);
  });

  testWidgets('a tap hands over the next book', (tester) async {
    final opened = <Book>[];
    final atEnd = ValueNotifier(true);
    addTearDown(atEnd.dispose);
    await showButton(
      tester,
      nextServer(() async => bookAnswer(8, volume: 2)),
      atEnd: atEnd,
      opened: opened,
    );

    await tester.tap(find.text(nextBook('Volume 2')));

    expect([for (final book in opened) (book.id, book.volume)], [(8, 2)]);
  });

  testWidgets('a chapter is named as its card names it', (tester) async {
    final atEnd = ValueNotifier(true);
    addTearDown(atEnd.dispose);

    await showButton(
      tester,
      nextServer(() async => bookAnswer(8, chapter: 1.5)),
      atEnd: atEnd,
    );

    expect(
      find.text(nextBook(english.text('browse.chapter', {'number': '1.5'}))),
      findsOneWidget,
    );
  });

  testWidgets('none after the last book, and it never asks again', (
    tester,
  ) async {
    final server = nextServer(() async => jsonAnswer(null));
    final atEnd = ValueNotifier(true);
    addTearDown(atEnd.dispose);
    await showButton(tester, server, atEnd: atEnd);

    atEnd.value = false;
    await tester.pumpAndSettle();
    atEnd.value = true;
    await tester.pumpAndSettle();

    expect(find.byType(FloatingActionButton), findsNothing);
    expect(nextAskedFor(server), hasLength(1));
  });

  testWidgets('after a failed ask, the end showing asks again', (tester) async {
    var answers = 0;
    final server = nextServer(
      () async => answers++ == 0
          ? jsonAnswer({'error': 'internal_error'}, 500)
          : bookAnswer(8, volume: 2),
    );
    final atEnd = ValueNotifier(false);
    addTearDown(atEnd.dispose);
    await showButton(tester, server, atEnd: atEnd);
    expect(nextAskedFor(server), hasLength(1));

    atEnd.value = true;
    await tester.pumpAndSettle();

    expect(nextAskedFor(server), hasLength(2));
    expect(find.text(nextBook('Volume 2')), findsOneWidget);
  });
}
