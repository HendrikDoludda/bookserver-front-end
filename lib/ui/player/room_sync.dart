import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/watch_room.dart';
import 'package:bookserver/data/watch_room_api.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:flutter/foundation.dart';

/// Keeps a player at its watch room's place. While the room waits, the player holds at the room's
/// place and says ready once it is there and buffered; while it plays, the player plays, jumping
/// to the room's place when more than [tolerance] off; while it is paused, the player pauses
/// there. A new item in the room plays in place. The user's own play, pause, seeks and next episode
/// go to the room as commands, and the speed stays normal.
class RoomSync implements PlayerSteering {
  RoomSync({
    required this.room,
    required this.player,
    required this.onEnded,
    this._clock = DateTime.now,
    this.tolerance = const Duration(milliseconds: 1500),
    this.holdAfterJump = const Duration(seconds: 5),
    this.checkEvery = const Duration(seconds: 1),
  });

  final RoomConnection room;
  final PlayerController player;

  /// Called once the room is over; the player plays on alone.
  final VoidCallback onEnded;
  final DateTime Function() _clock;

  /// How far off the room's place the player may drift before it jumps there.
  final Duration tolerance;

  /// How long after a jump the player is left to settle before it is judged again: a seek takes a
  /// moment to show in its position.
  final Duration holdAfterJump;

  /// How often a playing player is compared with the room, besides at each change.
  final Duration checkEvery;

  Timer? _timer;
  DateTime? _jumpedAt;

  /// The wait the player said ready for.
  int? _readyFor;

  /// The item the player is switching to, while its details load.
  String? _switchingTo;

  /// The user's commands under way: until the room answers one, its older state would undo it.
  var _pending = 0;
  var _stopped = false;

  void start() {
    player.steering = this;
    room.addListener(_onRoom);
    player.addListener(_follow);
    player.engine.status.addListener(_follow);
    _timer = Timer.periodic(checkEvery, (_) => _follow());
    if (player.rate != 1) {
      unawaited(player.setRate(1));
    }
    _onRoom();
  }

  /// Stops following the room; the player plays on alone.
  void stop() {
    if (_stopped) {
      return;
    }
    _stopped = true;
    _timer?.cancel();
    room.removeListener(_onRoom);
    player.removeListener(_follow);
    player.engine.status.removeListener(_follow);
    if (identical(player.steering, this)) {
      player.steering = null;
    }
  }

  @override
  void play(Duration at) => unawaited(_command(RoomPlay(at)));

  @override
  void pause(Duration at) => unawaited(_command(RoomPause(at)));

  @override
  void seek(Duration at) {
    _jumpedAt = _clock();
    unawaited(_command(RoomSeek(at)));
  }

  @override
  void switchTo(MediaItem item, Duration at) =>
      unawaited(_command(RoomSwitch(RoomItem.of(item), at)));

  Future<void> _command(RoomCommand command) async {
    _pending++;
    try {
      await room.send(command);
    } on Exception {
      // The room's stream brings its state either way.
    } finally {
      _pending--;
    }
    _follow();
  }

  void _onRoom() {
    if (_stopped) {
      return;
    }
    if (room.ended) {
      stop();
      onEnded();
      return;
    }
    final item = room.state.item;
    if (item.id != player.item.id) {
      unawaited(_switch(item));
      return;
    }
    _follow();
  }

  Future<void> _switch(RoomItem item) async {
    if (_switchingTo == item.id) {
      return;
    }
    _switchingTo = item.id;
    try {
      final details = await player.mediaServers.ask(
        player.recordId,
        (server) => server.details(item.asMediaItem),
      );
      if (!_stopped && room.state.item.id == item.id) {
        await player.switchTo(details, at: room.position);
      }
    } on Exception {
      // Left on the item it plays; the room's next change tries again.
    } finally {
      if (_switchingTo == item.id) {
        _switchingTo = null;
      }
    }
    _follow();
  }

  void _follow() {
    if (_stopped ||
        _pending > 0 ||
        _switchingTo != null ||
        !player.streamOpen ||
        player.problem != null) {
      return;
    }
    final state = room.state;
    if (state.item.id != player.item.id) {
      return;
    }
    final status = player.engine.status.value;
    final target = room.position;
    final off = (player.position - target).abs() > tolerance;
    if (off && _mayJump()) {
      _jumpedAt = _clock();
      unawaited(player.jumpTo(target));
      if (status.playing && !(state.playing && !state.waiting)) {
        unawaited(player.engine.pause());
      }
      return;
    }
    if (state.waiting) {
      if (status.playing) {
        unawaited(player.engine.pause());
      }
      if (!off && !status.buffering && _readyFor != state.revision) {
        _readyFor = state.revision;
        unawaited(_ready(state.revision));
      }
    } else if (state.playing) {
      if (!status.playing && !status.completed) {
        unawaited(player.engine.play());
      }
    } else if (status.playing) {
      unawaited(player.engine.pause());
    }
  }

  bool _mayJump() {
    final jumpedAt = _jumpedAt;
    return jumpedAt == null || _clock().difference(jumpedAt) >= holdAfterJump;
  }

  Future<void> _ready(int revision) async {
    try {
      await room.send(RoomReady(revision));
    } on Exception {
      // The wait gives up on this member after its 10 s.
    }
  }
}
