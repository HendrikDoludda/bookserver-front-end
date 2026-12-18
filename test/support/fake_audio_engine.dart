import 'dart:async';

import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:flutter/foundation.dart';

/// An engine that plays nothing: it keeps what it was asked, and a test moves it on with [report].
class FakeAudioEngine implements AudioEngine {
  /// Every call, as `open <paths> at <track>/<ms>`, `play`, `pause`, `seek <track>/<ms>`, `stop`,
  /// `rate <rate>`, `volume <volume>` or `dispose`.
  final calls = <String>[];

  /// What the last list opened fetches its tracks with; null for files on the device.
  PlayerFetch? fetch;

  /// Whether a seek reports its place at once, as it does unless a test holds it back to report
  /// places from before it.
  var reportSeeks = true;

  var volume = 1.0;

  /// Holds back the end of each open while given, its list already loaded.
  Future<void>? holdOpen;

  final _status = ValueNotifier(const TrackStatus());
  var disposed = false;

  @override
  ValueListenable<TrackStatus> get status => _status;

  /// Reports [track] and [position] in it, with what else is given; the rest as it was, but a new
  /// track's length, which is unknown until given.
  void report({
    int? track,
    Duration? position,
    Duration? length,
    bool? playing,
    bool? buffering,
    bool? completed,
    bool? failed,
  }) {
    final now = _status.value;
    final sameTrack = track == null || track == now.track;
    _status.value = TrackStatus(
      track: track ?? now.track,
      position: position ?? now.position,
      length: length ?? (sameTrack ? now.length : null),
      playing: playing ?? now.playing,
      buffering: buffering ?? now.buffering,
      completed: completed ?? now.completed,
      failed: failed ?? now.failed,
    );
  }

  @override
  Future<void> open(
    List<String> paths,
    PlayerFetch? fetch, {
    int track = 0,
    Duration start = Duration.zero,
  }) async {
    calls.add('open ${paths.join(',')} at $track/${start.inMilliseconds}');
    this.fetch = fetch;
    _status.value = TrackStatus(track: track, position: start);
    await holdOpen;
  }

  @override
  Future<void> play() async {
    calls.add('play');
    report(playing: true);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    report(playing: false);
  }

  @override
  Future<void> seek(int track, Duration position) async {
    calls.add('seek $track/${position.inMilliseconds}');
    if (reportSeeks) {
      report(track: track, position: position, completed: false);
    }
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    _status.value = const TrackStatus();
  }

  @override
  Future<void> setRate(double rate) async => calls.add('rate $rate');

  @override
  Future<void> setVolume(double volume) async {
    calls.add('volume $volume');
    this.volume = volume;
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    disposed = true;
  }
}

/// The device's audio focus, as a test hands it out: [taken] counts each time it was taken, and
/// [lose] has another app take it.
class FakeAudioFocus implements AudioFocus {
  var taken = 0;
  final _lost = StreamController<void>.broadcast();

  @override
  Future<void> take() async => taken++;

  @override
  Stream<void> get lost => _lost.stream;

  void lose() => _lost.add(null);
}
