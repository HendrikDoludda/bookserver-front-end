import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/media/media_collections_screen.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_library_screen.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/fake_video_engine.dart';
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
    position: Duration(minutes: 30),
    image: '/pictures/arrival',
  );
  const brick = MediaItem(
    id: 'brick',
    kind: MediaItemKind.movie,
    title: 'Brick',
    year: 2005,
    played: true,
  );
  const columbo = MediaItem(
    id: 'columbo',
    kind: MediaItemKind.show,
    title: 'Columbo',
    year: 1971,
    watched: 2,
    episodes: 18,
  );
  const seasonOne = MediaItem(
    id: 's1',
    kind: MediaItemKind.season,
    title: 'Season 1',
    number: 1,
    showId: 'columbo',
  );
  const favourites = MediaCollection(
    id: 'favourites',
    title: 'Favourites',
    count: 3,
    image: '/pictures/favourites',
  );
  const smart = MediaCollection(id: 'smart', title: 'Smart picks');

  late FakeMediaServers adapters;
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    adapters = FakeMediaServers();
    VideoPlayerScreen.engineForTests = FakeVideoEngine.new;
    adapters.contentOf('a')
      ..libraries = [movies, shows]
      ..items['movies'] = [arrival, brick]
      ..items['shows'] = [columbo]
      ..seasons['columbo'] = [seasonOne]
      ..collections['movies'] = [favourites, smart]
      // Not by name, nor by year: the collection's own order.
      ..collectionItems['favourites'] = [brick, columbo, arrival]
      ..details['arrival'] = const MediaDetails(item: arrival)
      ..details['columbo'] = const MediaDetails(item: columbo);
  });

  tearDown(() => VideoPlayerScreen.engineForTests = null);

  /// Starts signed in with the media server "Living room", in a window wide enough for the
  /// sidebar beside the list.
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
      mediaStore: MemoryMediaServerStore(
        StoredMediaServers(
          server: testOrigin,
          userId: 1,
          confirmed: true,
          records: [mediaRecord('a', name: 'Living room')],
        ),
      ),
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

  Finder collectionsButton() =>
      find.byTooltip(english.text('media.collections'));

  CoverCard card(WidgetTester tester, String name) =>
      tester.widget<CoverCard>(cardNamed(name));

  /// The names of the cards on screen, in the grid's order.
  List<String> cardNames(WidgetTester tester) => [
    for (final card in tester.widgetList<CoverCard>(find.byType(CoverCard)))
      card.name,
  ];

  int asked(String call) =>
      adapters.calls.where((asked) => asked == 'a $call').length;

  testWidgets(
    "a library with collections has the Collections button; one without, and one whose "
    "collections don't load, has none and lists its items all the same",
    (tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Movies'));

      expect(collectionsButton(), findsOneWidget);
      expect(asked('collections movies'), 1);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapAndSettle(tester, cardNamed('Shows'));

      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(collectionsButton(), findsNothing);
      expect(asked('collections shows'), 1);

      await tester.pageBack();
      await tester.pumpAndSettle();
      adapters.contentOf('a').failures['collections movies'] =
          const ConnectionException('refused');
      await tapAndSettle(tester, cardNamed('Movies'));

      expect(collectionsButton(), findsNothing);
      expect(cardNamed('Arrival'), findsOneWidget);
      expect(text('connection.unreachable'), findsNothing);
    },
  );

  testWidgets("Collections shows the library's collections as posters with how many each holds; one "
      "opens its movies and shows in the collection's order; back in the library, it loads "
      'again', (tester) async {
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));
    final libraryLoads = asked('items movies');

    await tapAndSettle(tester, collectionsButton());

    expect(find.byType(MediaCollectionsScreen), findsOneWidget);
    expect(
      find.widgetWithText(AppBar, english.text('media.collections')),
      findsOneWidget,
    );
    expect(find.byType(LibrarySidebar), findsOneWidget);
    expect(cardNames(tester), ['Favourites', 'Smart picks']);
    expect(
      card(tester, 'Favourites').detail,
      english.plural('media.collection_count', 3),
    );
    expect(
      card(tester, 'Smart picks').detail,
      isNull,
      reason: "a collection the server doesn't count says nothing of its size",
    );
    expect(
      tester
          .widget<Image>(
            find.descendant(
              of: cardNamed('Favourites'),
              matching: find.byType(Image),
            ),
          )
          .image,
      isA<MediaImage>().having(
        (image) => image.path,
        'path',
        '/pictures/favourites',
      ),
    );
    expect(
      find.descendant(
        of: cardNamed('Smart picks'),
        matching: find.byIcon(Icons.collections_bookmark),
      ),
      findsOneWidget,
      reason: 'a collection without a poster has the icon',
    );

    await tapAndSettle(tester, cardNamed('Favourites'));

    expect(find.byType(MediaCollectionScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Favourites'), findsOneWidget);
    expect(find.byType(LibrarySidebar), findsOneWidget);
    expect(cardNames(tester), ['Brick', 'Columbo', 'Arrival']);
    expect(card(tester, 'Arrival').detail, '2016');
    expect(card(tester, 'Arrival').progress, closeTo(30 / 116, 0.0001));
    expect(card(tester, 'Brick').finished, isTrue);
    expect(asked('collection favourites'), 1);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(MediaLibraryScreen), findsOneWidget);
    expect(
      asked('items movies'),
      libraryLoads + 1,
      reason: 'what was watched in a collection shows in the library',
    );
  });

  testWidgets(
    "a collection's movie opens its details and a show its page, Play plays a movie, and a "
    'long press marks it watched; each time the collection loads again',
    (tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Movies'));
      await tapAndSettle(tester, collectionsButton());
      await tapAndSettle(tester, cardNamed('Favourites'));

      await tapAndSettle(tester, cardNamed('Arrival'));
      expect(find.byType(MediaItemScreen), findsOneWidget);
      expect(adapters.calls, contains('a details arrival'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(asked('collection favourites'), 2);

      await tapAndSettle(tester, cardNamed('Columbo'));
      expect(find.byType(MediaShowScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(asked('collection favourites'), 3);

      await tapAndSettle(
        tester,
        find.descendant(
          of: cardNamed('Arrival'),
          matching: find.byTooltip(english.text('media.play')),
        ),
      );
      expect(find.byType(VideoPlayerScreen), findsOneWidget);
      expect(find.byType(MediaItemScreen), findsNothing);
      expect(
        adapters.calls.where((call) => call.startsWith('a playback ')).single,
        allOf(contains('a playback arrival '), endsWith(' start=1800')),
      );
      await tapAndSettle(tester, find.byTooltip('Back'));
      expect(find.byType(MediaCollectionScreen), findsOneWidget);
      expect(asked('collection favourites'), 4);

      await tester.longPress(cardNamed('Arrival'));
      await tester.pumpAndSettle();
      await tapAndSettle(tester, text('media.mark_watched'));

      expect(adapters.calls, contains('a played arrival'));
      expect(asked('collection favourites'), 5);
    },
  );

  testWidgets("an empty collection, and a library whose collections are gone, say so; a collection "
      "that doesn't load says why, and Reload loads it", (tester) async {
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));
    adapters.contentOf('a').collections['movies'] = [];

    await tapAndSettle(tester, collectionsButton());
    expect(text('media.collections_empty'), findsOneWidget);

    adapters.contentOf('a').collections['movies'] = [favourites];
    await tapAndSettle(tester, find.byTooltip(english.text('home.reload')));
    adapters.contentOf('a')
      ..collectionItems['favourites'] = []
      ..failures['collection favourites'] = const ConnectionException(
        'refused',
      );
    await tapAndSettle(tester, cardNamed('Favourites'));

    expect(text('connection.unreachable'), findsOneWidget);

    adapters.contentOf('a').failures.clear();
    await tapAndSettle(
      tester,
      find.widgetWithText(FilledButton, english.text('home.reload')),
    );

    expect(text('connection.unreachable'), findsNothing);
    expect(text('media.collection_empty'), findsOneWidget);
  });
}
