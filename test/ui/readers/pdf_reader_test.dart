import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_http_client.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/home_screen.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/readers/pdf_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../support/fake_pdf_engine.dart';
import '../../support/fake_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late FakePdfEngine engine;
  late Directory temp;
  setUp(() {
    engine = FakePdfEngine();
    PdfrxEntryFunctions.instance = engine;
    temp = Directory.systemTemp.createTempSync('bookserver-pdf-');
    Pdfrx.cacheDirectoryPath = temp.path;
    Pdfrx.createHttpClient = null;
  });
  tearDown(() => temp.deleteSync(recursive: true));

  const book = Book(
    id: 7,
    title: 'A throne stolen',
    format: BookFormat.pdf,
    volume: 1,
  );

  Directory blockCache() => Directory('${temp.path}/pdfrx.cache');

  /// Leaves a file where pdfrx keeps the blocks it has downloaded.
  void leaveBlocks() =>
      File('${blockCache().path}/ab/cd/blocks.pdf').createSync(recursive: true);

  /// Starts the app signed in and opens the book the way a tap on its card does; the server
  /// answers a range request for the book's file, and for the book itself with [details]: by
  /// default, read in continuous scroll.
  Future<FakeServer> openReader(
    WidgetTester tester, {
    Future<http.Response> Function()? details,
  }) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => jsonAnswer([]),
        '/api/v1/books/7' =>
          await (details?.call() ??
              Future.value(
                jsonAnswer({'series': 3, 'reading_mode': 'continuous'}),
              )),
        '/api/v1/books/7/file' => http.Response(
          '%PDF',
          206,
          headers: {'content-range': 'bytes 0-3/1000'},
        ),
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
    openBook(tester.element(find.byType(HomeScreen)), session, book);
    await finishTransition(tester);
    return server;
  }

  testWidgets(
    "opens the book's file in byte ranges, page by page, with the app's timeout",
    (tester) async {
      await openReader(tester);

      final open = engine.opens.single;
      expect(open.uri, testOrigin.resolve(bookFilePath(7)));
      expect(open.rangeAccess, isTrue);
      expect(open.progressive, isTrue);
      expect(open.timeout, ApiClient.defaultTimeout);
      expect(find.widgetWithText(AppBar, 'A throne stolen'), findsOneWidget);
      expect(find.text(english.text('reader.opening')), findsOneWidget);
    },
  );

  testWidgets('pdfrx downloads through the session', (tester) async {
    final server = await openReader(tester);

    final client = Pdfrx.createHttpClient!();
    expect(client, isA<SessionHttpClient>());
    final response = await client.send(
      http.Request('GET', testOrigin.resolve(bookFilePath(7)))
        ..headers['Range'] = 'bytes=0-3',
    );

    expect(response.statusCode, 206);
    expect(server.requests.last.headers['authorization'], 'Bearer session-1');
    expect(server.requests.last.headers['range'], 'bytes=0-3');
  });

  testWidgets("a book that can't be opened says so; Try again opens it again", (
    tester,
  ) async {
    await openReader(tester);
    final openFailed = find.text(english.text('reader.open_failed'));
    final retry = find.widgetWithText(
      FilledButton,
      english.text('reader.retry'),
    );

    engine.opens.single.answer.completeError(
      const PdfException('Failed to download PDF file'),
    );
    await tester.pump();
    expect(openFailed, findsOneWidget);

    await tester.tap(retry);
    await tester.pump();
    expect(engine.opens, hasLength(2));
    expect(find.text(english.text('reader.opening')), findsOneWidget);

    engine.opens.last.answer.completeError(TimeoutException('no answer'));
    await tester.pump();
    expect(openFailed, findsOneWidget, reason: 'any failure says the same');
  });

  testWidgets(
    'downloaded blocks go before a book opens and after its reader closes',
    (tester) async {
      leaveBlocks();
      await openReader(tester);
      expect(
        blockCache().existsSync(),
        isFalse,
        reason: 'gone before the open',
      );

      leaveBlocks();
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(
        blockCache().existsSync(),
        isFalse,
        reason: 'gone after the close',
      );
    },
  );

  testWidgets('a reader that closes after another PDF reader opened leaves the downloaded blocks to that one, '
      'which deletes them as it closes', (tester) async {
    await openReader(tester);
    // The next reader opens before this one has closed, as a Next swaps them.
    final first = find.byType(PdfReader);
    unawaited(
      openBook(
        tester.element(first),
        tester.widget<PdfReader>(first).session,
        book,
      ),
    );
    await finishTransition(tester);
    leaveBlocks();

    final firstRoute = ModalRoute.of(
      tester.element(find.byType(PdfReader, skipOffstage: false).first),
    )!;
    Navigator.of(tester.element(first)).removeRoute(firstRoute);
    await tester.pump();
    expect(find.byType(PdfReader, skipOffstage: false), findsOneWidget);
    expect(
      blockCache().existsSync(),
      isTrue,
      reason: 'the reader still open is filling them',
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(PdfReader, skipOffstage: false), findsNothing);
    expect(blockCache().existsSync(), isFalse);
  });

  testWidgets('asks for the mode while the document opens, with the session', (
    tester,
  ) async {
    final server = await openReader(tester);

    expect(engine.opens, hasLength(1));
    final asked = [
      for (final request in server.requests)
        if (request.url.path == '/api/v1/books/7') request,
    ];
    expect(asked, hasLength(1), reason: 'before the document has opened');
    expect(asked.single.headers['authorization'], 'Bearer session-1');
    expect(find.text(english.text('reader.opening')), findsOneWidget);
  });

  testWidgets(
    "a mode that didn't load says the book can't be opened; Try again asks again",
    (tester) async {
      var asks = 0;
      await openReader(
        tester,
        details: () async {
          asks++;
          return http.Response('', 503);
        },
      );
      await tester.pump();

      expect(
        find.text(english.text('reader.open_failed')),
        findsOneWidget,
        reason: 'while the document is still opening',
      );
      expect(find.byTooltip(english.text('reader.mode')), findsNothing);

      await tester.tap(
        find.widgetWithText(FilledButton, english.text('reader.retry')),
      );
      await tester.pump();
      expect(engine.opens, hasLength(2));
      expect(asks, 2);
    },
  );

  /// The viewer's settings for [mode], with [pairs] side by side; its turns go to [turns], its taps
  /// to [onTap].
  PdfViewerParams paramsFor(
    ReadingMode mode, {
    bool pairs = false,
    List<int>? turns,
    VoidCallback? onTap,
  }) => pdfViewerParams(
    mode: mode,
    pairs: pairs,
    background: const Color(0xFF808080),
    onPageChanged: (_) {},
    onTap: onTap ?? () {},
    onTurn: turns?.add ?? (_) {},
    onInteractionStart: () {},
    onInteractionEnd: () {},
    onViewerReady: () {},
    onLink: (_) {},
  );

  test('scrolls one column, or shows one page at a time fitted to the window, either way', () {
    final continuous = paramsFor(ReadingMode.continuous);
    expect(continuous.layoutStrategy, const SequentialPagesLayout());
    expect(continuous.paging, isNull);
    expect(continuous.calculateCurrentPageNumber, isNull);

    final leftToRight = paramsFor(ReadingMode.ltr);
    expect(
      leftToRight.layoutStrategy,
      const SequentialPagesLayout(
        scrollDirection: Axis.horizontal,
        fitMode: PdfFitMode.fit,
      ),
    );
    expect(leftToRight.paging, const PdfPaging());
    expect(leftToRight.calculateCurrentPageNumber, isNull);

    final rightToLeft = paramsFor(ReadingMode.rtl);
    expect(rightToLeft.layoutStrategy, const RightToLeftPagesLayout());
    expect(rightToLeft.paging, const PdfPaging());
    expect(rightToLeft.calculateCurrentPageNumber, mostVisiblePage);

    for (final mode in ReadingMode.values) {
      expect(
        paramsFor(mode).keyHandlerParams.autofocus,
        isTrue,
        reason: '$mode',
      );
    }
  });

  test('with two pages side by side the paged modes lay them out in pairs, name the first of the '
      'pair on screen and still turn by the side a key points to; continuous scroll never pairs', () {
    final leftToRight = paramsFor(ReadingMode.ltr, pairs: true);
    expect(leftToRight.layoutStrategy, const SpreadsLayout());
    expect(leftToRight.paging, const PdfPaging());
    expect(leftToRight.calculateCurrentPageNumber, mostVisibleSpread);

    final turns = <int>[];
    final rightToLeft = paramsFor(ReadingMode.rtl, pairs: true, turns: turns);
    expect(rightToLeft.layoutStrategy, const SpreadsLayout(rightToLeft: true));
    expect(rightToLeft.paging, const PdfPaging());
    expect(rightToLeft.calculateCurrentPageNumber, mostVisibleSpread);
    rightToLeft.onKey!(
      const PdfViewerKeyHandlerParams(),
      LogicalKeyboardKey.arrowLeft,
      true,
    );
    expect(turns, [1]);

    final continuous = paramsFor(ReadingMode.continuous, pairs: true);
    expect(continuous.layoutStrategy, const SequentialPagesLayout());
    expect(continuous.paging, isNull);
    expect(continuous.calculateCurrentPageNumber, isNull);
  });

  test("in a paged mode the arrow keys turn the pages by the side they lie on; scrolling keeps pdfrx's keys", () {
    const keys = PdfViewerKeyHandlerParams();
    for (final (mode, left, right) in [
      (ReadingMode.ltr, -1, 1),
      (ReadingMode.rtl, 1, -1),
    ]) {
      final turns = <int>[];
      final onKey = paramsFor(mode, turns: turns).onKey!;

      expect(onKey(keys, LogicalKeyboardKey.arrowLeft, true), isTrue);
      expect(
        onKey(keys, LogicalKeyboardKey.arrowRight, false),
        isTrue,
        reason: 'a key held down turns on',
      );
      expect(
        onKey(keys, LogicalKeyboardKey.arrowDown, true),
        isNull,
        reason: "pdfrx's own",
      );
      expect(turns, [left, right], reason: '$mode');
    }
    expect(paramsFor(ReadingMode.continuous).onKey, isNull);
  });

  testWidgets("in a paged mode a tap on an outer third turns the page and one in the middle is the reader's; "
      "scrolling, every tap is the reader's", (tester) async {
    await tester.pumpWidget(
      const Center(child: SizedBox(width: 600, height: 400)),
    );
    final context = tester.element(find.byType(SizedBox));
    bool tapAt(PdfViewerParams params, double dx) => params.onGeneralTap!(
      context,
      PdfViewerController(),
      PdfViewerGeneralTapHandlerDetails(
        localPosition: Offset(dx, 200),
        documentPosition: Offset.zero,
        type: PdfViewerGeneralTapType.tap,
        tapOn: PdfViewerPart.background,
      ),
    );

    for (final (mode, expected) in [
      (ReadingMode.ltr, [-1, 1]),
      (ReadingMode.rtl, [1, -1]),
      (ReadingMode.continuous, <int>[]),
    ]) {
      final turns = <int>[];
      var taps = 0;
      final params = paramsFor(mode, turns: turns, onTap: () => taps++);

      for (final dx in [50.0, 550.0, 300.0]) {
        expect(tapAt(params, dx), isTrue, reason: '$mode at $dx');
      }
      expect(turns, expected, reason: '$mode');
      expect(taps, expected.isEmpty ? 3 : 1, reason: '$mode');
    }
  });

  test('right to left, page 1 lies at the right end, each page in a slot one window wide, the slots '
      'listed as they lie', () {
    final context = PdfPageLayoutContext(
      pages: [_Page(600, 800), _Page(800, 600), _Page(600, 900)],
      viewport: const Size(400, 600),
      paged: true,
    );
    final layout = const RightToLeftPagesLayout().resolve(context);
    final leftToRight = const SequentialPagesLayout(
      scrollDirection: Axis.horizontal,
      fitMode: PdfFitMode.fit,
    ).resolve(context);

    expect(layout.documentSize, const Size(1200, 600));
    expect(layout.effectivePrimaryAxis, Axis.horizontal);
    for (final (index, page) in layout.pageLayouts.indexed) {
      final mirrored = leftToRight.pageLayouts[index];
      expect(page.left, moreOrLessEquals(1200 - mirrored.right));
      expect(page.width, moreOrLessEquals(mirrored.width));
      expect((page.top, page.height), (mirrored.top, mirrored.height));
    }
    expect(layout.spreads, const [
      PdfPageRange.single(3),
      PdfPageRange.single(2),
      PdfPageRange.single(1),
    ]);
    for (final (index, (left, right)) in [
      (0.0, 400.0),
      (400.0, 800.0),
      (800.0, 1200.0),
    ].indexed) {
      final slot = layout.spreadSlots[index];
      expect(slot.left, moreOrLessEquals(left), reason: 'slot $index');
      expect(slot.right, moreOrLessEquals(right), reason: 'slot $index');
      final page = layout.spreads[index].firstPageNumber;
      expect(slot.contains(layout.pageLayouts[page - 1].center), isTrue);
    }
    expect(
      [for (var page = 0; page <= 4; page++) layout.spreadIndexOf(page)],
      [-1, 2, 1, 0, -1],
    );
  });

  test(
    "the page on screen is the one that takes up most of the window's width",
    () {
      const pages = [
        Rect.fromLTWH(800, 0, 400, 600),
        Rect.fromLTWH(400, 0, 400, 600),
        Rect.fromLTWH(0, 0, 400, 600),
      ];
      final controller = PdfViewerController();

      for (final (left, page) in [
        (800.0, 1),
        (500.0, 2),
        (100.0, 3),
        (1300.0, null),
      ]) {
        expect(
          mostVisiblePage(Rect.fromLTWH(left, 0, 400, 600), pages, controller),
          page,
          reason: '$left',
        );
      }
    },
  );

  /// Seven pages in a window that leaves 1000 × 700 inside the margins: the cover, two pages to
  /// pair, a page wider than tall, a pair of pages of different widths and a last page without a
  /// partner.
  PdfPageLayoutContext sevenPages() => PdfPageLayoutContext(
    pages: [
      _Page(500, 800),
      _Page(500, 800),
      _Page(500, 800),
      _Page(1000, 500),
      _Page(400, 800),
      _Page(600, 800),
      _Page(500, 800),
    ],
    viewport: const Size(1016, 716),
    paged: true,
  );

  /// Where [sevenPages] lie left to right: each spread fitted to the window as one, in the middle
  /// of a slot 1016 wide.
  const leftToRightRects = [
    Rect.fromLTWH(289.25, 8, 437.5, 700),
    Rect.fromLTWH(1086.5, 8, 437.5, 700),
    Rect.fromLTWH(1524, 8, 437.5, 700),
    Rect.fromLTWH(2040, 108, 1000, 500),
    Rect.fromLTWH(3118.5, 8, 350, 700),
    Rect.fromLTWH(3468.5, 8, 525, 700),
    Rect.fromLTWH(4353.25, 8, 437.5, 700),
  ];

  test('two pages side by side, left to right: the cover alone, a wide page alone, the rest in '
      'pairs meeting at the spine, each spread fitted as one in the middle of a slot one window '
      'wide', () {
    final layout = const SpreadsLayout().resolve(sevenPages());

    expect(layout.documentSize, const Size(5 * 1016, 716));
    expect(layout.effectivePrimaryAxis, Axis.horizontal);
    expect(layout.fitMode, PdfFitMode.fit);
    expect(layout.margin, SpreadsLayout.margin);
    expect(layout.pageLayouts, leftToRightRects);
    expect(layout.spreads, const [
      PdfPageRange.single(1),
      PdfPageRange(2, 3),
      PdfPageRange.single(4),
      PdfPageRange(5, 6),
      PdfPageRange.single(7),
    ]);
    for (final (index, bounds) in layout.spreadBounds.indexed) {
      expect(bounds.center.dx, (index + 0.5) * 1016, reason: 'spread $index');
    }
    expect(
      [for (var page = 0; page <= 8; page++) layout.spreadIndexOf(page)],
      [-1, 0, 1, 1, 2, 3, 3, 4, -1],
    );
  });

  test('right to left, the pages lie as in a mirror: page 1 at the right end, the first of a pair '
      'on the right, the spreads listed as they lie', () {
    final layout = const SpreadsLayout(rightToLeft: true).resolve(sevenPages());

    expect(layout.documentSize, const Size(5 * 1016, 716));
    expect(layout.pageLayouts, [
      for (final rect in leftToRightRects)
        Rect.fromLTRB(
          5080 - rect.right,
          rect.top,
          5080 - rect.left,
          rect.bottom,
        ),
    ]);
    expect(layout.pageLayouts[1].left, layout.pageLayouts[2].right);
    expect(layout.spreads, const [
      PdfPageRange.single(7),
      PdfPageRange(5, 6),
      PdfPageRange.single(4),
      PdfPageRange(2, 3),
      PdfPageRange.single(1),
    ]);
    expect(
      [for (var page = 0; page <= 8; page++) layout.spreadIndexOf(page)],
      [-1, 4, 3, 3, 2, 1, 1, 0, -1],
    );
  });

  test('a page pdfrx has not measured yet pairs as one taller than wide, at the size it guesses', () {
    PdfPageLayout laidOut({required bool measured}) =>
        const SpreadsLayout().resolve(
          PdfPageLayoutContext(
            pages: [
              _Page(500, 800),
              _Page(500, 800),
              _Page(1000, 500, isLoaded: measured),
              _Page(500, 800),
            ],
            viewport: const Size(1016, 716),
            paged: true,
          ),
        );

    final guessed = laidOut(measured: false);
    expect(guessed.spreads, const [
      PdfPageRange.single(1),
      PdfPageRange(2, 3),
      PdfPageRange.single(4),
    ]);
    expect(guessed.pageLayouts[2].width / guessed.pageLayouts[2].height, 2);

    expect(laidOut(measured: true).spreads, const [
      PdfPageRange.single(1),
      PdfPageRange.single(2),
      PdfPageRange.single(3),
      PdfPageRange.single(4),
    ]);
  });

  test("before the viewer knows its size, the pages lie one at a time, as pdfrx's own layouts lay them", () {
    final context = PdfPageLayoutContext(
      pages: [_Page(500, 800), _Page(500, 800), _Page(500, 800)],
      viewport: Size.zero,
      paged: true,
    );

    expect(
      const SpreadsLayout().resolve(context),
      const SequentialPagesLayout(
        scrollDirection: Axis.horizontal,
        fitMode: PdfFitMode.fit,
      ).resolve(context),
    );
    expect(
      const SpreadsLayout(rightToLeft: true).resolve(context),
      const RightToLeftPagesLayout().resolve(context),
    );
  });

  test('two layouts in pairs are alike when they run the same way', () {
    // ignore: prefer_const_constructors
    final built = SpreadsLayout(rightToLeft: true);

    expect(built, const SpreadsLayout(rightToLeft: true));
    expect(built.hashCode, const SpreadsLayout(rightToLeft: true).hashCode);
    expect(built, isNot(const SpreadsLayout()));
  });

  test('the page on screen is the first, in reading order, of the spread that takes up most of '
      "the window's width", () {
    final leftToRight = const SpreadsLayout().resolve(sevenPages());
    final rightToLeft = const SpreadsLayout(rightToLeft: true)
        .resolve(sevenPages());
    Rect viewAt(double left) => Rect.fromLTWH(left, 0, 1016, 716);

    for (final (left, page) in [
      (1016.0, 2),
      (2200.0, 4),
      (2900.0, 5),
      (6000.0, null),
    ]) {
      expect(
        spreadOnScreen(viewAt(left), leftToRight),
        page,
        reason: 'left to right at $left',
      );
    }
    for (final (left, page) in [(0.0, 7), (3048.0, 2), (4064.0, 1)]) {
      expect(
        spreadOnScreen(viewAt(left), rightToLeft),
        page,
        reason: 'right to left at $left',
      );
    }
  });

  test('a turn goes to the first page of the next spread in reading order, or of the one before, '
      'never past either end', () {
    for (final layout in [
      const SpreadsLayout().resolve(sevenPages()),
      const SpreadsLayout(rightToLeft: true).resolve(sevenPages()),
    ]) {
      expect(
        [
          for (var page = 0; page <= 8; page++)
            turnTarget(layout, page, forward: true),
        ],
        [null, 2, 4, 4, 5, 7, 7, null, null],
      );
      expect(
        [
          for (var page = 0; page <= 8; page++)
            turnTarget(layout, page, forward: false),
        ],
        [null, null, 1, 1, 2, 4, 4, 5, null],
      );
    }

    final threePages = PdfPageLayoutContext(
      pages: [_Page(500, 800), _Page(500, 800), _Page(500, 800)],
      viewport: const Size(1016, 716),
      paged: true,
    );
    for (final strategy in [
      const SequentialPagesLayout(
        scrollDirection: Axis.horizontal,
        fitMode: PdfFitMode.fit,
      ),
      const RightToLeftPagesLayout(),
    ]) {
      final layout = strategy.resolve(threePages);
      expect(
        [
          for (var page = 1; page <= 3; page++)
            (
              turnTarget(layout, page, forward: false),
              turnTarget(layout, page, forward: true),
            ),
        ],
        [(null, 2), (1, 3), (2, null)],
        reason: 'one page at a time: $strategy',
      );
    }
  });

  test(
    "a spread's rect holds both its pages; a page outside the book has none",
    () {
      final layout = const SpreadsLayout().resolve(sevenPages());

      expect(
        spreadRectOf(layout, 3),
        const Rect.fromLTRB(1086.5, 8, 1961.5, 708),
      );
      expect(spreadRectOf(layout, 2), spreadRectOf(layout, 3));
      expect(spreadRectOf(layout, 1), leftToRightRects[0]);
      expect(spreadRectOf(layout, 0), isNull);
      expect(spreadRectOf(layout, 8), isNull);
    },
  );

  test("the outline's rows list each node, then the ones beneath it, each with its page; a node goes "
      'to its place, one without a place nowhere', () {
    const chapter = PdfDest(3, PdfDestCommand.fit, null);
    final went = <PdfDest>[];

    final rows = outlineRows(const [
      PdfOutlineNode(
        title: 'Part One',
        dest: null,
        children: [
          PdfOutlineNode(title: 'Chapter 1', dest: chapter, children: []),
        ],
      ),
      PdfOutlineNode(
        title: 'Index',
        dest: PdfDest(9, PdfDestCommand.fit, null),
        children: [],
      ),
    ], went.add);

    expect(
      [
        for (final row in rows)
          (row.title, row.depth, row.go != null, row.page),
      ],
      [
        ('Part One', 0, false, null),
        ('Chapter 1', 1, true, 2),
        ('Index', 0, true, 8),
      ],
      reason: 'pages counted from 0, where pdfrx counts from 1',
    );
    rows[1].go!();
    expect(went, [chapter]);
  });

  test("a link to one of the PDF's own pages goes there, one out of it nowhere; an address written in "
      'its text is no link', () {
    final went = <PdfDest>[];
    final links = pdfViewerParams(
      mode: ReadingMode.continuous,
      background: const Color(0xFF808080),
      onPageChanged: (_) {},
      onTap: () {},
      onTurn: (_) {},
      onInteractionStart: () {},
      onInteractionEnd: () {},
      onViewerReady: () {},
      onLink: went.add,
    ).linkHandlerParams!;

    links.onLinkTap(
      const PdfLink([], dest: PdfDest(5, PdfDestCommand.fit, null)),
    );
    links.onLinkTap(PdfLink(const [], url: Uri.parse('https://example.com')));

    expect(went, [const PdfDest(5, PdfDestCommand.fit, null)]);
    expect(links.enableAutoLinkDetection, isFalse);
  });

  test('the viewer renders two window heights above and below the screen, measures pages as they '
      'come, and draws full detail once scrolling pauses', () {
    const background = Color(0xFF808080);
    final params = pdfViewerParams(
      mode: ReadingMode.continuous,
      background: background,
      onPageChanged: (_) {},
      onTap: () {},
      onTurn: (_) {},
      onInteractionStart: () {},
      onInteractionEnd: () {},
      onViewerReady: () {},
      onLink: (_) {},
    );

    expect(params.verticalCacheExtent, 2);
    expect(params.behaviorControlParams.loadPageDimensionsOnDemand, isTrue);
    expect(
      params.behaviorControlParams.partialImageLoadingDelay,
      const Duration(milliseconds: 0),
    );
    expect(params.backgroundColor, background);
  });

  testWidgets(
    'a single tap on the pages is the reader\'s; the viewer keeps the rest',
    (tester) async {
      var taps = 0;
      final params = pdfViewerParams(
        mode: ReadingMode.continuous,
        background: const Color(0xFF808080),
        onPageChanged: (_) {},
        onTap: () => taps++,
        onTurn: (_) {},
        onInteractionStart: () {},
        onInteractionEnd: () {},
        onViewerReady: () {},
        onLink: (_) {},
      );
      await tester.pumpWidget(const SizedBox());
      final context = tester.element(find.byType(SizedBox));

      bool tap(PdfViewerGeneralTapType type) => params.onGeneralTap!(
        context,
        PdfViewerController(),
        PdfViewerGeneralTapHandlerDetails(
          localPosition: Offset.zero,
          documentPosition: Offset.zero,
          type: type,
          tapOn: PdfViewerPart.background,
        ),
      );

      expect(tap(PdfViewerGeneralTapType.tap), isTrue);
      expect(taps, 1);
      for (final type in [
        PdfViewerGeneralTapType.doubleTap,
        PdfViewerGeneralTapType.longPress,
        PdfViewerGeneralTapType.secondaryTap,
      ]) {
        expect(tap(type), isFalse, reason: '$type');
      }
      expect(taps, 1);
    },
  );

  test('the start and the end of a drag or a pinch are reported, and the viewer being ready', () {
    var starts = 0;
    var ends = 0;
    var readies = 0;
    final params = pdfViewerParams(
      mode: ReadingMode.continuous,
      background: const Color(0xFF808080),
      onPageChanged: (_) {},
      onTap: () {},
      onTurn: (_) {},
      onInteractionStart: () => starts++,
      onInteractionEnd: () => ends++,
      onViewerReady: () => readies++,
      onLink: (_) {},
    );

    params.onInteractionStart!(ScaleStartDetails());
    params.onInteractionEnd!(ScaleEndDetails());
    params.onViewerReady!(_Document(), PdfViewerController());

    expect((starts, ends, readies), (1, 1, 1));
  });
}

/// A document the viewer settings are handed but never read from.
class _Document implements PdfDocument {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A page of [width] × [height] points: all a layout reads of one — measured, unless [isLoaded]
/// says the size is pdfrx's guess.
class _Page implements PdfPage {
  _Page(this.width, this.height, {this.isLoaded = true});

  @override
  final double width;

  @override
  final double height;

  @override
  final bool isLoaded;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
