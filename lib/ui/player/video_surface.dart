import 'dart:async';

import 'package:bookserver/ui/player/video_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as kit;
import 'package:media_kit_hdr/media_kit_hdr.dart';
import 'package:media_kit_video/media_kit_video.dart' as kit_video;

/// Shows a player's picture under the controls.
typedef VideoPicture = Widget Function(PlayerControlsBuilder controls);

/// Where a player's picture is drawn: on macOS and iOS in a surface of its own, which HDR reaches
/// the display through; elsewhere, and where that surface doesn't start, in media_kit's texture.
class VideoSurface {
  VideoSurface(
    this._player, {
    @visibleForTesting this._eligibility = hdrSurfaceEligibility,
    @visibleForTesting this._makeHdr = HdrVideoController.new,
    @visibleForTesting this._makeTexture = _mediaKitTexture,
  }) {
    ready = _start();
  }

  /// Whether the device plays through the HDR builds of libmpv.
  static bool get hdrBuilds =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.iOS);

  final kit.Player _player;
  final Future<HdrEligibility> Function() _eligibility;
  final HdrVideoController Function(kit.Player player) _makeHdr;
  final VideoPicture Function(kit.Player player) _makeTexture;

  /// Completes once a stream may open. The HDR surface needs [view] on screen for it.
  late final Future<void> ready;

  /// The HDR surface; null while the texture shows the picture, and until it is chosen.
  HdrVideoController? get hdr => _hdr;
  HdrVideoController? _hdr;

  final _picture = ValueNotifier<VideoPicture?>(null);
  final _fullscreen = ValueNotifier(false);
  var _started = false;
  var _closed = false;

  /// How often [failedToStart] asks again, two seconds each, for an output that is only slow.
  static const _startChecks = 5;

  /// How long the system may take to describe the display, which it does at once.
  static const _displayAnswers = Duration(seconds: 1);

  Future<void> _start() async {
    if (!hdrBuilds) {
      _picture.value = _makeTexture(_player);
      return;
    }
    final eligible = (await _eligibility()).eligible;
    if (_closed) {
      return;
    }
    if (!eligible) {
      _picture.value = _makeTexture(_player);
      return;
    }
    final hdr = _hdr = _makeHdr(_player);
    _picture.value = _hdrPicture;
    if (await hdr.attach() != HdrAttachResult.attached) {
      await useTexture();
    }
  }

  /// Whether the HDR surface shows nothing of the stream loaded, which then needs [useTexture].
  Future<bool> failedToStart() async {
    for (var check = 0; check < _startChecks; check++) {
      final hdr = _hdr;
      if (hdr == null || _started || _closed) {
        return false;
      }
      switch (await hdr.awaitVideoOutput()) {
        case HdrOutputStart.started:
          _started = true;
        case HdrOutputStart.failed || HdrOutputStart.lost:
          return true;
        case HdrOutputStart.timedOut:
          break;
      }
    }
    return false;
  }

  /// Whether the display the HDR surface is on gets brighter than SDR's white; null when the
  /// system doesn't say. On one that doesn't, macOS takes the HDR picture all the same and fits
  /// it to SDR itself.
  Future<bool?> displayShowsHdr() async {
    try {
      final display = await _hdr?.display.first.timeout(_displayAnswers);
      return display == null ? null : display.potentialHeadroom > 1;
    } on Exception {
      return null;
    }
  }

  /// Lets the HDR surface go and shows the picture in the texture. A stream open meanwhile loses
  /// its video, so it has to be opened again.
  Future<void> useTexture() async {
    final hdr = _hdr;
    if (hdr == null || _closed) {
      return;
    }
    _hdr = null;
    await _leaveFullscreen();
    await hdr.detach();
    if (!_closed) {
      _picture.value = _makeTexture(_player);
    }
  }

  /// The picture, with the controls [controls] builds over it.
  Widget view(PlayerControlsBuilder controls) => ValueListenableBuilder(
    valueListenable: _picture,
    builder: (context, picture, _) =>
        picture?.call(controls) ?? controls(const _HdrView()),
  );

  Widget _hdrPicture(PlayerControlsBuilder controls) => ValueListenableBuilder(
    valueListenable: _fullscreen,
    builder: (context, on, video) => _Fullscreen(
      on: on,
      toggle: _toggleFullscreen,
      child: Stack(
        fit: StackFit.expand,
        children: [video!, controls(const _HdrView())],
      ),
    ),
    child: HdrVideo(controller: _hdr!),
  );

  Future<void> _toggleFullscreen() async {
    if (_fullscreen.value) {
      await _leaveFullscreen();
    } else {
      _fullscreen.value = true;
      await kit_video.defaultEnterNativeFullscreen();
    }
  }

  Future<void> _leaveFullscreen() async {
    if (_fullscreen.value) {
      _fullscreen.value = false;
      await kit_video.defaultExitNativeFullscreen();
    }
  }

  /// Takes the picture away, which the player has to outlive.
  Future<void> close() async {
    _closed = true;
    await _leaveFullscreen();
    await _hdr?.detach();
  }
}

VideoPicture _mediaKitTexture(kit.Player player) {
  final controller = kit_video.VideoController(
    player,
    configuration: kit_video.VideoControllerConfiguration(
      // iOS can't show the 10-bit pictures its hardware decodes HDR into in a texture.
      hwdec: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
          ? 'no'
          : null,
    ),
  );
  return (controls) => kit_video.Video(
    controller: controller,
    controls: (_) => controls(const _TextureView()),
  );
}

/// Media_kit's texture, which fills the screen from a route of its own.
class _TextureView implements VideoView {
  const _TextureView();

  @override
  bool isFullscreen(BuildContext context) => kit_video.isFullscreen(context);

  @override
  Future<void> toggleFullscreen(BuildContext context) =>
      kit_video.toggleFullscreen(context);
}

/// The HDR surface, which stays where it is, as moving it restarts it: the player fills the
/// window already, so full screen is the window's alone.
class _HdrView implements VideoView {
  const _HdrView();

  @override
  bool isFullscreen(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Fullscreen>()?.on ?? false;

  @override
  Future<void> toggleFullscreen(BuildContext context) async =>
      context.getInheritedWidgetOfExactType<_Fullscreen>()?.toggle();
}

class _Fullscreen extends InheritedWidget {
  const _Fullscreen({
    required this.on,
    required this.toggle,
    required super.child,
  });

  final bool on;
  final Future<void> Function() toggle;

  @override
  bool updateShouldNotify(_Fullscreen oldWidget) => on != oldWidget.on;
}
