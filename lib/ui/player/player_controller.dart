import 'dart:async';

import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/ui/player/playback_reports.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:flutter/foundation.dart';

/// The engine couldn't play the stream the server gave it, or the stream broke off.
class PlayerFailed implements Exception {
  const PlayerFailed();

  @override
  String toString() => 'PlayerFailed()';
}

/// One item playing: the session the server gives it, the tracks chosen, the engine playing its
/// stream and the reports on it. A track the stream doesn't carry, and a subtitle to take out of
/// the picture, take a new session at the same place.
class PlayerController extends ChangeNotifier {
  PlayerController({
    required this.mediaServers,
    required this.recordId,
    required this.details,
    required this.engine,
    this.reportEvery = const Duration(seconds: 10),
  }) {
    engine.status.addListener(_onStatus);
  }

  final MediaServersController mediaServers;
  final String recordId;
  final MediaDetails details;
  final VideoEngine engine;
  final Duration reportEvery;

  MediaItem get item => details.item;

  /// The session playing; null until the server gives the first.
  Playback? get playback => _playback;
  Playback? _playback;
  PlaybackReports? _reports;

  /// The server's numbers of the audio and the subtitle playing; a null subtitle is none.
  int? get audioIndex => _audioIndex;
  int? _audioIndex;
  int? get subtitleIndex => _subtitleIndex;
  int? _subtitleIndex;

  /// Why nothing plays: what the server answered, or [PlayerFailed].
  Exception? get problem => _problem;
  Exception? _problem;

  /// Whether a session is being asked for.
  bool get opening => _opening;
  var _opening = false;

  /// Counts the sessions asked for: an answer to any but the last is out of date.
  var _opens = 0;
  var _disposed = false;

  /// What the last request of the stream failed with, which says more than the engine giving up.
  Exception? _fetchFailure;

  /// Where the item was when last seen, for a new session to start at.
  Duration _at = Duration.zero;

  /// Where the item is: the stream's position, plus where the stream starts in the item.
  Duration get position =>
      engine.status.value.position + (_playback?.offset ?? Duration.zero);

  /// How long the item runs, once known.
  Duration? get length =>
      _playback?.length ??
      switch (engine.status.value.length) {
        final length? => length + (_playback?.offset ?? Duration.zero),
        null => null,
      };

  List<PlaybackTrack> get audio => _playback?.audio ?? const [];
  List<PlaybackTrack> get subtitles => _playback?.subtitles ?? const [];

  /// Plays the item from [at].
  Future<void> start(Duration at) => _open(at);

  /// Asks for a session again where the last one stopped.
  Future<void> retry() => _open(
    _at,
    audioIndex: _audioIndex,
    subtitleIndex: _subtitleIndex,
    sourceId: _playback?.sourceId,
  );

  Future<void> _open(
    Duration at, {
    int? audioIndex,
    int? subtitleIndex,
    String? sourceId,
  }) async {
    final open = ++_opens;
    _at = at;
    _reports?.stop(position);
    _reports = null;
    _opening = true;
    _problem = null;
    _fetchFailure = null;
    notifyListeners();
    final Playback playback;
    try {
      playback = await mediaServers.ask(
        recordId,
        (server) => server.playback(
          item,
          maxBitrate: mediaServers.maxBitrate,
          audioIndex: audioIndex,
          subtitleIndex: subtitleIndex,
          sourceId: sourceId,
          start: at,
        ),
      );
    } on Exception catch (error) {
      if (open == _opens && !_disposed) {
        _opening = false;
        _problem = error;
        notifyListeners();
      }
      return;
    }
    if (open != _opens || _disposed) {
      // A later session took its place: it ends unplayed.
      PlaybackReports(
        mediaServers: mediaServers,
        recordId: recordId,
        playback: playback,
        onEnded: (_) {},
      ).stop(at);
      return;
    }
    _playback = playback;
    _reports = PlaybackReports(
      mediaServers: mediaServers,
      recordId: recordId,
      playback: playback,
      onEnded: _ended,
      every: reportEvery,
    );
    _audioIndex = playback.audioIndex;
    _subtitleIndex = playback.subtitleIndex;
    _opening = false;
    notifyListeners();
    final offset = playback.offset;
    await engine.open(
      playback.path,
      _fetchFor(playback),
      start: at > offset ? at - offset : Duration.zero,
    );
    if (open == _opens && !_disposed) {
      await _showChosen(playback);
    }
  }

  PlayerFetch _fetchFor(Playback playback) =>
      (method, path, {String? range, Future<void>? abort}) async {
        try {
          return await mediaServers.ask(
            recordId,
            (server) => server.fetch(
              playback,
              method,
              path,
              range: range,
              abort: abort,
            ),
          );
        } on Exception catch (error) {
          _fetchFailure = error;
          rethrow;
        }
      };

  /// Has the engine play the tracks [playback] starts with: the stream's own choice could be
  /// another.
  Future<void> _showChosen(Playback playback) async {
    final audio = _track(playback.audio, playback.audioIndex);
    if (audio?.place case InStream(:final number)) {
      await engine.audio(number);
    }
    final subtitle = _track(playback.subtitles, playback.subtitleIndex);
    switch (subtitle?.place) {
      case InStream(:final number):
        await engine.subtitle(number);
      case SubtitleFile(:final path):
        await engine.subtitleFile(
          path,
          title: subtitle!.title,
          language: subtitle.language,
        );
      default:
        // None, or one the server draws into the picture.
        await engine.subtitle(null);
    }
  }

  static PlaybackTrack? _track(List<PlaybackTrack> tracks, int? index) =>
      index == null ? null : tracks.where((t) => t.index == index).firstOrNull;

  void _onStatus() {
    final status = engine.status.value;
    final position = this.position;
    if (_problem != null || _opening) {
      return;
    }
    if (status.playing || position > Duration.zero) {
      _at = position;
    }
    final length = status.length;
    final brokeOff =
        status.completed &&
        length != null &&
        status.position < length - const Duration(seconds: 10);
    if (status.failed || brokeOff) {
      _reports?.stop(position);
      _reports = null;
      _problem = _fetchFailure ?? const PlayerFailed();
      notifyListeners();
      return;
    }
    _reports?.update(status, position);
  }

  void _ended(MediaServerRefusedPlayback reason) {
    if (_disposed) {
      return;
    }
    _reports = null;
    _problem = reason;
    unawaited(engine.pause());
    notifyListeners();
  }

  /// Plays, or pauses; at the end, plays the item again from its start.
  Future<void> playOrPause() async {
    final status = engine.status.value;
    if (status.completed) {
      await _open(
        Duration.zero,
        audioIndex: _audioIndex,
        subtitleIndex: _subtitleIndex,
        sourceId: _playback?.sourceId,
      );
    } else if (status.playing) {
      await engine.pause();
    } else {
      await engine.play();
    }
  }

  /// Goes to [at] in the item.
  Future<void> seek(Duration at) {
    final offset = _playback?.offset ?? Duration.zero;
    var target = at > offset ? at - offset : Duration.zero;
    if (engine.status.value.length case final length? when target > length) {
      target = length;
    }
    return engine.seek(target);
  }

  /// Goes [by] forward, or back for a negative one.
  Future<void> seekBy(Duration by) => seek(position + by);

  /// Plays [track] as the sound.
  Future<void> chooseAudio(PlaybackTrack track) async {
    if (_playback == null || track.index == _audioIndex) {
      return;
    }
    if (track.place case InStream(:final number)) {
      _audioIndex = track.index;
      notifyListeners();
      await engine.audio(number);
    } else {
      await _again(audioIndex: track.index, subtitleIndex: _subtitleIndex);
    }
  }

  /// Shows [track] as the subtitle; null shows none.
  Future<void> chooseSubtitle(PlaybackTrack? track) async {
    final playback = _playback;
    if (playback == null || track?.index == _subtitleIndex) {
      return;
    }
    final burned = _track(playback.subtitles, _subtitleIndex)?.place;
    if (burned is InPicture) {
      // Only a session without it takes it out of the picture.
      return _again(audioIndex: _audioIndex, subtitleIndex: track?.index);
    }
    switch (track?.place) {
      case null:
        _subtitleIndex = null;
        notifyListeners();
        await engine.subtitle(null);
      case InStream(:final number):
        _subtitleIndex = track!.index;
        notifyListeners();
        await engine.subtitle(number);
      case SubtitleFile(:final path):
        _subtitleIndex = track!.index;
        notifyListeners();
        await engine.subtitleFile(
          path,
          title: track.title,
          language: track.language,
        );
      case InPicture() || NewSession():
        await _again(audioIndex: _audioIndex, subtitleIndex: track!.index);
    }
  }

  /// Plays the item at most [bitrate] bits a second from here on, in a new session at its place;
  /// null plays the original. The choice holds for every item until the app closes.
  Future<void> chooseQuality(int? bitrate) async {
    if (bitrate == mediaServers.maxBitrate) {
      return;
    }
    mediaServers.maxBitrate = bitrate;
    if (_playback == null) {
      notifyListeners();
      return;
    }
    await _again(audioIndex: _audioIndex, subtitleIndex: _subtitleIndex);
  }

  /// A new session of the same version at the item's place, with these tracks.
  Future<void> _again({int? audioIndex, int? subtitleIndex}) => _open(
    position,
    audioIndex: audioIndex,
    subtitleIndex: subtitleIndex,
    sourceId: _playback?.sourceId,
  );

  @override
  void dispose() {
    _disposed = true;
    engine.status.removeListener(_onStatus);
    _reports?.stop(position);
    unawaited(engine.dispose());
    super.dispose();
  }
}
