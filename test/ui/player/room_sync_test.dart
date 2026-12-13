import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/watch_room.dart';
import 'package:bookserver/data/watch_room_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/player/room_sync.dart';
import 'package:flutter_test/flutter_test.dart';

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

  const length = Duration(hours: 2);
  const arrival = MediaItem(
    id: 'arrival',
    kind: MediaItemKind.movie,
    title: 'Arrival',
    length: length,
  );
  const contact = MediaItem(
    id: 'contact',
    kind: MediaItemKind.movie,
    title: 'Contact',
    length: length,
  );
  const season = MediaItem(
    id: 'season-1',
    kind: MediaItemKind.season,
    title: 'Season 1',
    showId: 'columbo',
  );
  MediaItem episode(String id, int number) => MediaItem(
    id: id,
    kind: MediaItemKind.episode,
    title: 'Episode $number',
    showId: 'columbo',
    showTitle: 'Columbo',
    season: 1,
    number: number,
    length: length,
  );
  final first = episode('e1', 1);
  final second = episode('e2', 2);

  late DateTime now;
  late RoomServer rooms;
  late FakeMediaServers adapters;
  late FakeVideoEngine engine;
  late PlayerController player;
  late RoomConnection room;
  late RoomSync sync;
  late int ended;

  setUp(() {
    now = DateTime.utc(2027, 1, 1, 20);
    adapters = FakeMediaServers();
    adapters.contentOf('a')
      ..seasons['columbo'] = [season]
      ..episodes['season-1'] = [first, second];
    ended = 0;
  });

  /// Plays [item] in a room [at] its place, playing if [playing] and paused otherwise, its stream
  /// loaded and playing by itself, as media_kit's does. Its player plays at [rate] before it
  /// joins.
  Future<void> join(
    WidgetTester tester, {
    MediaItem item = arrival,
    bool playing = false,
    Duration at = const Duration(minutes: 12),
    double rate = 1,
  }) async {
    rooms = RoomServer(clock: () => now, item: RoomItem.of(item).toJson())
      ..move(playing: playing, position: at);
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
          records: [mediaRecord('a')],
        ),
      ),
      mediaAdapters: adapters,
    );
    await tester.pumpAndSettle();

    final roomServer = FakeServer(
      (request) async => rooms.answer(request) ?? notFound(),
      streamed: rooms.streamed,
    );
    Future<T> authorized<T>(
      Future<T> Function(ApiClient api, String sessionToken) call,
    ) => call(ApiClient(roomServer.client, testOrigin), 'session-1');

    room = RoomConnection(
      authorized: authorized,
      room: WatchRoom.fromJson(rooms.room),
      clock: () => now,
      clockEvery: const Duration(hours: 1),
    )..open();
    engine = FakeVideoEngine();
    player = PlayerController(
      mediaServers: mediaServersOf(tester),
      recordId: 'a',
      details: MediaDetails(item: item),
      engine: engine,
    );
    if (rate != 1) {
      await player.setRate(rate);
    }
    sync = RoomSync(
      room: room,
      player: player,
      onEnded: () => ended++,
      clock: () => now,
    );
    await player.start(room.position);
    sync.start();
    await tester.pump();
    engine.load(length);
    await tester.pump();
  }

  /// Ends the player and the room, as closing the player does.
  Future<void> close(WidgetTester tester) async {
    sync.stop();
    room.dispose();
    player.dispose();
    await tester.pump();
  }

  /// Each command the room got, as `<action> <its place in milliseconds or its revision>`.
  List<String> commands() => [
    for (final command in rooms.commands)
      '${command['action']} ${command['position_ms'] ?? command['revision']}',
  ];

  bool playing() => engine.status.value.playing;

  testWidgets('in a paused room the player holds at the room\'s place, though its stream starts '
      'playing by itself, and sends the room nothing', (tester) async {
    await join(tester);

    expect(engine.calls, contains('open /play/arrival/session-1 at 720'));
    expect(engine.calls.last, 'pause');
    expect(playing(), isFalse);
    expect(commands(), isEmpty);
    await close(tester);
  });

  testWidgets('Play goes to the room, which waits: the player holds at its place, says ready once, '
      'and plays when the room does', (tester) async {
    await join(tester);
    rooms.othersLoading = true;

    await player.playOrPause();
    await tester.pump();

    expect(commands(), ['play 720000', 'ready 3']);
    expect(playing(), isFalse, reason: 'it holds while the others load');

    await tester.pump(const Duration(seconds: 3));
    expect(commands(), [
      'play 720000',
      'ready 3',
    ], reason: 'ready is said once for each wait');

    rooms.endWait();
    await tester.pump();
    expect(playing(), isTrue);
    expect(engine.calls.last, 'play');
    await close(tester);
  });

  testWidgets('a player more than 1.5 s off the playing room jumps to its place, then is left '
      '5 s to settle before it is judged again', (tester) async {
    await join(tester, playing: true);
    expect(playing(), isTrue);
    engine.calls.clear();

    engine.at(const Duration(seconds: 721));
    await tester.pump();
    expect(engine.calls, isEmpty, reason: 'a second off is close enough');

    engine.at(const Duration(seconds: 700));
    await tester.pump();
    expect(engine.calls, ['seek 720']);

    engine.at(const Duration(seconds: 700));
    await tester.pump(const Duration(seconds: 1));
    expect(engine.calls, ['seek 720'], reason: 'a jump is given time to show');

    now = now.add(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(engine.calls, ['seek 720', 'seek 725']);
    expect(commands(), isEmpty, reason: 'following the room tells it nothing');
    await close(tester);
  });

  testWidgets('the user\'s pause and jump go to the room; another member\'s play, jump and pause '
      'move the player', (tester) async {
    await join(tester, playing: true);

    await player.playOrPause();
    await tester.pump();
    await player.seek(const Duration(minutes: 40));
    await tester.pump();

    expect(commands(), ['pause 720000', 'seek 2400000']);
    expect(playing(), isFalse);
    expect(player.position, const Duration(minutes: 40));

    now = now.add(const Duration(seconds: 5));
    engine.calls.clear();
    rooms.move(
      playing: true,
      waiting: false,
      position: const Duration(minutes: 50),
    );
    await tester.pump();
    expect(engine.calls, ['seek 3000', 'play']);

    now = now.add(const Duration(seconds: 5));
    engine
      ..at(const Duration(seconds: 3005))
      ..calls.clear();
    rooms.move(playing: false, position: const Duration(seconds: 3006));
    await tester.pump();
    expect(engine.calls, ['pause'], reason: 'a second off is close enough');
    expect(commands(), ['pause 720000', 'seek 2400000']);
    await close(tester);
  });

  testWidgets('a new item in the room plays in the player\'s place from the room\'s, held until '
      'the room plays', (tester) async {
    await join(tester, playing: true);
    rooms.othersLoading = true;
    engine.calls.clear();

    rooms.move(
      item: RoomItem.of(contact).toJson(),
      playing: true,
      waiting: true,
      position: const Duration(minutes: 5),
    );
    await tester.pump();

    expect(adapters.calls, contains('a details contact'));
    expect(player.item.id, 'contact');
    expect(engine.calls.first, 'open /play/contact/session-2 at 300');
    engine.load(length);
    await tester.pump();
    expect(playing(), isFalse);
    expect(commands(), ['ready 3']);

    rooms.endWait();
    await tester.pump();
    expect(playing(), isTrue);
    await close(tester);
  });

  testWidgets('Next episode makes the next episode the room\'s item', (
    tester,
  ) async {
    await join(tester, item: first, playing: true);
    expect(player.nextEpisode?.id, 'e2');

    await player.playNext();
    await tester.pump();

    expect(player.item.id, 'e2');
    expect(commands(), ['item 0', 'ready 3']);
    expect(rooms.state['item'], RoomItem.of(second).toJson());
    expect(playing(), isTrue, reason: 'the room plays once everyone is ready');
    await close(tester);
  });

  testWidgets('the speed goes back to normal as the player joins', (
    tester,
  ) async {
    await join(tester, rate: 1.5);

    expect(engine.calls, contains('rate 1.0'));
    expect(player.rate, 1);
    await close(tester);
  });

  testWidgets(
    'once the room ends the player plays on alone, telling it nothing',
    (tester) async {
      await join(tester, playing: true);

      rooms.end();
      await tester.pump();

      expect(ended, 1);
      expect(player.steering, isNull);
      await player.playOrPause();
      expect(engine.calls.last, 'pause');
      expect(commands(), isEmpty);
      await close(tester);
    },
  );
}
