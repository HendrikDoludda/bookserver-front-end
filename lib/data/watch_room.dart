import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/watch_room_api.dart';
import 'package:flutter/foundation.dart';

/// Runs a call with a live session token, as [SessionController.authorized] does.
typedef AuthorizedCall = Future<T> Function<T>(
  Future<T> Function(ApiClient api, String sessionToken) call,
);

/// A member's link to a watch room: the room as its event stream tells it, the server's clock, and
/// the commands the member sends. The stream opens again when it ends or breaks — with a fresh
/// session token once the old one runs out — until the room ends, the member leaves, or [close].
class RoomConnection extends ChangeNotifier {
  RoomConnection({
    required this._authorized,
    required WatchRoom room,
    DateTime Function() clock = DateTime.now,
    this.reconnectAfter = const Duration(seconds: 1),
    this.clockEvery = const Duration(minutes: 1),
  }) : _clock = clock,
       id = room.id,
       code = room.code,
       serverId = room.serverId,
       serverName = room.serverName,
       _state = room.state,
       _members = room.members,
       _offset = room.serverTime - clock().millisecondsSinceEpoch;

  final AuthorizedCall _authorized;
  final DateTime Function() _clock;

  /// How long after its stream ended or broke the room's stream opens again.
  final Duration reconnectAfter;

  /// How often the server's clock is measured again: two clocks drift apart.
  final Duration clockEvery;

  final String id;
  final String code;
  final String serverId;
  final String serverName;

  RoomState get state => _state;
  RoomState _state;

  List<RoomMember> get members => _members;
  List<RoomMember> _members;

  /// Whether the room is over: it ended, the member left it from elsewhere, or their session did.
  bool get ended => _ended;
  var _ended = false;
  var _closed = false;

  /// The server's clock less this device's, in milliseconds.
  int _offset;

  StreamSubscription<RoomEvent>? _events;
  Completer<void>? _streamEnded;
  Timer? _wait;
  Completer<void>? _waited;
  Timer? _clockTimer;

  /// The server's clock now, in milliseconds since 1970.
  int get serverTime => _clock().millisecondsSinceEpoch + _offset;

  /// Where the room is now.
  Duration get position => _state.positionAt(serverTime);

  /// Opens the room's event stream and measures the server's clock.
  void open() {
    unawaited(_listen());
    unawaited(_measureClock());
    _clockTimer = Timer.periodic(clockEvery, (_) => _measureClock());
  }

  /// Tells the room [command], and takes the room's state from the answer. A room that is gone
  /// ends.
  Future<void> send(RoomCommand command) async {
    if (_closed || _ended) {
      return;
    }
    try {
      final room = await _authorized(
        (api, token) => WatchRoomApi(api).send(token, id, command),
      );
      _take(room.state);
    } on ApiException catch (error) {
      if (error.status == 404) {
        _end();
        return;
      }
      rethrow;
    }
  }

  /// Leaves the room and closes, unless it is over or closed already; a failure to tell the
  /// server leaves the room to end without this member once their stream is gone.
  Future<void> leave() async {
    final wasOpen = !_closed && !_ended;
    close();
    if (!wasOpen) {
      return;
    }
    try {
      await _authorized((api, token) => WatchRoomApi(api).leave(token, id));
    } on Exception {
      // The server ends the room a minute after its last stream closes.
    }
  }

  /// Stops listening to the room, without leaving it.
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _clockTimer?.cancel();
    _wait?.cancel();
    _complete(_waited);
    unawaited(_events?.cancel());
    _complete(_streamEnded);
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }

  Future<void> _listen() async {
    var first = true;
    while (!_closed && !_ended) {
      if (!first && !await _pause(reconnectAfter)) {
        return;
      }
      first = false;
      try {
        final events = await _authorized(
          (api, token) => WatchRoomApi(api).events(token, id),
        );
        if (_closed) {
          // Listened to only to cancel it, which closes its connection.
          await events.listen(null).cancel();
          return;
        }
        final ended = _streamEnded = Completer<void>();
        _events = events.listen(
          _apply,
          onError: (Object _) => _complete(ended),
          onDone: () => _complete(ended),
          cancelOnError: true,
        );
        await ended.future;
        _events = null;
      } on ApiException catch (error) {
        if (error.status == 404) {
          _end();
          return;
        }
      } on SessionEndedException {
        _end();
        return;
      } on Exception {
        // Out of reach for now: tried again after the pause.
      }
    }
  }

  /// Waits [duration] unless the connection closes first; whether it is still open.
  Future<bool> _pause(Duration duration) async {
    final waited = _waited = Completer<void>();
    _wait = Timer(duration, () => _complete(waited));
    await waited.future;
    return !_closed;
  }

  /// Takes the server's clock from the shortest of three round trips: the answer left the server
  /// about halfway through it.
  Future<void> _measureClock() async {
    int? shortest;
    int? offset;
    for (var ping = 0; ping < 3 && !_closed && !_ended; ping++) {
      final sent = _clock().millisecondsSinceEpoch;
      final WatchRoom room;
      try {
        room = await _authorized(
          (api, token) => WatchRoomApi(api).room(token, id),
        );
      } on ApiException catch (error) {
        if (error.status == 404) {
          _end();
        }
        break;
      } on Exception {
        break;
      }
      final roundTrip = _clock().millisecondsSinceEpoch - sent;
      if (shortest == null || roundTrip < shortest) {
        shortest = roundTrip;
        offset = room.serverTime - (sent + roundTrip ~/ 2);
      }
      _take(room.state);
    }
    if (offset != null && !_closed) {
      _offset = offset;
      notifyListeners();
    }
  }

  void _apply(RoomEvent event) {
    switch (event) {
      case RoomChanged(:final state):
        _take(state);
      case RoomMembersChanged(:final members):
        _members = members;
        notifyListeners();
      case RoomEnded():
        _end();
    }
  }

  /// Takes [state] unless the room has already moved past it: answers and events can cross.
  void _take(RoomState state) {
    if (_closed || state.revision <= _state.revision) {
      return;
    }
    _state = state;
    notifyListeners();
  }

  void _end() {
    if (_ended) {
      return;
    }
    _ended = true;
    final wasClosed = _closed;
    close();
    if (!wasClosed) {
      notifyListeners();
    }
  }

  static void _complete(Completer<void>? completer) {
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}
