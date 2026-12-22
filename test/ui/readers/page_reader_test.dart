import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/home_screen.dart';
import 'package:bookserver/ui/readers/double_pages_button.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/readers/page_column.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/ui/readers/reader_frame.dart';
import 'package:bookserver/ui/readers/zoom.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/images.dart';
import '../../support/memory_preferences_store.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  // Every test asks the same server for the same pages: none may come from a test before.
  setUp(() => PaintingBinding.instance.imageCache.clear());

  const book = Book(
    id: 7,
    title: 'Demo Comic',
    format: BookFormat.cbz,
    volume: 1,
  );

  http.Response pageList(int count) => jsonAnswer([
    for (var number = 1; number <= count; number++)
      {'number': number, 'width': 1200, 'height': 1800},
  ]);

  /// Book 7 as `GET /api/v1/books/7` answers it: read in [mode], part of [series], with the
  /// user's [progress] in it.
  http.Response details({
    String mode = 'ltr',
    int? series = 3,
    Map<String, Object?> progress = const {
      'position': null,
      'total': null,
      'finished': false,
    },
  }) => jsonAnswer({
    'id': 7,
    'title': 'Demo Comic',
    'format': 'cbz',
    'series': series,
    'reading_mode': mode,
    'progress': progress,
  });

  /// The bodies of the progress saves [server] got, in order.
  List<Object?> progressSaves(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path == '/api/v1/books/7/progress')
        jsonDecode(request.body),
  ];

  /// A server without libraries, whose book 7 lists its pages with [pages], answers for itself
  /// with [book] and answers page n with [page]; without [page], no page exists. A mode saved for
  /// series 3 goes to [save], which takes it by default. The book's chapters come from [chapters] —
  /// without it, 404, as from a server older than chapters — book 7's next book from [next], else
  /// 404, and the account is an [admin]'s. Series 3's checkpoints come from [checkpoints], else
  /// there are none, and a new one in book 7 is taken.
  FakeServer readerServer(
    Future<http.Response> Function() pages, {
    Future<http.Response> Function(int number)? page,
    Future<http.Response> Function()? book,
    Future<http.Response> Function(http.Request request)? save,
    Future<http.Response> Function()? chapters,
    Future<http.Response> Function()? next,
    Future<http.Response> Function()? checkpoints,
    bool admin = false,
  }) => bookServer((request) {
    final path = request.url.path;
    if (path == '/api/v1/series/3/checkpoints') {
      return checkpoints?.call() ?? Future.value(jsonAnswer([]));
    }
    if (path == '/api/v1/books/7/checkpoints' && request.method == 'POST') {
      // As the server answers an admin's new checkpoint.
      return Future.value(
        jsonAnswer({
          'id': 60,
          'book_id': 7,
          'total': null,
          'description': null,
          'parent_id': null,
          ...jsonDecode(request.body) as Map<String, Object?>,
        }, 201),
      );
    }
    if (path == '/api/v1/libraries') {
      return Future.value(jsonAnswer([]));
    }
    if (path == '/api/v1/books/7/next') {
      return next?.call() ?? Future.value(notFound());
    }
    if (path == '/api/v1/books/7/chapters') {
      if (request.method == 'POST') {
        // As the server answers an admin's new chapter.
        return Future.value(
          jsonAnswer({
            'id': 50,
            'book_id': 7,
            ...jsonDecode(request.body) as Map<String, Object?>,
          }, 201),
        );
      }
      return chapters?.call() ?? Future.value(notFound());
    }
    if (path == '/api/v1/account') {
      return Future.value(
        jsonAnswer({
          'id': 1,
          'username': 'alice',
          'email': 'alice@example.com',
          'email_verified': true,
          'role': admin ? 'admin' : 'member',
          'created_at': 1700000000,
          'last_login': null,
        }),
      );
    }
    if (path == '/api/v1/books/7') {
      return book?.call() ?? Future.value(details());
    }
    if (path == '/api/v1/series/3/reading_mode') {
      return save?.call(request) ??
          Future.value(jsonAnswer(jsonDecode(request.body)));
    }
    if (path == '/api/v1/books/7/pages') {
      return pages();
    }
    if (path == '/api/v1/books/7/progress') {
      return Future.value(jsonAnswer(jsonDecode(request.body)));
    }
    final number = RegExp(r'^/api/v1/books/7/pages/(\d+)$').firstMatch(path);
    if (number != null && page != null) {
      return page(int.parse(number[1]!));
    }
    return Future.value(notFound());
  });

  /// Starts the app signed in, on the device's [preferences], and opens the book the way a tap on
  /// its card does; the app asks whether the user is an admin when it [followAccount]s.
  Future<void> openReader(
    WidgetTester tester,
    FakeServer server, {
    Book opened = book,
    PreferencesController? preferences,
    bool followAccount = false,
    StartAt? startAt,
  }) async {
    final session = await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      preferences: preferences,
      followAccount: followAccount,
    );
    await tester.pumpAndSettle();
    final home = find.byType(HomeScreen);
    openBook(
      tester.element(home),
      session,
      opened,
      account: tester.widget<HomeScreen>(home).account,
      startAt: startAt,
    );
    await finishTransition(tester);
  }

  /// Lets a page turn run to its end; pages still loading keep `pumpAndSettle` from returning.
  Future<void> finishTurn(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  String pageOf(int page, int count) =>
      english.text('reader.page_of', {'page': page, 'count': count});

  List<String> pagesAskedFor(FakeServer server) => [
    for (final path in requestedPaths(server))
      if (path.startsWith('/api/v1/books/7/pages/')) path,
  ];

  PageTurner turner(WidgetTester tester) =>
      tester.widget<PageTurner>(find.byType(PageTurner));

  /// Opens the reading-mode menu in the bar and chooses the mode named [key]: taps its entry, whose
  /// ink layer lies over its name.
  Future<void> chooseMode(WidgetTester tester, String key) async {
    await tester.tap(find.byTooltip(english.text('reader.mode')));
    await finishTurn(tester);
    await tester.tap(
      find.ancestor(
        of: find.text(english.text(key)),
        matching: find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem<ReadingMode>,
        ),
      ),
    );
    await finishTurn(tester);
  }

  /// Brings back the bars a turn or a scroll hid: a tap in the middle of the pages [pages] shows,
  /// above the notice a page that didn't load shows.
  Future<void> showBars(WidgetTester tester, Finder pages) async {
    final area = tester.getRect(pages);
    await tester.tapAt(Offset(area.center.dx, area.top + area.height / 4));
    await finishTurn(tester);
    expect(
      tester.state<ReaderFrameState>(find.byType(ReaderFrame)).barShown,
      isTrue,
    );
  }

  final zoomEntries = find.byWidgetPredicate(
    (widget) => widget is CheckedPopupMenuItem<ZoomStep>,
  );

  /// Opens the zoom menu in the bar and chooses the step called [label].
  Future<void> chooseZoom(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip(english.text('reader.zoom')));
    await finishTurn(tester);
    await tester.tap(
      find.ancestor(of: find.text(label), matching: zoomEntries),
    );
    await finishTurn(tester);
  }

  /// The step the zoom menu has checked, null for none: opens the menu and closes it again.
  Future<ZoomStep?> zoomShown(WidgetTester tester) async {
    await tester.tap(find.byTooltip(english.text('reader.zoom')));
    await finishTurn(tester);
    final checked = [
      for (final entry in tester.widgetList<CheckedPopupMenuItem<ZoomStep>>(
        zoomEntries,
      ))
        if (entry.checked) entry.value,
    ];
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await finishTurn(tester);
    return checked.singleOrNull;
  }

  /// The zoom the pages show at.
  Matrix4 pageZoom(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .value;

  /// The column's own scrolling, the outermost in it: a page's notice scrolls as well.
  ScrollPosition columnScroll(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(PageColumn),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  testWidgets("opens on the first page, under the book's title", (
    tester,
  ) async {
    final server = readerServer(() async => pageList(3));
    await openReader(tester, server);

    expect(find.widgetWithText(AppBar, 'Demo Comic'), findsOneWidget);
    expect(find.text(pageOf(1, 3)), findsOneWidget);
    expect(find.widgetWithIcon(IconButton, Icons.refresh), findsNothing);
    final request = server.requests.singleWhere(
      (request) => request.url.path == '/api/v1/books/7/pages',
    );
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  testWidgets(
    "a book with a display title shows it in the top bar in place of its title",
    (tester) async {
      final server = readerServer(() async => pageList(3));
      await openReader(
        tester,
        server,
        opened: const Book(
          id: 7,
          title: 'Demo Comic',
          displayTitle: 'The First Night',
          format: BookFormat.cbz,
          volume: 1,
        ),
      );

      expect(find.widgetWithText(AppBar, 'The First Night'), findsOneWidget);
      expect(find.text('Demo Comic'), findsNothing);
    },
  );

  testWidgets('loads the page on screen and the next one, with the session', (
    tester,
  ) async {
    final server = readerServer(() async => pageList(3));
    await openReader(tester, server);

    expect(
      pagesAskedFor(server),
      unorderedEquals(['/api/v1/books/7/pages/1', '/api/v1/books/7/pages/2']),
    );
    for (final request in server.requests) {
      expect(request.headers['authorization'], 'Bearer session-1');
    }
  });

  testWidgets("decodes a page no wider than twice the window's shorter side", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await openReader(tester, readerServer(() async => pageList(1)));

    expect(
      tester.widget<Image>(find.byType(Image)).image,
      isA<ResizeImage>().having((image) => image.width, 'width', 2340),
    );
  });

  testWidgets('the arrow keys turn the pages, never past either end', (
    tester,
  ) async {
    final server = readerServer(() async => pageList(3));
    await openReader(tester, server);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await finishTurn(tester);
    expect(find.text(pageOf(1, 3)), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    expect(find.text(pageOf(2, 3)), findsOneWidget);
    expect(pagesAskedFor(server), contains('/api/v1/books/7/pages/3'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    expect(find.text(pageOf(3, 3)), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await finishTurn(tester);
    expect(find.text(pageOf(2, 3)), findsOneWidget);
  });

  testWidgets('a swipe turns the page', (tester) async {
    await openReader(tester, readerServer(() async => pageList(3)));

    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await finishTurn(tester);

    expect(find.text(pageOf(2, 3)), findsOneWidget);
  });

  testWidgets('a zoomed page holds still under a swipe; a turn zooms out', (
    tester,
  ) async {
    await openReader(tester, readerServer(() async => pageList(3)));
    final zoom = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    zoom.value = Matrix4.diagonal3Values(2, 2, 1);
    await tester.pump();

    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await finishTurn(tester);
    expect(find.text(pageOf(1, 3)), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    expect(find.text(pageOf(2, 3)), findsOneWidget);
    expect(zoom.value.getMaxScaleOnAxis(), 1);
  });

  testWidgets(
    'a tap on the page shows and hides the bars; a turn hides them, the count stays',
    (tester) async {
      // No page loads, so each shows why: text to tap, with Try again under it.
      await openReader(tester, readerServer(() async => pageList(3)));
      await tester.pump();
      final frame = tester.state<ReaderFrameState>(find.byType(ReaderFrame));
      final onPage = find.text(english.text('reader.page_failed')).first;
      expect(frame.barShown, isTrue);

      await tester.tap(onPage);
      await finishTurn(tester);
      expect(frame.barShown, isFalse);

      await tester.tap(onPage);
      await finishTurn(tester);
      expect(frame.barShown, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await finishTurn(tester);
      expect(frame.barShown, isFalse);
      expect(find.text(pageOf(2, 3)), findsOneWidget);
    },
  );

  testWidgets("a page that didn't load says so, and Try again loads it", (
    tester,
  ) async {
    var tries = 0;
    final server = readerServer(
      () async => pageList(2),
      page: (number) async => switch (number) {
        1 when ++tries == 1 => jsonAnswer({'error': 'internal_error'}, 500),
        1 => http.Response.bytes(onePixelPng, 200),
        _ => notFound(),
      },
    );
    await openReader(tester, server);
    await tester.pump();
    expect(find.text(english.text('reader.page_failed')), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('reader.retry')),
      );
      await tester.pump();
      await tester.pump();
      await loaded(tester.widget<Image>(find.byType(Image)).image);
    });
    await tester.pump();

    expect(find.text(english.text('reader.page_failed')), findsNothing);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    expect(
      pagesAskedFor(server).where((path) => path.endsWith('/pages/1')),
      hasLength(2),
    );
  });

  testWidgets("a book without pages says it can't be opened", (tester) async {
    await openReader(tester, readerServer(() async => pageList(0)));

    expect(find.text(english.text('reader.open_failed')), findsOneWidget);
  });

  testWidgets(
    "a page list that didn't load says why, with Try again under it",
    (tester) async {
      var calls = 0;
      await openReader(
        tester,
        readerServer(
          () async => ++calls == 1 ? http.Response('', 503) : pageList(2),
        ),
      );
      expect(find.text(english.text('connection.unreachable')), findsOneWidget);

      await tester.tap(
        find.widgetWithText(FilledButton, english.text('reader.retry')),
      );
      await finishTurn(tester);

      expect(find.text(pageOf(1, 2)), findsOneWidget);
    },
  );

  testWidgets(
    'opens in the mode the server answers for the book, its button showing it',
    (tester) async {
      await openReader(
        tester,
        readerServer(
          () async => pageList(3),
          book: () async => details(mode: 'rtl'),
        ),
      );

      expect(turner(tester).rightToLeft, isTrue);
      expect(find.byIcon(Icons.west), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await finishTurn(tester);
      expect(
        find.text(pageOf(2, 3)),
        findsOneWidget,
        reason: 'right to left, the left arrow goes forward',
      );
    },
  );

  testWidgets('asks for the pages and the mode at once, with the session', (
    tester,
  ) async {
    final pages = Completer<http.Response>();
    final server = readerServer(() => pages.future);
    await openReader(tester, server);

    expect(
      requestedPaths(server),
      containsAll(['/api/v1/books/7/pages', '/api/v1/books/7']),
      reason: 'the mode is asked for while the pages are on their way',
    );
    expect(find.text(english.text('reader.opening')), findsOneWidget);

    pages.complete(pageList(3));
    await finishTurn(tester);
    expect(find.text(pageOf(1, 3)), findsOneWidget);
    for (final request in server.requests) {
      expect(request.headers['authorization'], 'Bearer session-1');
    }
  });

  testWidgets(
    'a mode this version of the app does not know reads left to right',
    (tester) async {
      await openReader(
        tester,
        readerServer(
          () async => pageList(3),
          book: () async => details(mode: 'webtoon'),
        ),
      );

      expect(turner(tester).rightToLeft, isFalse);
      expect(find.byIcon(Icons.east), findsOneWidget);
    },
  );

  testWidgets("a mode that didn't load says why, with Try again under it", (
    tester,
  ) async {
    var calls = 0;
    await openReader(
      tester,
      readerServer(
        () async => pageList(2),
        book: () async =>
            ++calls == 1 ? http.Response('', 503) : details(mode: 'rtl'),
      ),
    );
    expect(find.text(english.text('connection.unreachable')), findsOneWidget);
    expect(find.byTooltip(english.text('reader.mode')), findsNothing);

    await tester.tap(
      find.widgetWithText(FilledButton, english.text('reader.retry')),
    );
    await finishTurn(tester);

    expect(find.text(pageOf(1, 2)), findsOneWidget);
    expect(turner(tester).rightToLeft, isTrue);
  });

  testWidgets(
    'the mode menu offers the three modes, the one on screen checked',
    (tester) async {
      await openReader(tester, readerServer(() async => pageList(3)));

      await tester.tap(find.byTooltip(english.text('reader.mode')));
      await finishTurn(tester);

      final items = tester.widgetList<CheckedPopupMenuItem<ReadingMode>>(
        find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem<ReadingMode>,
        ),
      );
      expect(
        [for (final item in items) (item.value, item.checked)],
        [
          (ReadingMode.rtl, false),
          (ReadingMode.ltr, true),
          (ReadingMode.continuous, false),
        ],
      );
      for (final key in [
        'reader.mode_rtl',
        'reader.mode_ltr',
        'reader.mode_continuous',
      ]) {
        expect(find.text(english.text(key)), findsOneWidget, reason: key);
      }
    },
  );

  testWidgets(
    'a mode chosen shows at once, keeps the page, and is saved for the series',
    (tester) async {
      final saves = <http.Request>[];
      final saved = Completer<http.Response>();
      await openReader(
        tester,
        readerServer(
          () async => pageList(3),
          save: (request) {
            saves.add(request);
            return saved.future;
          },
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await finishTurn(tester);
      expect(find.text(pageOf(2, 3)), findsOneWidget);
      await showBars(tester, find.byType(PageTurner));

      await chooseMode(tester, 'reader.mode_rtl');

      expect(turner(tester).rightToLeft, isTrue, reason: 'before the save');
      expect(find.byIcon(Icons.west), findsOneWidget);
      expect(find.text(pageOf(2, 3)), findsOneWidget);
      final request = saves.single;
      expect(request.method, 'PUT');
      expect(request.headers['authorization'], 'Bearer session-1');
      expect(jsonDecode(request.body), {'mode': 'rtl'});

      saved.complete(jsonAnswer({'mode': 'rtl'}));
      await finishTurn(tester);
      expect(find.text(english.text('reader.mode_not_saved')), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await finishTurn(tester);
      expect(
        find.text(pageOf(3, 3)),
        findsOneWidget,
        reason: 'the keys still reach the pages, now right to left',
      );
    },
  );

  testWidgets('a refused save keeps the mode on screen and says so', (
    tester,
  ) async {
    await openReader(
      tester,
      readerServer(
        () async => pageList(3),
        save: (_) async => jsonAnswer({'error': 'internal_error'}, 500),
      ),
    );

    await chooseMode(tester, 'reader.mode_rtl');

    expect(find.text(english.text('reader.mode_not_saved')), findsOneWidget);
    expect(turner(tester).rightToLeft, isTrue);
  });

  testWidgets('a book outside any series switches without saving', (
    tester,
  ) async {
    final server = readerServer(
      () async => pageList(3),
      book: () async => details(series: null),
    );
    await openReader(tester, server);

    await chooseMode(tester, 'reader.mode_rtl');

    expect(turner(tester).rightToLeft, isTrue);
    expect([
      for (final path in requestedPaths(server))
        if (path.endsWith('/reading_mode')) path,
    ], isEmpty);
  });

  testWidgets('right to left, the left edge of a page goes forward', (
    tester,
  ) async {
    await openReader(
      tester,
      readerServer(
        () async => pageList(3),
        book: () async => details(mode: 'rtl'),
      ),
    );
    final pages = tester.getRect(find.byType(PageTurner));

    await tester.tapAt(pages.centerLeft + const Offset(20, 0));
    await finishTurn(tester);
    expect(find.text(pageOf(2, 3)), findsOneWidget);

    await tester.tapAt(pages.centerRight - const Offset(20, 0));
    await finishTurn(tester);
    expect(find.text(pageOf(1, 3)), findsOneWidget);
  });

  testWidgets(
    'continuous scroll takes over at the page on screen, and the pages take over from it',
    (tester) async {
      await openReader(tester, readerServer(() async => pageList(3)));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await finishTurn(tester);
      await showBars(tester, find.byType(PageTurner));

      await chooseMode(tester, 'reader.mode_continuous');

      expect(find.byType(PageColumn), findsOneWidget);
      expect(find.byType(PageTurner), findsNothing);
      expect(find.byType(InteractiveViewer), findsNothing, reason: 'no zoom');
      expect(find.byIcon(Icons.south), findsOneWidget);
      expect(find.text(pageOf(2, 3)), findsOneWidget);

      columnScroll(tester).jumpTo(columnScroll(tester).maxScrollExtent);
      await finishTurn(tester);
      expect(
        find.text(pageOf(3, 3)),
        findsOneWidget,
        reason: 'the page in the middle of the screen',
      );

      await showBars(tester, find.byType(PageColumn));
      await chooseMode(tester, 'reader.mode_ltr');
      expect(find.byType(PageTurner), findsOneWidget);
      expect(find.text(pageOf(3, 3)), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await finishTurn(tester);
      expect(find.text(pageOf(2, 3)), findsOneWidget);
    },
  );

  testWidgets('the keys scroll the column as soon as it shows', (tester) async {
    await openReader(tester, readerServer(() async => pageList(3)));

    await chooseMode(tester, 'reader.mode_continuous');
    final before = columnScroll(tester).pixels;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await finishTurn(tester);

    expect(columnScroll(tester).pixels, greaterThan(before));
  });

  testWidgets('a book read in continuous scroll opens in its column; a scroll hides the bars, a tap '
      'shows them', (tester) async {
    await openReader(
      tester,
      readerServer(
        () async => pageList(3),
        book: () async => details(mode: 'continuous'),
      ),
    );
    final frame = tester.state<ReaderFrameState>(find.byType(ReaderFrame));
    expect(find.byType(PageColumn), findsOneWidget);
    expect(find.text(pageOf(1, 3)), findsOneWidget);
    expect(frame.barShown, isTrue);

    await tester.drag(find.byType(PageColumn), const Offset(0, -300));
    await finishTurn(tester);
    expect(frame.barShown, isFalse);

    await showBars(tester, find.byType(PageColumn));
  });

  testWidgets("the column's pages decode at the page turner's width", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await openReader(
      tester,
      readerServer(
        () async => pageList(1),
        book: () async => details(mode: 'continuous'),
      ),
    );

    expect(
      tester.widget<Image>(find.byType(Image)).image,
      isA<ResizeImage>().having((image) => image.width, 'width', 2340),
    );
  });

  testWidgets('the zoom starts at fit page; a step chosen holds as the pages turn; a pinch shows none '
      'until the next turn undoes it', (tester) async {
    await openReader(tester, readerServer(() async => pageList(3)));
    expect(await zoomShown(tester), ZoomStep.fitPage);
    expect(pageZoom(tester), Matrix4.identity());

    await chooseZoom(tester, english.text('reader.zoom_fit_width'));
    // The listed pages are 1200 × 1800.
    final fitWidth = zoomOf(
      ZoomStep.fitWidth,
      2 / 3,
      tester.getSize(find.byType(PageTurner)),
    );
    expect(pageZoom(tester), fitWidth);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    expect(find.text(pageOf(2, 3)), findsOneWidget);
    expect(pageZoom(tester), fitWidth, reason: 'the step holds');

    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    viewer.onInteractionStart!(ScaleStartDetails());
    viewer.transformationController!.value = Matrix4.diagonal3Values(3, 3, 1);
    viewer.onInteractionEnd!(ScaleEndDetails());
    await tester.pump();
    await showBars(tester, find.byType(PageTurner));
    expect(await zoomShown(tester), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    expect(pageZoom(tester), fitWidth, reason: 'the turn undid the pinch');
    await showBars(tester, find.byType(PageTurner));
    expect(await zoomShown(tester), ZoomStep.fitWidth);
  });

  testWidgets('continuous scroll has no zoom', (tester) async {
    await openReader(
      tester,
      readerServer(
        () async => pageList(3),
        book: () async => details(mode: 'continuous'),
      ),
    );

    expect(find.byTooltip(english.text('reader.mode')), findsOneWidget);
    expect(find.byTooltip(english.text('reader.zoom')), findsNothing);
  });

  testWidgets('a book opens at the page it was left on', (tester) async {
    final server = readerServer(
      () async => pageList(3),
      book: () async =>
          details(progress: {'position': 1, 'total': 3, 'finished': false}),
    );

    await openReader(tester, server);

    expect(find.text(pageOf(2, 3)), findsOneWidget);
    expect(turner(tester).initialIndex, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(progressSaves(server), isEmpty, reason: 'opening is no move');
  });

  testWidgets(
    "a book opened at a checkpoint's page opens there, and saves its place from there once it moves",
    (tester) async {
      final server = readerServer(
        () async => pageList(4),
        book: () async =>
            details(progress: {'position': 3, 'total': 4, 'finished': false}),
      );

      await openReader(tester, server, startAt: (position: 1, total: null));

      expect(find.text(pageOf(2, 4)), findsOneWidget);
      expect(turner(tester).initialIndex, 1);
      await tester.pump(const Duration(seconds: 3));
      expect(progressSaves(server), isEmpty, reason: 'opening is no move');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await finishTurn(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(progressSaves(server), [
        {'position': 2, 'total': 4},
      ]);
    },
  );

  testWidgets(
    'a page is saved once it rests, and the last page at once as the end',
    (tester) async {
      final server = readerServer(() async => pageList(3));
      await openReader(tester, server);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await finishTurn(tester);
      expect(progressSaves(server), isEmpty, reason: 'not rested yet');
      // The page counts as turned partway through the turn, so its rest ends after the key's 2 s.
      await tester.pump(const Duration(seconds: 2));
      expect(progressSaves(server), [
        {'position': 1, 'total': 3},
      ]);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await finishTurn(tester);

      expect(progressSaves(server), [
        {'position': 1, 'total': 3},
        {
          'position': 2,
          'total': 3,
          'finished': true,
          'utc_offset': utcOffsetNow,
        },
      ], reason: 'within a second: the end waits for no rest');
    },
  );

  testWidgets(
    'a finished book opens at its first page, and a turn unmarks it',
    (tester) async {
      final server = readerServer(
        () async => pageList(3),
        book: () async =>
            details(progress: {'position': 2, 'total': 3, 'finished': true}),
      );
      await openReader(tester, server);
      expect(find.text(pageOf(1, 3)), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await finishTurn(tester);
      await tester.pump(const Duration(seconds: 2));

      expect(progressSaves(server), [
        {'position': 1, 'total': 3, 'finished': false},
      ]);
    },
  );

  testWidgets('closing the reader saves the page at once', (tester) async {
    final server = readerServer(() async => pageList(3));
    await openReader(tester, server);
    final turned = tester.binding.clock.now();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(pageOf(2, 3)), findsOneWidget);
    await showBars(tester, find.byType(PageTurner));

    await tester.pageBack();
    // The reader closes once its route is gone; well within the 2 s a page rests.
    while (find.byType(PageTurner).evaluate().isNotEmpty) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump();

    expect(progressSaves(server), [
      {'position': 1, 'total': 3},
    ]);
    expect(
      tester.binding.clock.now().difference(turned),
      lessThan(const Duration(seconds: 2)),
      reason: 'saved by the close, not by the rest',
    );
  });

  /// Book 7's next as `GET /api/v1/books/7/next` answers it: book 8, volume 2.
  Future<http.Response> volumeTwo() async => jsonAnswer({
    'id': 8,
    'title': 'Demo Comic',
    'format': 'cbz',
    'volume_number': 2,
    'chapter_number': null,
  });

  Finder nextVolume() =>
      find.text(english.text('reader.next_book', {'name': 'Volume 2'}));

  List<String> nextAskedFor(FakeServer server) => [
    for (final path in requestedPaths(server))
      if (path.endsWith('/next')) path,
  ];

  testWidgets('the last page offers the next book, asked for once as the book opens; a turn back takes it '
      'away', (tester) async {
    final server = readerServer(() async => pageList(3), next: volumeTwo);
    await openReader(tester, server);
    expect(nextAskedFor(server), ['/api/v1/books/7/next']);
    expect(nextVolume(), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    expect(nextVolume(), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    expect(nextVolume(), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await finishTurn(tester);
    expect(nextVolume(), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
    expect(nextVolume(), findsOneWidget);
    expect(nextAskedFor(server), ['/api/v1/books/7/next']);
  });

  testWidgets('a book opened on its last page offers the next one at once', (
    tester,
  ) async {
    await openReader(
      tester,
      readerServer(
        () async => pageList(3),
        book: () async =>
            details(progress: {'position': 2, 'total': 3, 'finished': false}),
        next: volumeTwo,
      ),
    );
    await tester.pump();

    expect(nextVolume(), findsOneWidget);
  });

  testWidgets(
    'in continuous scroll the next book shows once the last page is in the middle of the screen',
    (tester) async {
      await openReader(
        tester,
        readerServer(
          () async => pageList(3),
          book: () async => details(mode: 'continuous'),
          next: volumeTwo,
        ),
      );
      expect(nextVolume(), findsNothing);

      columnScroll(tester).jumpTo(columnScroll(tester).maxScrollExtent);
      await finishTurn(tester);
      expect(nextVolume(), findsOneWidget);

      columnScroll(tester).jumpTo(0);
      await finishTurn(tester);
      expect(nextVolume(), findsNothing);
    },
  );

  testWidgets(
    'a book with nothing after it, such as one in no series, shows none at its end',
    (tester) async {
      final server = readerServer(
        () async => pageList(2),
        book: () async => details(series: null),
        next: () async => jsonAnswer(null),
      );
      await openReader(tester, server);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await finishTurn(tester);

      expect(find.text(pageOf(2, 2)), findsOneWidget);
      expect(nextAskedFor(server), ['/api/v1/books/7/next']);
      expect(find.byType(FloatingActionButton), findsNothing);
    },
  );

  /// The device's preferences, with two pages side by side.
  Future<PreferencesController> twoPages() async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(doublePages: true),
    );
    await preferences.load();
    return preferences;
  }

  String pagesOf(int first, int last, int count) => english.text(
    'reader.pages_of',
    {'first': first, 'last': last, 'count': count},
  );

  Future<void> turnRight(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await finishTurn(tester);
  }

  testWidgets(
    'with two pages on, the cover shows alone and a turn the next two, loading the pair ahead',
    (tester) async {
      final server = readerServer(() async => pageList(5));
      await openReader(tester, server, preferences: await twoPages());
      expect(find.text(pageOf(1, 5)), findsOneWidget);

      await turnRight(tester);

      expect(find.text(pagesOf(2, 3, 5)), findsOneWidget);
      expect(pagesAskedFor(server).toSet(), {
        for (var number = 1; number <= 5; number++)
          '/api/v1/books/7/pages/$number',
      });
    },
  );

  testWidgets('a page wider than tall stands alone, and so does the page '
      'before it', (tester) async {
    final server = readerServer(
      () async => jsonAnswer([
        for (var number = 1; number <= 5; number++)
          {
            'number': number,
            'width': number == 3 ? 2400 : 1200,
            'height': 1800,
          },
      ]),
    );
    await openReader(tester, server, preferences: await twoPages());

    await turnRight(tester);
    expect(find.text(pageOf(2, 5)), findsOneWidget);
    await turnRight(tester);
    expect(find.text(pageOf(3, 5)), findsOneWidget);
    await turnRight(tester);
    expect(find.text(pagesOf(4, 5, 5)), findsOneWidget);
  });

  testWidgets(
    'a turn to the last pair saves the book finished at once, at its last page',
    (tester) async {
      final server = readerServer(() async => pageList(5));
      await openReader(tester, server, preferences: await twoPages());

      await turnRight(tester);
      await turnRight(tester);

      expect(progressSaves(server), [
        {
          'position': 4,
          'total': 5,
          'finished': true,
          'utc_offset': utcOffsetNow,
        },
      ]);
    },
  );

  testWidgets('a book opened on its last pair is finished at once', (
    tester,
  ) async {
    final server = readerServer(
      () async => pageList(5),
      book: () async =>
          details(progress: {'position': 3, 'total': 5, 'finished': false}),
    );
    await openReader(tester, server, preferences: await twoPages());
    await tester.pump();

    expect(find.text(pagesOf(4, 5, 5)), findsOneWidget);
    expect(progressSaves(server), [
      {'position': 4, 'total': 5, 'finished': true, 'utc_offset': utcOffsetNow},
    ]);
  });

  testWidgets("turning the window upright shows the pair's first page alone, decoded at the same width, "
      'and turning it back pairs them again', (tester) async {
    addTearDown(tester.view.reset);
    final server = readerServer(() async => pageList(5));
    await openReader(tester, server, preferences: await twoPages());
    await turnRight(tester);
    Set<int?> decodeWidths() => {
      for (final image in tester.widgetList<Image>(find.byType(Image)))
        (image.image as ResizeImage).width,
    };
    final widths = decodeWidths();

    tester.view.physicalSize = const Size(1800, 2400);
    await finishTurn(tester);
    expect(find.text(pageOf(2, 5)), findsOneWidget);
    expect(find.byType(DoublePagesButton), findsNothing);
    expect(decodeWidths(), widths);

    tester.view.physicalSize = const Size(2400, 1800);
    await finishTurn(tester);
    expect(find.text(pagesOf(2, 3, 5)), findsOneWidget);
  });

  testWidgets('the switch shows while pages turn, not in continuous scroll', (
    tester,
  ) async {
    await openReader(tester, readerServer(() async => pageList(3)));
    expect(find.byType(DoublePagesButton), findsOneWidget);

    await chooseMode(tester, 'reader.mode_continuous');

    expect(find.byType(DoublePagesButton), findsNothing);
  });

  testWidgets("the switch pairs the pages without losing the page, and a pair that shows the book's end "
      'finishes it', (tester) async {
    final server = readerServer(() async => pageList(3));
    await openReader(tester, server);
    await turnRight(tester);
    expect(find.text(pageOf(2, 3)), findsOneWidget);
    await showBars(tester, find.byType(PageTurner));

    await tester.tap(find.byTooltip(english.text('reader.double_pages')));
    await finishTurn(tester);
    expect(find.text(pagesOf(2, 3, 3)), findsOneWidget);
    expect(progressSaves(server), [
      {'position': 2, 'total': 3, 'finished': true, 'utc_offset': utcOffsetNow},
    ]);

    await tester.tap(find.byTooltip(english.text('reader.single_page')));
    await finishTurn(tester);
    expect(find.text(pageOf(2, 3)), findsOneWidget);
  });

  /// Book 7's chapters as `GET /api/v1/books/7/chapters` lists them: each name on its page.
  http.Response chapterList(Map<String, int> pages) => jsonAnswer([
    for (final (index, MapEntry(key: name, value: page))
        in pages.entries.indexed)
      {'id': index + 1, 'book_id': 7, 'name': name, 'page': page},
  ]);

  final contents = find.byTooltip('Contents');

  /// Opens the contents and chooses the chapter called [name].
  Future<void> goToChapter(WidgetTester tester, String name) async {
    await tester.tap(contents);
    await finishTurn(tester);
    await tester.tap(find.text(name));
    await finishTurn(tester);
  }

  testWidgets("a comic's contents are the chapters an admin added; a member's tap on one turns to "
      'its page', (tester) async {
    final server = readerServer(
      () async => pageList(6),
      chapters: () async => chapterList({'Prologue': 0, 'The Fall': 3}),
    );
    await openReader(tester, server);
    expect(contents, findsOneWidget);

    await goToChapter(tester, 'The Fall');

    expect(find.text(pageOf(4, 6)), findsOneWidget);
    expect(progressSaves(server), isEmpty, reason: 'saved once it rests');
  });

  testWidgets("with two pages on, a chapter's page shows in its pair", (
    tester,
  ) async {
    final server = readerServer(
      () async => pageList(6),
      chapters: () async => chapterList({'The Fall': 3}),
    );
    await openReader(tester, server, preferences: await twoPages());

    await goToChapter(tester, 'The Fall');

    expect(find.text(pagesOf(4, 5, 6)), findsOneWidget);
  });

  testWidgets("in continuous scroll, a chapter's page comes to the top", (
    tester,
  ) async {
    final server = readerServer(
      () async => pageList(6),
      book: () async => details(mode: 'continuous'),
      chapters: () async => chapterList({'The Fall': 3}),
    );
    await openReader(tester, server);

    await goToChapter(tester, 'The Fall');

    expect(find.text(pageOf(4, 6)), findsOneWidget);
    final column = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(PageColumn),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // Three pages above it, each 800 wide and 1200 tall.
    expect(column.position.pixels, 3 * 1200);
  });

  testWidgets(
    'the pages never wait for the chapters, which show once they arrive',
    (tester) async {
      final answer = Completer<http.Response>();
      await openReader(
        tester,
        readerServer(() async => pageList(3), chapters: () => answer.future),
      );
      expect(find.text(pageOf(1, 3)), findsOneWidget);
      expect(contents, findsNothing);

      answer.complete(chapterList({'Prologue': 0}));
      await finishTurn(tester);

      expect(contents, findsOneWidget);
    },
  );

  testWidgets('a member has no contents in a comic without chapters, nor from a server without '
      'them', (tester) async {
    await openReader(
      tester,
      readerServer(
        () async => pageList(3),
        chapters: () async => jsonAnswer([]),
      ),
    );
    expect(contents, findsNothing);
  });

  testWidgets('an admin has the contents button in a comic without chapters', (
    tester,
  ) async {
    await openReader(
      tester,
      readerServer(() async => pageList(3), admin: true),
      followAccount: true,
    );

    expect(contents, findsOneWidget);
  });

  testWidgets('an admin adds a chapter starting at the page on screen, and it shows in the open '
      'contents', (tester) async {
    final server = readerServer(
      () async => pageList(6),
      chapters: () async => jsonAnswer([]),
      admin: true,
    );
    await openReader(tester, server, followAccount: true);
    await turnRight(tester);
    await turnRight(tester);
    await showBars(tester, find.byType(PageTurner));
    await tester.tap(contents);
    await finishTurn(tester);

    await tester.tap(find.text(english.text('reader.chapter_add')));
    await finishTurn(tester);
    final page = find.widgetWithText(
      TextField,
      english.text('reader.chapter_page'),
    );
    expect(tester.widget<TextField>(page).controller!.text, '3');
    await tester.enterText(
      find.widgetWithText(TextField, english.text('reader.chapter_name')),
      'The Fall',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await finishTurn(tester);

    final added = server.requests.singleWhere(
      (request) => request.method == 'POST',
    );
    expect(added.url.path, '/api/v1/books/7/chapters');
    expect(jsonDecode(added.body), {'name': 'The Fall', 'page': 2});
    expect(find.widgetWithText(ListTile, 'The Fall'), findsOneWidget);
  });

  group('checkpoints', () {
    Finder add() => find.byTooltip(english.text('browse.checkpoint_add'));

    /// A checkpoint of series 3 as the server lists one, named "Arc [id]".
    Map<String, Object?> checkpointJson(int id, {int? parent}) => {
      'id': id,
      'book_id': 6,
      'position': 0,
      'total': null,
      'name': 'Arc $id',
      'description': null,
      'parent_id': parent,
    };

    testWidgets("an admin adds a checkpoint at the page on screen from the reader's controls, under one of "
        "the series' arcs, and is told so", (tester) async {
      final server = readerServer(
        () async => pageList(4),
        book: () async =>
            details(progress: {'position': 2, 'total': 4, 'finished': false}),
        checkpoints: () async =>
            jsonAnswer([checkpointJson(1), checkpointJson(2, parent: 1)]),
        admin: true,
      );
      await openReader(tester, server, followAccount: true);

      await tester.tap(add());
      await finishTurn(tester);
      expect(
        find.text(english.text('browse.checkpoint_at_page', {'page': 3})),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextField, english.text('browse.checkpoint_page')),
        findsNothing,
      );
      await tester.enterText(
        find.widgetWithText(TextField, english.text('browse.checkpoint_name')),
        'The Eclipse',
      );
      await tester.tap(find.byType(DropdownButtonFormField<int?>));
      await finishTurn(tester);
      expect(
        {
          for (final item in tester.widgetList<DropdownMenuItem<int?>>(
            find.byType(DropdownMenuItem<int?>),
          ))
            item.value,
        },
        {null, 1},
        reason: "the series' arcs, no sub-arc",
      );
      await tester.tap(find.text('Arc 1').last);
      await finishTurn(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await finishTurn(tester);

      final added = server.requests.singleWhere(
        (request) => request.method == 'POST',
      );
      expect(added.url.path, '/api/v1/books/7/checkpoints');
      expect(jsonDecode(added.body), {
        'name': 'The Eclipse',
        'position': 2,
        'parent_id': 1,
      });
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text(english.text('browse.checkpoint_added')),
        findsOneWidget,
      );
    });

    testWidgets('a member gets no Add checkpoint', (tester) async {
      await openReader(
        tester,
        readerServer(() async => pageList(3)),
        followAccount: true,
      );
      expect(add(), findsNothing);
      expect(
        contents,
        findsNothing,
        reason: 'nor contents, in a comic without any',
      );
    });

    testWidgets(
      'an admin reading a book outside any series gets no Add checkpoint',
      (tester) async {
        await openReader(
          tester,
          readerServer(
            () async => pageList(3),
            book: () async => details(series: null),
            admin: true,
          ),
          followAccount: true,
        );
        expect(add(), findsNothing);
        expect(contents, findsOneWidget, reason: 'the bar is shown');
      },
    );

    testWidgets(
      "series' checkpoints that don't load say why, and no dialog opens",
      (tester) async {
        await openReader(
          tester,
          readerServer(
            () async => pageList(3),
            checkpoints: () async =>
                jsonAnswer({'error': 'internal_error'}, 500),
            admin: true,
          ),
          followAccount: true,
        );

        await tester.tap(add());
        await finishTurn(tester);

        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.text(english.text('errors.internal_error')),
          findsOneWidget,
        );
      },
    );
  });
}
