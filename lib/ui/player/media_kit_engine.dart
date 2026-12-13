import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as kit;
import 'package:media_kit_video/media_kit_video.dart' as kit_video;

/// The engine in the app: media_kit's libmpv, playing each stream through its own
/// [LoopbackProxy].
class MediaKitEngine implements VideoEngine {
  MediaKitEngine() {
    kit.MediaKit.ensureInitialized();
    _player = kit.Player(
      configuration: const kit.PlayerConfiguration(
        // libmpv reaches only the proxy, over plain http on the device; crypto and data are an
        // HLS stream's keys and inline parts.
        protocolWhitelist: ['tcp', 'http', 'crypto', 'data'],
      ),
    );
    _controller = kit_video.VideoController(_player);
    _ready = _configure();
    _subscriptions = [
      _player.stream.position.listen((position) {
        _position = position;
        _publish();
      }),
      _player.stream.duration.listen((length) {
        if (length > Duration.zero) {
          _length = length;
          _settle();
          _publish();
        }
      }),
      _player.stream.playing.listen((playing) {
        _playing = playing;
        if (playing) {
          unawaited(_requestAudioFocus());
        }
        _publish();
      }),
      _player.stream.buffering.listen((buffering) {
        _buffering = buffering;
        _publish();
      }),
      _player.stream.completed.listen((completed) {
        _completed = completed;
        _publish();
      }),
      _player.stream.error.listen((message) {
        // Once the stream plays, an error is a part of it, such as a subtitle file, failing.
        if (_length == null && _loadFailed.hasMatch(message)) {
          _failed = true;
          _settle();
          _publish();
        }
      }),
    ];
    if (!kIsWeb && Platform.isAndroid) {
      _audioFocus.setMethodCallHandler((call) async {
        if (call.method == 'lost') {
          _hasAudioFocus = false;
          await pause();
        }
      });
    }
  }

  // libmpv's own words when a stream doesn't open, or isn't a video it reads.
  static final _loadFailed = RegExp(
    'Failed to (open|recognize)|loading failed',
  );

  // Android plays libmpv's sound without asking for the audio focus, so other apps' sound would go
  // on beside it; MainActivity asks for it, and says when another app takes it.
  static const _audioFocus = MethodChannel('bookserver/audio_focus');

  late final kit.Player _player;
  late final kit_video.VideoController _controller;
  late final Future<void> _ready;
  late final List<StreamSubscription<Object?>> _subscriptions;
  final _status = ValueNotifier(const EngineStatus());
  LoopbackProxy? _proxy;
  var _loaded = Completer<void>();

  /// Counts the streams opened: a track asked for one is never set on the next.
  var _opened = 0;
  var _hasAudioFocus = false;
  var _disposed = false;

  Duration _position = Duration.zero;
  Duration? _length;
  var _playing = false;
  var _buffering = false;
  var _completed = false;
  var _failed = false;

  @override
  ValueListenable<EngineStatus> get status => _status;

  Future<void> _configure() async {
    if (_player.platform case final kit.NativePlayer native) {
      // media_kit 1.2 sets libmpv's options only once it runs, where `config` and `load-scripts`
      // no longer change; libmpv starts with no config, so no script is loaded from one. Turning
      // `ytdl` off unloads the youtube-dl hook a libmpv with Lua carries. The disk cache needs a
      // folder libmpv doesn't have on every platform.
      await native.setProperty('ytdl', 'no');
      await native.setProperty('cache-on-disk', 'no');
    }
  }

  void _publish() {
    if (_disposed) {
      return;
    }
    _status.value = EngineStatus(
      position: _position,
      length: _length,
      playing: _playing,
      buffering: _buffering,
      completed: _completed,
      failed: _failed,
    );
  }

  void _settle() {
    if (!_loaded.isCompleted) {
      _loaded.complete();
    }
  }

  /// Waits until the stream opened has loaded, or failed to; true when it loaded and no other
  /// took its place meanwhile.
  Future<bool> _whenLoaded() async {
    final opened = _opened;
    await _loaded.future;
    return opened == _opened && !_failed && !_disposed;
  }

  @override
  Future<void> open(
    String path,
    PlayerFetch fetch, {
    Duration start = Duration.zero,
  }) async {
    await _ready;
    final before = _proxy;
    final proxy = await LoopbackProxy.start(fetch);
    if (_disposed) {
      await proxy.close();
      return;
    }
    _proxy = proxy;
    _settle();
    _opened++;
    _loaded = Completer<void>();
    _position = start;
    _length = null;
    _completed = false;
    _failed = false;
    _publish();
    await _player.open(
      kit.Media(proxy.url(path), start: start > Duration.zero ? start : null),
    );
    await before?.close();
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> audio(int number) async {
    if (await _whenLoaded()) {
      await _player.setAudioTrack(kit.AudioTrack('$number', null, null));
    }
  }

  @override
  Future<void> subtitle(int? number) async {
    if (await _whenLoaded()) {
      await _player.setSubtitleTrack(
        number == null
            ? kit.SubtitleTrack.no()
            : kit.SubtitleTrack('$number', null, null),
      );
    }
  }

  @override
  Future<void> subtitleFile(
    String path, {
    required String title,
    String? language,
  }) async {
    final proxy = _proxy;
    if (proxy != null && await _whenLoaded()) {
      await _player.setSubtitleTrack(
        kit.SubtitleTrack.uri(
          proxy.url(path),
          title: title,
          language: language,
        ),
      );
    }
  }

  @override
  Future<void> setVolume(double volume) =>
      _player.setVolume((volume * 100).clamp(0, 100));

  @override
  Future<void> setRate(double rate) => _player.setRate(rate);

  @override
  Future<void> setAudioDelay(Duration delay) =>
      _setSeconds('audio-delay', delay);

  @override
  Future<void> setSubtitleDelay(Duration delay) =>
      _setSeconds('sub-delay', delay);

  /// Sets libmpv's option [name], which it keeps across files, to [value] in seconds.
  Future<void> _setSeconds(String name, Duration value) async {
    if (_player.platform case final kit.NativePlayer native) {
      await native.setProperty(
        name,
        (value.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(
          3,
        ),
      );
    }
  }

  @override
  Future<DecodeInfo?> info() async {
    final params = _player.state.videoParams;
    if (params.w == null || _player.platform is! kit.NativePlayer) {
      return null;
    }
    final native = _player.platform! as kit.NativePlayer;
    final codec = await native.getProperty('video-codec');
    final hardware = await native.getProperty('hwdec-current');
    return DecodeInfo(
      width: params.w,
      height: params.h,
      codec: codec.isEmpty ? null : codec,
      // libmpv says `no` while it decodes in software.
      hardware: hardware.isEmpty || hardware == 'no' ? null : hardware,
    );
  }

  @override
  Widget view(PlayerControlsBuilder controls) => kit_video.Video(
    controller: _controller,
    controls: (_) => controls(const _MediaKitView()),
  );

  @override
  FramePreview preview(String path, PlayerFetch fetch) =>
      _MediaKitPreview(path, fetch);

  Future<void> _requestAudioFocus() async {
    if (_hasAudioFocus || kIsWeb || !Platform.isAndroid) {
      return;
    }
    _hasAudioFocus = true;
    try {
      await _audioFocus.invokeMethod<void>('request');
    } on PlatformException {
      // Without the focus, the video still plays, beside other apps' sound.
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _settle();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    if (!kIsWeb && Platform.isAndroid) {
      _audioFocus.setMethodCallHandler(null);
    }
    if (_hasAudioFocus) {
      try {
        await _audioFocus.invokeMethod<void>('abandon');
      } on PlatformException {
        // The focus goes with the app anyway.
      }
    }
    await _player.dispose();
    await _proxy?.close();
  }
}

/// A second libmpv on the file, muted, without audio or subtitles, that decodes in software into a
/// small picture: the seek bar's preview.
class _MediaKitPreview implements FramePreview {
  _MediaKitPreview(String path, PlayerFetch fetch) {
    _player = kit.Player(
      configuration: const kit.PlayerConfiguration(
        protocolWhitelist: ['tcp', 'http', 'crypto', 'data'],
        muted: true,
      ),
    );
    _controller = kit_video.VideoController(
      _player,
      configuration: const kit_video.VideoControllerConfiguration(
        // Twice the bubble's size, for a sharp picture on a dense screen.
        width: 320,
        height: 180,
        // The hardware decoder stays free for the video playing.
        enableHardwareAcceleration: false,
      ),
    );
    _opened = _open(path, fetch);
  }

  late final kit.Player _player;
  late final kit_video.VideoController _controller;
  late final Future<void> _opened;
  LoopbackProxy? _proxy;
  var _disposed = false;

  Future<void> _open(String path, PlayerFetch fetch) async {
    if (_player.platform case final kit.NativePlayer native) {
      // Read only what the picture asked for needs: no read-ahead, no cache, no other tracks,
      // and a seek that stops at the keyframe before the place rather than decoding up to it.
      for (final (name, value) in const [
        ('ytdl', 'no'),
        ('cache', 'no'),
        ('cache-on-disk', 'no'),
        ('demuxer-readahead-secs', '0'),
        ('hr-seek', 'no'),
        ('aid', 'no'),
        ('sid', 'no'),
      ]) {
        await native.setProperty(name, value);
      }
    }
    final proxy = await LoopbackProxy.start(fetch);
    if (_disposed) {
      await proxy.close();
      return;
    }
    _proxy = proxy;
    await _player.open(kit.Media(proxy.url(path)), play: false);
  }

  @override
  Future<void> show(Duration position) async {
    await _opened;
    if (!_disposed) {
      await _player.seek(position);
    }
  }

  // Drawn from the texture itself, not through media_kit's Video: a Video inside the player's
  // controls takes the player's own view settings, its controls with them, and drew those in.
  @override
  Widget view() => ValueListenableBuilder<int?>(
    valueListenable: _controller.id,
    builder: (context, id, _) => ValueListenableBuilder<Rect?>(
      valueListenable: _controller.rect,
      builder: (context, rect, _) => switch ((id, rect)) {
        // A texture of a pixel only starts the decoder: there is no picture in it yet.
        (final id?, final rect?) when rect.width > 1 && rect.height > 1 =>
          ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: rect.width,
                height: rect.height,
                child: Texture(textureId: id),
              ),
            ),
          ),
        _ => const SizedBox.shrink(),
      },
    ),
  );

  @override
  Future<void> dispose() async {
    _disposed = true;
    try {
      await _opened;
    } on Object {
      // A preview that didn't open closes all the same.
    }
    await _player.dispose();
    await _proxy?.close();
  }
}

class _MediaKitView implements VideoView {
  const _MediaKitView();

  @override
  bool isFullscreen(BuildContext context) => kit_video.isFullscreen(context);

  @override
  Future<void> toggleFullscreen(BuildContext context) =>
      kit_video.toggleFullscreen(context);
}
