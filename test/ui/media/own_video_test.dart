import 'dart:convert';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/manage/video_candidates_screen.dart';
import 'package:bookserver/ui/media/media_collections_screen.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_library_screen.dart';
import 'package:bookserver/ui/media/media_plan.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:bookserver/ui/media/person_screen.dart';
import 'package:bookserver/ui/media/planned_media_screen.dart';
import 'package:bookserver/ui/media/recently_added.dart';
import 'package:bookserver/ui/media/recommended.dart';
import 'package:bookserver/ui/player/controls.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:bookserver/ui/scores.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/fake_video_engine.dart';
import '../../support/filters.dart';
import '../../support/memory_media_server_store.dart';
import '../../support/memory_preferences_store.dart';
import '../../support/room_server.dart';
import '../../support/screens.dart';
import '../../support/video_server.dart';

/// The book server's own movies and shows, from Home to the player, over the answers it gives.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late VideoServer video;
  late RoomServer rooms;
  late FakeServer server;
  late List<FakeVideoEngine> engines;

  /// Why a search at TMDB is refused; null while it isn't.
  String? refusal;
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    video = VideoServer();
    rooms = RoomServer();
    engines = [];
    refusal = null;
    VideoPlayerScreen.engineForTests = () {
      final engine = FakeVideoEngine();
      engines.add(engine);
      return engine;
    };
  });
  tearDown(() => VideoPlayerScreen.engineForTests = null);

  FakeVideoEngine engine() => engines.last;

  Finder text(String key, [Map<String, Object> values = const {}]) =>
      find.text(english.text(key, values));
  Finder button(String key) => find.byTooltip(english.text(key));

  /// Starts on Home, signed in as alice, with [records] as the media servers she added.
  Future<void> openHome(
    WidgetTester tester, {
    List<MediaServerRecord> records = const [],
    PreferencesController? preferences,
    String role = 'member',
  }) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = AccountServer()..role = role;
    server = FakeServer(
      (request) async =>
          rooms.answer(request) ??
          account.answer(request) ??
          (refusal != null && request.url.path.endsWith('/metadata/candidates')
              ? jsonAnswer({'error': refusal}, 409)
              : video.answer(request)) ??
          (request.url.path == '/api/v1/server'
              ? serverInfoAnswer()
              : notFound()),
      streamed: rooms.streamed,
    );
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      followAccount: true,
      preferences: preferences,
      mediaStore: records.isEmpty
          ? null
          : MemoryMediaServerStore(
              StoredMediaServers(
                server: testOrigin,
                userId: 1,
                confirmed: true,
                records: records,
              ),
            ),
      mediaAdapters: FakeMediaServers(),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> showControls(WidgetTester tester) async {
    final shown =
        tester
            .widget<AnimatedOpacity>(
              find
                  .descendant(
                    of: find.byType(PlayerControls),
                    matching: find.byType(AnimatedOpacity),
                  )
                  .first,
            )
            .opacity ==
        1;
    if (!shown) {
      await tap(tester, find.byType(PlayerControls));
    }
  }

  Future<void> closePlayer(WidgetTester tester) async {
    await showControls(tester);
    await tap(tester, find.byTooltip('Back'));
  }

  int asked(String path) =>
      server.requests.where((request) => request.url.path == path).length;

  const filmLength = Duration(milliseconds: 130005);
  const episodeLength = Duration(milliseconds: 130021);

  /// The row with [title] in the sidebar.
  Finder sidebarRow(String title) => find.widgetWithText(ListTile, title);

  testWidgets('Home shows the own libraries among the others, and on top what the user goes on watching; a tap '
      'plays it from their place', (tester) async {
    await openHome(tester);

    double top(Finder finder) => tester.getTopLeft(finder).dy;
    expect(
      top(text('media.continue_watching')),
      lessThan(top(cardNamed(english.text('home.downloads')))),
    );
    expect(
      find.descendant(
        of: cardNamed('Films'),
        matching: find.byIcon(Icons.movie),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: cardNamed('Series'), matching: find.byIcon(Icons.tv)),
      findsOneWidget,
    );
    expect(
      tester.widget<CoverCard>(cardNamed('Lost')).detail,
      'S1·E2',
      reason: 'the episode has no title',
    );
    expect(
      find.text(testOrigin.authority),
      findsNothing,
      reason: 'the book server is no media server of its own here',
    );

    await tap(tester, cardNamed('Heat'));

    expect(
      engine().calls.first,
      'open /api/v1/video/files/2/file at 70',
      reason: 'the best picture, where the user stopped',
    );
  });

  testWidgets(
    'what the user goes on watching loads again as Home comes back on top',
    (tester) async {
      await openHome(tester);
      const path = '/api/v1/video/continue_watching';
      expect(asked(path), 1);

      await tap(tester, cardNamed('Films'));
      video.answers[path] = <Object?>[];
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(asked(path), 2);
      expect(text('media.continue_watching'), findsNothing);
      expect(cardNamed('Films'), findsOneWidget);
    },
  );

  testWidgets(
    'without libraries of its own, the book server is asked for no video',
    (tester) async {
      video.answers['/api/v1/libraries'] = [
        {'id': 3, 'name': 'Manga', 'series_count': 1},
      ];
      await openHome(tester);

      expect(cardNamed('Manga'), findsOneWidget);
      expect(text('media.watch_together_join'), findsNothing);
      expect(
        server.requests.where((request) => request.url.path.contains('video')),
        isEmpty,
      );
    },
  );

  testWidgets('Continue watching that fails leaves Home as it is', (
    tester,
  ) async {
    video.answers['/api/v1/video/continue_watching'] = null;
    await openHome(tester);

    expect(text('media.continue_watching'), findsNothing);
    expect(cardNamed('Films'), findsOneWidget);
    expect(cardNamed('Series'), findsOneWidget);
  });

  group('Recently added', () {
    const path = '/api/v1/video/recently_added';

    /// The row's card of [title]: Continue watching above it may have one too.
    Finder added(String title) => find.descendant(
      of: find.byType(RecentlyAdded),
      matching: cardNamed(title),
    );
    String? detail(WidgetTester tester, String title) =>
        tester.widget<CoverCard>(added(title)).detail;

    testWidgets("stands under Continue watching: a movie with its year, a show with how many episodes "
        'are new', (tester) async {
      video.added = [('shows/1', 3), ('movies/2', null)];
      await openHome(tester);

      double top(Finder finder) => tester.getTopLeft(finder).dy;
      expect(
        top(text('media.recently_added')),
        greaterThan(top(text('media.continue_watching'))),
      );
      expect(
        top(text('media.recently_added')),
        lessThan(top(cardNamed(english.text('home.downloads')))),
      );
      expect(detail(tester, 'Lost'), '3 new episodes');
      expect(detail(tester, 'Ronin'), '1998');
      expect(
        tester.getTopLeft(added('Lost')).dx,
        lessThan(tester.getTopLeft(added('Ronin')).dx),
        reason: "in the server's order",
      );
    });

    testWidgets('a single new episode is told as one', (tester) async {
      video.added = [('shows/1', 1)];
      await openHome(tester);

      expect(detail(tester, 'Lost'), '1 new episode');
    });

    testWidgets('opens the page of a movie and of a show, and loads again once '
        'each is closed', (tester) async {
      video.added = [('shows/1', 3), ('movies/2', null)];
      video.answers['/api/v1/video/movies/2'] = {
        ...video.answers['/api/v1/video/movies/1']! as Map<String, Object?>,
        'id': 2,
      };
      await openHome(tester);
      expect(asked(path), 1);

      await tap(tester, added('Lost'));
      expect(find.byType(MediaShowScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(asked(path), 2);

      await tap(tester, added('Ronin'));
      expect(find.byType(MediaItemScreen), findsOneWidget);
      video.added = [];
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(asked(path), 3);
      expect(text('media.recently_added'), findsNothing);
      expect(text('media.continue_watching'), findsOneWidget);
    });

    testWidgets('a movie marked watched from its menu loads both rows again', (
      tester,
    ) async {
      video.added = [('movies/2', null)];
      await openHome(tester);

      await tester.longPress(added('Ronin'));
      await tester.pumpAndSettle();
      await tap(tester, text('media.mark_watched'));

      expect(video.progress, ['movies/2 {"watched":true}']);
      expect(asked(path), 2);
      expect(asked('/api/v1/video/continue_watching'), 2);
    });

    testWidgets('shows nothing while nothing was added', (tester) async {
      await openHome(tester);

      expect(asked(path), 1);
      expect(text('media.recently_added'), findsNothing);
    });

    testWidgets('that fails leaves the rest of Home as it is', (tester) async {
      video.added = null;
      await openHome(tester);

      expect(asked(path), 1);
      expect(text('media.recently_added'), findsNothing);
      expect(text('media.continue_watching'), findsOneWidget);
      expect(cardNamed('Films'), findsOneWidget);
    });
  });

  group('Recommended', () {
    const path = '/api/v1/video/recommended';

    Finder recommended(String title) => find.descendant(
      of: find.byType(Recommended),
      matching: cardNamed(title),
    );

    testWidgets('stands under Recently added, opens a title and loads again '
        'once it is closed', (tester) async {
      video
        ..added = [('movies/2', null)]
        ..recommended = ['shows/1', 'movies/2'];
      await openHome(tester);

      double top(Finder finder) => tester.getTopLeft(finder).dy;
      expect(
        top(text('media.recommended')),
        greaterThan(top(text('media.recently_added'))),
      );
      expect(
        tester.getTopLeft(recommended('Lost')).dx,
        lessThan(tester.getTopLeft(recommended('Ronin')).dx),
        reason: "in the server's order",
      );
      expect(tester.widget<CoverCard>(recommended('Ronin')).detail, '1998');

      await tap(tester, recommended('Lost'));
      expect(find.byType(MediaShowScreen), findsOneWidget);
      video.recommended = [];
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(asked(path), 2);
      expect(text('media.recommended'), findsNothing);
      expect(text('media.recently_added'), findsOneWidget);
    });

    for (final (what, answer) in [
      ('nothing is suggested', <String>[]),
      ('it fails', null),
    ]) {
      testWidgets('shows nothing while $what', (tester) async {
        video.recommended = answer;
        await openHome(tester);

        expect(asked(path), 1);
        expect(text('media.recommended'), findsNothing);
        expect(text('media.continue_watching'), findsOneWidget);
        expect(cardNamed('Films'), findsOneWidget);
      });
    }
  });

  group('More like this', () {
    Finder similar(String title) => find.descendant(
      of: find.byType(SimilarTitles),
      matching: cardNamed(title),
    );

    testWidgets("ends a movie's page, opens a title's own and loads again once "
        'that is closed', (tester) async {
      video.similar['movies/1'] = ['movies/2'];
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      await tap(tester, cardNamed('Heat'));

      expect(
        tester.getTopLeft(text('media.more_like_this')).dy,
        greaterThan(tester.getBottomLeft(text('media.play_from_start')).dy),
      );
      video.answers['/api/v1/video/movies/2'] = {
        ...video.answers['/api/v1/video/movies/1']! as Map<String, Object?>,
        'id': 2,
        'title': 'Ronin',
      };
      await tap(tester, similar('Ronin'));
      expect(asked('/api/v1/video/movies/2/similar'), 1);
      expect(text('media.more_like_this'), findsNothing, reason: 'none');

      video.similar['movies/1'] = null;
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(asked('/api/v1/video/movies/1/similar'), 2);
      expect(text('media.more_like_this'), findsNothing, reason: 'it failed');
      expect(text('media.play_from_start'), findsOneWidget);
    });

    testWidgets("ends a show's page, and an episode's has none", (
      tester,
    ) async {
      video.similar['shows/1'] = ['shows/1'];
      await openHome(tester);
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));
      expect(similar('Lost'), findsOneWidget);
      expect(asked('/api/v1/video/shows/1/similar'), 1);

      await tap(tester, find.textContaining('Pilot').first);
      expect(find.byType(MediaItemScreen), findsOneWidget);
      expect(text('media.more_like_this'), findsNothing);
      expect(
        server.requests.where(
          (request) =>
              request.url.path.contains('episodes') &&
              request.url.path.endsWith('/similar'),
        ),
        isEmpty,
      );
    });
  });

  testWidgets('a library lists its movies; the sidebar marks it, switches to the next, and keeps the added '
      'servers apart', (tester) async {
    await openHome(tester, records: [mediaRecord('a', name: 'Living room')]);
    await tap(tester, cardNamed('Films'));

    expect(cardNamed('Heat'), findsOneWidget);
    expect(tester.widget<CoverCard>(cardNamed('Ronin')).detail, '1998');
    expect(tester.widget<ListTile>(sidebarRow('Films')).selected, isTrue);
    expect(tester.widget<ListTile>(sidebarRow('Series')).selected, isFalse);
    expect(find.text('Living room'), findsOneWidget);
    final picture = tester.widget<Image>(
      find.descendant(of: cardNamed('Heat'), matching: find.byType(Image)),
    );
    expect(
      picture.image,
      isA<MediaImage>().having(
        (image) => image.path,
        'path',
        '/api/v1/video/movies/1/poster?v=a379e995ad81da75',
      ),
    );

    await tap(tester, sidebarRow('Series'));

    expect(cardNamed('Lost'), findsOneWidget);
    expect(tester.widget<ListTile>(sidebarRow('Series')).selected, isTrue);
    await tap(tester, sidebarRow('Series'));
    expect(find.byType(MediaLibraryScreen), findsOneWidget);
    expect(asked('/api/v1/video/libraries/2/shows'), 1);
  });

  /// What [list], such as `1/movies`, was last asked for.
  Map<String, String> listed(String list) => server.requests
      .lastWhere(
        (request) => request.url.path == '/api/v1/video/libraries/$list',
      )
      .url
      .queryParameters;

  testWidgets('a library offers its genres and the order by rating', (
    tester,
  ) async {
    final preferences = PreferencesController(store: MemoryPreferencesStore());
    await preferences.setMediaOrder(MediaOrder.rating);
    await preferences.setMediaDescending(true);
    await openHome(tester, preferences: preferences);
    await tap(tester, cardNamed('Films'));

    expect(listed('1/movies'), {'sort': 'rating', 'direction': 'desc'});

    expect(
      filterLabel(tester, english.text('browse.sort_by')),
      english.text('media.sort_rating'),
    );
    await chooseFilter(tester, english.text('media.genre'), 'Krimi');
    expect(listed('1/movies'), {
      'sort': 'rating',
      'direction': 'desc',
      'genre': '80',
    });

    await chooseFilter(
      tester,
      english.text('browse.progress'),
      english.text('media.show_unwatched'),
    );
    expect(listed('1/movies')['watched'], 'false');
    expect(listed('1/movies')['genre'], '80');
  });

  testWidgets(
    'a library filters by decade, resolution, HDR and audio language, each only from what it has',
    (tester) async {
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      final (decade, resolution, hdr, language) = (
        english.text('browse.decade'),
        english.text('media.resolution'),
        english.text('media.hdr'),
        english.text('media.audio_language'),
      );

      await openFilter(tester, decade);
      expect(menuChoices(tester), ['All*', '1990s']);
      await tap(tester, menuChoice('1990s'));
      await openFilter(tester, resolution);
      expect(menuChoices(tester), ['All*', '4K', '1080p']);
      await tap(tester, menuChoice('4K'));
      await openFilter(tester, hdr);
      expect(menuChoices(tester), ['All*', 'With HDR', 'Without HDR']);
      await tap(tester, menuChoice('Without HDR'));
      await openFilter(tester, language);
      expect(menuChoices(tester), [
        'All*',
        'Deutsch',
        'English',
      ], reason: 'by name, not by code');
      await tap(tester, menuChoice('Deutsch'));

      expect(listed('1/movies'), {
        'sort': 'title',
        'direction': 'asc',
        'decade': '1990',
        'resolution': '4k',
        'hdr': 'false',
        'audio_language': 'de',
      });
      expect(
        [
          for (final chip in [decade, resolution, hdr, language])
            filterLabel(tester, chip),
        ],
        ['1990s', '4K', 'Without HDR', 'Deutsch'],
      );

      await chooseFilter(tester, hdr, 'With HDR');
      expect(listed('1/movies')['hdr'], 'true');
      await chooseFilter(tester, hdr, 'All');
      expect(listed('1/movies'), isNot(contains('hdr')));
      expect(listed('1/movies')['resolution'], '4k');
    },
  );

  testWidgets(
    'a show library without years, genres or HDR offers none of them',
    (tester) async {
      await openHome(tester);
      await tap(tester, cardNamed('Series'));

      for (final key in ['browse.decade', 'media.genre', 'media.hdr']) {
        expect(filterChip(english.text(key)), findsNothing, reason: key);
      }
      await chooseFilter(tester, english.text('media.resolution'), '1080p');
      expect(listed('2/shows')['resolution'], '1080p');
    },
  );

  String mine(int score) =>
      english.text('browse.my_score', {'score': '$score'});
  String average(String average, int count) =>
      '${english.text('browse.average_score', {'average': average})} · ${english.plural('browse.score_count', count)}';
  Finder chip(int score) => find.widgetWithText(ChoiceChip, '$score');

  testWidgets("a movie's page takes the user's own score, shows everyone's average and gives the "
      'score up again', (tester) async {
    video.othersScore = 8;
    await openHome(tester);
    await tap(tester, cardNamed('Films'));
    await tap(tester, cardNamed('Heat'));
    expect(find.byType(ScoresLine), findsOneWidget);

    await tap(tester, text('browse.my_score_add'));
    await tap(tester, chip(7));

    expect(video.changes, ['PUT movies/1/my_score {"score":7}']);
    expect(find.text(mine(7)), findsOneWidget);
    expect(find.text(average('7.5', 2)), findsOneWidget);

    await tap(tester, find.text(mine(7)));
    await tap(tester, text('browse.my_score_remove'));

    expect(video.changes.last, 'DELETE movies/1/my_score');
    expect(text('browse.my_score_add'), findsOneWidget);
    expect(find.text(average('8', 1)), findsOneWidget);
  });

  testWidgets("a show's page takes a score; its episode's page has none", (
    tester,
  ) async {
    await openHome(tester);
    await tap(tester, cardNamed('Series'));
    await tap(tester, cardNamed('Lost'));

    await tap(tester, text('browse.my_score_add'));
    await tap(tester, chip(10));

    expect(video.changes, ['PUT shows/1/my_score {"score":10}']);
    expect(find.text(mine(10)), findsOneWidget);

    await tester.ensureVisible(find.text('1. Pilot'));
    await tap(tester, find.text('1. Pilot'));
    expect(find.byType(MediaItemScreen), findsOneWidget);
    expect(find.byType(ScoresLine), findsNothing);
  });

  testWidgets('a score the server refuses says so, and the one before stays', (
    tester,
  ) async {
    video.answers['/api/v1/video/movies/1'] = {
      ...video.answers['/api/v1/video/movies/1']! as Map<String, Object?>,
      'my_score': 7,
      'average_score': 7.0,
      'score_count': 1,
    };
    video.refusesScores = true;
    await openHome(tester);
    await tap(tester, cardNamed('Films'));
    await tap(tester, cardNamed('Heat'));

    await tap(tester, find.text(mine(7)));
    await tap(tester, chip(3));

    expect(text('browse.my_score_not_saved'), findsOneWidget);
    expect(find.text(mine(7)), findsOneWidget);
    expect(find.text(mine(3)), findsNothing);
  });

  testWidgets("a library is ordered by the user's own score", (tester) async {
    final preferences = PreferencesController(store: MemoryPreferencesStore());
    await openHome(tester, preferences: preferences);
    await tap(tester, cardNamed('Films'));

    await chooseFilter(
      tester,
      english.text('browse.sort_by'),
      english.text('browse.sort_my_score'),
    );

    expect(
      server.requests
          .lastWhere(
            (request) => request.url.path == '/api/v1/video/libraries/1/movies',
          )
          .url
          .queryParameters,
      {'sort': 'my_score', 'direction': 'desc'},
    );
    expect(preferences.preferences.mediaOrder, MediaOrder.myScore);
  });

  /// The bookmark as it takes a tap, filled or not.
  IconButton bookmark(WidgetTester tester) => tester.widget<IconButton>(
    find.descendant(
      of: find.byType(PlanButton),
      matching: find.byType(IconButton),
    ),
  );

  testWidgets(
    "a movie goes on the plan to watch from its card's menu and a show by its page's "
    'bookmark; Plan to watch lists them, the last added first',
    (tester) async {
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      await tester.longPress(cardNamed('Heat'));
      await tester.pumpAndSettle();
      await tap(tester, text('media.plan_add'));
      expect(video.changes, ['PUT movies/1/planned']);

      await tap(tester, sidebarRow('Series'));
      await tap(tester, cardNamed('Lost'));
      expect(bookmark(tester).isSelected, isFalse);
      await tap(tester, button('media.plan_add'));
      expect(bookmark(tester).isSelected, isTrue);
      expect(button('media.plan_remove'), findsOneWidget);
      expect(video.changes.last, 'PUT shows/1/planned');

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, sidebarRow(english.text('home.plan_to_watch')));

      expect(find.byType(PlannedMediaScreen), findsOneWidget);
      expect(
        [
          for (final card in tester.widgetList<CoverCard>(
            find.byType(CoverCard),
          ))
            card.name,
        ],
        ['Lost', 'Heat'],
      );
      expect(
        tester
            .widget<ListTile>(sidebarRow(english.text('home.plan_to_watch')))
            .selected,
        isTrue,
      );
    },
  );

  testWidgets(
    'on Plan to watch, a title leaves once it is marked watched, or taken off on its page',
    (tester) async {
      await openHome(tester);
      await tap(tester, cardNamed(english.text('home.plan_to_watch')));
      expect(text('home.plan_to_watch_empty'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, cardNamed('Films'));
      await tap(tester, cardNamed('Heat'));
      await tap(tester, button('media.plan_add'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, sidebarRow('Series'));
      await tap(tester, cardNamed('Lost'));
      await tap(tester, button('media.plan_add'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, sidebarRow(english.text('home.plan_to_watch')));
      expect(cardNamed('Heat'), findsOneWidget);

      await tester.longPress(cardNamed('Heat'));
      await tester.pumpAndSettle();
      expect(text('media.plan_remove'), findsOneWidget);
      await tap(tester, text('media.mark_watched'));
      expect(cardNamed('Heat'), findsNothing);

      await tap(tester, cardNamed('Lost'));
      expect(find.byType(MediaShowScreen), findsOneWidget);
      await tap(tester, button('media.plan_remove'));
      expect(bookmark(tester).isSelected, isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(cardNamed('Lost'), findsNothing);
      expect(text('home.plan_to_watch_empty'), findsOneWidget);
    },
  );

  testWidgets(
    'a change to the plan the server refuses says so and changes nothing',
    (tester) async {
      video.refusesPlans = true;
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      await tester.longPress(cardNamed('Heat'));
      await tester.pumpAndSettle();
      await tap(tester, text('media.plan_add'));
      expect(text('media.plan_not_saved'), findsOneWidget);
      expect(
        asked('/api/v1/video/libraries/1/movies'),
        1,
        reason: 'nothing changed to load again',
      );

      await tap(tester, cardNamed('Heat'));
      await tap(tester, button('media.plan_add'));
      expect(text('media.plan_not_saved'), findsOneWidget);
      expect(bookmark(tester).isSelected, isFalse);
      expect(bookmark(tester).onPressed, isNotNull, reason: 'to try again');
    },
  );

  testWidgets(
    "an episode goes on no plan: neither its row's menu nor its page offers it",
    (tester) async {
      await openHome(tester);
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));
      await tester.ensureVisible(find.text('1. Pilot'));
      await tester.longPress(find.text('1. Pilot'));
      await tester.pumpAndSettle();
      expect(text('media.mark_watched'), findsOneWidget);
      expect(text('media.plan_add'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tap(tester, find.text('1. Pilot'));
      expect(find.byType(MediaItemScreen), findsOneWidget);
      expect(button('media.plan_add'), findsNothing);
    },
  );

  /// Opens Heat's page and scrolls to Al Pacino in its cast.
  Future<void> openCast(WidgetTester tester) async {
    video.match('movies/1');
    await openHome(tester);
    await tap(tester, cardNamed('Films'));
    await tap(tester, cardNamed('Heat'));
    await tester.scrollUntilVisible(
      cardNamed('Al Pacino'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
  }

  /// The cards shown, each as its name and the line under it.
  List<(String, String?)> cards(WidgetTester tester) => [
    for (final card in tester.widgetList<CoverCard>(find.byType(CoverCard)))
      (card.name, card.detail),
  ];

  testWidgets("a portrait in the cast opens the person's page: their titles with their part, each "
      'opening its own, and who has the same name', (tester) async {
    await openCast(tester);

    await tap(tester, cardNamed('Al Pacino'));

    expect(find.byType(PersonScreen), findsOneWidget);
    expect(text('media.person_titles'), findsOneWidget);
    expect(text('media.person_same_name'), findsOneWidget);
    expect(cards(tester), [
      ('Ronin', '1998'),
      ('Heat', 'Vincent Hanna'),
      ('Al Pacino', null),
    ], reason: 'the year where no part is named');

    await tester.ensureVisible(cardNamed('Al Pacino'));
    await tap(tester, cardNamed('Al Pacino'));
    expect(asked('/api/v1/video/people/7'), 1);
    expect(cards(tester), [
      (
        'Lost',
        '${english.text('media.job_creator')}, ${english.text('media.job_writer')}',
      ),
      ('Al Pacino', null),
    ]);

    await tap(tester, cardNamed('Lost'));
    expect(find.byType(MediaShowScreen), findsOneWidget);
    for (var page = 0; page < 3; page++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(find.byType(PersonScreen), findsNothing);
    expect(find.byType(MediaItemScreen), findsOneWidget);
  });

  testWidgets('a portrait opens by keyboard too', (tester) async {
    await openCast(tester);

    final card = find.descendant(
      of: cardNamed('Al Pacino'),
      matching: find.byType(InkWell),
    );
    Focus.of(
      tester.element(
        find.descendant(of: card, matching: find.byType(MouseRegion)).first,
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byType(PersonScreen), findsOneWidget);
  });

  testWidgets('a person nobody shares a name with has no such heading', (
    tester,
  ) async {
    final person =
        video.answers['/api/v1/video/people/1158']! as Map<String, Object?>;
    video.answers['/api/v1/video/people/1158'] = {
      ...person,
      'same_name': <Object?>[],
    };
    await openCast(tester);
    await tap(tester, cardNamed('Al Pacino'));

    expect(cardNamed('Heat'), findsOneWidget);
    expect(text('media.person_same_name'), findsNothing);
  });

  testWidgets(
    "a person's page that fails keeps their name, says why and loads on Reload",
    (tester) async {
      final person = video.answers['/api/v1/video/people/1158'];
      video.answers['/api/v1/video/people/1158'] = null;
      await openCast(tester);
      await tap(tester, cardNamed('Al Pacino'));

      expect(find.byType(PersonScreen), findsOneWidget);
      expect(find.text('Al Pacino'), findsWidgets);
      expect(text('errors.not_found'), findsOneWidget);
      expect(text('media.person_titles'), findsNothing);

      video.answers['/api/v1/video/people/1158'] = person;
      await tap(tester, text('home.reload'));
      expect(text('errors.not_found'), findsNothing);
      expect(cardNamed('Heat'), findsOneWidget);
    },
  );

  String credit() => english.text('browse.details_from', {'provider': 'TMDB'});

  testWidgets(
    "a matched movie's page shows what TMDB says of it, and says so",
    (tester) async {
      video.match('movies/1');
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      await tap(tester, cardNamed('Heat'));

      expect(find.text('Ein Meisterdieb und ein Polizist.'), findsOneWidget);
      expect(find.text('A Los Angeles crime saga.'), findsOneWidget);
      expect(find.text('Krimi'), findsOneWidget);
      expect(text('media.rating_audience', {'score': '7.9'}), findsOneWidget);
      expect(
        text('media.directed_by', {'names': 'Michael Mann'}),
        findsOneWidget,
      );
      expect(find.text(credit()), findsOneWidget);
      expect(text('browse.tmdb_notice'), findsOneWidget);
      expect(text('media.imdb_page'), findsOneWidget);
      expect(
        find.image(const AssetImage('assets/logos/tmdb.png')),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        cardNamed('Al Pacino'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        tester.widget<CoverCard>(cardNamed('Al Pacino')).detail,
        'Vincent Hanna',
      );
      expect(asked('/api/v1/video/people/1158/portrait'), 1);
    },
  );

  testWidgets('a movie without details credits no one', (tester) async {
    await openHome(tester);
    await tap(tester, cardNamed('Films'));
    await tap(tester, cardNamed('Heat'));

    expect(find.byType(MediaItemScreen), findsOneWidget);
    expect(find.text(credit()), findsNothing);
    expect(text('browse.tmdb_notice'), findsNothing);
  });

  testWidgets(
    "a matched show's page names its creator, its years and its seasons",
    (tester) async {
      video.match('shows/1');
      await openHome(tester);
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));

      expect(find.text('Ein Flugzeug stürzt ab.'), findsOneWidget);
      expect(
        text('media.created_by', {'names': 'J.J. Abrams'}),
        findsOneWidget,
      );
      expect(find.text('ABC'), findsOneWidget);
      expect(find.textContaining('2010'), findsOneWidget);
      expect(find.text('Die Insel'), findsWidgets);
      expect(find.text(credit()), findsOneWidget);

      await tap(tester, text('media.cast'));
      expect(
        tester.widget<CoverCard>(cardNamed('J.J. Abrams')).detail,
        english.text('media.job_creator'),
      );
    },
  );

  group('an admin', () {
    const heat = {
      'source': 'tmdb',
      'entry_id': 949,
      'tmdb_id': 949,
      'title': 'Heat – Der Coup',
      'original_title': 'Heat',
      'year': 1995,
      'overview': 'Ein Meisterdieb.',
      'poster_url': null,
    };

    testWidgets(
      'finds the details of a movie from its card, and forgets them on '
      'its page',
      (tester) async {
        video.candidates = [heat];
        await openHome(tester, role: 'admin');
        await tap(tester, cardNamed('Films'));

        await tester.longPress(cardNamed('Heat'));
        await tester.pumpAndSettle();
        expect(text('media.mark_watched'), findsOneWidget);
        expect(
          text('media.forget_details'),
          findsNothing,
          reason: 'there are none yet',
        );
        await tap(tester, text('media.find_details'));

        expect(find.byType(VideoCandidatesScreen), findsOneWidget);
        expect(find.widgetWithText(TextField, 'Heat'), findsOneWidget);
        expect(find.text('1995'), findsOneWidget);
        expect(find.text('Ein Meisterdieb.'), findsOneWidget);

        await tap(tester, find.text('Heat – Der Coup'));
        await tap(tester, text('manage.cancel'));
        expect(video.changes, isEmpty, reason: 'it asks first');

        await tap(tester, find.text('Heat – Der Coup'));
        await tap(tester, text('manage.use_metadata'));
        expect(video.changes, [
          'PUT movies/1 {"source":"tmdb","entry_id":949}',
        ]);
        expect(find.byType(VideoCandidatesScreen), findsNothing);
        expect(text('media.details_following'), findsOneWidget);
        expect(
          asked('/api/v1/video/libraries/1/movies'),
          2,
          reason: 'the list shows what changed',
        );

        await tap(tester, cardNamed('Heat'));
        await tap(tester, button('player.more'));
        await tap(tester, text('media.forget_details'));
        expect(
          text('media.forget_details_question', {'title': 'Heat'}),
          findsOneWidget,
        );
        await tap(tester, text('media.forget_details_confirm'));

        expect(video.changes.last, 'DELETE movies/1');
        expect(
          find.text(credit()),
          findsNothing,
          reason: 'the page loads again',
        );
      },
    );

    testWidgets('searches by other words, and is told what fails', (
      tester,
    ) async {
      await openHome(tester, role: 'admin');
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));
      await tap(tester, button('player.more'));
      await tap(tester, text('media.find_details'));
      expect(text('manage.metadata_empty'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Lost 2004');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(server.requests.last.url.queryParameters, {
        'source': 'tmdb',
        'query': 'Lost 2004',
      });
      expect(
        find.byType(SegmentedButton<String>),
        findsNothing,
        reason: 'only one source can be asked',
      );

      refusal = 'provider_key_missing';
      await tap(tester, button('media.entry_search'));
      expect(text('errors.provider_key_missing'), findsOneWidget);
      expect(text('manage.metadata_empty'), findsNothing);
    });

    const lostAtTmdb = {
      'source': 'tmdb',
      'entry_id': 4607,
      'tmdb_id': 4607,
      'title': 'Lost (TMDB)',
      'original_title': null,
      'year': 2004,
      'overview': null,
      'poster_url': null,
    };
    const lostAtTvMaze = {
      'source': 'tvmaze',
      'entry_id': 123,
      'tmdb_id': null,
      'title': 'Lost (TVmaze)',
      'original_title': null,
      'year': 2004,
      'overview': null,
      'poster_url': null,
    };

    Future<void> findLost(WidgetTester tester) async {
      await openHome(tester, role: 'admin');
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));
      await tap(tester, button('player.more'));
      await tap(tester, text('media.find_details'));
    }

    testWidgets('chooses between the sources of a show', (tester) async {
      video
        ..candidates = [lostAtTmdb, lostAtTvMaze]
        ..showsFrom = ['tmdb', 'tvmaze'];
      await findLost(tester);
      expect(find.text('Lost (TMDB)'), findsOneWidget);
      expect(find.text('Lost (TVmaze)'), findsNothing);
      expect(find.text(credit()), findsOneWidget);

      await tap(tester, find.text('TVmaze'));
      expect(server.requests.last.url.queryParameters, {'source': 'tvmaze'});
      expect(find.text('Lost (TMDB)'), findsNothing);
      expect(text('browse.tvmaze_licence'), findsOneWidget);
      expect(text('browse.tmdb_notice'), findsNothing);

      await tap(tester, find.text('Lost (TVmaze)'));
      await tap(tester, text('manage.use_metadata'));
      expect(video.changes, ['PUT shows/1 {"source":"tvmaze","entry_id":123}']);
    });

    testWidgets('keeps the words typed when asking the other source', (
      tester,
    ) async {
      video.showsFrom = ['tmdb', 'tvmaze'];
      await findLost(tester);
      await tester.enterText(find.byType(TextField), 'Lost 2004');

      await tap(tester, find.text('TVmaze'));

      expect(server.requests.last.url.queryParameters, {
        'source': 'tvmaze',
        'query': 'Lost 2004',
      });
    });

    testWidgets('finds a show at TVmaze alone without a TMDB key', (
      tester,
    ) async {
      video
        ..candidates = [lostAtTvMaze]
        ..showsFrom = ['tvmaze'];
      await findLost(tester);

      expect(find.byType(SegmentedButton<String>), findsNothing);
      expect(find.text('Lost (TVmaze)'), findsOneWidget);
    });

    testWidgets('is offered TMDB alone for a movie', (tester) async {
      video
        ..candidates = [heat]
        ..showsFrom = ['tvmaze'];
      await openHome(tester, role: 'admin');
      await tap(tester, cardNamed('Films'));
      await tester.longPress(cardNamed('Heat'));
      await tester.pumpAndSettle();
      await tap(tester, text('media.find_details'));

      expect(server.requests.last.url.queryParameters, {'source': 'tmdb'});
      expect(find.byType(SegmentedButton<String>), findsNothing);
      expect(asked('/api/v1/video/metadata/settings'), 0);
    });

    testWidgets('has no such choice for an episode', (tester) async {
      await openHome(tester, role: 'admin');
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));
      await tester.longPress(find.text('1. Pilot'));
      await tester.pumpAndSettle();

      expect(text('media.mark_watched'), findsOneWidget);
      expect(text('media.find_details'), findsNothing);
    });
  });

  group('collections', () {
    Finder chip(String name) => find.widgetWithText(ActionChip, name);
    Finder tile(String name) => find.widgetWithText(CheckboxListTile, name);

    StubCollection oceans() => StubCollection(
      "Ocean's",
      byHand: false,
      items: ['movies/2', 'movies/1'],
    );

    Future<void> openMenu(WidgetTester tester, String card) async {
      await tester.longPress(cardNamed(card));
      await tester.pumpAndSettle();
    }

    testWidgets("open from a library's top bar, a film series' titles in its "
        'order, without a menu to change it', (tester) async {
      video.collections[3] = oceans();
      await openHome(tester, role: 'admin');
      await tap(tester, cardNamed('Films'));
      await tap(tester, button('media.collections'));

      expect(cards(tester), [
        ("Ocean's", english.plural('media.collection_count', 2)),
      ]);
      await tap(tester, cardNamed("Ocean's"));
      expect([for (final (name, _) in cards(tester)) name], ['Ronin', 'Heat']);
      expect(button('player.more'), findsNothing);
    });

    testWidgets('a library without any has no button', (tester) async {
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      expect(button('media.collections'), findsNothing);
    });

    testWidgets("link from a title's page, which has none without", (
      tester,
    ) async {
      video.collections[3] = oceans();
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      await tap(tester, cardNamed('Heat'));
      await tap(tester, chip("Ocean's"));
      expect(find.byType(MediaCollectionScreen), findsOneWidget);
      await tap(tester, cardNamed('Ronin'));
      for (var page = 0; page < 3; page++) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));
      expect(find.byType(ActionChip), findsNothing);
    });

    testWidgets('an admin makes one from a title, puts others in and takes '
        'them out', (tester) async {
      await openHome(tester, role: 'admin');
      await tap(tester, cardNamed('Films'));
      await openMenu(tester, 'Heat');
      await tap(tester, text('media.collections_choose'));
      expect(find.byType(CheckboxListTile), findsNothing);

      await tap(tester, text('media.collection_new'));
      await tester.enterText(find.byType(TextField), ' Heists ');
      await tester.pump();
      await tap(tester, text('manage.save'));
      expect(tester.widget<CheckboxListTile>(tile('Heists')).value, isTrue);
      await tap(tester, text('media.collections_done'));
      expect(
        button('media.collections'),
        findsOneWidget,
        reason: 'the library has its first',
      );

      await openMenu(tester, 'Ronin');
      await tap(tester, text('media.collections_choose'));
      expect(tester.widget<CheckboxListTile>(tile('Heists')).value, isFalse);
      await tap(tester, tile('Heists'));
      expect(tester.widget<CheckboxListTile>(tile('Heists')).value, isTrue);
      await tap(tester, tile('Heists'));
      expect(tester.widget<CheckboxListTile>(tile('Heists')).value, isFalse);
      expect(video.changes, [
        'POST movies/1/collections {"name":"Heists"}',
        'PUT movies/2/collections/1',
        'DELETE movies/2/collections/1',
      ]);
    });

    testWidgets("an admin changes them on a title's page too, which shows it", (
      tester,
    ) async {
      video.collections[1] = StubCollection('Islands', library: 2);
      await openHome(tester, role: 'admin');
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));
      expect(chip('Islands'), findsNothing);
      await tap(tester, button('player.more'));
      await tap(tester, text('media.collections_choose'));
      await tap(tester, tile('Islands'));
      await tap(tester, text('media.collections_done'));
      expect(chip('Islands'), findsOneWidget);
    });

    testWidgets('a change the server refuses says so and stays undone', (
      tester,
    ) async {
      video
        ..collections[1] = StubCollection('Heists')
        ..refusesCollections = true;
      await openHome(tester, role: 'admin');
      await tap(tester, cardNamed('Films'));
      await openMenu(tester, 'Heat');
      await tap(tester, text('media.collections_choose'));
      await tap(tester, tile('Heists'));
      expect(text('errors.internal_error'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(tile('Heists')).value, isFalse);

      video.refusesCollections = false;
      await tap(tester, tile('Heists'));
      expect(text('errors.internal_error'), findsNothing);
      expect(tester.widget<CheckboxListTile>(tile('Heists')).value, isTrue);
    });

    testWidgets(
      'an admin renames one made by hand, and deletes it once asked',
      (tester) async {
        video.collections[1] = StubCollection('Heists', items: ['movies/1']);
        await openHome(tester, role: 'admin');
        await tap(tester, cardNamed('Films'));
        await tap(tester, button('media.collections'));
        await tap(tester, cardNamed('Heists'));

        await tap(tester, button('player.more'));
        await tap(tester, text('media.collection_rename'));
        await tester.enterText(find.byType(TextField), 'Cops');
        await tester.pump();
        await tap(tester, text('manage.save'));
        expect(find.widgetWithText(AppBar, 'Cops'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(cardNamed('Cops'), findsOneWidget);

        await tap(tester, cardNamed('Cops'));
        await tap(tester, button('player.more'));
        await tap(tester, text('media.collection_delete'));
        expect(
          text('media.collection_delete_question', {'name': 'Cops'}),
          findsOneWidget,
        );
        await tap(tester, text('manage.cancel'));
        expect(video.collections, hasLength(1));
        await tap(tester, button('player.more'));
        await tap(tester, text('media.collection_delete'));
        await tap(tester, text('manage.delete'));
        expect(video.collections, isEmpty);
        expect(text('media.collections_empty'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(button('media.collections'), findsNothing);
      },
    );

    testWidgets('a member sees one made by hand and changes nothing', (
      tester,
    ) async {
      video.collections[1] = StubCollection('Heists', items: ['movies/1']);
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      await openMenu(tester, 'Heat');
      expect(text('media.mark_watched'), findsOneWidget);
      expect(text('media.collections_choose'), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      await tap(tester, button('media.collections'));
      await tap(tester, cardNamed('Heists'));
      expect(cardNamed('Heat'), findsOneWidget);
      expect(button('player.more'), findsNothing);
    });
  });

  testWidgets('a member is offered nothing about the details', (tester) async {
    await openHome(tester);
    await tap(tester, cardNamed('Films'));
    await tester.longPress(cardNamed('Heat'));
    await tester.pumpAndSettle();
    expect(text('media.mark_watched'), findsOneWidget);
    expect(text('media.find_details'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tap(tester, cardNamed('Heat'));
    expect(button('player.more'), findsNothing);
  });

  testWidgets(
    'a show names its seasons and its untitled episodes by their numbers, and plays the next one',
    (tester) async {
      await openHome(tester);
      await tap(tester, cardNamed('Series'));
      await tap(tester, cardNamed('Lost'));

      expect(find.byType(MediaShowScreen), findsOneWidget);
      expect(find.text('1. Pilot'), findsOneWidget);
      expect(find.text('Episode 2'), findsOneWidget);
      expect(find.text('Season 1'), findsWidgets);
      await tap(tester, find.byType(DropdownMenu<MediaItem>));
      expect(find.text('Specials'), findsWidgets);
      await tap(tester, find.text('Season 1').last);

      await tap(tester, text('media.play_episode', {'episode': 'S1·E2'}));
      expect(engine().calls.first, 'open /api/v1/video/files/5/file at 0');
    },
  );

  testWidgets("the next episode passes over the one in the file just played", (
    tester,
  ) async {
    await openHome(tester);
    await tap(tester, cardNamed('Lost'));
    expect(engine().calls.first, 'open /api/v1/video/files/5/file at 0');

    engine()
      ..load(episodeLength)
      ..finish();
    await tester.pump();

    expect(find.text('S1·E4'), findsOneWidget);
    expect(find.text('S1·E3'), findsNothing);
    await tester.tap(text('player.play_now'));
    await tester.pumpAndSettle();
    expect(engine().calls, contains('open /api/v1/video/files/6/file at 0'));
  });

  testWidgets('the player offers the versions and no quality; another version goes on at the same place, and '
      'Info tells of it', (tester) async {
    await openHome(tester);
    await tap(tester, cardNamed('Heat'));
    engine()
      ..load(filmLength)
      ..at(const Duration(seconds: 80));
    await tester.pump();
    await showControls(tester);

    await tap(tester, button('player.more'));
    expect(text('player.quality'), findsNothing);
    await tap(
      tester,
      find.widgetWithText(SubmenuButton, english.text('player.version')),
    );
    final versions = tester
        .widgetList<RadioMenuButton<String>>(
          find.byWidgetPredicate((one) => one is RadioMenuButton<String>),
        )
        .toList();
    expect(
      [for (final one in versions) (one.child! as Text).data],
      [startsWith('4K · H.264 · '), startsWith('1080p · H.264 · ')],
    );
    expect([for (final one in versions) one.groupValue], ['2', '2']);

    await tap(tester, find.textContaining('1080p · H.264'));

    expect(engine().calls, contains('open /api/v1/video/files/1/file at 80'));
    engine().load(filmLength);
    await tester.pump();
    await showControls(tester);
    await tap(tester, button('player.more'));
    await tap(tester, text('player.info'));
    expect(find.text('1080p · H.264'), findsOneWidget);
  });

  testWidgets('with one file there is no version to choose', (tester) async {
    await openHome(tester);
    await tap(tester, cardNamed('Lost'));
    engine().load(episodeLength);
    await tester.pump();
    await showControls(tester);

    await tap(tester, button('player.more'));

    expect(text('player.info'), findsOneWidget);
    expect(text('player.version'), findsNothing);
  });

  testWidgets(
    'the book server keeps the place as it plays and as it closes, in the file played',
    (tester) async {
      await openHome(tester);
      await tap(tester, cardNamed('Heat'));
      engine().load(filmLength);
      await tester.pump();
      expect(video.progress, isEmpty);

      engine().at(const Duration(seconds: 80));
      await tester.pump(const Duration(seconds: 10));
      expect(video.progress, ['movies/1 {"position_ms":80000,"file_id":2}']);

      engine().at(const Duration(seconds: 90));
      await closePlayer(tester);
      expect(video.progress.last, 'movies/1 {"position_ms":90000,"file_id":2}');
      expect(find.byType(VideoPlayerScreen), findsNothing);
    },
  );

  testWidgets(
    "a movie's trailer plays without touching the place in the movie",
    (tester) async {
      video.addTrailers('movies/1', ['Heat-trailer']);
      await openHome(tester);
      await tap(tester, cardNamed('Films'));
      await tap(tester, cardNamed('Heat'));
      final resume = text('media.resume_from', {'time': '1:10'});
      expect(resume, findsOneWidget);

      await tap(tester, text('media.trailer'));
      expect(engine().calls.first, 'open /api/v1/video/files/21/file at 0');
      engine().load(filmLength);
      await tester.pump();
      await showControls(tester);
      final inPlayer = find.byType(PlayerControls);
      for (final shown in ['Heat', 'Heat-trailer']) {
        expect(
          find.descendant(of: inPlayer, matching: find.text(shown)),
          findsOneWidget,
        );
      }
      engine().at(const Duration(seconds: 80));
      await tester.pump(const Duration(seconds: 10));
      engine().finish();
      await tester.pump();
      await closePlayer(tester);

      expect(video.progress, isEmpty);
      expect(find.byType(MediaItemScreen), findsOneWidget);
      expect(resume, findsOneWidget);
    },
  );

  testWidgets("a show's trailers are chosen from a menu by name", (
    tester,
  ) async {
    video.addTrailers('shows/1', ['Season 1', 'Teaser']);
    await openHome(tester);
    await tap(tester, cardNamed('Series'));
    await tap(tester, cardNamed('Lost'));
    expect(
      text('media.play_episode', {'episode': 'S1·E2'}),
      findsOneWidget,
      reason: 'beside Play',
    );

    await tap(tester, text('media.trailer'));
    expect(engines, isEmpty);
    await tap(tester, find.text('Teaser'));

    expect(engine().calls.first, 'open /api/v1/video/files/22/file at 0');
    engine()
      ..load(episodeLength)
      ..finish();
    await tester.pump();
    expect(text('player.play_now'), findsNothing, reason: 'no next episode');
  });

  testWidgets('a show with a trailer and nothing to play offers it alone', (
    tester,
  ) async {
    video.addTrailers('shows/1', ['Teaser']);
    video.nothingNext = true;
    video.answers['/api/v1/video/shows/1/seasons'] = <Object?>[];
    await openHome(tester);
    await tap(tester, cardNamed('Series'));
    await tap(tester, cardNamed('Lost'));

    expect(text('media.trailer'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('without a trailer no page offers one', (tester) async {
    await openHome(tester);
    await tap(tester, cardNamed('Films'));
    await tap(tester, cardNamed('Heat'));

    expect(text('media.play_from_start'), findsOneWidget);
    expect(text('media.trailer'), findsNothing);
  });

  testWidgets('a long press marks a movie watched', (tester) async {
    await openHome(tester);
    await tap(tester, cardNamed('Films'));

    await tester.longPress(cardNamed('Ronin'));
    await tester.pumpAndSettle();
    await tap(tester, text('media.mark_watched'));

    expect(video.progress, ['movies/2 {"watched":true}']);
    expect(asked('/api/v1/video/libraries/1/movies'), 2);
  });

  testWidgets('Watch together starts a room on the book server itself', (
    tester,
  ) async {
    await openHome(tester);
    await tap(tester, cardNamed('Films'));
    await tap(tester, cardNamed('Heat'));
    expect(find.byType(MediaItemScreen), findsOneWidget);

    await tap(tester, text('media.watch_together'));

    final started = server.requests.lastWhere(
      (request) => request.url.path == '/api/v1/watch_rooms',
    );
    expect(jsonDecode(started.body), {
      'server_id': 'bookserver',
      'server_name': testOrigin.authority,
      'item': {
        'id': 'movies/1',
        'kind': 'movie',
        'title': 'Heat',
        'show_title': null,
      },
      'position_ms': 70000,
    });
    expect(engine().calls.first, 'open /api/v1/video/files/2/file at 70');
    await tap(tester, text('player.room_done'));
    await closePlayer(tester);
  });

  Future<void> join(WidgetTester tester) async {
    await tap(tester, text('media.watch_together_join'));
    await tester.enterText(
      find.widgetWithText(TextField, english.text('media.room_code')),
      'ABCD2345',
    );
    await tester.pump();
    await tap(tester, text('media.room_join'));
  }

  testWidgets(
    'a room on the book server is joined without any media server added',
    (tester) async {
      rooms = RoomServer(
        serverId: 'bookserver',
        item: {
          'id': 'movies/1',
          'kind': 'movie',
          'title': 'Heat',
          'show_title': null,
        },
      )..move(position: const Duration(seconds: 30));
      await openHome(tester);

      await join(tester);

      expect(engine().calls.first, 'open /api/v1/video/files/2/file at 30');
      await closePlayer(tester);
    },
  );

  testWidgets(
    'a room on a movie the user may not see, or on no item at all, says so and is left',
    (tester) async {
      for (final id in ['movies/99', '../users/3']) {
        rooms = RoomServer(
          serverId: 'bookserver',
          item: {
            'id': id,
            'kind': 'movie',
            'title': 'Secret',
            'show_title': null,
          },
        );
        await tester.pumpWidget(const SizedBox());
        await openHome(tester);

        await join(tester);

        expect(engines, isEmpty, reason: id);
        expect(find.byType(SnackBar), findsOneWidget, reason: id);
        expect(
          rooms.requests.last,
          'DELETE /api/v1/watch_rooms/room-1/my_membership',
          reason: id,
        );
        expect(asked('/api/v1/users/3'), 0);
      }
    },
  );
}
