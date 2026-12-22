import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/time_log.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/home_screen.dart';
import 'package:bookserver/ui/readers/epub_reader.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/ui/readers/pdf_reader.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../support/downloads_server.dart';
import '../../support/epubs.dart';
import '../../support/fake_path_provider.dart';
import '../../support/fake_pdf_engine.dart';
import '../../support/fake_server.dart';
import '../../support/recording_time_log.dart';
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
      expect(
        ModalRoute.of(tester.element(find.byType(PageReader))),
        isA<FullScreenRoute<Object?>>(),
      );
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
    TimeLog? timeLog,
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
      timeLog: timeLog,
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
          {
            'position': 1,
            'total': 2,
            'finished': true,
            'utc_offset': utcOffsetNow,
          },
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

  testWidgets('the time each book is read is measured: taps, keys and the wheel keep it going, a '
      'hidden app stops it', (tester) async {
    const minute = Duration(minutes: 1);
    final log = RecordingTimeLog();
    final (session, _) = await startSeries(tester, timeLog: log);
    unawaited(openBook(home(tester), session, book(BookFormat.cbz)));
    await finishTransition(tester);
    await tester.pump();

    final middle = tester.getCenter(find.byType(PageReader));
    for (final move in <Future<void> Function()>[
      () => tester.tapAt(middle),
      () => tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft),
      () => tester.sendEventToBinding(
        PointerScrollEvent(position: middle, scrollDelta: const Offset(0, 1)),
      ),
    ]) {
      log.pass(minute * 4);
      await move();
      await tester.pump(const Duration(seconds: 1));
    }
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    log.pass(minute * 60);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    log.pass(minute);
    await tester.pump();
    await tester.tap(nextVolume());
    await finishTransition(tester);
    await tester.pump();
    log.pass(minute * 2);
    await tester.pageBack();
    await finishTransition(tester);

    expect(log.added, [
      ((kind: TimedKind.book, id: 7), minute * 12),
      ((kind: TimedKind.book, id: 7), minute),
      ((kind: TimedKind.book, id: 8), minute * 2),
    ]);
  });

  testWidgets(
    "a book opened at a checkpoint's place opens the next one at the user's own place",
    (tester) async {
      final (session, _) = await startSeries(tester);
      int openedAt() =>
          tester.widget<PageTurner>(find.byType(PageTurner)).initialIndex;
      unawaited(
        openBook(
          home(tester),
          session,
          book(BookFormat.cbz),
          startAt: (position: 1, total: null),
        ),
      );
      await finishTransition(tester);
      await tester.pump();
      expect(openedAt(), 1);

      await tester.tap(nextVolume());
      await finishTransition(tester);

      expect(find.widgetWithText(AppBar, 'Beta'), findsOneWidget);
      expect(openedAt(), 0, reason: 'Beta was never opened');
    },
  );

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

  testWidgets(
    "without the audio book player, an audio book says the app can't show it",
    (tester) async {
      final session = await start(tester);

      for (final format in [BookFormat.audio, BookFormat.audioFolder]) {
        openBook(home(tester), session, book(format));
        await tester.pumpAndSettle();

        expect(
          find.text(english.text('reader.unsupported')),
          findsOneWidget,
          reason: '$format',
        );
        expect(find.byType(HomeScreen), findsOneWidget, reason: '$format');
      }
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

  group('a downloaded book', () {
    const cbz = ServedBook(7, 'Berserk 1', series: 2, volume: 1, format: 'cbz');
    const pdf = ServedBook(8, 'Berserk 2', series: 2, volume: 2);
    const epub = ServedBook(
      9,
      'Berserk 3',
      series: 2,
      volume: 3,
      format: 'epub',
    );
    const nextCbz = ServedBook(
      10,
      'Berserk 4',
      series: 2,
      volume: 4,
      format: 'cbz',
    );
    final epubFile = epubBytes({
      'META-INF/container.xml': containerXml(),
      'OEBPS/content.opf': packageXml({'one': 'one.xhtml'}, ['one']),
      'OEBPS/one.xhtml': chapterXhtml('<p>Read from the device.</p>'),
    });

    var offline = false;
    setUp(() => offline = false);

    /// The server of [downloadsServer] with these books, the EPUB a real one; offline, it can't
    /// be reached. Book 7 is left on its last page, and its next book is book 10.
    FakeServer readingServer() => downloadsServer(
      books: [cbz, pdf, epub, nextCbz],
      answer: (request) async {
        if (offline) {
          throw http.ClientException('Connection refused');
        }
        return switch (request.url.path) {
          '/api/v1/books/9/file' => http.Response.bytes(epubFile, 200),
          '/api/v1/books/7' => jsonAnswer({
            ...cbz.details,
            'progress': {'position': 1, 'total': 2, 'finished': false},
          }),
          '/api/v1/books/7/next' => jsonAnswer(nextCbz.listed),
          _ => null,
        };
      },
    );

    /// What [server] was asked for since [since] requests.
    List<String> askedSince(FakeServer server, int since) => [
      for (final request in server.requests.skip(since)) request.url.path,
    ];

    /// The file the page reader's first page shows from.
    String firstPageFile(WidgetTester tester) {
      final image = tester.widget<Image>(
        find
            .descendant(
              of: find.byType(PageReader),
              matching: find.byType(Image),
            )
            .first,
      );
      return ((image.image as ResizeImage).imageProvider as FileImage)
          .file
          .path;
    }

    testWidgets(
      'a CBZ shows its pages from the device, asking the server for none',
      (tester) async {
        final server = readingServer();
        final downloads = await pumpAppWithDownloads(
          tester,
          catalog: english,
          server: server,
          root: downloadsFolder(),
        );
        await downloadNow(tester, downloads, [cbz]);
        final asked = server.requests.length;

        unawaited(
          openBook(
            home(tester),
            sessionOf(tester),
            cbz.book,
            downloads: downloads,
          ),
        );
        await finishTransition(tester);

        expect(find.byType(PageReader), findsOneWidget);
        expect(
          firstPageFile(tester),
          downloads.stored(7)!.pageFile(2).path,
          reason: 'at its place, its last page',
        );
        expect(
          askedSince(server, asked),
          isNot(contains(startsWith('/api/v1/books/7/pages'))),
        );
      },
    );

    testWidgets('a PDF opens from its file, asking the server for none of it', (
      tester,
    ) async {
      final engine = FakePdfEngine();
      PdfrxEntryFunctions.instance = engine;
      final cache = Directory.systemTemp.createTempSync('bookserver-pdf-');
      addTearDown(() => cache.deleteSync(recursive: true));
      Pdfrx.cacheDirectoryPath = cache.path;
      final server = readingServer();
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: server,
        root: downloadsFolder(),
      );
      await downloadNow(tester, downloads, [pdf]);
      final asked = server.requests.length;

      unawaited(
        openBook(
          home(tester),
          sessionOf(tester),
          pdf.book,
          downloads: downloads,
        ),
      );
      await finishTransition(tester);

      expect(find.byType(PdfReader), findsOneWidget);
      final open = engine.opens.single;
      expect(open.uri, Uri.file(downloads.stored(8)!.file.path));
      expect(open.progressive, isTrue);
      expect(
        askedSince(server, asked),
        isNot(contains('/api/v1/books/8/file')),
      );
    });

    testWidgets('an EPUB opens in place, and closing it leaves the copy', (
      tester,
    ) async {
      final temp = Directory.systemTemp.createTempSync('bookserver-epub-');
      addTearDown(() => temp.deleteSync(recursive: true));
      PathProviderPlatform.instance = FakePathProvider(temp.path);
      final server = readingServer();
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: server,
        root: downloadsFolder(),
      );
      await downloadNow(tester, downloads, [epub]);
      final copy = downloads.stored(9)!.file;
      final asked = server.requests.length;
      final text = find.textContaining(
        'Read from the device.',
        findRichText: true,
      );

      unawaited(
        openBook(
          home(tester),
          sessionOf(tester),
          epub.book,
          downloads: downloads,
        ),
      );
      await runFilesUntil(tester, () => text.evaluate().isNotEmpty);

      expect(text, findsOneWidget);
      expect(
        askedSince(server, asked),
        isNot(contains('/api/v1/books/9/file')),
      );
      expect(temp.listSync(), isEmpty, reason: 'no download of its own');

      await tester.pageBack();
      await runFilesUntil(
        tester,
        () => find.byType(EpubReader).evaluate().isEmpty,
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      expect(copy.existsSync(), isTrue);
    });

    testWidgets('offline, it opens at the place the device keeps', (
      tester,
    ) async {
      final server = readingServer();
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: server,
        root: downloadsFolder(),
      );
      await downloadNow(tester, downloads, [nextCbz]);
      downloads.reached(10, (position: 1, total: 2), at: DateTime.utc(2026));
      offline = true;

      unawaited(
        openBook(
          home(tester),
          sessionOf(tester),
          nextCbz.book,
          downloads: downloads,
        ),
      );
      await finishTransition(tester);

      expect(find.byType(PageReader), findsOneWidget);
      expect(
        find.text(english.text('reader.page_of', {'page': 2, 'count': 2})),
        findsOneWidget,
      );
      expect(downloads.progressOf(10).place, (position: 1, total: 2));
    });

    testWidgets('Next to a downloaded book reads it from the device', (
      tester,
    ) async {
      final server = readingServer();
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: server,
        root: downloadsFolder(),
      );
      await downloadNow(tester, downloads, [nextCbz]);
      unawaited(
        openBook(
          home(tester),
          sessionOf(tester),
          cbz.book,
          downloads: downloads,
        ),
      );
      await finishTransition(tester);
      await tester.pump();
      final asked = server.requests.length;

      await tester.tap(
        find.text(english.text('reader.next_book', {'name': 'Volume 4'})),
      );
      await finishTransition(tester);

      expect(find.widgetWithText(AppBar, 'Berserk 4'), findsOneWidget);
      expect(firstPageFile(tester), downloads.stored(10)!.pageFile(1).path);
      expect(
        askedSince(server, asked),
        isNot(contains(startsWith('/api/v1/books/10/pages'))),
      );
    });
  });
}
