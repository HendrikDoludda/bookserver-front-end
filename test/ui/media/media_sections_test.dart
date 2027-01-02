import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_library_screen.dart';
import 'package:bookserver/ui/media/media_server_form_screen.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/downloads_server.dart';
import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/fake_video_engine.dart';
import '../../support/memory_media_server_store.dart';
import '../../support/memory_preferences_store.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  const movies = MediaLibrary(
    id: 'movies',
    name: 'Movies',
    kind: MediaLibraryKind.movies,
    image: '/pictures/movies',
  );
  const shows = MediaLibrary(
    id: 'shows',
    name: 'Shows',
    kind: MediaLibraryKind.shows,
  );

  late FakeMediaServers adapters;
  late MemoryMediaServerStore store;
  late MemoryPreferencesStore kept;
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    adapters = FakeMediaServers();
    store = MemoryMediaServerStore();
    kept = MemoryPreferencesStore();
  });

  /// The book server for alice, account 1, with the libraries [libraries] — each with no series —
  /// unless [librariesFail].
  FakeServer bookServerWith({
    List<String> libraries = const ['Manga'],
    bool librariesFail = false,
  }) {
    final account = AccountServer();
    return bookServer(
      (request) async =>
          account.answer(request) ??
          switch (request.url.path) {
            '/api/v1/libraries' when librariesFail =>
              throw http.ClientException('Connection refused'),
            '/api/v1/libraries' => jsonAnswer([
              for (final (index, name) in libraries.indexed)
                {'id': index + 1, 'name': name, 'series_count': 0},
            ]),
            '/api/v1/libraries/1/series' => jsonAnswer([]),
            _ => notFound(),
          },
    );
  }

  /// Starts signed in as alice on [server], with [records] kept for her, in a window tall enough for
  /// every section and wide enough for the sidebar beside the list; an app started before is gone.
  Future<void> start(
    WidgetTester tester, {
    required List<MediaServerRecord> records,
    FakeServer? server,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const SizedBox());
    store.stored = records.isEmpty
        ? null
        : StoredMediaServers(
            server: testOrigin,
            userId: 1,
            confirmed: true,
            records: records,
          );
    final preferences = PreferencesController(store: kept);
    await preferences.load();
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server ?? bookServerWith(),
      followAccount: true,
      preferences: preferences,
      mediaStore: store,
      mediaAdapters: adapters,
    );
    await tester.pumpAndSettle();
  }

  Finder text(String key, [Map<String, Object> values = const {}]) =>
      find.text(english.text(key, values));

  Finder foldButton(String name) =>
      find.byTooltip(english.text('home.fold', {'name': name}));

  Finder unfoldButton(String name) =>
      find.byTooltip(english.text('home.unfold', {'name': name}));

  List<String> cardNames(WidgetTester tester) => [
    for (final card in tester.widgetList<CoverCard>(find.byType(CoverCard)))
      card.name,
  ];

  double top(WidgetTester tester, Finder finder) =>
      tester.getTopLeft(finder).dy;

  /// The libraries the app asked the fake servers for, leaving out pictures.
  List<String> librariesAsked() => [
    for (final call in adapters.calls)
      if (call.endsWith(' libraries')) call,
  ];

  testWidgets(
    "each media server's section lies under the book server's libraries: its name with a "
    "fold button, then its libraries' cards — the server's picture, else its kind's icon",
    (tester) async {
      adapters.contentOf('a')
        ..libraries = [movies, shows]
        ..images.add('/pictures/movies');
      await start(
        tester,
        records: [
          mediaRecord('a', name: 'Living room'),
          mediaRecord('b', kind: MediaServerKind.plex, name: 'Attic'),
        ],
      );

      expect(cardNames(tester), [
        english.text('home.continue_reading'),
        english.text('home.plan_to_read'),
        english.text('home.plan_to_watch'),
        english.text('home.downloads'),
        english.text('music.playlists'),
        'Manga',
        'Movies',
        'Shows',
      ]);
      expect(find.text('Living room'), findsOneWidget);
      expect(foldButton('Living room'), findsOneWidget);
      expect(foldButton('Attic'), findsOneWidget);
      expect(
        foldButton(testOrigin.authority),
        findsNothing,
        reason: "Home's book libraries keep no heading",
      );
      expect(
        top(tester, cardNamed('Manga')),
        lessThan(top(tester, find.text('Living room'))),
      );
      expect(
        top(tester, find.text('Living room')),
        lessThan(top(tester, cardNamed('Movies'))),
      );
      expect(
        top(tester, cardNamed('Shows')),
        lessThan(top(tester, find.text('Attic'))),
      );
      expect(
        top(tester, find.text('Attic')),
        lessThan(top(tester, text('home.media_empty'))),
      );

      final picture = tester.widget<Image>(
        find.descendant(of: cardNamed('Movies'), matching: find.byType(Image)),
      );
      expect(
        picture.image,
        isA<MediaImage>()
            .having((image) => image.recordId, 'record', 'a')
            .having((image) => image.path, 'path', '/pictures/movies'),
      );
      expect(adapters.calls, contains('a image /pictures/movies'));
      expect(
        find.descendant(
          of: cardNamed('Shows'),
          matching: find.byIcon(Icons.tv),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets("the sections show under the text that the book server has no libraries, and under why "
      'they failed and Reload', (tester) async {
    adapters.contentOf('a').libraries = [movies];
    await start(
      tester,
      records: [mediaRecord('a', name: 'Living room')],
      server: bookServerWith(libraries: []),
    );

    expect(text('home.empty'), findsOneWidget);
    expect(cardNames(tester), ['Movies']);
    expect(
      top(tester, text('home.empty')),
      lessThan(top(tester, find.text('Living room'))),
    );

    await start(
      tester,
      records: [mediaRecord('a', name: 'Living room')],
      server: bookServerWith(librariesFail: true),
    );

    final why = text('connection.unreachable');
    final reload = find.widgetWithText(
      FilledButton,
      english.text('home.reload'),
    );
    expect(why, findsOneWidget);
    expect(reload, findsOneWidget);
    expect(cardNames(tester), ['Movies']);
    expect(
      top(tester, reload),
      lessThan(top(tester, find.text('Living room'))),
    );
  });

  testWidgets('with books downloaded and the libraries failed, the Downloads card lies between why and the '
      'sections', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var offline = false;
    adapters.contentOf('a').libraries = [movies];
    store.stored = StoredMediaServers(
      server: testOrigin,
      userId: 3,
      confirmed: true,
      records: [mediaRecord('a', name: 'Living room')],
    );
    final downloads = await pumpAppWithDownloads(
      tester,
      catalog: english,
      server: downloadsServer(
        answer: (request) async {
          if (offline && request.url.path == '/api/v1/libraries') {
            throw http.ClientException('Connection refused');
          }
          return null;
        },
      ),
      root: downloadsFolder(),
      mediaStore: store,
      mediaAdapters: adapters,
    );
    await downloadNow(tester, downloads, [berserkBooks.first]);
    offline = true;
    await tester.tap(find.byTooltip(english.text('home.reload')));
    await tester.pumpAndSettle();

    final card = cardNamed(english.text('home.downloads'));
    expect(cardNames(tester), [english.text('home.downloads'), 'Movies']);
    expect(
      top(tester, text('connection.unreachable')),
      lessThan(top(tester, card)),
    );
    expect(top(tester, card), lessThan(top(tester, find.text('Living room'))));
  });

  testWidgets('a server whose libraries fail says why under its name, with Reload, which loads it alone; '
      'the others show', (tester) async {
    adapters.contentOf('a').failure = const ConnectionException('refused');
    adapters.contentOf('b').libraries = [shows];
    await start(
      tester,
      records: [
        mediaRecord('a', name: 'Living room'),
        mediaRecord('b', name: 'Attic'),
      ],
    );

    expect(text('connection.unreachable'), findsOneWidget);
    expect(cardNames(tester), contains('Shows'));
    expect(cardNames(tester), isNot(contains('Movies')));

    adapters.contentOf('a')
      ..failure = null
      ..libraries = [movies];
    adapters.calls.clear();
    await tester.tap(
      find.widgetWithText(FilledButton, english.text('home.reload')),
    );
    await tester.pumpAndSettle();

    expect(text('connection.unreachable'), findsNothing);
    expect(cardNames(tester), containsAll(['Movies', 'Shows']));
    expect(librariesAsked(), ['a libraries']);
  });

  testWidgets(
    "Home's Reload loads the media servers' libraries again, the cards staying meanwhile",
    (tester) async {
      adapters.contentOf('a').libraries = [movies];
      await start(tester, records: [mediaRecord('a', name: 'Living room')]);
      adapters.calls.clear();
      final held = Completer<void>();
      adapters.contentOf('a').hold = held.future;

      await tester.tap(find.byTooltip(english.text('home.reload')));
      await tester.pump();
      await tester.pump();

      expect(librariesAsked(), ['a libraries']);
      expect(cardNamed('Movies'), findsOneWidget);
      held.complete();
      await tester.pumpAndSettle();
      expect(cardNamed('Movies'), findsOneWidget);
    },
  );

  testWidgets('a signed-out server says so under its name, with Sign in again; a server that refuses '
      'its sign-in is signed out', (tester) async {
    adapters.contentOf('b').failure = const MediaServerSignedOut();
    await start(
      tester,
      records: [
        mediaRecord('a', name: 'Living room', token: null),
        mediaRecord('b', name: 'Attic', token: 'revoked'),
      ],
    );

    expect(text('media.signed_out'), findsNWidgets(2));
    expect(store.stored!.records.map((record) => record.token), [null, null]);
    expect(adapters.signedOut, ['revoked']);
    expect(adapters.calls, [
      'b libraries',
    ], reason: 'a signed-out server is asked nothing');

    await tester.tap(
      find
          .widgetWithText(FilledButton, english.text('media.sign_in_again'))
          .first,
    );
    await tester.pumpAndSettle();

    final form = tester.widget<MediaServerFormScreen>(
      find.byType(MediaServerFormScreen),
    );
    expect(form.again?.id, 'a');
  });

  testWidgets('a fold hides the libraries under the name on Home and in the sidebar, and a start after '
      'keeps it', (tester) async {
    adapters.contentOf('a').libraries = [movies];
    adapters.contentOf('b').libraries = [shows];
    final records = [
      mediaRecord('a', name: 'Living room'),
      mediaRecord('b', name: 'Attic'),
    ];
    await start(tester, records: records);

    await tester.tap(foldButton('Living room'));
    await tester.pumpAndSettle();

    expect(cardNamed('Movies'), findsNothing);
    expect(cardNamed('Shows'), findsOneWidget);
    expect(unfoldButton('Living room'), findsOneWidget);
    expect(kept.preferences?.foldedServers, {'a'});

    await tester.tap(cardNamed('Manga'));
    await tester.pumpAndSettle();
    final sidebar = find.byType(LibrarySidebar);
    Finder inSidebar(Finder finder) =>
        find.descendant(of: sidebar, matching: finder);
    expect(inSidebar(unfoldButton('Living room')), findsOneWidget);
    expect(inSidebar(find.text('Movies')), findsNothing);
    expect(inSidebar(find.text('Shows')), findsOneWidget);

    await tester.tap(inSidebar(foldButton(testOrigin.authority)));
    await tester.pumpAndSettle();
    expect(inSidebar(find.widgetWithText(ListTile, 'Manga')), findsNothing);
    expect(kept.preferences?.foldedServers, {'a', Preferences.bookServer});

    await start(tester, records: records);

    expect(cardNamed('Movies'), findsNothing);
    expect(cardNamed('Shows'), findsOneWidget);
    expect(unfoldButton('Living room'), findsOneWidget);
    expect(
      cardNamed('Manga'),
      findsOneWidget,
      reason: "Home's book libraries keep no fold",
    );

    await tester.tap(unfoldButton('Living room'));
    await tester.pumpAndSettle();
    expect(cardNamed('Movies'), findsOneWidget);
    expect(kept.preferences?.foldedServers, {Preferences.bookServer});
  });

  testWidgets(
    "the sidebar lists the shortcuts, the book server's libraries under its address, then each "
    "media server's under its name; a media library opens in place, marked, and Back leads Home",
    (tester) async {
      adapters.contentOf('a').libraries = [movies, shows];
      adapters.contentOf('b').failure = const ConnectionException('refused');
      await start(
        tester,
        records: [
          mediaRecord('a', name: 'Living room'),
          mediaRecord('b', name: 'Attic'),
          mediaRecord('c', name: 'Cellar', token: null),
        ],
      );
      await tester.tap(cardNamed('Manga'));
      await tester.pumpAndSettle();

      final sidebar = find.byType(LibrarySidebar);
      final entries = [
        for (final widget in tester.widgetList<Text>(
          find.descendant(of: sidebar, matching: find.byType(Text)),
        ))
          widget.data,
      ];
      expect(entries, [
        english.text('home.continue_reading'),
        english.text('home.plan_to_read'),
        english.text('home.plan_to_watch'),
        english.text('home.downloads'),
        english.text('music.playlists'),
        testOrigin.authority,
        'Manga',
        'Living room',
        'Movies',
        'Shows',
        'Attic',
        english.text('menu.media_failed'),
        'Cellar',
        english.text('media.signed_out'),
      ]);
      expect(
        find.descendant(of: sidebar, matching: text('menu.libraries')),
        findsNothing,
      );
      double left(String name) => tester
          .getTopLeft(find.descendant(of: sidebar, matching: find.text(name)))
          .dx;
      final headings = {
        for (final name in [
          testOrigin.authority,
          'Living room',
          'Attic',
          'Cellar',
        ])
          left(name),
      };
      expect(headings, {
        tester.getTopLeft(sidebar).dx + Spacing.medium,
      }, reason: 'the headings stay at the sidebar edge, one step in');
      for (final name in [
        'Manga',
        'Movies',
        'Shows',
        english.text('menu.media_failed'),
        english.text('media.signed_out'),
      ]) {
        expect(
          left(name),
          headings.single + Spacing.medium,
          reason: '$name sits one step further in than its heading',
        );
      }

      adapters.contentOf('b')
        ..failure = null
        ..libraries = [shows];
      await tester.tap(
        find.descendant(
          of: sidebar,
          matching: find.byTooltip(english.text('home.reload')),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: sidebar, matching: text('menu.media_failed')),
        findsNothing,
      );

      await tester.tap(
        find.descendant(
          of: sidebar,
          matching: find.widgetWithText(ListTile, 'Movies'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Movies'), findsOneWidget);
      final marked = tester.widget<ListTile>(
        find.descendant(
          of: find.byType(LibrarySidebar),
          matching: find.widgetWithText(ListTile, 'Movies'),
        ),
      );
      expect(marked.selected, isTrue);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AppBar, english.text('home.title')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'without media servers the sidebar keeps its Libraries heading and no fold',
    (tester) async {
      await start(tester, records: []);
      await tester.tap(cardNamed('Manga'));
      await tester.pumpAndSettle();

      final sidebar = find.byType(LibrarySidebar);
      expect(
        find.descendant(of: sidebar, matching: text('menu.libraries')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sidebar, matching: find.byIcon(Icons.expand_less)),
        findsNothing,
      );
    },
  );

  group('Continue watching', () {
    const arrival = MediaItem(
      id: 'arrival',
      kind: MediaItemKind.movie,
      title: 'Arrival',
      year: 2016,
      length: Duration(minutes: 116),
      position: Duration(minutes: 58),
      image: '/pictures/arrival-poster',
      backdrop: '/pictures/arrival-backdrop',
    );
    const brick = MediaItem(
      id: 'brick',
      kind: MediaItemKind.movie,
      title: 'Brick',
      year: 2005,
      image: '/pictures/brick-poster',
    );
    const gettingSettled = MediaItem(
      id: 'e2',
      kind: MediaItemKind.episode,
      title: 'Getting Settled',
      number: 2,
      season: 1,
      showId: 'hillbillies',
      showTitle: 'The Beverly Hillbillies',
      image: '/pictures/getting-settled',
    );

    setUp(() => VideoPlayerScreen.engineForTests = FakeVideoEngine.new);
    tearDown(() => VideoPlayerScreen.engineForTests = null);

    final heading = find.text('Continue watching');
    int loads() =>
        adapters.calls.where((call) => call == 'a continue watching').length;
    String? pathOf(WidgetTester tester, String card) => tester
        .widget<MediaCover>(
          find.descendant(
            of: cardNamed(card),
            matching: find.byType(MediaCover),
          ),
        )
        .path;

    testWidgets(
      "a signed-in server's section starts with it: wide cards — a movie's backdrop, else its "
      "poster, an episode's still under its show's name — with how far the user is; a tap plays "
      'one at its place, and the row loads again once the player closes',
      (tester) async {
        adapters.contentOf('a')
          ..libraries = [movies, shows]
          ..continueWatching = [arrival, gettingSettled, brick];
        await start(tester, records: [mediaRecord('a', name: 'Living room')]);

        expect(heading, findsOneWidget);
        expect(
          top(tester, find.text('Living room')),
          lessThan(top(tester, heading)),
        );
        expect(
          top(tester, cardNamed('The Beverly Hillbillies')),
          lessThan(top(tester, cardNamed('Movies'))),
        );
        final card = tester.widget<CoverCard>(
          cardNamed('The Beverly Hillbillies'),
        );
        expect(card.detail, 'S1·E2 · Getting Settled');
        expect(tester.widget<CoverCard>(cardNamed('Arrival')).detail, '2016');
        expect(
          tester.widget<CoverCard>(cardNamed('Arrival')).progress,
          closeTo(58 / 116, 0.0001),
        );
        expect(pathOf(tester, 'Arrival'), '/pictures/arrival-backdrop');
        expect(pathOf(tester, 'Brick'), '/pictures/brick-poster');
        expect(
          pathOf(tester, 'The Beverly Hillbillies'),
          '/pictures/getting-settled',
        );
        expect(
          tester.getSize(cardNamed('Arrival')).width,
          Covers.continueWidth,
        );
        final picture = tester.getSize(
          find.descendant(
            of: cardNamed('Arrival'),
            matching: find.byType(MediaCover),
          ),
        );
        expect(
          picture.width / picture.height,
          closeTo(Covers.videoAspectRatio, 0.01),
        );

        final before = loads();
        await tester.tap(cardNamed('Arrival'));
        await tester.pumpAndSettle();
        expect(find.byType(VideoPlayerScreen), findsOneWidget);
        expect(
          adapters.calls.where((call) => call.startsWith('a playback ')).single,
          allOf(contains('a playback arrival '), endsWith(' start=3480')),
        );

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(find.byType(VideoPlayerScreen), findsNothing);
        expect(
          loads(),
          before + 1,
          reason: 'once, with the libraries Home loads as it comes back on top',
        );
      },
    );

    testWidgets('it folds with its section, shows nothing while empty or failing, and loads again each time '
        'the libraries do', (tester) async {
      adapters.contentOf('a')
        ..libraries = [movies]
        ..continueWatching = [arrival];
      await start(tester, records: [mediaRecord('a', name: 'Living room')]);
      expect(heading, findsOneWidget);

      await tester.tap(foldButton('Living room'));
      await tester.pumpAndSettle();
      expect(heading, findsNothing);
      final folded = loads();
      await tester.tap(unfoldButton('Living room'));
      await tester.pumpAndSettle();
      expect(heading, findsOneWidget);
      expect(loads(), folded + 1);

      adapters.contentOf('a').failures['continue watching'] =
          const ConnectionException('refused');
      await tester.tap(find.byTooltip(english.text('home.reload')));
      await tester.pumpAndSettle();
      expect(heading, findsNothing);
      expect(cardNames(tester), contains('Movies'));

      adapters.contentOf('a')
        ..failures.clear()
        ..continueWatching = [];
      await tester.tap(find.byTooltip(english.text('home.reload')));
      await tester.pumpAndSettle();
      expect(heading, findsNothing);

      adapters.contentOf('a').continueWatching = [arrival];
      await tester.tap(find.byTooltip(english.text('home.reload')));
      await tester.pumpAndSettle();
      expect(heading, findsOneWidget);
    });
  });
}
