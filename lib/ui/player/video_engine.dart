import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// What the engine is doing: where it is in the stream, how long the stream runs, and whether it
/// plays, waits for data, reached the end or gave up.
@immutable
class EngineStatus {
  const EngineStatus({
    this.position = Duration.zero,
    this.length,
    this.playing = false,
    this.buffering = false,
    this.completed = false,
    this.failed = false,
  });

  final Duration position;

  /// How long the stream runs, once known.
  final Duration? length;
  final bool playing;
  final bool buffering;
  final bool completed;

  /// The stream didn't load, or broke off for good.
  final bool failed;

  @override
  bool operator ==(Object other) =>
      other is EngineStatus &&
      other.position == position &&
      other.length == length &&
      other.playing == playing &&
      other.buffering == buffering &&
      other.completed == completed &&
      other.failed == failed;

  @override
  int get hashCode =>
      Object.hash(position, length, playing, buffering, completed, failed);
}

/// How the picture gets to the display.
enum DisplayOutput {
  /// An HDR video, as HDR.
  hdr,

  /// An HDR video, its colours converted to SDR.
  converted,

  /// An SDR video.
  sdr,
}

/// What the engine decodes of the stream playing — the picture's size, the codec and the hardware
/// that decodes it — and how it shows it.
@immutable
class DecodeInfo {
  const DecodeInfo({
    this.width,
    this.height,
    this.codec,
    this.hardware,
    this.display,
  });

  final int? width;
  final int? height;

  /// The video codec as libmpv names it, such as hevc.
  final String? codec;

  /// The hardware decoder, such as videotoolbox; null when it decodes in software.
  final String? hardware;

  /// How the picture gets to the display; null when the engine can't say.
  final DisplayOutput? display;
}

/// How many frames of the stream came too late to show, and how many it has a second.
@immutable
class FrameCount {
  const FrameCount({required this.dropped, this.perSecond});

  /// Those dropped since the stream was opened.
  final int dropped;

  /// Null while the engine can't say.
  final double? perSecond;
}

/// The video under the controls, in place or filling the screen.
abstract interface class VideoView {
  /// Whether the controls at [context] are those over the full screen.
  bool isFullscreen(BuildContext context);

  /// Fills the screen with the video, or leaves full screen, from the controls at [context].
  Future<void> toggleFullscreen(BuildContext context);
}

/// Builds the controls over the video: once in place, and again over the full screen.
typedef PlayerControlsBuilder = Widget Function(VideoView view);

/// What plays a session's stream: media_kit's libmpv in the app (`MediaKitEngine`), a fake in
/// tests.
abstract interface class VideoEngine {
  /// What it is doing now, and each change.
  ValueListenable<EngineStatus> get status;

  /// Plays [path] — a path on the media server, which [fetch] answers — from [start] into the
  /// stream, in place of what played before.
  Future<void> open(
    String path,
    PlayerFetch fetch, {
    Duration start = Duration.zero,
  });

  Future<void> play();

  Future<void> pause();

  Future<void> seek(Duration position);

  /// Plays the [number]th audio track of the stream, counting from 1.
  Future<void> audio(int number);

  /// Shows the [number]th subtitle of the stream, counting from 1; null shows none.
  Future<void> subtitle(int? number);

  /// Shows the subtitle file at [path] on the media server, which the last [open]'s fetch
  /// answers.
  Future<void> subtitleFile(
    String path, {
    required String title,
    String? language,
  });

  /// Sets the sound's level, from 0, silent, to 1, as loud as the stream is.
  Future<void> setVolume(double volume);

  /// Plays at [rate] times the normal speed.
  Future<void> setRate(double rate);

  /// Plays the sound [delay] after the picture, or before it when negative; it holds for the
  /// streams opened after.
  Future<void> setAudioDelay(Duration delay);

  /// Shows the subtitles [delay] after their time, or before it when negative; it holds for the
  /// streams opened after.
  Future<void> setSubtitleDelay(Duration delay);

  /// What it decodes of the stream playing; null before a picture comes.
  Future<DecodeInfo?> info();

  /// The frames of the stream playing; null when it can't say.
  Future<FrameCount?> frames();

  /// The video, with the controls [controls] builds over it.
  Widget view(PlayerControlsBuilder controls);

  /// A second engine on [path], which [fetch] answers, for the pictures the seek bar shows.
  FramePreview preview(String path, PlayerFetch fetch);

  Future<void> dispose();
}

/// A silent engine on the stream playing that shows one picture: the one at a place on the seek
/// bar. It reads only what that picture needs, and goes to the keyframe before a place.
abstract interface class FramePreview {
  /// Shows the picture at [position] of the stream, or at the keyframe before it.
  Future<void> show(Duration position);

  /// The picture it shows.
  Widget view();

  Future<void> dispose();
}
