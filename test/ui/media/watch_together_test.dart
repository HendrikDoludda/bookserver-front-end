import 'dart:convert';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/player/controls.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/fake_video_engine.dart';
import '../../support/memory_media_server_store.dart';
import '../../support/room_server.dart';
import '../../support/screens.dart';

void main() {
  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  const movies = MediaLibrary(
    id: 'movies',
    name: 'Movies',
    kind: MediaLibraryKind.movies,
  );
  const length = Duration(hours: 1, minutes: 56);
  // Watched to 1:23:45.
  const arrival = MediaItem(
    id: 'arrival',
    kind: MediaItemKind.movie,
    title: 'Arrival',
    year: 2016,
    length: length,
    position: Duration(seconds: 5025),
  );

  late RoomServer rooms;
  late FakeServer server;
  late FakeMediaServers adapters;
  late List<FakeVideoEngine> engines;
  setUp(() {
    rooms = RoomServer();
    adapters = FakeMediaServers();
    engines = [];
    VideoPlayerScreen.engineForTests = () {
      final engine = FakeVideoEngine();
      engines.add(engine);
      return engine;
    };
    adapters.contentOf('a')
      ..libraries = [movies]
      ..items['movies'] = [arrival]
      ..details['arrival'] = const MediaDetails(item: arrival);
  });
  tearDown(() => VideoPlayerScreen.engineForTests = null);

  FakeVideoEngine engine() => engines.last;

  Finder text(String key, [Map<String, Object> values = const {}]) =>
      find.text(english.text(key, values));

  Finder button(String key) => find.byTooltip(english.text(key));

  /// Starts signed in, on Home, with [records] as the account's media servers: by default the
  /// Jellyfin server "Living room". With [modules], the app asks for the book server's modules and
  /// is answered that.
  Future<void> openHome(
    WidgetTester tester, {
    List<MediaServerRecord>? records,
    http.Response Function()? modules,
  }) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = AccountServer();
    server = FakeServer(
      (request) async =>
          rooms.answer(request) ??
          account.answer(request) ??
          switch (request.url.path) {
            '/api/v1/server' => serverInfoAnswer(),
            '/api/v1/libraries' => jsonAnswer([]),
            '/api/v1/modules' when modules != null => modules(),
            _ => notFound(),
          },
      streamed: rooms.streamed,
    );
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      followAccount: true,
      followModules: modules != null,
      mediaStore: MemoryMediaServerStore(
        StoredMediaServers(
          server: testOrigin,
          userId: 1,
          confirmed: true,
          records: records ?? [mediaRecord('a', name: 'Living room')],
        ),
      ),
      mediaAdapters: adapters,
    );
    await tester.pumpAndSettle();
  }

  /// Opens Arrival's page from Home.
  Future<void> openArrival(
    WidgetTester tester, {
    http.Response Function()? modules,
  }) async {
    await openHome(tester, modules: modules);
    await tester.tap(cardNamed('Movies'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Arrival'));
    await tester.pumpAndSettle();
  }

  /// Starts a room on Arrival with Watch together, and closes the code's dialog with Done.
  Future<void> startRoom(WidgetTester tester) async {
    await openArrival(tester);
    await tester.tap(text('media.watch_together'));
    await tester.pumpAndSettle();
    await tester.tap(text('player.room_done'));
    await tester.pumpAndSettle();
  }

  /// Types [code] into Join watch together's dialog on Home, and joins.
  Future<void> joinWith(WidgetTester tester, String code) async {
    if (find.byType(AlertDialog).evaluate().isEmpty) {
      await tester.tap(text('media.watch_together_join'));
      await tester.pumpAndSettle();
    }
    await tester.enterText(
      find.widgetWithText(TextField, english.text('media.room_code')),
      code,
    );
    // Join is built enabled only in the frame after the code is typed.
    await tester.pump();
    await tester.tap(text('media.room_join'));
    await tester.pumpAndSettle();
  }

  bool controlsShown(WidgetTester tester) =>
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

  Future<void> showControls(WidgetTester tester) async {
    if (!controlsShown(tester)) {
      await tester.tap(find.byType(PlayerControls));
      await tester.pumpAndSettle();
    }
  }

  /// Closes the player with its Back.
  Future<void> close(WidgetTester tester) async {
    await showControls(tester);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
  }

  /// The room chip's panel, opened.
  Future<void> openRoomPanel(WidgetTester tester) async {
    await showControls(tester);
    await tester.tap(button('player.room'));
    await tester.pumpAndSettle();
  }

  /// Each command the room got, as `<action> <its place in milliseconds or its revision>`.
  List<String> commands() => [
    for (final command in rooms.commands)
      '${command['action']} ${command['position_ms'] ?? command['revision']}',
  ];

  const leaveRequest = 'DELETE /api/v1/watch_rooms/room-1/my_membership';

  Map<String, Object?> bodyOf(String path) => jsonDecode(
    server.requests.lastWhere((request) => request.url.path == path).body,
  ) as Map<String, Object?>;

  testWidgets(
    'Watch together starts a room on the item, paused where Resume would play it, and '
    'opens the player in it with the room\'s code to copy; closing the player leaves the room',
    (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await openArrival(tester);

      await tester.tap(text('media.watch_together'));
      await tester.pumpAndSettle();

      expect(bodyOf('/api/v1/watch_rooms'), {
        'server_id': 'server-a',
        'server_name': 'Living room',
        'item': {
          'id': 'arrival',
          'kind': 'movie',
          'title': 'Arrival',
          'show_title': null,
        },
        'position_ms': 5025000,
      });
      expect(find.byType(VideoPlayerScreen), findsOneWidget);
      expect(
        ModalRoute.of(tester.element(find.byType(VideoPlayerScreen))),
        isA<FullScreenRoute<Object?>>(),
      );
      expect(engine().calls.first, 'open /play/arrival/session-1 at 5025');
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text('ABCD-2345')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: text('player.room_code_note')),
        findsOneWidget,
      );

      await tester.tap(text('player.room_copy'));
      await tester.pumpAndSettle();
      expect(copied, 'ABCD-2345');
      expect(text('player.room_copied'), findsOneWidget);
      await tester.tap(text('player.room_done'));
      await tester.pumpAndSettle();

      engine().load(length);
      await tester.pump();
      expect(
        engine().status.value.playing,
        isFalse,
        reason: 'the room starts paused, so the player holds',
      );
      expect(rooms.openStreams, 1);

      await close(tester);
      expect(rooms.requests.last, leaveRequest);
      expect(rooms.openStreams, 0);
    },
  );

  testWidgets(
    'in a room Play waits for everyone, and the chip\'s panel tells who is ready, who '
    'loads and who is away; it plays once the room does, with no Speed to choose',
    (tester) async {
      await startRoom(tester);
      engine().load(length);
      await tester.pump();
      rooms
        ..othersLoading = true
        ..setMembers([
          {'user_id': 1, 'username': 'alice', 'ready': true, 'connected': true},
          {'user_id': 2, 'username': 'bob', 'ready': false, 'connected': true},
          {
            'user_id': 3,
            'username': 'carol',
            'ready': false,
            'connected': false,
          },
        ]);

      await tester.tap(button('player.play'));
      await tester.pumpAndSettle();
      expect(commands(), ['play 5025000', 'ready 2']);
      expect(engine().status.value.playing, isFalse);

      await openRoomPanel(tester);
      Finder member(String name, String status) => find.byWidgetPredicate(
        (widget) => switch (widget) {
          ListTile(
            title: Text(data: final title),
            subtitle: Text(data: final subtitle),
          ) =>
            title == name && subtitle == english.text(status),
          _ => false,
        },
      );
      expect(member('alice', 'player.room_member_ready'), findsOneWidget);
      expect(member('bob', 'player.room_member_loading'), findsOneWidget);
      expect(member('carol', 'player.room_member_away'), findsOneWidget);

      rooms.endWait();
      await tester.pump();
      expect(engine().status.value.playing, isTrue);
      await tester.pump();
      expect(member('alice', 'player.room_member_watching'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await showControls(tester);
      await tester.tap(button('player.more'));
      await tester.pumpAndSettle();
      expect(text('player.quality'), findsOneWidget);
      expect(text('player.speed'), findsNothing);
      await tester.tap(button('player.more'));
      await tester.pumpAndSettle();
      await close(tester);
    },
  );

  testWidgets(
    'Leave in the room\'s panel leaves the room, and the video plays on alone',
    (tester) async {
      await startRoom(tester);
      engine().load(length);
      await tester.pump();

      await openRoomPanel(tester);
      await tester.tap(text('player.room_leave'));
      await tester.pumpAndSettle();

      expect(rooms.requests.last, leaveRequest);
      expect(rooms.openStreams, 0);
      expect(button('player.room'), findsNothing);

      await showControls(tester);
      await tester.tap(button('player.play'));
      await tester.pump();
      expect(engine().status.value.playing, isTrue);
      expect(commands(), isEmpty);

      final asked = rooms.requests.length;
      await close(tester);
      expect(rooms.requests.length, asked, reason: 'it left already');
    },
  );

  testWidgets('when the room ends the player says so and plays on alone', (
    tester,
  ) async {
    await startRoom(tester);
    engine().load(length);
    await tester.pump();

    rooms.end();
    await tester.pump();
    await tester.pump();

    expect(text('player.room_ended'), findsOneWidget);
    expect(button('player.room'), findsNothing);
    expect(find.byType(VideoPlayerScreen), findsOneWidget);

    await tester.pumpAndSettle();
    await close(tester);
    expect(rooms.requests, isNot(contains(leaveRequest)));
  });

  testWidgets('Join watch together on Home joins the room by its code and plays its item from '
      'the room\'s place, in the room', (tester) async {
    rooms.move(position: const Duration(minutes: 10));
    await openHome(tester);

    await joinWith(tester, 'abcd-2345');

    expect(bodyOf('/api/v1/watch_room_memberships'), {'code': 'abcd-2345'});
    expect(adapters.calls, contains('a details arrival'));
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(
      ModalRoute.of(tester.element(find.byType(VideoPlayerScreen))),
      isA<FullScreenRoute<Object?>>(),
    );
    expect(engine().calls.first, 'open /play/arrival/session-1 at 600');
    expect(
      text('player.room_done'),
      findsNothing,
      reason: 'the code shows to the one who started the room',
    );
    expect(rooms.openStreams, 1);

    await showControls(tester);
    expect(button('player.room'), findsOneWidget);
    await close(tester);
    expect(rooms.requests.last, leaveRequest);
  });

  testWidgets('the Join dialog says when no open room has the code, the room is full, or too '
      'many codes were wrong, and stays open', (tester) async {
    await openHome(tester);

    rooms.joinRefusal = (404, 'not_found');
    await joinWith(tester, 'WRONG123');
    expect(text('media.room_code_unknown'), findsOneWidget);

    rooms.joinRefusal = (409, 'room_full');
    await joinWith(tester, 'ABCD2345');
    expect(text('errors.room_full'), findsOneWidget);

    rooms.joinRefusal = (429, 'too_many_room_codes');
    await joinWith(tester, 'ABCD2345');
    expect(text('errors.too_many_room_codes'), findsOneWidget);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(VideoPlayerScreen), findsNothing);
  });

  testWidgets('a room on a media server this device hasn\'t added says to add it, and leaves the '
      'room again', (tester) async {
    rooms = RoomServer(serverId: 'server-elsewhere');
    await openHome(tester);

    await joinWith(tester, 'ABCD2345');

    expect(
      text('media.room_server_missing', {'server': 'Living room'}),
      findsOneWidget,
    );
    expect(rooms.requests.last, leaveRequest);
    expect(find.byType(VideoPlayerScreen), findsNothing);
  });

  testWidgets('a room on a media server whose sign-in ran out says to sign in again, and leaves '
      'the room again', (tester) async {
    await openHome(
      tester,
      records: [mediaRecord('a', name: 'Living room', token: null)],
    );

    await joinWith(tester, 'ABCD2345');

    expect(
      text('media.room_server_signed_out', {'server': 'Living room'}),
      findsOneWidget,
    );
    expect(rooms.requests.last, leaveRequest);
    expect(find.byType(VideoPlayerScreen), findsNothing);
  });

  testWidgets(
    'Home offers Join watch together only with a media server added',
    (tester) async {
      await openHome(tester, records: []);

      expect(text('media.watch_together_join'), findsNothing);
    },
  );

  http.Response Function() modulesWith({bool? video}) =>
      () => jsonAnswer([
        {'name': 'books', 'enabled': true},
        if (video != null) {'name': 'video', 'enabled': video},
      ]);

  for (final (which, modules) in [
    ('switched off', modulesWith(video: false)),
    ('not in the server', modulesWith()),
  ]) {
    testWidgets(
      'while the video module is $which, neither Home nor a movie offers watch together',
      (tester) async {
        await openArrival(tester, modules: modules);

        expect(text('media.watch_together'), findsNothing);
        expect(
          text('media.play_from_start'),
          findsOneWidget,
          reason: 'the movie still plays',
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(text('media.watch_together_join'), findsNothing);
      },
    );
  }

  for (final (which, modules) in [
    ('on', modulesWith(video: true)),
    (
      'unknown, the server failing to say',
      () => jsonAnswer({'error': 'internal_error'}, 500),
    ),
  ]) {
    testWidgets(
      'while the video module is $which, Home and a movie offer watch together',
      (tester) async {
        await openHome(tester, modules: modules);
        expect(text('media.watch_together_join'), findsOneWidget);

        await tester.tap(cardNamed('Movies'));
        await tester.pumpAndSettle();
        await tester.tap(cardNamed('Arrival'));
        await tester.pumpAndSettle();
        expect(text('media.watch_together'), findsOneWidget);
      },
    );
  }
}
