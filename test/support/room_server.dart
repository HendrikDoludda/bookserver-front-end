import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';

/// A room as the server answers one: alice's, paused at 0:12 in A Movie.
Map<String, Object?> roomJson({
  String id = 'room-1',
  String code = 'ABCD2345',
  String serverId = 'server-a',
  String serverName = 'Living room',
  Map<String, Object?>? state,
  List<Object?>? members,
  int serverTime = 1800000000000,
}) => {
  'id': id,
  'code': code,
  'server_id': serverId,
  'server_name': serverName,
  'state': state ?? stateJson(),
  'members':
      members ??
      [
        {'user_id': 1, 'username': 'alice', 'ready': false, 'connected': false},
      ],
  'server_time_ms': serverTime,
};

Map<String, Object?> stateJson({
  bool playing = false,
  bool waiting = false,
  int position = 12000,
  int at = 1800000000000,
  int revision = 1,
  Map<String, Object?>? item,
}) => {
  'item':
      item ??
      {'id': 'm1', 'kind': 'movie', 'title': 'A Movie', 'show_title': null},
  'playing': playing,
  'waiting': waiting,
  'position_ms': position,
  'at_ms': at,
  'revision': revision,
};

/// Stands in for the book server's watch rooms, holding the one room `room-1`, its code
/// `ABCD2345`, on the media server [serverId]. It starts, joins, reads and leaves the room, takes
/// commands as the server does — a play, a new item or a seek while playing waits, until the
/// member says ready for it unless [othersLoading] — and sends each change down every event
/// stream open. Its clock is [clock].
class RoomServer {
  RoomServer({
    this.clock = DateTime.now,
    this.serverId = 'server-a',
    Map<String, Object?>? item,
  }) : _item =
           item ??
           {
             'id': 'arrival',
             'kind': 'movie',
             'title': 'Arrival',
             'show_title': null,
           };

  final DateTime Function() clock;
  final String serverId;
  Map<String, Object?> _item;

  /// Every room request, as `<method> <path>`.
  final requests = <String>[];

  /// Every command's JSON, in the order sent.
  final commands = <Map<String, Object?>>[];

  /// The event streams opened, each open until the app cancels it or the room ends.
  final streams = <StreamController<List<int>>>[];

  /// While true, the others in the room aren't ready: a wait holds until [endWait].
  var othersLoading = false;

  /// What joining answers instead of the room, as a status and the server's error, while set.
  (int, String)? joinRefusal;

  var _playing = false;
  var _waiting = false;
  var _position = 0;
  var _at = 0;
  var _revision = 1;
  var _ended = false;
  var _members = <Object?>[
    {'user_id': 1, 'username': 'alice', 'ready': false, 'connected': true},
  ];

  int get _now => clock().millisecondsSinceEpoch;

  /// The room's state as the server sends it.
  Map<String, Object?> get state => stateJson(
    playing: _playing,
    waiting: _waiting,
    position: _position,
    at: _at,
    revision: _revision,
    item: _item,
  );

  Map<String, Object?> get room => roomJson(
    serverId: serverId,
    state: state,
    members: _members,
    serverTime: _now,
  );

  /// The event streams the app still listens to.
  int get openStreams => streams.where((stream) => stream.hasListener).length;

  /// Its answer to [request], or null for a request that isn't for a room.
  http.Response? answer(http.Request request) {
    final path = request.url.path;
    if (!path.startsWith('/api/v1/watch_room')) {
      return null;
    }
    requests.add('${request.method} $path');
    if (path == '/api/v1/watch_room_memberships') {
      if (joinRefusal case (final status, final error)) {
        return jsonAnswer({'error': error}, status);
      }
      return _ended ? _notFound : jsonAnswer(room);
    }
    if (_ended) {
      return _notFound;
    }
    return switch ((request.method, path)) {
      ('POST', '/api/v1/watch_rooms') => _start(request),
      ('GET', '/api/v1/watch_rooms/room-1') => jsonAnswer(room),
      ('POST', '/api/v1/watch_rooms/room-1/commands') => jsonAnswer(
        _command(jsonDecode(request.body) as Map<String, Object?>),
      ),
      ('DELETE', '/api/v1/watch_rooms/room-1/my_membership') => http.Response(
        '',
        204,
      ),
      _ => _notFound,
    };
  }

  /// The room's event stream for [request], or null for any other request.
  Future<http.StreamedResponse>? streamed(http.Request request) {
    final path = request.url.path;
    if (path != '/api/v1/watch_rooms/room-1/events') {
      return null;
    }
    requests.add('${request.method} $path');
    if (_ended) {
      return Future.value(
        http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'error': 'not_found'}))),
          404,
          headers: {'content-type': 'application/json'},
        ),
      );
    }
    final body = StreamController<List<int>>();
    streams.add(body);
    body
      ..add(_event('state', state))
      ..add(_event('members', _members));
    return Future.value(
      http.StreamedResponse(
        body.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      ),
    );
  }

  /// Another member's change: the room's state moves to what is given, as their command would.
  void move({
    bool? playing,
    bool? waiting,
    Duration? position,
    Map<String, Object?>? item,
  }) => _change(
    playing: playing,
    waiting: waiting,
    position: position?.inMilliseconds,
    item: item,
  );

  /// The others are ready: the wait ends, and the room plays.
  void endWait() => _change(waiting: false);

  /// The room's members change to [members].
  void setMembers(List<Object?> members) {
    _members = members;
    _send(_event('members', members));
  }

  /// The room ends, as when the server stops: each stream gets `ended` and closes.
  void end() {
    _ended = true;
    _send(_event('ended', <String, Object?>{}));
    for (final stream in streams) {
      unawaited(stream.close());
    }
  }

  http.Response _start(http.Request request) {
    final body = jsonDecode(request.body) as Map<String, Object?>;
    _item = body['item']! as Map<String, Object?>;
    _position = body['position_ms']! as int;
    _at = _now;
    return jsonAnswer(room, 201);
  }

  Map<String, Object?> _command(Map<String, Object?> command) {
    commands.add(command);
    final position = command['position_ms'] as int?;
    switch (command['action']) {
      case 'play':
        _change(playing: true, waiting: true, position: position);
      case 'pause':
        _change(playing: false, waiting: false, position: position);
      case 'seek':
        _change(waiting: _playing, position: position);
      case 'item':
        _change(
          item: command['item']! as Map<String, Object?>,
          playing: true,
          waiting: true,
          position: position,
        );
      case 'ready':
        if (_waiting && command['revision'] == _revision && !othersLoading) {
          _change(waiting: false);
        }
    }
    return room;
  }

  /// Moves the room on as the server does: from where it is now, to a new revision.
  void _change({
    bool? playing,
    bool? waiting,
    int? position,
    Map<String, Object?>? item,
  }) {
    final now = _now;
    if (_playing && !_waiting) {
      _position += now - _at;
    }
    _playing = playing ?? _playing;
    _waiting = waiting ?? _waiting;
    _position = position ?? _position;
    _item = item ?? _item;
    _at = now;
    _revision++;
    _send(_event('state', state));
  }

  void _send(List<int> event) {
    for (final stream in streams) {
      if (!stream.isClosed) {
        stream.add(event);
      }
    }
  }

  static List<int> _event(String name, Object? data) =>
      utf8.encode('event: $name\ndata: ${jsonEncode(data)}\n\n');

  static final _notFound = jsonAnswer({'error': 'not_found'}, 404);
}
