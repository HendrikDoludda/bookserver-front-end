import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_library_screen.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/memory_media_server_store.dart';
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
  );
  const shows = MediaLibrary(
    id: 'shows',
    name: 'Shows',
    kind: MediaLibraryKind.shows,
  );
  const arrival = MediaItem(
    id: 'arrival',
    kind: MediaItemKind.movie,
    title: 'Arrival',
    year: 2016,
    length: Duration(hours: 1, minutes: 56),
    position: Duration(hours: 1, minutes: 23, seconds: 45),
    image: '/pictures/arrival',
  );
  const brick = MediaItem(
    id: 'brick',
    kind: MediaItemKind.movie,
    title: 'Brick',
    year: 2005,
    length: Duration(minutes: 110),
    position: Duration(minutes: 10),
    played: true,
  );
  const columbo = MediaItem(
    id: 'columbo',
    kind: MediaItemKind.show,
    title: 'Columbo',
    year: 1971,
    watched: 10,
    episodes: 18,
  );
  const seasonOne = MediaItem(
    id: 's1',
    kind: MediaItemKind.season,
    title: 'Season 1',
    number: 1,
    showId: 'columbo',
    watched: 8,
    episodes: 8,
    played: true,
  );
  const seasonTwo = MediaItem(
    id: 's2',
    kind: MediaItemKind.season,
    title: 'Season 2',
    number: 2,
    showId: 'columbo',
    watched: 2,
    episodes: 10,
  );
  const shortFuse = MediaItem(
    id: 'e1',
    kind: MediaItemKind.episode,
    title: 'Short Fuse',
    number: 1,
    season: 2,
    showId: 'columbo',
    showTitle: 'Columbo',
    length: Duration(minutes: 75),
    position: Duration(minutes: 10),
  );
  const blueprint = MediaItem(
    id: 'e2',
    kind: MediaItemKind.episode,
    title: 'Blueprint',
    number: 2,
    season: 2,
    showId: 'columbo',
    showTitle: 'Columbo',
    length: Duration(minutes: 74),
    played: true,
  );

  late FakeMediaServers adapters;
  late MemoryMediaServerStore store;
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    adapters = FakeMediaServers();
    store = MemoryMediaServerStore(
      StoredMediaServers(
        server: testOrigin,
        userId: 1,
        confirmed: true,
        records: [mediaRecord('a', name: 'Living room')],
      ),
    );
    adapters.contentOf('a')
      ..libraries = [movies, shows]
      ..items['movies'] = [arrival, brick]
      ..items['shows'] = [columbo]
      ..seasons['columbo'] = [seasonOne, seasonTwo]
      ..episodes['s2'] = [shortFuse, blueprint]
      ..details['arrival'] = const MediaDetails(
        item: arrival,
        summary: 'A linguist learns to read time.',
      );
  });

  /// Starts signed in as alice, account 1, with the Jellyfin server "Living room", in a window wide
  /// enough for the sidebar beside the list.
  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = AccountServer();
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: bookServer(
        (request) async =>
            account.answer(request) ??
            switch (request.url.path) {
              '/api/v1/libraries' => jsonAnswer([]),
              _ => notFound(),
            },
      ),
      followAccount: true,
      mediaStore: store,
      mediaAdapters: adapters,
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder text(String key, [Map<String, Object> values = const {}]) =>
      find.text(english.text(key, values));

  CoverCard card(WidgetTester tester, String name) =>
      tester.widget<CoverCard>(cardNamed(name));

  List<String> itemsAsked() => [
    for (final call in adapters.calls)
      if (call.startsWith('a items')) call,
  ];

  testWidgets(
    "a library shows its movies as posters with their year and how far the user watched; a "
    'movie opens its details with Resume, Play from the start and its summary',
    (tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Movies'));

      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Movies'), findsOneWidget);
      expect(card(tester, 'Arrival').detail, '2016');
      expect(card(tester, 'Arrival').progress, closeTo(5025 / 6960, 0.0001));
      expect(card(tester, 'Arrival').finished, isFalse);
      expect(card(tester, 'Brick').finished, isTrue);
      expect(
        tester
            .widget<FinishedCheck>(
              find.descendant(
                of: cardNamed('Brick'),
                matching: find.byType(FinishedCheck),
              ),
            )
            .label,
        english.text('media.watched'),
      );
      expect(
        tester
            .widget<Image>(
              find.descendant(
                of: cardNamed('Arrival'),
                matching: find.byType(Image),
              ),
            )
            .image,
        isA<MediaImage>().having(
          (image) => image.path,
          'path',
          '/pictures/arrival',
        ),
      );
      expect(
        find.descendant(
          of: cardNamed('Arrival'),
          matching: find.byIcon(Icons.movie),
        ),
        findsOneWidget,
        reason: "a picture the server doesn't have leaves the movie's icon",
      );

      await tapAndSettle(tester, cardNamed('Arrival'));

      expect(find.byType(MediaItemScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Arrival'), findsOneWidget);
      expect(
        find.text(
          '2016 · ${english.text('media.length_hours', {'hours': 1, 'minutes': 56})}',
        ),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(
          FilledButton,
          english.text('media.resume_from', {'time': '1:23:45'}),
        ),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(
          OutlinedButton,
          english.text('media.play_from_start'),
        ),
        findsOneWidget,
      );
      expect(text('media.play'), findsNothing);
      expect(find.text('A linguist learns to read time.'), findsOneWidget);
      expect(adapters.calls, contains('a details arrival'));

      final before = itemsAsked().length;
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        itemsAsked().length,
        before + 1,
        reason: 'what was watched there shows once the library is on top again',
      );
    },
  );

  testWidgets(
    'a movie watched to the end, and one without a place, offer Play alone',
    (tester) async {
      adapters.contentOf('a').items['movies'] = [
        brick,
        const MediaItem(id: 'new', kind: MediaItemKind.movie, title: 'New'),
      ];
      await start(tester);
      await tapAndSettle(tester, cardNamed('Movies'));

      for (final name in ['Brick', 'New']) {
        await tapAndSettle(tester, cardNamed(name));
        expect(
          find.widgetWithText(FilledButton, english.text('media.play')),
          findsOneWidget,
          reason: name,
        );
        expect(text('media.play_from_start'), findsNothing, reason: name);
        expect(
          find.textContaining(
            english.text('media.resume_from', {'time': ''}).trim(),
          ),
          findsNothing,
          reason: name,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    "a show opens its seasons with how many episodes each has; a season its episode rows, by "
    "number, with their length and how far the user watched; an episode its details",
    (tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Shows'));
      expect(card(tester, 'Columbo').detail, '1971');
      expect(card(tester, 'Columbo').progress, closeTo(10 / 18, 0.0001));

      await tapAndSettle(tester, cardNamed('Columbo'));

      expect(find.byType(MediaShowScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Columbo'), findsOneWidget);
      expect(
        card(tester, 'Season 1').detail,
        english.plural('media.episode_count', 8),
      );
      expect(card(tester, 'Season 1').finished, isTrue);
      expect(
        card(tester, 'Season 2').detail,
        english.plural('media.episode_count', 10),
      );
      expect(card(tester, 'Season 2').progress, closeTo(0.2, 0.0001));

      await tapAndSettle(tester, cardNamed('Season 2'));

      expect(
        find.widgetWithText(
          AppBar,
          english.text('media.show_season', {
            'show': 'Columbo',
            'season': 'Season 2',
          }),
        ),
        findsOneWidget,
      );
      final first = find.widgetWithText(EpisodeRow, '1. Short Fuse');
      final second = find.widgetWithText(EpisodeRow, '2. Blueprint');
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      expect(
        tester.getTopLeft(first).dy,
        lessThan(tester.getTopLeft(second).dy),
      );
      expect(
        find.descendant(
          of: first,
          matching: find.text(
            english.text('media.length_hours', {'hours': 1, 'minutes': 15}),
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ProgressBar>(
              find.descendant(of: first, matching: find.byType(ProgressBar)),
            )
            .progress,
        closeTo(10 / 75, 0.0001),
      );
      expect(
        find.descendant(of: second, matching: find.byType(FinishedCheck)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: second, matching: find.byType(ProgressBar)),
        findsNothing,
      );

      await tapAndSettle(tester, first);

      expect(find.widgetWithText(AppBar, 'Columbo'), findsOneWidget);
      expect(find.text('1. Short Fuse'), findsOneWidget);
      expect(
        find.text(
          '${english.text('media.season_episode', {'season': 2, 'number': 1})} · '
          '${english.text('media.length_hours', {'hours': 1, 'minutes': 15})}',
        ),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(
          FilledButton,
          english.text('media.resume_from', {'time': '10:00'}),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets("details that don't load say why with Reload, keeping what the list showed; Reload loads "
      'them', (tester) async {
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));
    adapters.contentOf('a').failure = const ConnectionException('refused');

    await tapAndSettle(tester, cardNamed('Arrival'));

    expect(text('connection.unreachable'), findsOneWidget);
    expect(find.text('Arrival'), findsWidgets);
    expect(text('media.play_from_start'), findsNothing);

    adapters.contentOf('a').failure = null;
    await tapAndSettle(
      tester,
      find.widgetWithText(FilledButton, english.text('home.reload')),
    );

    expect(text('connection.unreachable'), findsNothing);
    expect(text('media.play_from_start'), findsOneWidget);
  });

  testWidgets('a library, a show and a season with nothing in them say so', (
    tester,
  ) async {
    adapters.contentOf('a')
      ..items['movies'] = []
      ..seasons['columbo'] = [seasonTwo]
      ..episodes['s2'] = [];
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));
    expect(text('media.library_empty'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapAndSettle(tester, cardNamed('Shows'));
    await tapAndSettle(tester, cardNamed('Columbo'));
    await tapAndSettle(tester, cardNamed('Season 2'));
    expect(text('media.season_empty'), findsOneWidget);

    adapters.contentOf('a').seasons['columbo'] = [];
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(text('media.show_empty'), findsOneWidget);
  });

  testWidgets('a server that refuses the sign-in on a browse screen says so, and the record is signed '
      'out', (tester) async {
    await start(tester);
    adapters.contentOf('a').failure = const MediaServerSignedOut();

    await tapAndSettle(tester, cardNamed('Movies'));

    expect(text('media.signed_out_by_server'), findsOneWidget);
    expect(store.stored!.records.single.token, isNull);
  });

  test("a picture is the same in the image cache for the same record, path and width, whatever "
      'adapter loads it', () {
    final adapters = FakeMediaServers();
    MediaImage image(String record, String path, int width) => MediaImage(
      server: adapters.connect(mediaRecord(record)),
      recordId: record,
      path: path,
      width: width,
    );

    expect(image('a', '/p', 540), image('a', '/p', 540));
    expect(image('a', '/p', 540).hashCode, image('a', '/p', 540).hashCode);
    expect(image('a', '/p', 540), isNot(image('b', '/p', 540)));
    expect(image('a', '/p', 540), isNot(image('a', '/q', 540)));
    expect(image('a', '/p', 540), isNot(image('a', '/p', 1440)));
  });
}
