import 'dart:convert';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_library_screen.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:bookserver/ui/player/controls.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/fake_video_engine.dart';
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
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    video = VideoServer();
    rooms = RoomServer();
    engines = [];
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
  }) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = AccountServer();
    server = FakeServer(
      (request) async =>
          rooms.answer(request) ??
          account.answer(request) ??
          video.answer(request) ??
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
        '/api/v1/video/movies/1/poster',
      ),
    );

    await tap(tester, sidebarRow('Series'));

    expect(cardNamed('Lost'), findsOneWidget);
    expect(tester.widget<ListTile>(sidebarRow('Series')).selected, isTrue);
    await tap(tester, sidebarRow('Series'));
    expect(find.byType(MediaLibraryScreen), findsOneWidget);
    expect(asked('/api/v1/video/libraries/2/shows'), 1);
  });

  testWidgets('a library offers no order by rating and no genre, and lists by the date added while the '
      'device keeps the rating for another server', (tester) async {
    final preferences = PreferencesController(store: MemoryPreferencesStore());
    await preferences.setMediaOrder(MediaOrder.rating);
    await preferences.setMediaDescending(true);
    await openHome(tester, preferences: preferences);
    await tap(tester, cardNamed('Films'));

    final listed = server.requests.lastWhere(
      (request) => request.url.path == '/api/v1/video/libraries/1/movies',
    );
    expect(listed.url.queryParameters, {'sort': 'added', 'direction': 'desc'});

    await tap(tester, find.byIcon(Icons.tune).first);
    expect(text('browse.sort_added'), findsOneWidget);
    expect(text('media.sort_rating'), findsNothing);
    expect(text('media.genre'), findsNothing);

    await tap(tester, text('media.show_unwatched'));
    expect(server.requests.last.url.queryParameters['watched'], 'false');
    expect(
      preferences.preferences.mediaOrder,
      MediaOrder.rating,
      reason: 'a filter leaves the order kept for the other server',
    );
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
