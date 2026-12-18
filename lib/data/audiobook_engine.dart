import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as kit;

/// The engine in the app: media_kit's libmpv, playing a book's tracks as one playlist through a
/// [LoopbackProxy], or a stored copy's from its files. Its libmpv starts with the first book.
class MediaKitAudioEngine implements AudioEngine {
  // libmpv's own words when a file doesn't open, or isn't one it reads.
  static final _loadFailed = RegExp(
    'Failed to (open|recognize)|loading failed',
  );

  final _status = ValueNotifier(const TrackStatus());
  kit.Player? _player;
  final _subscriptions = <StreamSubscription<Object?>>[];
  LoopbackProxy? _proxy;
  var _urls = <String>[];
  var _disposed = false;
  var _rate = 1.0;
  var _volume = 1.0;

  var _track = 0;
  Duration _position = Duration.zero;
  Duration? _length;
  var _playing = false;
  var _buffering = false;
  var _completed = false;
  var _failed = false;

  @override
  ValueListenable<TrackStatus> get status => _status;

  Future<kit.Player> _started() async {
    if (_player case final player?) {
      return player;
    }
    kit.MediaKit.ensureInitialized();
    final player = _player = kit.Player(
      configuration: const kit.PlayerConfiguration(
        // libmpv reaches only the proxy, over plain http on the device; a stored copy's files it
        // opens itself, outside the whitelist, which binds only what a file opens in turn.
        protocolWhitelist: ['tcp', 'http'],
      ),
    );
    if (player.platform case final kit.NativePlayer native) {
      // As the video engine's: no youtube-dl hook, and no disk cache. A track's cover picture
      // would otherwise open a video output of its own.
      await native.setProperty('ytdl', 'no');
      await native.setProperty('cache-on-disk', 'no');
      await native.setProperty('audio-display', 'no');
    }
    if (_rate != 1) {
      await player.setRate(_rate);
    }
    if (_volume != 1) {
      await player.setVolume(_volume * 100);
    }
    _subscriptions.addAll([
      player.stream.playlist.listen((playlist) {
        if (playlist.index >= 0 && playlist.index != _track) {
          _track = playlist.index;
          _length = null;
          _publish();
        }
      }),
      player.stream.position.listen((position) {
        _position = position;
        _publish();
      }),
      player.stream.duration.listen((length) {
        if (length > Duration.zero) {
          _length = length;
          _publish();
        }
      }),
      player.stream.playing.listen((playing) {
        _playing = playing;
        _publish();
      }),
      player.stream.buffering.listen((buffering) {
        _buffering = buffering;
        _publish();
      }),
      player.stream.completed.listen((completed) {
        _completed = completed;
        _publish();
      }),
      player.stream.error.listen((message) {
        // Once a track plays, an error is a part of it failing, which libmpv plays past.
        if (_length == null && _loadFailed.hasMatch(message)) {
          _failed = true;
          _publish();
        }
      }),
    ]);
    return player;
  }

  void _publish() {
    if (_disposed) {
      return;
    }
    _status.value = TrackStatus(
      track: _track,
      position: _position,
      length: _length,
      playing: _playing,
      buffering: _buffering,
      completed: _completed,
      failed: _failed,
    );
  }

  @override
  Future<void> open(
    List<String> paths,
    PlayerFetch? fetch, {
    int track = 0,
    Duration start = Duration.zero,
  }) async {
    final player = await _started();
    final before = _proxy;
    final proxy = fetch == null ? null : await LoopbackProxy.start(fetch);
    if (_disposed) {
      await proxy?.close();
      return;
    }
    _proxy = proxy;
    _urls = [for (final path in paths) proxy?.url(path) ?? path];
    await _load(player, track, start, play: false);
    await before?.close();
  }

  /// Opens the playlist at [start] into track [track].
  Future<void> _load(
    kit.Player player,
    int track,
    Duration start, {
    required bool play,
  }) async {
    _track = track;
    _position = start;
    _length = null;
    _completed = false;
    _failed = false;
    _publish();
    await player.open(
      kit.Playlist([
        for (final (index, url) in _urls.indexed)
          kit.Media(
            url,
            start: index == track && start > Duration.zero ? start : null,
          ),
      ], index: track),
      play: play,
    );
  }

  @override
  Future<void> play() async => (await _started()).play();

  @override
  Future<void> pause() async => _player?.pause();

  @override
  Future<void> seek(int track, Duration position) async {
    final player = _player;
    if (player == null || _urls.isEmpty) {
      return;
    }
    if (track == _track) {
      await player.seek(position);
    } else {
      // media_kit seeks only within the file playing; another track opens the list again there.
      await _load(player, track, position, play: _playing);
    }
  }

  @override
  Future<void> stop() async {
    final proxy = _proxy;
    _proxy = null;
    _urls = [];
    await _player?.stop();
    _track = 0;
    _position = Duration.zero;
    _length = null;
    _playing = false;
    _buffering = false;
    _completed = false;
    _failed = false;
    _publish();
    await proxy?.close();
  }

  @override
  Future<void> setRate(double rate) async {
    _rate = rate;
    await _player?.setRate(rate);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    await _player?.setVolume(volume * 100);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _player?.dispose();
    await _proxy?.close();
  }
}

/// The audio focus through audio_session: Android's audio focus and iOS's audio session, set for
/// speech. The other platforms have none to take.
class SessionAudioFocus implements AudioFocus {
  final _lost = StreamController<void>.broadcast();
  Future<AudioSession>? _session;

  static bool get _hasFocus =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<AudioSession> _configured() => _session ??= () async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());
    session.interruptionEventStream.listen((event) {
      if (event.begin) {
        _lost.add(null);
      }
    });
    session.becomingNoisyEventStream.listen((_) => _lost.add(null));
    return session;
  }();

  @override
  Future<void> take() async {
    if (!_hasFocus) {
      return;
    }
    try {
      await (await _configured()).setActive(true);
    } on PlatformException {
      // Without the focus, the book still plays, beside other apps' sound.
    }
  }

  @override
  Stream<void> get lost => _lost.stream;
}
