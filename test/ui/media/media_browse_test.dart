import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/scores.dart';
import 'package:bookserver/ui/sort_and_filter.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/detail_header.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_library_screen.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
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
  const specials = MediaItem(
    id: 's0',
    kind: MediaItemKind.season,
    title: 'Specials',
    number: 0,
    showId: 'columbo',
    episodes: 2,
  );
  const prescription = MediaItem(
    id: 'e0',
    kind: MediaItemKind.episode,
    title: 'Prescription: Murder',
    number: 1,
    season: 1,
    showId: 'columbo',
    showTitle: 'Columbo',
    length: Duration(minutes: 98),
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
    VideoPlayerScreen.engineForTests = FakeVideoEngine.new;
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
      ..episodes['s1'] = [prescription]
      ..episodes['s2'] = [shortFuse, blueprint]
      ..nextUp['columbo'] = shortFuse
      ..details['columbo'] = const MediaDetails(
        item: columbo,
        summary: 'A detective with a raincoat.',
        genres: ['Crime', 'Mystery'],
        studios: ['NBC'],
        contentRating: 'TV-PG',
        ratings: [
          MediaRating(kind: RatingKind.critic, score: 8.7),
          MediaRating(kind: RatingKind.audience, score: 7.84),
        ],
        status: ShowStatus.ended,
        endYear: 2003,
      )
      ..details['arrival'] = const MediaDetails(
        item: arrival,
        summary: 'A linguist learns to read time.',
      );
  });

  tearDown(() => VideoPlayerScreen.engineForTests = null);

  /// Starts signed in as alice, account 1, with the Jellyfin server "Living room", in a window wide
  /// enough for the sidebar beside the list.
  Future<void> start(
    WidgetTester tester, {
    PreferencesController? preferences,
  }) async {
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
      preferences: preferences,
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

  /// The id of the season the show page's menu shows.
  String? chosenSeason(WidgetTester tester) => tester
      .widget<DropdownMenu<MediaItem>>(find.byType(DropdownMenu<MediaItem>))
      .initialSelection
      ?.id;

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
    "a movie's page shows what the server knows — its line with the age rating, ratings, "
    "tagline, genres, directors, writers and its file — and an episode's line its air day; "
    'opened from a library, the show, the movie and the episode pages have the sidebar',
    (tester) async {
      adapters.contentOf('a')
        ..details['arrival'] = MediaDetails(
          item: arrival,
          summary: 'A linguist learns to read time.',
          tagline: 'Why are they here?',
          genres: const ['Drama', 'Science Fiction'],
          contentRating: 'PG-13',
          ratings: const [MediaRating(kind: RatingKind.audience, score: 7.9)],
          people: const [
            MediaPerson(name: 'Amy Adams', kind: PersonKind.actor),
            MediaPerson(name: 'Denis Villeneuve', kind: PersonKind.director),
            MediaPerson(name: 'Eric Heisserer', kind: PersonKind.writer),
            MediaPerson(name: 'Ted Chiang', kind: PersonKind.writer),
          ],
          file: const MediaFile(
            videoCodec: 'h264',
            width: 1920,
            height: 1080,
            audioCodec: 'eac3',
            channels: 6,
            audioLanguages: ['eng', 'fre'],
          ),
        )
        ..details['e1'] = MediaDetails(
          item: shortFuse,
          premiered: DateTime.utc(1972, 1, 19),
        );
      await start(tester);
      await tapAndSettle(tester, cardNamed('Movies'));
      await tapAndSettle(tester, cardNamed('Arrival'));

      expect(find.text('2016 · 1 h 56 min · PG-13'), findsOneWidget);
      expect(text('media.rating_audience', {'score': '7.9'}), findsOneWidget);
      expect(find.text('Why are they here?'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Science Fiction'), findsOneWidget);
      expect(
        text('media.directed_by', {'names': 'Denis Villeneuve'}),
        findsOneWidget,
      );
      expect(
        text('media.written_by', {'names': 'Eric Heisserer, Ted Chiang'}),
        findsOneWidget,
      );
      expect(
        find.text('1080p · H.264 · E-AC3 5.1 · English, Français'),
        findsOneWidget,
      );
      expect(find.byType(LibrarySidebar), findsOneWidget);
      expect(
        tester
            .getSize(
              find.descendant(
                of: find.byType(DetailHeader),
                matching: find.byType(MediaCover),
              ),
            )
            .width,
        Covers.maxTileWidth,
      );

      for (var page = 0; page < 2; page++) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tapAndSettle(tester, cardNamed('Shows'));
      await tapAndSettle(tester, cardNamed('Columbo'));
      expect(find.byType(LibrarySidebar), findsOneWidget);

      await tapAndSettle(
        tester,
        find.widgetWithText(EpisodeRow, '1. Short Fuse'),
      );

      expect(
        find.text(
          "${english.text('media.season_episode', {'season': 2, 'number': 1})} · "
          "${english.text('media.length_hours', {'hours': 1, 'minutes': 15})} · "
          'Jan 19, 1972',
        ),
        findsOneWidget,
      );
      expect(find.byType(LibrarySidebar), findsOneWidget);
      expect(
        tester
            .getSize(
              find.descendant(
                of: find.byType(DetailHeader),
                matching: find.byType(MediaCover),
              ),
            )
            .width,
        Covers.headerStillWidth,
      );
    },
  );

  testWidgets("a movie's Cast & crew and Reviews tabs show once its details are in: portraits with the "
      'character or the job, reviews with critic, publication, fresh or rotten and the link; '
      'with one of them it is a heading, with neither nothing', (tester) async {
    adapters.contentOf('a').details['arrival'] = const MediaDetails(
      item: arrival,
      people: [
        MediaPerson(
          name: 'Amy Adams',
          kind: PersonKind.actor,
          role: 'Louise Banks',
          image: '/people/amy',
        ),
        MediaPerson(name: 'Denis Villeneuve', kind: PersonKind.director),
        MediaPerson(name: 'Eric Heisserer', kind: PersonKind.writer),
        MediaPerson(name: 'Shawn Levy', kind: PersonKind.producer),
        MediaPerson(
          name: 'Jóhann Jóhannsson',
          kind: PersonKind.other,
          role: 'Composer',
        ),
      ],
      reviews: [
        MediaReview(
          critic: 'A. Critic',
          publication: 'The Paper',
          text: 'Smart and moving.',
          fresh: true,
          link: null,
        ),
        MediaReview(critic: 'B. Critic', text: 'Slow.', fresh: false),
      ],
    );
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));
    await tapAndSettle(tester, cardNamed('Arrival'));

    final tabs = find.byType(TabBar);
    expect(tabs, findsOneWidget);
    expect(
      find.descendant(of: tabs, matching: find.byType(Tab)),
      findsNWidgets(2),
    );
    expect(card(tester, 'Amy Adams').detail, 'Louise Banks');
    expect(
      card(tester, 'Denis Villeneuve').detail,
      english.text('media.job_director'),
    );
    expect(
      card(tester, 'Eric Heisserer').detail,
      english.text('media.job_writer'),
    );
    expect(
      card(tester, 'Shawn Levy').detail,
      english.text('media.job_producer'),
    );
    expect(card(tester, 'Jóhann Jóhannsson').detail, 'Composer');
    expect(
      card(tester, 'Amy Adams').button,
      isFalse,
      reason: 'a person is nothing to tap',
    );
    expect(
      tester
          .widget<Image>(
            find.descendant(
              of: cardNamed('Amy Adams'),
              matching: find.byType(Image),
            ),
          )
          .image,
      isA<MediaImage>().having((image) => image.path, 'path', '/people/amy'),
    );
    expect(find.text('Smart and moving.'), findsNothing);

    await tapAndSettle(
      tester,
      find.descendant(of: tabs, matching: text('media.reviews')),
    );

    expect(cardNamed('Amy Adams'), findsNothing);
    expect(find.text('A. Critic'), findsOneWidget);
    expect(find.text('The Paper'), findsOneWidget);
    expect(find.text('Smart and moving.'), findsOneWidget);
    expect(text('media.review_fresh'), findsOneWidget);
    expect(text('media.review_rotten'), findsOneWidget);
    expect(
      text('media.review_read'),
      findsNothing,
      reason: 'no link, no button',
    );

    adapters.contentOf('a').details['arrival'] = const MediaDetails(
      item: arrival,
      people: [MediaPerson(name: 'Amy Adams', kind: PersonKind.actor)],
    );
    await tapAndSettle(tester, find.byTooltip(english.text('home.reload')));

    expect(find.byType(TabBar), findsNothing);
    expect(
      text('media.cast'),
      findsOneWidget,
      reason: 'the one part is a heading',
    );
    expect(cardNamed('Amy Adams'), findsOneWidget);
    expect(find.text('A. Critic'), findsNothing);

    adapters.contentOf('a').details['arrival'] = const MediaDetails(
      item: arrival,
    );
    await tapAndSettle(tester, find.byTooltip(english.text('home.reload')));

    expect(find.byType(TabBar), findsNothing);
    expect(text('media.cast'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(DetailHeader),
        matching: find.byType(Divider),
      ),
      findsNothing,
    );
  });

  testWidgets(
    "a show's tabs are its episodes and its cast; the season chosen stays across them",
    (tester) async {
      adapters.contentOf('a').details['columbo'] = const MediaDetails(
        item: columbo,
        people: [
          MediaPerson(
            name: 'Peter Falk',
            kind: PersonKind.actor,
            role: 'Columbo',
          ),
        ],
      );
      await start(tester);
      await tapAndSettle(tester, cardNamed('Shows'));
      await tapAndSettle(tester, cardNamed('Columbo'));

      final tabs = find.byType(TabBar);
      expect(
        find.descendant(of: tabs, matching: find.byType(Tab)),
        findsNWidgets(2),
      );
      expect(find.byType(DropdownMenu<MediaItem>), findsOneWidget);
      expect(cardNamed('Peter Falk'), findsNothing);

      await tapAndSettle(
        tester,
        find.descendant(of: tabs, matching: text('media.cast')),
      );

      expect(find.byType(DropdownMenu<MediaItem>), findsNothing);
      expect(card(tester, 'Peter Falk').detail, 'Columbo');

      await tapAndSettle(
        tester,
        find.descendant(of: tabs, matching: text('media.episodes')),
      );

      expect(chosenSeason(tester), 's2');
      expect(find.widgetWithText(EpisodeRow, '1. Short Fuse'), findsOneWidget);
    },
  );

  testWidgets('a long press marks a movie watched, or unwatched once it is, and a show the user watched '
      'part of either way; the library loads again', (tester) async {
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));

    await tester.longPress(cardNamed('Arrival'));
    await tester.pumpAndSettle();
    expect(text('media.mark_watched'), findsOneWidget);
    expect(text('media.mark_unwatched'), findsNothing);
    final before = itemsAsked().length;
    await tapAndSettle(tester, text('media.mark_watched'));
    expect(adapters.calls, contains('a played arrival'));
    expect(itemsAsked().length, before + 1);

    await tester.longPress(cardNamed('Brick'));
    await tester.pumpAndSettle();
    expect(text('media.mark_watched'), findsNothing);
    await tapAndSettle(tester, text('media.mark_unwatched'));
    expect(adapters.calls, contains('a unplayed brick'));

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapAndSettle(tester, cardNamed('Shows'));
    await tester.longPress(cardNamed('Columbo'));
    await tester.pumpAndSettle();
    expect(text('media.mark_watched'), findsOneWidget);
    await tapAndSettle(tester, text('media.mark_unwatched'));
    expect(adapters.calls, contains('a unplayed columbo'));
  });

  testWidgets("an episode row's menu — a long press or a secondary click — marks it, and the show loads "
      'again; a mark the server refuses says so', (tester) async {
    await start(tester);
    await tapAndSettle(tester, cardNamed('Shows'));
    await tapAndSettle(tester, cardNamed('Columbo'));
    final blueprint = find.widgetWithText(EpisodeRow, '2. Blueprint');

    await tester.tap(blueprint, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(text('media.mark_watched'), findsNothing);
    adapters.calls.clear();
    await tapAndSettle(tester, text('media.mark_unwatched'));
    expect(
      adapters.calls,
      containsAll(['a unplayed e2', 'a next up columbo', 'a episodes s2']),
    );

    await tester.longPress(find.widgetWithText(EpisodeRow, '1. Short Fuse'));
    await tester.pumpAndSettle();
    adapters.contentOf('a').failure = const ConnectionException('refused');
    adapters.calls.clear();
    await tapAndSettle(tester, text('media.mark_watched'));

    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: text('media.mark_not_saved'),
      ),
      findsOneWidget,
    );
    expect(adapters.calls, isNot(contains('a next up columbo')));
  });

  testWidgets(
    "a library's sheet orders by the server — a new order from its end, kept on the device — "
    "and filters by watched and by the library's genres while the screen is open",
    (tester) async {
      final preferences = PreferencesController(
        store: MemoryPreferencesStore(),
      );
      adapters.contentOf('a').genres['movies'] = const [
        MediaGenre(id: 'g-drama', name: 'Drama'),
        MediaGenre(id: 'g-sf', name: 'Science Fiction'),
      ];
      await start(tester, preferences: preferences);
      await tapAndSettle(tester, cardNamed('Movies'));
      expect(itemsAsked().last, 'a items movies');

      await tapAndSettle(
        tester,
        find.byTooltip(english.text('browse.sort_and_filter')),
      );
      expect(adapters.calls, contains('a genres movies'));
      await tapAndSettle(
        tester,
        find.widgetWithText(ChoiceChip, english.text('browse.sort_year')),
      );
      expect(itemsAsked().last, 'a items movies order=year descending');
      expect(preferences.preferences.mediaOrder, MediaOrder.year);
      expect(preferences.preferences.mediaDescending, isTrue);

      await tapAndSettle(tester, text('browse.sort_ascending'));
      expect(itemsAsked().last, 'a items movies order=year');

      await tapAndSettle(
        tester,
        find.widgetWithText(ChoiceChip, english.text('media.show_unwatched')),
      );
      expect(itemsAsked().last, 'a items movies order=year unwatched');
      await tapAndSettle(tester, find.widgetWithText(ChoiceChip, 'Drama'));
      expect(
        itemsAsked().last,
        'a items movies order=year unwatched genre=g-drama',
      );
      expect(
        tester
            .widget<Badge>(
              find.descendant(
                of: find.byType(SortAndFilterButton),
                matching: find.byType(Badge),
              ),
            )
            .isLabelVisible,
        isTrue,
        reason: 'a dot while a filter is on',
      );

      await tapAndSettle(tester, find.widgetWithText(ChoiceChip, 'Drama'));
      expect(
        itemsAsked().last,
        'a items movies order=year unwatched',
        reason: 'chosen again, it goes',
      );
      await tapAndSettle(tester, text('browse.clear_filters'));
      expect(itemsAsked().last, 'a items movies order=year');

      await tapAndSettle(
        tester,
        find.widgetWithText(ChoiceChip, english.text('media.show_watched')),
      );
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapAndSettle(tester, cardNamed('Movies'));
      expect(
        itemsAsked().last,
        'a items movies order=year',
        reason: 'the order is kept, the filters only while the screen is open',
      );
    },
  );

  testWidgets(
    "a show library's sheet offers Latest episode, which a movie library neither offers nor sorts "
    'by: it lists by Recently added meanwhile and leaves the choice to the show libraries',
    (tester) async {
      final preferences = PreferencesController(
        store: MemoryPreferencesStore(),
      );
      Finder chip(String key) =>
          find.widgetWithText(ChoiceChip, english.text(key));
      Future<void> openSheet() => tapAndSettle(
        tester,
        find.byTooltip(english.text('browse.sort_and_filter')),
      );
      Future<void> leave() async {
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await start(tester, preferences: preferences);
      await tapAndSettle(tester, cardNamed('Shows'));
      await openSheet();
      await tester.ensureVisible(chip('media.sort_latest_episode'));
      await tapAndSettle(tester, chip('media.sort_latest_episode'));
      expect(itemsAsked().last, 'a items shows order=latestEpisode descending');
      expect(preferences.preferences.mediaOrder, MediaOrder.latestEpisode);
      await leave();

      await tapAndSettle(tester, cardNamed('Movies'));
      expect(itemsAsked().last, 'a items movies order=added descending');
      await openSheet();
      expect(chip('media.sort_latest_episode'), findsNothing);
      expect(
        tester.widget<ChoiceChip>(chip('browse.sort_added')).selected,
        isTrue,
      );
      await tapAndSettle(tester, chip('media.show_unwatched'));
      expect(
        itemsAsked().last,
        'a items movies order=added descending unwatched',
      );
      expect(
        preferences.preferences.mediaOrder,
        MediaOrder.latestEpisode,
        reason: "a movie library's filter leaves the show libraries' order",
      );
      await leave();

      await tapAndSettle(tester, cardNamed('Shows'));
      expect(itemsAsked().last, 'a items shows order=latestEpisode descending');
    },
  );

  testWidgets("a media server takes no score of the user's own and isn't listed by one: a library lists "
      'by Recently added in its place', (tester) async {
    final preferences = PreferencesController(store: MemoryPreferencesStore());
    await preferences.setMediaOrder(MediaOrder.myScore);
    await start(tester, preferences: preferences);

    await tapAndSettle(tester, cardNamed('Movies'));
    expect(itemsAsked().last, startsWith('a items movies order=added'));
    await tapAndSettle(
      tester,
      find.byTooltip(english.text('browse.sort_and_filter')),
    );
    expect(
      find.widgetWithText(ChoiceChip, english.text('browse.sort_my_score')),
      findsNothing,
    );
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tapAndSettle(tester, cardNamed('Arrival'));
    expect(find.byType(MediaItemScreen), findsOneWidget);
    expect(find.byType(ScoresLine), findsNothing);
  });

  testWidgets("a media server's movie goes on no plan to watch: neither its card's menu nor its page "
      'offers it', (tester) async {
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));
    await tester.longPress(cardNamed('Arrival'));
    await tester.pumpAndSettle();
    expect(find.text(english.text('media.mark_watched')), findsOneWidget);
    expect(find.text(english.text('media.plan_add')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tapAndSettle(tester, cardNamed('Arrival'));
    expect(find.byType(MediaItemScreen), findsOneWidget);
    expect(find.byTooltip(english.text('media.plan_add')), findsNothing);
  });

  testWidgets('a library starts with how many movies or shows it lists, above the first card; with a '
      'filter on, what the filter leaves', (tester) async {
    String count(WidgetTester tester) =>
        tester.widget<CountLine>(find.byType(CountLine)).text;

    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));

    expect(count(tester), english.plural('media.movie_count', 2));
    expect(
      tester.getTopLeft(find.text(count(tester))).dx,
      tester.getTopLeft(cardNamed('Arrival')).dx,
      reason: 'the line starts where the first card does',
    );
    expect(
      tester.getBottomLeft(find.byType(CountLine)).dy,
      lessThan(tester.getTopLeft(cardNamed('Arrival')).dy),
    );

    adapters.contentOf('a').items['movies'] = [arrival];
    await tapAndSettle(
      tester,
      find.byTooltip(english.text('browse.sort_and_filter')),
    );
    await tapAndSettle(
      tester,
      find.widgetWithText(ChoiceChip, english.text('media.show_unwatched')),
    );
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(itemsAsked().last, contains('unwatched'));
    expect(count(tester), english.plural('media.movie_count', 1));

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapAndSettle(tester, cardNamed('Shows'));

    expect(count(tester), english.plural('media.show_count', 1));
    expect(count(tester), '1 show', reason: 'one show, in the singular');
  });

  testWidgets("filters that leave a library empty say so, with Clear filters; genres that don't load say "
      'why with Reload', (tester) async {
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));
    adapters.contentOf('a')
      ..items['movies'] = []
      ..failure = const ConnectionException('refused');
    await tapAndSettle(
      tester,
      find.byTooltip(english.text('browse.sort_and_filter')),
    );
    expect(text('media.genres_not_loaded'), findsOneWidget);

    adapters.contentOf('a').failure = null;
    await tapAndSettle(
      tester,
      find.descendant(
        of: find.byType(BottomSheet),
        matching: text('browse.reload'),
      ),
    );
    expect(text('media.genres_not_loaded'), findsNothing);
    await tapAndSettle(
      tester,
      find.widgetWithText(ChoiceChip, english.text('media.show_watched')),
    );
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(text('media.library_none_match'), findsOneWidget);
    adapters.contentOf('a').items['movies'] = [arrival, brick];
    await tapAndSettle(
      tester,
      find.widgetWithText(TextButton, english.text('browse.clear_filters')),
    );
    expect(itemsAsked().last, 'a items movies');
    expect(cardNamed('Arrival'), findsOneWidget);
  });

  testWidgets('by name, the A–Z bar files each item under the letter of the title its server sorts it by, '
      'and jumps there; in another order there is no bar', (tester) async {
    adapters.contentOf('a').items['movies'] = [
      arrival,
      brick,
      const MediaItem(
        id: 'matrix',
        kind: MediaItemKind.movie,
        title: 'The Matrix',
        sortTitle: 'Matrix',
      ),
      const MediaItem(
        id: 'monkeys',
        kind: MediaItemKind.movie,
        title: '12 Monkeys',
      ),
    ];
    await start(tester);
    await tapAndSettle(tester, cardNamed('Movies'));

    final bar = tester.widget<AToZBar>(find.byType(AToZBar));
    expect(bar.firstIndex, {'A': 0, 'B': 1, 'M': 2, '#': 3});
    expect(bar.reversed, isFalse);

    await tapAndSettle(
      tester,
      find.byTooltip(english.text('browse.sort_and_filter')),
    );
    await tapAndSettle(tester, text('browse.sort_descending'));
    expect(tester.widget<AToZBar>(find.byType(AToZBar)).reversed, isTrue);
    await tapAndSettle(
      tester,
      find.widgetWithText(ChoiceChip, english.text('media.sort_rating')),
    );
    expect(find.byType(AToZBar), findsNothing);
  });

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
    "a show's page shows what the server knows about it and Resume for next up; its episodes "
    "under a season menu that opens at next up's season, by number, with their length and how "
    'far the user watched; another season shows its own; an episode opens its details',
    (tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Shows'));
      expect(card(tester, 'Columbo').detail, '1971');
      expect(card(tester, 'Columbo').progress, closeTo(10 / 18, 0.0001));

      await tapAndSettle(tester, cardNamed('Columbo'));

      expect(find.byType(MediaShowScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Columbo'), findsOneWidget);
      expect(find.text('1971–2003 · TV-PG'), findsOneWidget);
      expect(
        find.text(
          '${english.text('media.rating_critics', {'score': '87'})} · '
          "${english.text('media.rating_audience', {'score': '7.8'})}",
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(Chip, 'Crime'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Mystery'), findsOneWidget);
      expect(find.text('NBC'), findsOneWidget);
      expect(find.text('A detective with a raincoat.'), findsOneWidget);
      expect(
        find.widgetWithText(
          FilledButton,
          english.text('media.resume_episode', {
            'episode': 'S2·E1',
            'time': '10:00',
          }),
        ),
        findsOneWidget,
      );
      expect(text('media.episodes'), findsOneWidget);
      expect(chosenSeason(tester), 's2');
      expect(
        adapters.calls,
        containsAll([
          'a details columbo',
          'a seasons columbo',
          'a next up columbo',
          'a episodes s2',
        ]),
      );
      expect(
        adapters.calls,
        isNot(contains('a episodes s1')),
        reason: "next up's season is the one to show; the first regular one isn't needed",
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

      await tapAndSettle(tester, find.byType(DropdownMenu<MediaItem>));
      // The menu also lays its entries out unseen, to measure its width.
      expect(
        find.widgetWithText(
          MenuItemButton,
          english.text('media.season_watched', {'watched': 8, 'episodes': 8}),
        ),
        findsWidgets,
      );
      expect(
        find.widgetWithText(
          MenuItemButton,
          english.text('media.season_watched', {'watched': 2, 'episodes': 10}),
        ),
        findsWidgets,
      );
      await tapAndSettle(
        tester,
        find.widgetWithText(MenuItemButton, 'Season 1').last,
      );

      expect(chosenSeason(tester), 's1');
      expect(
        find.widgetWithText(EpisodeRow, '1. Prescription: Murder'),
        findsOneWidget,
      );
      expect(find.widgetWithText(EpisodeRow, '1. Short Fuse'), findsNothing);

      await tapAndSettle(
        tester,
        find.widgetWithText(EpisodeRow, '1. Prescription: Murder'),
      );

      expect(find.byType(MediaItemScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Columbo'), findsOneWidget);
      expect(find.text('1. Prescription: Murder'), findsOneWidget);
      expect(
        find.text(
          '${english.text('media.season_episode', {'season': 1, 'number': 1})} · '
          '${english.text('media.length_hours', {'hours': 1, 'minutes': 38})}',
        ),
        findsOneWidget,
      );

      adapters.calls.clear();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        adapters.calls,
        containsAll([
          'a details columbo',
          'a next up columbo',
          'a episodes s1',
        ]),
        reason: 'what was watched there shows once the show is on top again',
      );
      expect(chosenSeason(tester), 's1', reason: 'the season chosen stays');
    },
  );

  testWidgets(
    "without next up a show plays its first regular season's first episode from the start, "
    'the season menu opening there past the specials; a running show has no last year',
    (tester) async {
      adapters.contentOf('a')
        ..seasons['columbo'] = [specials, seasonOne, seasonTwo]
        ..nextUp.remove('columbo')
        ..details['columbo'] = const MediaDetails(
          item: columbo,
          status: ShowStatus.running,
          endYear: 2003,
        );
      await start(tester);
      await tapAndSettle(tester, cardNamed('Shows'));
      await tapAndSettle(tester, cardNamed('Columbo'));

      expect(
        find.text(english.text('browse.year_from', {'start': '1971'})),
        findsOneWidget,
      );
      expect(chosenSeason(tester), 's1');
      final play = find.widgetWithText(
        FilledButton,
        english.text('media.play_episode', {'episode': 'S1·E1'}),
      );
      expect(play, findsOneWidget);

      await tapAndSettle(tester, play);

      final player = tester.widget<VideoPlayerScreen>(
        find.byType(VideoPlayerScreen),
      );
      expect(player.details.item.id, 'e0');
      expect(player.start, Duration.zero);
      expect(
        ModalRoute.of(tester.element(find.byType(VideoPlayerScreen))),
        isA<FullScreenRoute<Object?>>(),
      );
      expect(adapters.calls, contains('a details e0'));
    },
  );

  testWidgets('Resume plays next up at its place; a season shown that is not the first regular one asks '
      "for that one's episodes to play", (tester) async {
    adapters.contentOf('a')
      ..nextUp.remove('columbo')
      ..details['columbo'] = const MediaDetails(item: columbo);
    await start(tester);
    await tapAndSettle(tester, cardNamed('Shows'));
    await tapAndSettle(tester, cardNamed('Columbo'));
    await tapAndSettle(tester, find.byType(DropdownMenu<MediaItem>));
    await tapAndSettle(
      tester,
      find.widgetWithText(MenuItemButton, 'Season 2').last,
    );

    adapters.contentOf('a').nextUp['columbo'] = shortFuse;
    adapters.calls.clear();
    await tapAndSettle(tester, find.byTooltip(english.text('home.reload')));
    expect(chosenSeason(tester), 's2');
    expect(adapters.calls, isNot(contains('a episodes s1')));

    adapters.contentOf('a').nextUp.remove('columbo');
    adapters.calls.clear();
    await tapAndSettle(tester, find.byTooltip(english.text('home.reload')));
    expect(chosenSeason(tester), 's2');
    expect(
      adapters.calls,
      containsAll(['a episodes s2', 'a episodes s1']),
      reason: 'Play starts the first regular season, not the one shown',
    );
    expect(
      find.text(english.text('media.play_episode', {'episode': 'S1·E1'})),
      findsOneWidget,
    );

    adapters.contentOf('a').nextUp['columbo'] = shortFuse;
    await tapAndSettle(tester, find.byTooltip(english.text('home.reload')));
    await tapAndSettle(
      tester,
      find.text(
        english.text('media.resume_episode', {
          'episode': 'S2·E1',
          'time': '10:00',
        }),
      ),
    );

    final player = tester.widget<VideoPlayerScreen>(
      find.byType(VideoPlayerScreen),
    );
    expect(player.details.item.id, 'e1');
    expect(player.start, const Duration(minutes: 10));
  });

  testWidgets(
    "Play says why when the episode's details don't load, and plays nothing",
    (tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Shows'));
      await tapAndSettle(tester, cardNamed('Columbo'));
      adapters.contentOf('a').failure = const ConnectionException('refused');

      await tapAndSettle(
        tester,
        find.text(
          english.text('media.resume_episode', {
            'episode': 'S2·E1',
            'time': '10:00',
          }),
        ),
      );

      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: text('connection.unreachable'),
        ),
        findsOneWidget,
      );
      expect(find.byType(VideoPlayerScreen), findsNothing);
    },
  );

  testWidgets(
    "a season whose episodes don't load says why with Reload, which loads them",
    (tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Shows'));
      await tapAndSettle(tester, cardNamed('Columbo'));
      adapters.contentOf('a').failure = const ConnectionException('refused');
      await tapAndSettle(tester, find.byType(DropdownMenu<MediaItem>));
      await tapAndSettle(
        tester,
        find.widgetWithText(MenuItemButton, 'Season 1').last,
      );

      expect(text('connection.unreachable'), findsOneWidget);
      adapters.contentOf('a').failure = null;
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('home.reload')),
      );

      expect(text('connection.unreachable'), findsNothing);
      expect(
        find.widgetWithText(EpisodeRow, '1. Prescription: Murder'),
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
    expect(text('media.season_empty'), findsOneWidget);
    expect(text('media.episodes'), findsOneWidget);

    adapters.contentOf('a').seasons['columbo'] = [];
    await tapAndSettle(tester, find.byTooltip(english.text('home.reload')));
    expect(text('media.show_empty'), findsOneWidget);
    expect(
      text('media.episodes'),
      findsOneWidget,
      reason: 'the heading of the part that says so',
    );
    expect(find.byType(DropdownMenu<MediaItem>), findsNothing);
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

  group('next episode', () {
    late List<FakeVideoEngine> engines;
    setUp(() {
      engines = [];
      VideoPlayerScreen.engineForTests = () {
        final engine = FakeVideoEngine();
        engines.add(engine);
        return engine;
      };
      adapters.contentOf('a').details['e1'] = const MediaDetails(
        item: shortFuse,
        segments: [
          MediaSegment(
            SegmentKind.credits,
            Duration(minutes: 72),
            Duration(minutes: 75),
          ),
        ],
      );
    });

    List<String> playbacksAsked() => [
      for (final call in adapters.calls)
        if (call.startsWith('a playback ')) call,
    ];

    Finder playerText(String text) => find.descendant(
      of: find.byType(VideoPlayerScreen),
      matching: find.text(text),
    );

    /// Opens Columbo's page and resumes Short Fuse, S2·E1, at 10:00; its stream loads.
    Future<void> resumeShortFuse(WidgetTester tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Shows'));
      await tapAndSettle(tester, cardNamed('Columbo'));
      await tapAndSettle(
        tester,
        text('media.resume_episode', {'episode': 'S2·E1', 'time': '10:00'}),
      );
      engines.single.load(const Duration(minutes: 75));
      await tester.pump();
    }

    testWidgets(
      'while the credits run, Next episode beside Skip credits plays the next episode in '
      'the same player from its start, the one before stopped where it was',
      (tester) async {
        await resumeShortFuse(tester);

        expect(adapters.calls, contains('a all episodes columbo'));
        expect(text('player.next_episode'), findsNothing);

        engines.single.at(const Duration(minutes: 73));
        await tester.pump();

        expect(text('player.skip_credits'), findsOneWidget);

        await tapAndSettle(tester, text('player.next_episode'));

        expect(adapters.calls, contains('a details e2'));
        expect(
          playbacksAsked().last,
          'a playback e2 bitrate=null audio=null subtitle=null source=null start=0',
        );
        expect(adapters.calls, contains('a report session-1 stopped 4380'));
        expect(engines, hasLength(1));
        expect(engines.single.calls, contains('open /play/e2/session-2 at 0'));
        expect(playerText('2. Blueprint'), findsOneWidget);
        expect(playerText('Columbo'), findsOneWidget);

        engines.single.load(const Duration(minutes: 74));
        engines.single.at(const Duration(minutes: 73));
        await tester.pump();

        expect(
          text('player.next_episode'),
          findsNothing,
          reason: 'Blueprint is the last episode',
        );
      },
    );

    testWidgets("at an episode's end the next one counts down from 10 and plays from where the user "
        'stopped in it; closing the player shows its page', (tester) async {
      adapters.contentOf('a').details['e0'] = const MediaDetails(
        item: prescription,
      );
      await start(tester);
      await tapAndSettle(tester, cardNamed('Shows'));
      await tapAndSettle(tester, cardNamed('Columbo'));
      await tapAndSettle(tester, find.byType(DropdownMenu<MediaItem>));
      await tapAndSettle(
        tester,
        find.widgetWithText(MenuItemButton, 'Season 1').last,
      );
      await tapAndSettle(tester, find.text('1. Prescription: Murder'));
      await tapAndSettle(tester, text('media.play'));
      final engine = engines.single;
      engine.load(const Duration(minutes: 98));
      await tester.pump();
      engine.finish();
      await tester.pump();

      expect(text('player.next_episode'), findsOneWidget);
      expect(find.text('S2·E1 · Short Fuse'), findsOneWidget);
      expect(text('player.next_in', {'seconds': '10'}), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));

      expect(text('player.next_in', {'seconds': '9'}), findsOneWidget);
      expect(playbacksAsked(), hasLength(1));

      await tester.pump(const Duration(seconds: 9));
      await tester.pumpAndSettle();

      expect(
        playbacksAsked().last,
        'a playback e1 bitrate=null audio=null subtitle=null source=null start=600',
      );
      expect(playerText('1. Short Fuse'), findsOneWidget);

      await tapAndSettle(tester, find.byTooltip('Back'));

      expect(find.byType(VideoPlayerScreen), findsNothing);
      expect(find.byType(MediaItemScreen), findsOneWidget);
      expect(adapters.calls.last, 'a details e1');
      expect(find.textContaining('Short Fuse'), findsOneWidget);
      expect(find.textContaining('Prescription'), findsNothing);
    });

    testWidgets(
      'Cancel stops the count, the player stays at the end, and Play now plays at once',
      (tester) async {
        await resumeShortFuse(tester);
        final engine = engines.single;
        engine.finish();
        await tester.pump();

        await tapAndSettle(tester, find.widgetWithText(TextButton, 'Cancel'));
        await tester.pump(const Duration(seconds: 11));

        expect(text('player.next_episode'), findsNothing);
        expect(playbacksAsked(), hasLength(1));

        await tapAndSettle(tester, find.byTooltip(english.text('player.play')));

        expect(playbacksAsked(), hasLength(2));
        expect(playbacksAsked().last, contains('a playback e1 '));

        engine.load(const Duration(minutes: 75));
        engine.finish();
        await tester.pump();

        expect(
          text('player.next_episode'),
          findsNothing,
          reason: 'the count stays off for this episode',
        );
      },
    );

    testWidgets(
      "an episode whose show's episodes don't load ends as a movie does",
      (tester) async {
        adapters.contentOf('a').failures['all episodes columbo'] =
            const FormatException('Not a list of episodes');
        await resumeShortFuse(tester);
        engines.single.at(const Duration(minutes: 73));
        await tester.pump();

        expect(text('player.skip_credits'), findsOneWidget);
        expect(text('player.next_episode'), findsNothing);

        engines.single.finish();
        await tester.pump();

        expect(text('player.next_episode'), findsNothing);
      },
    );
  });

  group('play buttons', () {
    Finder playOn(Finder owner) => find.descendant(
      of: owner,
      matching: find.byTooltip(english.text('media.play')),
    );

    List<String> playbacks() => [
      for (final call in adapters.calls)
        if (call.startsWith('a playback ')) call,
    ];

    testWidgets(
      "a movie card's Play plays it at the server's place, never opening its page, and from the "
      'start once watched; the library loads again once the player closes',
      (tester) async {
        await start(tester);
        await tapAndSettle(tester, cardNamed('Movies'));
        final loads = itemsAsked().length;

        await tapAndSettle(tester, playOn(cardNamed('Arrival')));

        expect(find.byType(VideoPlayerScreen), findsOneWidget);
        expect(
          ModalRoute.of(tester.element(find.byType(VideoPlayerScreen))),
          isA<FullScreenRoute<Object?>>(),
        );
        expect(find.byType(MediaItemScreen), findsNothing);
        expect(
          playbacks().single,
          allOf(contains('a playback arrival '), endsWith(' start=5025')),
        );

        await tapAndSettle(tester, find.byTooltip('Back'));
        expect(find.byType(MediaLibraryScreen), findsOneWidget);
        expect(itemsAsked(), hasLength(loads + 1));

        await tapAndSettle(tester, playOn(cardNamed('Brick')));
        expect(
          playbacks().last,
          allOf(contains('a playback brick '), endsWith(' start=0')),
        );
      },
    );

    testWidgets(
      "a show card's Play plays next up at its place, else the first regular season's first "
      'episode from its start; a show with nothing to play says so',
      (tester) async {
        await start(tester);
        await tapAndSettle(tester, cardNamed('Shows'));

        await tapAndSettle(tester, playOn(cardNamed('Columbo')));
        expect(find.byType(MediaShowScreen), findsNothing);
        expect(
          playbacks().single,
          allOf(contains('a playback e1 '), endsWith(' start=600')),
        );
        await tapAndSettle(tester, find.byTooltip('Back'));

        adapters.contentOf('a')
          ..nextUp.remove('columbo')
          ..seasons['columbo'] = [specials, seasonOne, seasonTwo];
        await tapAndSettle(tester, playOn(cardNamed('Columbo')));
        expect(
          playbacks().last,
          allOf(contains('a playback e0 '), endsWith(' start=0')),
        );
        await tapAndSettle(tester, find.byTooltip('Back'));

        adapters.contentOf('a').seasons['columbo'] = [];
        await tapAndSettle(tester, playOn(cardNamed('Columbo')));
        expect(text('media.play_none'), findsOneWidget);
        expect(find.byType(VideoPlayerScreen), findsNothing);
        expect(playbacks(), hasLength(2));
      },
    );

    testWidgets(
      "an episode row's Play plays that episode, never opening its page, at the server's place, "
      'from the start once watched; the show loads again once the player closes',
      (tester) async {
        await start(tester);
        await tapAndSettle(tester, cardNamed('Shows'));
        await tapAndSettle(tester, cardNamed('Columbo'));

        await tapAndSettle(
          tester,
          playOn(find.widgetWithText(EpisodeRow, '1. Short Fuse')),
        );
        expect(find.byType(MediaItemScreen), findsNothing);
        expect(
          playbacks().single,
          allOf(contains('a playback e1 '), endsWith(' start=600')),
        );

        adapters.calls.clear();
        await tapAndSettle(tester, find.byTooltip('Back'));
        expect(find.byType(MediaShowScreen), findsOneWidget);
        expect(adapters.calls, contains('a next up columbo'));

        await tapAndSettle(
          tester,
          playOn(find.widgetWithText(EpisodeRow, '2. Blueprint')),
        );
        expect(
          playbacks().last,
          allOf(contains('a playback e2 '), endsWith(' start=0')),
        );
      },
    );

    testWidgets('a failure says why and plays nothing', (tester) async {
      await start(tester);
      await tapAndSettle(tester, cardNamed('Movies'));
      adapters.contentOf('a').failure = const ConnectionException('refused');

      await tapAndSettle(tester, playOn(cardNamed('Arrival')));

      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(
            english.text(
              errorTextKey(const ConnectionException('refused'), english),
            ),
          ),
        ),
        findsOneWidget,
      );
      expect(find.byType(VideoPlayerScreen), findsNothing);
    });
  });
}
