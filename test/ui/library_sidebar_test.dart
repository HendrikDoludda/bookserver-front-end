import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/downloads_screen.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/planned_screen.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:bookserver/ui/started_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_server.dart';
import '../support/music_server.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  // Every test asks the same server for the same covers: none may come from a test before.
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// Two libraries: "Manga" (1) with the series "alpha" (4), which has no books, and "Comics" (2)
  /// with the series "beta" (5); nothing has a cover, no book is started and nothing planned.
  FakeServer twoLibraries() => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/libraries' => jsonAnswer([
        {'id': 1, 'name': 'Manga', 'series_count': 1},
        {'id': 2, 'name': 'Comics', 'series_count': 1},
      ]),
      '/api/v1/libraries/1/series' => jsonAnswer([
        {'id': 4, 'name': 'alpha', 'book_count': 0},
      ]),
      '/api/v1/libraries/2/series' => jsonAnswer([
        {'id': 5, 'name': 'beta', 'book_count': 0},
      ]),
      '/api/v1/series/4' => jsonAnswer({
        'id': 4,
        'name': 'alpha',
        'book_count': 0,
      }),
      '/api/v1/series/4/books' => jsonAnswer([]),
      '/api/v1/books/started' => jsonAnswer([]),
      '/api/v1/series/planned' => jsonAnswer([]),
      _ => notFound(),
    },
  );

  /// Makes the window [width] wide; the test window is 800 wide otherwise.
  void windowWidth(WidgetTester tester, double width) {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Starts signed in and opens the library "Manga".
  Future<void> openManga(WidgetTester tester, FakeServer server) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Manga'));
    await tester.pumpAndSettle();
  }

  Finder entry(String name) => find.widgetWithText(ListTile, name);
  Finder sidebarButton() => find.byTooltip(english.text('menu.libraries'));
  Finder continueReading() => entry(english.text('home.continue_reading'));
  Finder planToRead() => entry(english.text('home.plan_to_read'));
  Finder downloads() => entry(english.text('home.downloads'));
  Finder inSidebar(Finder finder) =>
      find.descendant(of: find.byType(LibrarySidebar), matching: finder);

  testWidgets(
    'in a wide window the libraries sit beside the series until their button hides them',
    (tester) async {
      windowWidth(tester, 1000);
      await openManga(tester, twoLibraries());

      expect(entry('Manga'), findsOneWidget);
      expect(entry('Comics'), findsOneWidget);
      expect(find.byType(Drawer), findsNothing, reason: 'beside, not over');
      expect(
        find.byType(CloseButton),
        findsNothing,
        reason: 'the top bar\'s button stays in view',
      );
      expect(
        tester.getTopRight(entry('Comics')).dx,
        lessThan(tester.getTopLeft(cardNamed('alpha')).dx),
      );

      await tester.tap(sidebarButton());
      await tester.pumpAndSettle();
      expect(entry('Comics'), findsNothing);
      expect(cardNamed('alpha'), findsOneWidget);

      await tester.tap(sidebarButton());
      await tester.pumpAndSettle();
      expect(entry('Comics'), findsOneWidget);
    },
  );

  testWidgets(
    'in a narrow window the button opens the libraries over the series',
    (tester) async {
      await openManga(tester, twoLibraries());
      expect(entry('Comics'), findsNothing);

      await tester.tap(sidebarButton());
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsOneWidget);
      expect(entry('Comics'), findsOneWidget);
    },
  );

  testWidgets(
    'over the series, the close button at the top of the list closes it',
    (tester) async {
      final server = twoLibraries();
      await openManga(tester, server);
      await tester.tap(sidebarButton());
      await tester.pumpAndSettle();

      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.byType(SeriesScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Manga'), findsOneWidget);
      expect(requestedPaths(server), [
        '/api/v1/libraries',
        '/api/v1/libraries/1/tags',
        '/api/v1/libraries/1/series',
      ]);
    },
  );

  testWidgets('a drag from the left edge never opens the libraries', (
    tester,
  ) async {
    await openManga(tester, twoLibraries());

    await tester.dragFrom(const Offset(1, 300), const Offset(300, 0));
    await tester.pumpAndSettle();

    expect(find.byType(Drawer), findsNothing);
  });

  testWidgets('Back stays beside the button', (tester) async {
    await openManga(tester, twoLibraries());

    expect(find.byType(BackButton), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SeriesScreen), findsNothing);
  });

  testWidgets('marks the library being browsed', (tester) async {
    windowWidth(tester, 1000);
    await openManga(tester, twoLibraries());

    expect(tester.widget<ListTile>(entry('Manga')).selected, isTrue);
    expect(tester.widget<ListTile>(entry('Comics')).selected, isFalse);
    expect(tester.widget<ListTile>(continueReading()).selected, isFalse);
  });

  testWidgets(
    'choosing another library shows its series, and Back leads to the libraries',
    (tester) async {
      final server = twoLibraries();
      await openManga(tester, server);

      await tester.tap(sidebarButton());
      await tester.pumpAndSettle();
      await tester.tap(entry('Comics'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'Comics'), findsOneWidget);
      expect(cardNamed('beta'), findsOneWidget);
      expect(
        requestedPaths(server),
        [
          '/api/v1/libraries',
          '/api/v1/libraries/1/tags',
          '/api/v1/libraries/1/series',
          '/api/v1/libraries/2/tags',
          '/api/v1/libraries/2/series',
        ],
        reason: 'the libraries come from the grid, not a request of their own',
      );

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(SeriesScreen), findsNothing);
      expect(find.text(english.text('home.title')), findsOneWidget);
    },
  );

  testWidgets(
    'back from a library chosen in the sidebar, the libraries load again once',
    (tester) async {
      final server = twoLibraries();
      await openManga(tester, server);
      await tester.tap(sidebarButton());
      await tester.pumpAndSettle();
      await tester.tap(entry('Comics'));
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(requestedPaths(server), [
        '/api/v1/libraries',
        '/api/v1/libraries/1/tags',
        '/api/v1/libraries/1/series',
        '/api/v1/libraries/2/tags',
        '/api/v1/libraries/2/series',
        '/api/v1/libraries',
      ]);
    },
  );

  testWidgets('choosing the library being browsed only closes the list', (
    tester,
  ) async {
    final server = twoLibraries();
    await openManga(tester, server);

    await tester.tap(sidebarButton());
    await tester.pumpAndSettle();
    await tester.tap(entry('Manga'));
    await tester.pumpAndSettle();

    expect(find.byType(Drawer), findsNothing);
    expect(find.widgetWithText(AppBar, 'Manga'), findsOneWidget);
    expect(requestedPaths(server), [
      '/api/v1/libraries',
      '/api/v1/libraries/1/tags',
      '/api/v1/libraries/1/series',
    ]);
  });

  testWidgets(
    "a series' books have the libraries beside them too, their library marked",
    (tester) async {
      windowWidth(tester, 1000);
      await openManga(tester, twoLibraries());
      await tester.tap(cardNamed('alpha'));
      await tester.pumpAndSettle();
      expect(find.byType(BooksScreen), findsOneWidget);

      expect(tester.widget<ListTile>(entry('Manga')).selected, isTrue);

      await tester.tap(entry('Comics'));
      await tester.pumpAndSettle();
      expect(find.byType(BooksScreen), findsNothing);
      expect(find.widgetWithText(AppBar, 'Comics'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(english.text('home.title')), findsOneWidget);
    },
  );
  testWidgets('Continue reading, Plan to read and Downloads come first, and Libraries heads the libraries under '
      'the divider', (tester) async {
    windowWidth(tester, 1000);
    await openManga(tester, twoLibraries());

    final heading = inSidebar(find.text(english.text('menu.libraries')));
    final divider = inSidebar(find.byType(Divider));
    expect(heading, findsOneWidget);
    expect(divider, findsOneWidget);
    expect(
      find.descendant(
        of: continueReading(),
        matching: find.byIcon(Icons.auto_stories),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: planToRead(), matching: find.byIcon(Icons.bookmark)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: downloads(),
        matching: find.byIcon(Icons.download_for_offline),
      ),
      findsOneWidget,
    );
    final tops = [
      for (final finder in [
        continueReading(),
        planToRead(),
        downloads(),
        divider,
        heading,
        entry('Manga'),
        entry('Comics'),
      ])
        tester.getTopLeft(finder).dy,
    ];
    for (final (index, top) in tops.indexed.skip(1)) {
      expect(top, greaterThan(tops[index - 1]), reason: 'entry $index');
    }
    expect(
      tops.first,
      tester.getTopLeft(find.byType(LibrarySidebar)).dy,
      reason: 'beside the series, nothing sits above the shortcuts',
    );
    final headingLeft = tester.getTopLeft(heading).dx;
    for (final name in ['Manga', 'Comics']) {
      expect(
        tester.getTopLeft(inSidebar(find.text(name))).dx,
        headingLeft + Spacing.medium,
        reason: '$name sits one step further in than Libraries',
      );
    }
  });

  testWidgets("with books switched off, a music library's sidebar leaves out Continue reading and "
      'Plan to read', (tester) async {
    windowWidth(tester, 1000);
    final music = MusicServer(
      answer: (request) async => request.url.path == '/api/v1/modules'
          ? jsonAnswer([
              {'name': 'books', 'enabled': false},
              {'name': 'music', 'enabled': true},
            ])
          : null,
    );
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: music.server,
      followModules: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Records'));
    await tester.pumpAndSettle();

    expect(inSidebar(downloads()), findsOneWidget);
    expect(inSidebar(entry(english.text('music.playlists'))), findsOneWidget);
    expect(inSidebar(continueReading()), findsNothing);
    expect(inSidebar(planToRead()), findsNothing);
  });

  testWidgets('over the series, the close button sits above Continue reading', (
    tester,
  ) async {
    await openManga(tester, twoLibraries());
    await tester.tap(sidebarButton());
    await tester.pumpAndSettle();

    expect(
      tester.getBottomLeft(find.byType(CloseButton)).dy,
      lessThanOrEqualTo(tester.getTopLeft(continueReading()).dy),
    );
    expect(
      tester
          .getTopLeft(inSidebar(find.text(english.text('menu.libraries'))))
          .dy,
      greaterThan(tester.getTopLeft(continueReading()).dy),
    );
  });

  testWidgets(
    "Continue reading opens in the library's place, marked in its own sidebar, and Back leads to the libraries",
    (tester) async {
      windowWidth(tester, 1000);
      final server = twoLibraries();
      await openManga(tester, server);

      await tester.tap(continueReading());
      await tester.pumpAndSettle();

      expect(find.byType(StartedScreen), findsOneWidget);
      expect(find.byType(SeriesScreen), findsNothing);
      expect(tester.widget<ListTile>(continueReading()).selected, isTrue);
      expect(tester.widget<ListTile>(entry('Manga')).selected, isFalse);
      expect(tester.widget<ListTile>(entry('Comics')).selected, isFalse);
      expect(requestedPaths(server), [
        '/api/v1/libraries',
        '/api/v1/libraries/1/tags',
        '/api/v1/libraries/1/series',
        '/api/v1/books/started',
      ], reason: 'the libraries come along from the grid');

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(StartedScreen), findsNothing);
      expect(find.text(english.text('home.title')), findsOneWidget);
    },
  );

  testWidgets(
    'on Continue reading, choosing it in the list only closes the list',
    (tester) async {
      final server = twoLibraries();
      await openManga(tester, server);
      await tester.tap(sidebarButton());
      await tester.pumpAndSettle();
      await tester.tap(continueReading());
      await tester.pumpAndSettle();
      expect(find.byType(StartedScreen), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);

      await tester.tap(sidebarButton());
      await tester.pumpAndSettle();
      await tester.tap(continueReading());
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.byType(StartedScreen), findsOneWidget);
      expect(
        requestedPaths(server).where((path) => path == '/api/v1/books/started'),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'from Continue reading, choosing a library shows its series, and Back leads to the libraries',
    (tester) async {
      windowWidth(tester, 1000);
      await openManga(tester, twoLibraries());
      await tester.tap(continueReading());
      await tester.pumpAndSettle();

      await tester.tap(entry('Comics'));
      await tester.pumpAndSettle();

      expect(find.byType(StartedScreen), findsNothing);
      expect(find.widgetWithText(AppBar, 'Comics'), findsOneWidget);
      expect(tester.widget<ListTile>(entry('Comics')).selected, isTrue);
      expect(tester.widget<ListTile>(continueReading()).selected, isFalse);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(english.text('home.title')), findsOneWidget);
    },
  );
  testWidgets(
    "Plan to read opens in the library's place, marked in its own sidebar, and Back leads to the libraries",
    (tester) async {
      windowWidth(tester, 1000);
      final server = twoLibraries();
      await openManga(tester, server);

      await tester.tap(planToRead());
      await tester.pumpAndSettle();

      expect(find.byType(PlannedScreen), findsOneWidget);
      expect(find.byType(SeriesScreen), findsNothing);
      expect(tester.widget<ListTile>(planToRead()).selected, isTrue);
      expect(tester.widget<ListTile>(continueReading()).selected, isFalse);
      expect(tester.widget<ListTile>(entry('Manga')).selected, isFalse);
      expect(requestedPaths(server), [
        '/api/v1/libraries',
        '/api/v1/libraries/1/tags',
        '/api/v1/libraries/1/series',
        '/api/v1/series/planned',
      ]);

      await tester.tap(continueReading());
      await tester.pumpAndSettle();
      expect(find.byType(StartedScreen), findsOneWidget);
      expect(find.byType(PlannedScreen), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(english.text('home.title')), findsOneWidget);
    },
  );
  testWidgets(
    "Downloads opens in the library's place, marked in its own sidebar, asking the server nothing",
    (tester) async {
      windowWidth(tester, 1000);
      final server = twoLibraries();
      await openManga(tester, server);

      await tester.tap(downloads());
      await tester.pumpAndSettle();

      expect(find.byType(DownloadsScreen), findsOneWidget);
      expect(find.byType(SeriesScreen), findsNothing);
      expect(tester.widget<ListTile>(downloads()).selected, isTrue);
      expect(tester.widget<ListTile>(entry('Manga')).selected, isFalse);
      expect(requestedPaths(server), [
        '/api/v1/libraries',
        '/api/v1/libraries/1/tags',
        '/api/v1/libraries/1/series',
      ]);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(english.text('home.title')), findsOneWidget);
    },
  );
}
