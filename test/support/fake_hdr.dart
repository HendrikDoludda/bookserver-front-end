import 'dart:async';

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as kit;
import 'package:media_kit_hdr/media_kit_hdr.dart';

/// Stands in for libmpv, which tests can't load: writes what it is asked to [calls], and says
/// through its streams what the test tells it to.
class FakePlatformPlayer extends kit.PlatformPlayer {
  FakePlatformPlayer(this.calls)
    : super(configuration: const kit.PlayerConfiguration());

  /// Every call, as `open at <seconds>` (`paused` after it, if so), `audio <id>`, `subtitle <id>`
  /// or `player disposed`.
  final List<String> calls;

  /// Where the last stream was opened from.
  String? url;

  /// The stream opened loaded, is [length] long and plays.
  void load(Duration length) {
    durationController.add(length);
    playingController.add(true);
  }

  void at(Duration position) => positionController.add(position);

  /// The stream got to its end, or has nothing left to play.
  void end() {
    playingController.add(false);
    completedController.add(true);
  }

  void showsVideo({required int width, required int height, String? gamma}) =>
      state = state.copyWith(
        videoParams: kit.VideoParams(w: width, h: height, gamma: gamma),
      );

  @override
  Future<int> get handle async => 1;

  @override
  Future<void> open(kit.Playable playable, {bool play = true}) async {
    final media = playable as kit.Media;
    url = media.uri;
    // As media_kit does: the same length is then said again once the stream loads.
    playingController.add(false);
    positionController.add(Duration.zero);
    durationController.add(Duration.zero);
    completedController.add(false);
    calls.add('open at ${media.start?.inSeconds ?? 0}${play ? '' : ' paused'}');
  }

  @override
  Future<void> pause() async => playingController.add(false);

  @override
  Future<void> setAudioTrack(kit.AudioTrack track) async =>
      calls.add('audio ${track.id}');

  @override
  Future<void> setSubtitleTrack(kit.SubtitleTrack track) async =>
      calls.add('subtitle ${track.id}');

  @override
  Future<void> dispose() {
    calls.add('player disposed');
    return super.dispose();
  }
}

/// Stands in for the plugin's surface: writes what it is asked to [calls], and answers as the
/// test says.
class FakeHdrController extends HdrVideoController {
  FakeHdrController(super.player, this.calls);

  /// Every call, as `attach`, `check`, `set <option> <value>` or `detach`.
  final List<String> calls;

  HdrAttachResult attaches = HdrAttachResult.attached;

  /// What each check of the output answers in turn; the last one goes on answering.
  List<HdrOutputStart> starts = [HdrOutputStart.started];

  /// Holds the answers to checks back until it completes.
  Completer<void>? checking;

  final properties = <String, String>{};

  /// How much brighter than SDR's white the display gets at most; null when the system says
  /// nothing about it.
  double? headroom = 1;

  @override
  Stream<HdrDisplayInfo> get display => switch (headroom) {
    final headroom? => Stream.value(
      HdrDisplayInfo(
        edrHeadroom: 1,
        potentialHeadroom: headroom,
        screenName: '',
      ),
    ),
    null => Stream.error(PlatformException(code: 'no display')),
  };

  /// Runs as the surface lets the player go.
  Future<void> Function()? onDetach;

  @override
  Future<HdrAttachResult> attach() async {
    calls.add('attach');
    return attaches;
  }

  @override
  Future<HdrOutputStart> awaitVideoOutput() async {
    calls.add('check');
    await checking?.future;
    return starts.length > 1 ? starts.removeAt(0) : starts.single;
  }

  @override
  Future<void> setOption(String name, String value) async =>
      calls.add('set $name $value');

  @override
  Future<String?> getProperty(String name) async => properties[name];

  @override
  Future<void> detach() async {
    calls.add('detach');
    await onDetach?.call();
  }
}
