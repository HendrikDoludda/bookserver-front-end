import 'dart:async';

import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Stands in for media_kit's engine, which tests can't load: keeps what the player asks of it in
/// [calls], and plays as the test says through [load], [at], [finish] and [fail]. Its view is a
/// black box under the controls; full screen pushes a route that builds them again, as
/// media_kit's does.
class FakeVideoEngine implements VideoEngine {
  /// Every call, as `open <path> at <seconds>`, `play`, `pause`, `seek <seconds>`,
  /// `audio <number>`, `subtitle <number or off>`, `subtitle file <path>` or `dispose`.
  final calls = <String>[];

  final _status = ValueNotifier(const EngineStatus());

  /// What the last stream opened fetches its parts with.
  PlayerFetch? fetch;

  var disposed = false;

  @override
  ValueListenable<EngineStatus> get status => _status;

  EngineStatus _with({
    Duration? position,
    Duration? length,
    bool? playing,
    bool? buffering,
    bool? completed,
    bool? failed,
  }) {
    final now = _status.value;
    return EngineStatus(
      position: position ?? now.position,
      length: length ?? now.length,
      playing: playing ?? now.playing,
      buffering: buffering ?? now.buffering,
      completed: completed ?? now.completed,
      failed: failed ?? now.failed,
    );
  }

  /// The stream opened loaded, [length] long, and plays.
  void load(Duration length) =>
      _status.value = _with(length: length, playing: true);

  /// The stream got to [position].
  void at(Duration position) => _status.value = _with(position: position);

  /// The stream played to its end, or broke off [before] it.
  void finish({Duration before = Duration.zero}) => _status.value = _with(
    position: (_status.value.length ?? Duration.zero) - before,
    playing: false,
    completed: true,
  );

  /// The stream didn't load.
  void fail() => _status.value = _with(playing: false, failed: true);

  @override
  Future<void> open(
    String path,
    PlayerFetch fetch, {
    Duration start = Duration.zero,
  }) async {
    calls.add('open $path at ${start.inSeconds}');
    this.fetch = fetch;
    _status.value = EngineStatus(position: start);
  }

  @override
  Future<void> play() async {
    calls.add('play');
    _status.value = _with(playing: true, completed: false);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    _status.value = _with(playing: false);
  }

  @override
  Future<void> seek(Duration position) async {
    calls.add('seek ${position.inSeconds}');
    _status.value = _with(position: position);
  }

  @override
  Future<void> audio(int number) async => calls.add('audio $number');

  @override
  Future<void> subtitle(int? number) async =>
      calls.add('subtitle ${number ?? 'off'}');

  @override
  Future<void> subtitleFile(
    String path, {
    required String title,
    String? language,
  }) async => calls.add('subtitle file $path');

  @override
  Widget view(PlayerControlsBuilder controls) => _FakeVideo(controls: controls);

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    disposed = true;
  }
}

class _FakeVideo extends StatelessWidget {
  const _FakeVideo({required this.controls, this.fullscreen = false});

  final PlayerControlsBuilder controls;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: _Fullscreen(
      on: fullscreen,
      child: SizedBox.expand(child: controls(const _FakeView())),
    ),
  );
}

class _Fullscreen extends InheritedWidget {
  const _Fullscreen({required this.on, required super.child});

  final bool on;

  @override
  bool updateShouldNotify(_Fullscreen oldWidget) => on != oldWidget.on;
}

class _FakeView implements VideoView {
  const _FakeView();

  @override
  bool isFullscreen(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Fullscreen>()?.on ?? false;

  @override
  Future<void> toggleFullscreen(BuildContext context) async {
    if (isFullscreen(context)) {
      await Navigator.of(context).maybePop();
      return;
    }
    final video = context.findAncestorWidgetOfExactType<_FakeVideo>()!;
    unawaited(
      Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) => Material(
            child: _FakeVideo(controls: video.controls, fullscreen: true),
          ),
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
        ),
      ),
    );
  }
}
