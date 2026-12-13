import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/ui/player/video_engine.dart';

/// Tells the media server how one session plays: started once it plays, where it is every [every]
/// while it plays and at each pause, and stopped once it ends — which also ends the server's
/// conversion, without waiting. A report that fails is dropped, as the next one says where the
/// player is anyway; a server that ends the session itself ends it in the app ([onEnded]).
class PlaybackReports {
  PlaybackReports({
    required this.mediaServers,
    required this.recordId,
    required this.playback,
    required this.onEnded,
    this.every = const Duration(seconds: 10),
  });

  final MediaServersController mediaServers;
  final String recordId;
  final Playback playback;
  final void Function(MediaServerRefusedPlayback reason) onEnded;
  final Duration every;

  var _started = false;
  var _playing = false;
  var _stopped = false;
  var _position = Duration.zero;
  Timer? _timer;

  /// Reports sent one after another, so the server gets them in order.
  Future<void> _sent = Future.value();

  /// Takes the engine's [status] in, the item at [position].
  void update(EngineStatus status, Duration position) {
    if (_stopped) {
      return;
    }
    _position = position;
    if (status.completed) {
      stop(position);
      return;
    }
    if (!_started) {
      if (status.playing && status.length != null) {
        _started = true;
        _playing = true;
        _send(PlaybackEvent.started, position);
        _timer = Timer.periodic(every, (_) => _tick());
      }
      return;
    }
    if (status.playing != _playing) {
      _playing = status.playing;
      _send(_playing ? PlaybackEvent.progress : PlaybackEvent.paused, position);
    }
  }

  void _tick() {
    if (_playing) {
      _send(PlaybackEvent.progress, _position);
    }
  }

  /// Ends the session at [position]; only the first call counts.
  void stop(Duration position) {
    if (_stopped) {
      return;
    }
    _stopped = true;
    _timer?.cancel();
    if (_started) {
      _send(PlaybackEvent.stopped, position);
    }
    if (playback.transcoding) {
      _sent = _sent.then(
        (_) => _dropped(
          mediaServers.ask(
            recordId,
            (server) => server.stopTranscode(playback),
          ),
        ),
      );
    }
  }

  void _send(PlaybackEvent event, Duration position) {
    _sent = _sent.then(
      (_) => _dropped(
        mediaServers.ask(
          recordId,
          (server) => server.report(playback, event, position),
        ),
      ),
    );
  }

  Future<void> _dropped(Future<void> report) async {
    try {
      await report;
    } on MediaServerRefusedPlayback catch (reason) {
      if (!_stopped) {
        _stopped = true;
        _timer?.cancel();
        onEnded(reason);
      }
    } on Exception {
      // The next report says where the player is anyway.
    }
  }
}
