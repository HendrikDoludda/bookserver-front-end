import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/music/album_screen.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/search_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/downloads_server.dart';
import '../support/fake_server.dart';
import '../support/media_fixtures.dart';
import '../support/music_server.dart';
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

  /// A music search that finds nothing.
  http.Response noMusic() =>
      jsonAnswer({'artists': [], 'albums': [], 'tracks': []});

  /// A search of the book server's own video that finds nothing.
  http.Response noVideo() =>
      jsonAnswer({'movies': [], 'shows': [], 'episodes': []});

  /// A server whose library "Manga" (id 3) holds Berserk (id 4), at volume 2 for the user, and
  /// whose searches [answer] answers by their query — music's [music] and video's [video], nothing found
  /// without them.
  /// Its modules are [modules], every one on without them.
  FakeServer searchServer(
    Future<http.Response> Function(String query) answer, {
    Future<http.Response> Function(String query)? music,
    Future<http.Response> Function(String query)? video,
    Map<String, bool>? modules,
  }) => bookServer(
    (request) => switch (request.url.path) {
      '/api/v1/modules' when modules != null => Future.value(
        jsonAnswer([
          for (final MapEntry(key: name, value: enabled) in modules.entries)
            {'name': name, 'enabled': enabled},
        ]),
      ),
      '/api/v1/music/search' =>
        music?.call(request.url.queryParameters['query']!) ??
            Future.value(noMusic()),
      '/api/v1/video/search' =>
        video?.call(request.url.queryParameters['query']!) ??
            Future.value(noVideo()),
      '/api/v1/video/movies/1' => Future.value(
        jsonAnswer(mediaFixture('book_server', 'movie')),
      ),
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

  /// Starts the app signed in and opens Search from the libraries' top bar; the server's modules
  /// count with [followModules].
  Future<void> openSearch(
    WidgetTester tester,
    FakeServer server, {
    bool followModules = false,
  }) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      followModules: followModules,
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
          ('GET', '/api/v1/music/search') => noMusic(),
          ('GET', '/api/v1/video/search') => noVideo(),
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

  testWidgets("music's artists, albums and tracks show under their headings after books'; a track "
      'plays and an album opens its tracks', (tester) async {
    // Tall enough for every section to be built at once.
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = searchServer(
      (_) async => found(series: [seriesJson(4, 'Berserk')]),
      music: (_) async => jsonAnswer({
        'artists': [artistJson(bjork)],
        'albums': [musicAlbumJson(9, 'Homogenic')],
        'tracks': [musicTrackJson(2, 'Jóga')],
      }),
    );
    await openSearch(tester, server);

    await search(tester, 'bjork');

    double top(String key) =>
        tester.getTopLeft(find.text(english.text(key))).dy;
    expect(top('browse.search_series'), lessThan(top('music.artists')));
    expect(top('music.artists'), lessThan(top('music.albums')));
    expect(top('music.albums'), lessThan(top('music.tracks')));
    // The album's card names its artist too.
    expect(
      find.byWidgetPredicate(
        (widget) => widget is CoverCard && widget.name == 'Björk',
      ),
      findsOneWidget,
    );
    expect(cardNamed('Homogenic'), findsOneWidget);
    expect(
      [
        for (final request in server.requests)
          if (request.url.path == '/api/v1/music/search')
            request.url.queryParameters['query'],
      ],
      ['bjork'],
    );

    await tester.ensureVisible(find.text('Jóga'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jóga'));
    await tester.pumpAndSettle();
    expect(audiobooksOf(tester).track?.title, 'Jóga');

    await tester.ensureVisible(cardNamed('Homogenic'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Homogenic'));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumScreen), findsOneWidget);
  });

  testWidgets("an admin's album card among the results forgets its match, and the search runs "
      'again', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var matched = true;
    final server = bookServer(
      (request) async => switch ((request.method, request.url.path)) {
        ('GET', '/api/v1/account') => jsonAnswer({
          'id': 3,
          'username': 'jo',
          'email': 'jo@example.com',
          'role': 'admin',
        }),
        ('GET', '/api/v1/libraries') => jsonAnswer([]),
        ('GET', '/api/v1/search') => found(),
        ('GET', '/api/v1/video/search') => noVideo(),
        ('GET', '/api/v1/music/search') => jsonAnswer({
          'artists': [],
          'albums': [
            {
              ...musicAlbumJson(9, 'Homogenic'),
              if (matched) ...{'matched': 'auto', 'score': 90},
            },
          ],
          'tracks': [],
        }),
        ('DELETE', '/api/v1/music/albums/9/metadata_source') => () {
          matched = false;
          return jsonAnswer(musicAlbumJson(9, 'Homogenic'));
        }(),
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
    await tester.tap(find.byTooltip(english.text('browse.search')));
    await tester.pumpAndSettle();
    await search(tester, 'bjork');

    await tester.longPress(cardNamed('Homogenic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('music.forget_details')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(
        FilledButton,
        english.text('music.forget_details_confirm'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      [
        for (final request in server.requests)
          if (request.url.path.startsWith('/api/v1/music/'))
            '${request.method} ${request.url.path}',
      ],
      [
        'GET /api/v1/music/search',
        'DELETE /api/v1/music/albums/9/metadata_source',
        'GET /api/v1/music/search',
      ],
    );
    await tester.longPress(cardNamed('Homogenic'));
    await tester.pumpAndSettle();
    expect(find.text(english.text('music.find_details')), findsOneWidget);
    expect(
      find.text(english.text('music.forget_details')),
      findsNothing,
      reason: 'the results found again know the match is gone',
    );
  });

  testWidgets(
    "the book server's own movies, shows and episodes come last, each opening its page",
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = searchServer(
        (_) async => found(series: [seriesJson(4, 'Heatwave')]),
        video: (query) async => jsonAnswer({
          'movies': mediaFixtureMap('book_server', 'search')['movies'],
          'shows': mediaFixture('book_server', 'shows'),
          'episodes': [mediaFixture('book_server', 'next_episode')],
        }),
      );
      await openSearch(tester, server);
      await search(tester, 'heat');

      double top(Finder finder) => tester.getTopLeft(finder).dy;
      final movies = find.text(english.text('media.search_movies'));
      final shows = find.text(english.text('media.search_shows'));
      final episodes = find.text(english.text('media.episodes'));
      expect(top(cardNamed('Heatwave')), lessThan(top(movies)));
      expect(top(movies), lessThan(top(shows)));
      expect(top(shows), lessThan(top(episodes)));
      expect(cardNamed('Lost'), findsNWidgets(2), reason: 'it and its episode');
      expect(tester.widget<CoverCard>(cardNamed('Lost').last).detail, 'S1·E2');

      final searches = server.requests
          .where((request) => request.url.path == '/api/v1/video/search')
          .length;
      await tester.tap(cardNamed('Heat'));
      await tester.pumpAndSettle();
      expect(find.byType(MediaItemScreen), findsOneWidget);
      expect(find.text(english.text('media.play')), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        server.requests
            .where((request) => request.url.path == '/api/v1/video/search')
            .length,
        searches + 1,
        reason: 'what was watched there shows',
      );
    },
  );

  testWidgets('a video search that fails says why, as the others do', (
    tester,
  ) async {
    final server = searchServer(
      (_) async => found(series: [seriesJson(4, 'Heatwave')]),
      video: (_) async => throw http.ClientException('Connection refused'),
    );
    await openSearch(tester, server);
    await search(tester, 'heat');

    expect(find.text(english.text('connection.unreachable')), findsOneWidget);
  });

  testWidgets("with music switched off only books are searched; with books off only music, under "
      "music's hint; with both off only video, under its own", (tester) async {
    Future<List<String>> searchedWith(Map<String, bool> modules) async {
      final server = searchServer((_) async => found(), modules: modules);
      await openSearch(tester, server, followModules: true);
      await search(tester, 'air');
      return [
        for (final request in server.requests)
          if (request.url.path.endsWith('/search')) request.url.path,
      ];
    }

    expect(
      await searchedWith({'books': true, 'music': false, 'video': false}),
      ['/api/v1/search'],
    );
    expect(find.text(english.text('browse.search_field')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    expect(
      await searchedWith({'books': false, 'music': true, 'video': false}),
      ['/api/v1/music/search'],
    );
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text(english.text('music.search')), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    expect(
      await searchedWith({'books': false, 'music': false, 'video': true}),
      ['/api/v1/video/search'],
    );
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text(english.text('media.search_field')), findsOneWidget);
  });

  testWidgets(
    'a downloaded book and its series show their marks among the results',
    (tester) async {
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: downloadsServer(
          answer: (request) async => switch (request.url.path) {
            '/api/v1/search' => found(
              series: [
                seriesJson(2, 'Berserk', libraryIds: [1]),
              ],
              books: [
                for (final book in berserkBooks)
                  {...book.listed, 'series_name': 'Berserk'},
              ],
            ),
            '/api/v1/music/search' => noMusic(),
            '/api/v1/video/search' => noVideo(),
            _ => null,
          },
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
