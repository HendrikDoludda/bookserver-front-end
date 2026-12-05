import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/home_screen.dart';
import 'package:bookserver/ui/readers/epub_reader.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/readers/pdf_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../support/fake_path_provider.dart';
import '../../support/fake_pdf_engine.dart';
import '../../support/fake_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  Book book(BookFormat format) =>
      Book(id: 7, title: 'Alpha', format: format, volume: 1);

  /// Starts the app signed in, without libraries; book 7 has no pages.
  Future<SessionController> start(WidgetTester tester) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' || '/api/v1/books/7/pages' => jsonAnswer([]),
        _ => notFound(),
      },
    );
    final session = await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
    );
    await tester.pumpAndSettle();
    return session;
  }

  BuildContext home(WidgetTester tester) =>
      tester.element(find.byType(HomeScreen));

  for (final format in [BookFormat.cbz, BookFormat.imageComic]) {
    testWidgets('a ${format.name} book opens in the page reader', (
      tester,
    ) async {
      final session = await start(tester);

      openBook(home(tester), session, book(format));
      await tester.pumpAndSettle();

      expect(find.byType(PageReader), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Alpha'), findsOneWidget);
    });
  }

  testWidgets('a pdf book opens in the PDF reader', (tester) async {
    PdfrxEntryFunctions.instance = FakePdfEngine();
    final temp = Directory.systemTemp.createTempSync('bookserver-pdf-');
    addTearDown(() => temp.deleteSync(recursive: true));
    Pdfrx.cacheDirectoryPath = temp.path;
    final session = await start(tester);

    openBook(home(tester), session, book(BookFormat.pdf));
    await finishTransition(tester);

    expect(find.byType(PdfReader), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Alpha'), findsOneWidget);
  });

  testWidgets('an epub book opens in the EPUB reader', (tester) async {
    final temp = Directory.systemTemp.createTempSync('bookserver-epub-');
    addTearDown(() => temp.deleteSync(recursive: true));
    PathProviderPlatform.instance = FakePathProvider(temp.path);
    final session = await start(tester);

    openBook(home(tester), session, book(BookFormat.epub));
    await finishTransition(tester);

    expect(find.byType(EpubReader), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Alpha'), findsOneWidget);
  });

  testWidgets("a book in a format the app has no reader for says so", (
    tester,
  ) async {
    final session = await start(tester);

    openBook(home(tester), session, book(BookFormat.unsupported));
    await tester.pumpAndSettle();

    expect(find.text(english.text('reader.unsupported')), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget, reason: 'nothing opened');
  });

  /// A book of series 3 as `GET /api/v1/books/{id}/next` answers it.
  Map<String, Object?> seriesBook(
    int id,
    String title,
    int volume, {
    String format = 'cbz',
  }) => {
    'id': id,
    'title': title,
    'format': format,
    'volume_number': volume,
    'chapter_number': null,
  };

  /// Starts the app signed in to a server whose series 3 holds book 7, "Alpha", and after it book
  /// 8, "Beta", in [nextFormat]: two pages each, and book 7 left on its last.
  Future<(SessionController, FakeServer)> startSeries(
    WidgetTester tester, {
    String nextFormat = 'cbz',
  }) async {
    Map<String, Object?> details(int? position) => {
      'series': 3,
      'reading_mode': 'ltr',
      'progress': {
        'position': position,
        'total': position == null ? null : 2,
        'finished': false,
      },
    };
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => jsonAnswer([]),
        '/api/v1/books/7/next' => jsonAnswer(
          seriesBook(8, 'Beta', 2, format: nextFormat),
        ),
        '/api/v1/books/8/next' => jsonAnswer(null),
        '/api/v1/books/7' => jsonAnswer(details(1)),
        '/api/v1/books/8' => jsonAnswer(details(null)),
        '/api/v1/books/7/pages' || '/api/v1/books/8/pages' => jsonAnswer([
          for (var number = 1; number <= 2; number++)
            {'number': number, 'width': 1200, 'height': 1800},
        ]),
        '/api/v1/books/7/progress' ||
        '/api/v1/books/8/progress' => jsonAnswer(jsonDecode(request.body)),
        _ => notFound(),
      },
    );
    final session = await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
    );
    await tester.pumpAndSettle();
    return (session, server);
  }

  Finder nextVolume() =>
      find.text(english.text('reader.next_book', {'name': 'Volume 2'}));

  testWidgets("Next opens the series' next book in the same screen: Back leads to where the first was "
      'opened, and only then is openBook done', (tester) async {
    final (session, server) = await startSeries(tester);
    var done = false;
    unawaited(
      openBook(
        home(tester),
        session,
        book(BookFormat.cbz),
      ).then((_) => done = true),
    );
    await finishTransition(tester);
    await tester.pump();

    await tester.tap(nextVolume());
    await finishTransition(tester);

    expect(find.widgetWithText(AppBar, 'Beta'), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Alpha'), findsNothing);
    expect(find.byType(PageReader), findsOneWidget);
    expect(requestedPaths(server), contains('/api/v1/books/8/pages'));
    expect(
      [
        for (final request in server.requests)
          if (request.url.path.endsWith('/progress'))
            [request.url.path, jsonDecode(request.body)],
      ],
      [
        [
          '/api/v1/books/7/progress',
          {'position': 1, 'total': 2, 'finished': true},
        ],
      ],
      reason: 'the first book was finished on its last page',
    );
    expect(done, isFalse);

    await tester.pageBack();
    await finishTransition(tester);

    expect(find.byType(PageReader), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(done, isTrue);
  });

  testWidgets('the next book opens in the reader for its own format', (
    tester,
  ) async {
    PdfrxEntryFunctions.instance = FakePdfEngine();
    final temp = Directory.systemTemp.createTempSync('bookserver-pdf-');
    addTearDown(() => temp.deleteSync(recursive: true));
    Pdfrx.cacheDirectoryPath = temp.path;
    final (session, _) = await startSeries(tester, nextFormat: 'pdf');
    unawaited(openBook(home(tester), session, book(BookFormat.cbz)));
    await finishTransition(tester);
    await tester.pump();

    await tester.tap(nextVolume());
    await finishTransition(tester);

    expect(find.byType(PdfReader), findsOneWidget);
    expect(find.byType(PageReader), findsNothing);
    expect(find.widgetWithText(AppBar, 'Beta'), findsOneWidget);
  });

  testWidgets(
    "a next book in a format the app has no reader for says so, and the book stays open",
    (tester) async {
      final (session, _) = await startSeries(tester, nextFormat: 'mobi');
      unawaited(openBook(home(tester), session, book(BookFormat.cbz)));
      await finishTransition(tester);
      // The button shows a frame after the book opens on its last page.
      await tester.pump();

      await tester.tap(nextVolume());
      await tester.pump();

      expect(find.text(english.text('reader.unsupported')), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Alpha'), findsOneWidget);
    },
  );

  testWidgets('a second such book replaces the message instead of queueing', (
    tester,
  ) async {
    final session = await start(tester);

    openBook(home(tester), session, book(BookFormat.unsupported));
    await tester.pumpAndSettle();
    openBook(home(tester), session, book(BookFormat.unsupported));
    await tester.pumpAndSettle();

    expect(find.text(english.text('reader.unsupported')), findsOneWidget);
  });
}
