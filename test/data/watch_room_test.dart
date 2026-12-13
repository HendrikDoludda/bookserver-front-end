import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/watch_room.dart';
import 'package:bookserver/data/watch_room_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/room_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');

  late DateTime now;
  late StreamingFakeServer server;
  late List<StreamController<List<int>>> streams;
  late List<String> requests;
  late int Function(String path) eventsStatus;
  late Map<String, Object?> Function(DateTime sent) roomAnswer;
  late Map<String, Object?> commandAnswer;
  var signedOut = false;

  http.StreamedResponse answer(Object? json, [int status = 200]) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(json))),
        status,
        headers: {'content-type': 'application/json'},
      );

  setUp(() {
    now = DateTime.utc(2027, 1, 1, 20);
    streams = [];
    requests = [];
    signedOut = false;
    eventsStatus = (_) => 200;
    roomAnswer = (_) => roomJson();
    commandAnswer = roomJson();
    server = StreamingFakeServer((request) async {
      final path = request.url.path;
      requests.add('${request.method} $path');
      if (path.endsWith('/events')) {
        final status = eventsStatus(path);
        if (status != 200) {
          return answer({'error': 'not_found'}, status);
        }
        final body = StreamController<List<int>>();
        streams.add(body);
        return http.StreamedResponse(
          body.stream,
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }
      return switch (request.method) {
        'GET' => answer(roomAnswer(now)),
        'POST' => answer(commandAnswer),
        _ => http.StreamedResponse(const Stream.empty(), 204),
      };
    });
  });

  Future<T> authorized<T>(
    Future<T> Function(ApiClient api, String sessionToken) call,
  ) {
    if (signedOut) {
      throw const SessionEndedException();
    }
    return call(ApiClient(server.client, origin), 'session-1');
  }

  RoomConnection connect({Map<String, Object?>? room}) {
    final connection = RoomConnection(
      authorized: authorized,
      room: WatchRoom.fromJson(
        room ?? roomJson(serverTime: now.millisecondsSinceEpoch),
      ),
      clock: () => now,
      reconnectAfter: Duration.zero,
      clockEvery: const Duration(hours: 1),
    );
    addTearDown(connection.dispose);
    return connection;
  }

  Future<void> until(bool Function() condition, [String what = '']) async {
    for (var turn = 0; turn < 500; turn++) {
      if (condition()) {
        return;
      }
      await Future<void>.delayed(Duration.zero);
    }
    fail('never happened: $what');
  }

  /// Lets every task that can go on, go on.
  Future<void> settle() async {
    for (var turn = 0; turn < 50; turn++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void send(StreamController<List<int>> stream, String event, Object? data) =>
      stream.add(utf8.encode('event: $event\ndata: ${jsonEncode(data)}\n\n'));

  int eventsAsked() => requests.where((r) => r.endsWith('/events')).length;

  test('follows the room: newer states and the members from its stream, until it ends', () async {
    final connection = connect();
    var told = 0;
    connection.addListener(() => told++);
    connection.open();
    await until(() => streams.isNotEmpty);

    send(streams[0], 'state', stateJson(playing: true, revision: 3));
    await until(() => connection.state.revision == 3);
    expect(connection.state.playing, isTrue);

    send(streams[0], 'state', stateJson(revision: 2));
    send(streams[0], 'members', [
      {'user_id': 1, 'username': 'alice', 'ready': true, 'connected': true},
      {'user_id': 2, 'username': 'bob', 'ready': false, 'connected': true},
    ]);
    await until(() => connection.members.length == 2);
    expect(
      connection.state.revision,
      3,
      reason: 'an older state is passed over',
    );

    final toldBefore = told;
    send(streams[0], 'ended', <String, Object?>{});
    await until(() => connection.ended);
    expect(told, greaterThan(toldBefore));
    await settle();
    expect(eventsAsked(), 1, reason: 'an ended room is not opened again');
    expect(streams[0].hasListener, isFalse, reason: 'its stream is closed');
  });

  test('opens the stream again after it ends or breaks, and ends once the room is gone', () async {
    final connection = connect();
    connection.open();
    await until(() => streams.length == 1);

    await streams[0].close();
    await until(() => streams.length == 2);

    streams[1].addError(const ConnectionException('lost'));
    await until(() => streams.length == 3);

    eventsStatus = (_) => 404;
    unawaited(streams[2].close());
    await until(() => connection.ended);
    expect(eventsAsked(), 4);
  });

  test('a session that is over ends the room for this device', () async {
    final connection = connect();
    connection.open();
    await until(() => streams.length == 1);

    signedOut = true;
    unawaited(streams[0].close());
    await until(() => connection.ended);
  });

  test(
    "takes the server's clock from the shortest of three round trips",
    () async {
      // The server's clock runs 5 s ahead, and each answer leaves it the moment the request comes:
      // the longer the trip, the further off its midpoint guess.
      final trips = [
        const Duration(milliseconds: 300),
        const Duration(milliseconds: 100),
        const Duration(milliseconds: 200),
      ];
      var ping = 0;
      roomAnswer = (sent) {
        now = sent.add(trips[ping++]);
        return roomJson(serverTime: sent.millisecondsSinceEpoch + 5000);
      };
      final connection = connect();
      expect(connection.serverTime, now.millisecondsSinceEpoch);
      connection.open();
      await until(() => ping == 3);
      await settle();

      expect(
        connection.serverTime - now.millisecondsSinceEpoch,
        5000 - 50,
        reason: 'off by half the shortest trip',
      );
      expect(
        requests.where((r) => r == 'GET /api/v1/watch_rooms/room-1').length,
        3,
      );
    },
  );

  test(
    'the room is where its state was, on by the time since on the server',
    () async {
      final connection = connect(
        room: roomJson(
          serverTime: now.millisecondsSinceEpoch,
          state: stateJson(
            playing: true,
            position: 60000,
            at: now.millisecondsSinceEpoch - 2000,
          ),
        ),
      );
      expect(connection.position, const Duration(seconds: 62));
      now = now.add(const Duration(seconds: 3));
      expect(connection.position, const Duration(seconds: 65));
    },
  );

  test(
    'a command takes the answered state; a room that is gone ends',
    () async {
      final connection = connect();
      commandAnswer = roomJson(state: stateJson(revision: 4, position: 90000));

      await connection.send(const RoomSeek(Duration(seconds: 90)));

      expect(requests, ['POST /api/v1/watch_rooms/room-1/commands']);
      expect(connection.state.revision, 4);
      expect(connection.state.position, const Duration(seconds: 90));

      server = StreamingFakeServer(
        (_) async => answer({'error': 'not_found'}, 404),
      );
      await connection.send(const RoomPause(Duration.zero));
      expect(connection.ended, isTrue);
    },
  );

  test('leaving tells the server and stops listening; closing only stops listening', () async {
    final leaving = connect();
    leaving.open();
    await until(() => streams.length == 1);
    await leaving.leave();
    expect(
      requests,
      contains('DELETE /api/v1/watch_rooms/room-1/my_membership'),
    );
    await until(() => !streams[0].hasListener, 'left');

    requests.clear();
    final closing = connect();
    closing.open();
    await until(() => streams.length == 2, 'second');
    closing.close();
    await until(() => !streams[1].hasListener, 'closed');
    await settle();
    expect(requests.where((r) => r.startsWith('DELETE')), isEmpty);
    expect(
      eventsAsked(),
      1,
      reason: 'a closed connection opens no stream again',
    );
  });
}
