import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/watch_room_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/room_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  WatchRoomApi apiFor(FakeServer server) =>
      WatchRoomApi(ApiClient(server.client, origin));

  const movie = RoomItem(id: 'm1', kind: MediaItemKind.movie, title: 'A Movie');

  test(
    'start posts the media server, the item and the place, and reads the room',
    () async {
      final server = FakeServer((_) async => jsonAnswer(roomJson(), 201));

      final room = await apiFor(server).start(
        'session-1',
        serverId: 'server-a',
        serverName: 'Living room',
        item: const RoomItem(
          id: 'e2',
          kind: MediaItemKind.episode,
          title: 'Second',
          showTitle: 'A Show',
        ),
        position: const Duration(seconds: 12),
      );

      final request = server.requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/watch_rooms');
      expect(request.headers['authorization'], 'Bearer session-1');
      expect(jsonDecode(request.body), {
        'server_id': 'server-a',
        'server_name': 'Living room',
        'item': {
          'id': 'e2',
          'kind': 'episode',
          'title': 'Second',
          'show_title': 'A Show',
        },
        'position_ms': 12000,
      });
      expect(room.id, 'room-1');
      expect(room.code, 'ABCD2345');
      expect(room.serverId, 'server-a');
      expect(room.serverName, 'Living room');
      expect(room.serverTime, 1800000000000);
      expect(
        room.state,
        const RoomState(
          item: movie,
          playing: false,
          waiting: false,
          position: Duration(seconds: 12),
          at: 1800000000000,
          revision: 1,
        ),
      );
      expect(room.members, const [
        RoomMember(
          userId: 1,
          username: 'alice',
          ready: false,
          connected: false,
        ),
      ]);
    },
  );

  test('join posts the code as typed; the room, its commands and leaving go to the room by id', () async {
    final server = FakeServer(
      (request) async => request.method == 'DELETE'
          ? http.Response('', 204)
          : jsonAnswer(roomJson()),
    );
    final api = apiFor(server);

    await api.join('session-1', 'abcd-2345');
    await api.room('session-1', 'room-1');
    await api.send('session-1', 'room-1', const RoomPlay(Duration(seconds: 5)));
    await api.leave('session-1', 'room-1');

    expect(
      [
        for (final request in server.requests)
          '${request.method} ${request.url.path} ${request.body}',
      ],
      [
        'POST /api/v1/watch_room_memberships {"code":"abcd-2345"}',
        'GET /api/v1/watch_rooms/room-1 ',
        'POST /api/v1/watch_rooms/room-1/commands '
            '{"action":"play","position_ms":5000}',
        'DELETE /api/v1/watch_rooms/room-1/my_membership ',
      ],
    );
    for (final request in server.requests) {
      expect(request.headers['authorization'], 'Bearer session-1');
    }
  });

  test('each command says its action', () {
    const at = Duration(minutes: 1, milliseconds: 500);
    expect(const RoomPlay(at).toJson(), {
      'action': 'play',
      'position_ms': 60500,
    });
    expect(const RoomPause(at).toJson(), {
      'action': 'pause',
      'position_ms': 60500,
    });
    expect(const RoomSeek(at).toJson(), {
      'action': 'seek',
      'position_ms': 60500,
    });
    expect(const RoomSwitch(movie, at).toJson(), {
      'action': 'item',
      'item': {
        'id': 'm1',
        'kind': 'movie',
        'title': 'A Movie',
        'show_title': null,
      },
      'position_ms': 60500,
    });
    expect(const RoomReady(7).toJson(), {'action': 'ready', 'revision': 7});
  });

  test(
    'a refusal passes on, and an answer that is no room is refused',
    () async {
      final refused = FakeServer(
        (_) async => jsonAnswer({'error': 'room_full'}, 409),
      );
      await expectLater(
        apiFor(refused).join('session-1', 'ABCD2345'),
        throwsA(
          isA<ApiException>()
              .having((error) => error.status, 'status', 409)
              .having((error) => error.key, 'key', 'room_full'),
        ),
      );

      for (final answer in <Object?>[
        <String, Object?>{},
        {...roomJson(), 'code': 3},
        roomJson(state: {...stateJson(), 'revision': '1'}),
        roomJson(
          state: stateJson(
            item: {'id': 's1', 'kind': 'show', 'title': 'A Show'},
          ),
        ),
        roomJson(
          members: [
            {'user_id': 1},
          ],
        ),
      ]) {
        final server = FakeServer((_) async => jsonAnswer(answer));
        await expectLater(
          apiFor(server).room('session-1', 'room-1'),
          throwsFormatException,
          reason: '$answer',
        );
      }
    },
  );

  test('a room is at its place, and while it plays unwaiting, on by the time since', () {
    RoomState state({required bool playing, required bool waiting}) =>
        RoomState(
          item: movie,
          playing: playing,
          waiting: waiting,
          position: const Duration(seconds: 10),
          at: 1000,
          revision: 1,
        );
    expect(
      state(playing: true, waiting: false).positionAt(3500),
      const Duration(milliseconds: 12500),
    );
    expect(
      state(playing: true, waiting: true).positionAt(3500),
      const Duration(seconds: 10),
    );
    expect(
      state(playing: false, waiting: false).positionAt(3500),
      const Duration(seconds: 10),
    );
  });

  test('a code reads as two groups of four', () {
    expect(roomCodeText('ABCD2345'), 'ABCD-2345');
    expect(roomCodeText('ABC'), 'ABC');
  });

  group('the event stream', () {
    late StreamController<List<int>> body;
    late StreamingFakeServer server;
    setUp(() {
      body = StreamController<List<int>>();
      server = StreamingFakeServer(
        (_) async => http.StreamedResponse(
          body.stream,
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
      );
    });

    Future<StreamIterator<RoomEvent>> open() async => StreamIterator(
      await WatchRoomApi(ApiClient(server.client, origin))
          .events('session-1', 'room-1'),
    );

    void send(String text) => body.add(utf8.encode(text));

    test('asks for the events unencoded, with the session', () async {
      final events = await open();
      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/watch_rooms/room-1/events');
      expect(request.headers['authorization'], 'Bearer session-1');
      expect(request.headers['accept'], 'text/event-stream');
      expect(request.headers['accept-encoding'], 'identity');
      unawaited(body.close());
      expect(await events.moveNext(), isFalse);
    });

    test('reads state, members and ended, passing over keep-alives and events it does not know, '
        'however the bytes are cut', () async {
      final events = await open();
      final state = jsonEncode(stateJson(playing: true, revision: 2));
      final members = jsonEncode([
        {'user_id': 1, 'username': 'alice', 'ready': true, 'connected': true},
      ]);
      send('event: state\ndata: ${state.substring(0, 20)}');
      send('${state.substring(20)}\n\n:\n\n');
      send('event: cheer\r\ndata: {}\r\n\r\n');
      send('event:members\ndata:$members\n\nevent: ended\ndata: {}\n\n');
      unawaited(body.close());

      expect(await events.moveNext(), isTrue);
      expect(
        (events.current as RoomChanged).state,
        RoomState.fromJson(stateJson(playing: true, revision: 2)),
      );
      expect(await events.moveNext(), isTrue);
      expect((events.current as RoomMembersChanged).members, const [
        RoomMember(userId: 1, username: 'alice', ready: true, connected: true),
      ]);
      expect(await events.moveNext(), isTrue);
      expect(events.current, isA<RoomEnded>());
      expect(await events.moveNext(), isFalse);
    });

    test(
      'an event that is not what it says ends the stream with an error',
      () async {
        final events = await open();
        send('event: state\ndata: {"playing": "yes"}\n\n');
        await expectLater(events.moveNext(), throwsFormatException);
        unawaited(body.close());
      },
    );

    test('a refusal throws before any event', () async {
      final refused = StreamingFakeServer(
        (_) async => http.StreamedResponse(
          Stream.value(utf8.encode('{"error":"not_found"}')),
          404,
          headers: {'content-type': 'application/json'},
        ),
      );
      await expectLater(
        WatchRoomApi(ApiClient(refused.client, origin))
            .events('session-1', 'room-1'),
        throwsA(
          isA<ApiException>().having((error) => error.status, 'status', 404),
        ),
      );
      unawaited(body.close());
    });
  });
}
