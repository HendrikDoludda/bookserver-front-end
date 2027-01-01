import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/ui/player/playback_reports.dart';
import 'package:bookserver/ui/player/slow_playback.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:flutter/widgets.dart';

/// The engine couldn't play the stream the server gave it, or the stream broke off.
class PlayerFailed implements Exception {
  const PlayerFailed();

  @override
  String toString() => 'PlayerFailed()';
}

/// Where the user's own play, pause, seeks and episode changes go while the player is in a watch
/// room, besides the engine: the room plays them on every member's player.
abstract interface class PlayerSteering {
  void play(Duration at);
  void pause(Duration at);
  void seek(Duration at);
  void switchTo(MediaItem item, Duration at);
}

/// What the player says about a device too slow for the video.
enum SlowNotice {
  /// The server can be asked to convert it.
  offered,

  /// It was asked, and won't.
  refused,
}

/// One item playing: the session the server gives it, the tracks chosen, the sound level, the
/// engine playing its stream and the reports on it. A track the stream doesn't carry, and a
/// subtitle to take out of the picture, take a new session at the same place.
class PlayerController extends ChangeNotifier {
  PlayerController({
    required this.mediaServers,
    required this.recordId,
    required this._details,
    required this.engine,
    this.reportEvery = const Duration(seconds: 10),
    this._volume = 1,
  }) {
    engine.status.addListener(_onStatus);
  }

  final MediaServersController mediaServers;
  final String recordId;
  final VideoEngine engine;
  final Duration reportEvery;

  /// While the player is in a watch room: what the user's own play, pause, seeks and episode
  /// changes go to.
  PlayerSteering? steering;

  /// The item playing, which Next episode changes.
  MediaDetails get details => _details;
  MediaDetails _details;

  MediaItem get item => details.item;

  /// The episode after the one playing in its show, once the server named it; null for a movie,
  /// the last episode, and until the show's episodes are in. One in the file playing is passed
  /// over, as it has just been watched with it.
  MediaItem? get nextEpisode {
    final file = _playback?.sourceId;
    return _following
        .where((episode) => !episode.fileIds.contains(file))
        .firstOrNull;
  }

  /// The episodes after the one playing in its show, in order.
  var _following = const <MediaItem>[];

  /// The files the item can be played from; empty where the server doesn't offer a choice.
  List<PlaybackVersion> get versions => _playback?.versions ?? const [];

  PlaybackVersion? get _version => versions
      .where((version) => version.id == _playback?.sourceId)
      .firstOrNull;

  /// The file playing, as its server describes it.
  MediaFile? get file => _version?.file ?? details.file;

  /// The chapters of what plays as its server lists them, in order.
  List<MediaChapter> get chapters => _version?.chapters ?? details.chapters;

  /// Whether the server can convert the video.
  bool get converts =>
      _playback?.converts ??
      mediaServers.serverWith(recordId)?.converts ??
      true;

  /// Whether a quality of [bitrate] bits a second is less than the file has, as far as a server
  /// tells that converts nothing upwards.
  bool isLower(int bitrate) {
    final original = file?.bitrate;
    return _playback?.converts == null ||
        original == null ||
        bitrate < original;
  }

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

  /// Whether the engine has opened the latest session's stream: until then, its position is the
  /// last stream's.
  bool get streamOpen => _streamOpen;
  var _streamOpen = false;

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

  /// Whether the server is asked to convert the video for a device too slow for it: until the
  /// player closes or a quality is chosen, for the next items too.
  bool get converting => _converting;
  var _converting = false;

  /// What to say about the device being too slow; null for nothing.
  SlowNotice? get slowNotice => _slowNotice;
  SlowNotice? _slowNotice;

  /// Whether the user keeps the video as it is, or the server doesn't convert it: neither is
  /// asked again.
  var _keepAsItIs = false;
  final _slow = SlowPlayback();
  Timer? _frameCheck;
  var _countingFrames = false;

  /// The sound level, from 0 to 1, kept while muted for unmuting.
  double get volume => _volume;
  double _volume;
  bool get muted => _muted;
  var _muted = false;

  /// Whether nothing is heard: muted, or the level at 0.
  bool get silent => _muted || _volume == 0;

  /// What unmuting a level of 0 sets: unmuting to nothing would stay silent, and half is heard
  /// without a blast.
  static const unmutedLevel = 0.5;

  /// How much later than the picture the sound plays, and the subtitles show; earlier when
  /// negative. They hold while the player is open, new sessions too, as libmpv keeps them across
  /// streams.
  Duration get audioDelay => _audioDelay;
  var _audioDelay = Duration.zero;
  Duration get subtitleDelay => _subtitleDelay;
  var _subtitleDelay = Duration.zero;

  /// How fast it plays, 1 the normal speed. It holds while the player is open, new sessions too,
  /// as libmpv keeps it across streams.
  double get rate => _rate;
  var _rate = 1.0;

  /// The furthest an offset goes either way, and its step.
  static const maxDelay = Duration(seconds: 10);
  static const delayStep = Duration(milliseconds: 100);

  /// The seek bar's pictures: a second engine on the file the server sends as it is, made on the
  /// first ask and closed with its session; none for a stream the server converts.
  FramePreview? get preview => _preview;
  FramePreview? _preview;

  /// The place the preview shows a picture of, once it has shown one.
  final previewShown = ValueNotifier<Duration?>(null);

  /// The place to show next, while the preview still goes to another.
  Duration? _previewWanted;
  var _previewBusy = false;

  /// Whether the seek bar can show pictures of the stream playing.
  bool get previews {
    final playback = _playback;
    return playback != null && !playback.transcoding && !_opening;
  }

  List<PlaybackTrack> get audio => _playback?.audio ?? const [];
  List<PlaybackTrack> get subtitles => _playback?.subtitles ?? const [];

  /// Plays the item from [at].
  Future<void> start(Duration at) async {
    unawaited(_findNext());
    // The engine starts at full sound, and keeps a level it is given across streams.
    if (_volume != 1) {
      await engine.setVolume(_volume);
    }
    await _open(at);
  }

  /// Plays [details]' item in place of the one playing, from [at]: the same engine, so full
  /// screen, the sound, the speed and the offsets stay; the old session stops where it is.
  Future<void> switchTo(MediaDetails details, {Duration at = Duration.zero}) {
    _details = details;
    _following = const [];
    _slowNotice = null;
    unawaited(_findNext());
    return _open(at);
  }

  /// Plays the next episode, from where the user stopped in it unless they watched it.
  Future<void> playNext() async {
    final next = nextEpisode;
    if (next == null || _opening) {
      return;
    }
    _opening = true;
    notifyListeners();
    final opens = _opens;
    final MediaDetails details;
    try {
      details = await mediaServers.ask(
        recordId,
        (server) => server.details(next),
      );
    } on Exception catch (error) {
      if (!_disposed && opens == _opens) {
        _opening = false;
        _problem = error;
        notifyListeners();
      }
      return;
    }
    if (_disposed) {
      return;
    }
    if (opens != _opens) {
      // Another item took its place meanwhile, and opens it itself.
      return;
    }
    final place = details.item.position;
    final at = !details.item.played && place != null ? place : Duration.zero;
    await switchTo(details, at: at);
    steering?.switchTo(details.item, at);
  }

  /// Asks the server for the episode after the one playing.
  Future<void> _findNext() async {
    final episode = item;
    final showId = episode.showId;
    if (episode.kind != MediaItemKind.episode || showId == null) {
      return;
    }
    final List<MediaItem> episodes;
    try {
      episodes = await mediaServers.ask(
        recordId,
        (server) => server.allEpisodes(
          MediaItem(
            id: showId,
            kind: MediaItemKind.show,
            title: episode.showTitle ?? '',
          ),
        ),
      );
    } on Exception {
      // Without it, the episode ends as a movie does.
      return;
    }
    final at = episodes.indexWhere((other) => other.id == episode.id);
    if (_disposed || item.id != episode.id || at < 0) {
      return;
    }
    _following = episodes.sublist(at + 1);
    notifyListeners();
  }

  /// Asks for a session again where the last one stopped; after a conversion for a slow device,
  /// for the file as it is, which plays at least.
  Future<void> retry() {
    _converting = false;
    return _open(
      _at,
      audioIndex: _audioIndex,
      subtitleIndex: _subtitleIndex,
      sourceId: _playback?.sourceId,
    );
  }

  Future<void> _open(
    Duration at, {
    int? audioIndex,
    int? subtitleIndex,
    String? sourceId,
  }) async {
    final open = ++_opens;
    _at = at;
    _closePreview();
    _frameCheck?.cancel();
    _slow.reset();
    if (_slowNotice == SlowNotice.offered) {
      _slowNotice = null;
    }
    _reports?.stop(position);
    _reports = null;
    _opening = true;
    _streamOpen = false;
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
          convert: _converting,
        ),
      );
    } on Exception catch (error) {
      if (open == _opens && !_disposed) {
        if (_converting && error is MediaServerRefusedPlayback) {
          _converting = false;
          _keepAsItIs = true;
          _slowNotice = SlowNotice.refused;
          return _open(
            at,
            audioIndex: audioIndex,
            subtitleIndex: subtitleIndex,
            sourceId: sourceId,
          );
        }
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
      _streamOpen = true;
      if (!_converting && !_keepAsItIs) {
        _frameCheck = Timer.periodic(
          const Duration(seconds: 1),
          (_) => _countFrames(),
        );
      }
      notifyListeners();
      await _showChosen(playback);
    }
  }

  /// Offers a conversion once the device turns out too slow. Paused, waiting for data, sped up or
  /// out of sight, dropped frames say nothing about it.
  Future<void> _countFrames() async {
    final status = engine.status.value;
    if (_problem != null ||
        !status.playing ||
        status.buffering ||
        _rate > 1 ||
        _outOfSight) {
      _slow.reset();
      return;
    }
    if (_countingFrames) {
      return;
    }
    _countingFrames = true;
    final opens = _opens;
    final FrameCount? frames;
    try {
      frames = await engine.frames();
    } finally {
      _countingFrames = false;
    }
    if (_disposed || opens != _opens || _keepAsItIs || frames == null) {
      return;
    }
    if (_slow.add(frames)) {
      _frameCheck?.cancel();
      if (converts) {
        _slowNotice = SlowNotice.offered;
      } else {
        _keepAsItIs = true;
        _slowNotice = SlowNotice.refused;
      }
      notifyListeners();
    }
  }

  static bool get _outOfSight =>
      switch (WidgetsBinding.instance.lifecycleState) {
        null ||
        AppLifecycleState.resumed ||
        AppLifecycleState.inactive => false,
        _ => true,
      };

  /// Plays the video converted by the server from here on, for a device too slow for it.
  Future<void> playConverted() async {
    if (_playback == null || _opening) {
      return;
    }
    _converting = true;
    await _again(audioIndex: _audioIndex, subtitleIndex: _subtitleIndex);
  }

  /// Puts what is said about the slow device away, and leaves the video as it is.
  void keepAsItIs() {
    _keepAsItIs = true;
    _slowNotice = null;
    _frameCheck?.cancel();
    notifyListeners();
  }

  PlayerFetch _fetchFor(Playback playback) =>
      (method, path, {String? range, Future<void>? abort}) async {
        var dropped = false;
        unawaited(abort?.whenComplete(() => dropped = true));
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
          // A subtitle file that doesn't come leaves the video playing.
          final ofStream = path.startsWith(
            playback.path.substring(0, playback.path.lastIndexOf('/') + 1),
          );
          if (error is ApiException && ofStream && !dropped) {
            _brokeOff(playback, error);
          }
          rethrow;
        }
      };

  /// Ends [playback], a stream the server stopped converting: libmpv would pass over the part
  /// refused, and over all that follow.
  void _brokeOff(Playback playback, ApiException error) {
    if (!playback.transcoding || _disposed || !identical(playback, _playback)) {
      return;
    }
    if (_opening || _problem != null) {
      return;
    }
    _reports?.stop(position);
    _reports = null;
    // A stream that is gone, as after the server's restart, comes back in a new session.
    _problem = error.status == 404 ? const PlayerFailed() : error;
    _frameCheck?.cancel();
    unawaited(engine.pause());
    notifyListeners();
  }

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

  /// Plays, or pauses; at the end, plays the item again from its start. In a watch room, a play
  /// waits for the room.
  Future<void> playOrPause() async {
    final status = engine.status.value;
    if (steering case final steering?) {
      if (status.playing) {
        steering.pause(position);
        await engine.pause();
      } else {
        steering.play(status.completed ? Duration.zero : position);
      }
      return;
    }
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

  /// Has the preview show the picture at [at] in the item. While it still goes to another place,
  /// only the latest asked for follows.
  Future<void> previewAt(Duration at) async {
    final playback = _playback;
    if (!previews || playback == null) {
      return;
    }
    final preview = _preview ??= engine.preview(
      playback.path,
      _previewFetchFor(playback),
    );
    _previewWanted = at;
    if (_previewBusy) {
      return;
    }
    _previewBusy = true;
    try {
      while (_previewWanted != null && identical(_preview, preview)) {
        final wanted = _previewWanted!;
        _previewWanted = null;
        await preview.show(wanted);
        if (identical(_preview, preview)) {
          previewShown.value = wanted;
        }
      }
    } on Exception {
      // A picture that doesn't come leaves the bubble with its time alone.
      if (identical(_preview, preview)) {
        _closePreview();
      }
    } finally {
      _previewBusy = false;
    }
  }

  /// Fetches the preview's parts as the session's own, without a failure counting as the video's.
  PlayerFetch _previewFetchFor(Playback playback) =>
      (method, path, {String? range, Future<void>? abort}) => mediaServers.ask(
        recordId,
        (server) =>
            server.fetch(playback, method, path, range: range, abort: abort),
      );

  void _closePreview() {
    final preview = _preview;
    _preview = null;
    _previewWanted = null;
    previewShown.value = null;
    if (preview != null) {
      unawaited(preview.dispose());
    }
  }

  /// Goes to [at] in the item; in a watch room, the room goes there too.
  Future<void> seek(Duration at) async {
    // The room hears first: the engine's move would otherwise read as drift from the room.
    if (steering case final steering?) {
      final length = this.length;
      steering.seek(
        at < Duration.zero
            ? Duration.zero
            : length != null && at > length
            ? length
            : at,
      );
    }
    await _seekEngine(at);
  }

  /// Goes to [at] in the item, without telling a watch room: once the stream has ended, in a new
  /// session, as Play does at the end.
  Future<void> jumpTo(Duration at) {
    if (engine.status.value.completed) {
      return _open(
        at,
        audioIndex: _audioIndex,
        subtitleIndex: _subtitleIndex,
        sourceId: _playback?.sourceId,
      );
    }
    return _seekEngine(at);
  }

  Future<void> _seekEngine(Duration at) {
    _slow.reset();
    final offset = _playback?.offset ?? Duration.zero;
    var target = at > offset ? at - offset : Duration.zero;
    if (engine.status.value.length case final length? when target > length) {
      target = length;
    }
    return engine.seek(target);
  }

  /// Goes [by] forward, or back for a negative one.
  Future<void> seekBy(Duration by) => seek(position + by);

  /// Sets the sound level from 0 to 1, to a whole percent, and unmutes.
  Future<void> setVolume(double level) {
    _volume = (level.clamp(0, 1) * 100).round() / 100;
    _muted = false;
    notifyListeners();
    return engine.setVolume(_volume);
  }

  /// Mutes, or unmutes at the level before.
  Future<void> toggleMute() {
    if (silent) {
      _muted = false;
      if (_volume == 0) {
        _volume = unmutedLevel;
      }
    } else {
      _muted = true;
    }
    notifyListeners();
    return engine.setVolume(_muted ? 0 : _volume);
  }

  /// Plays at [rate] times the normal speed.
  Future<void> setRate(double rate) {
    _rate = rate;
    notifyListeners();
    return engine.setRate(rate);
  }

  /// What the device decodes of the stream playing; null before a picture comes.
  Future<DecodeInfo?> decodeInfo() => engine.info();

  /// Plays the sound [delay] later than the picture, earlier when negative.
  Future<void> setAudioDelay(Duration delay) {
    _audioDelay = _delay(delay);
    notifyListeners();
    return engine.setAudioDelay(_audioDelay);
  }

  /// Shows the subtitles [delay] later than the picture, earlier when negative.
  Future<void> setSubtitleDelay(Duration delay) {
    _subtitleDelay = _delay(delay);
    notifyListeners();
    return engine.setSubtitleDelay(_subtitleDelay);
  }

  /// [delay] within [maxDelay] either way, to a whole [delayStep].
  static Duration _delay(Duration delay) {
    final step = delayStep.inMilliseconds;
    final max = maxDelay.inMilliseconds;
    final steps = (delay.inMilliseconds.clamp(-max, max) / step).round();
    return Duration(milliseconds: steps * step);
  }

  /// The subtitle showing, if the server doesn't draw it into the picture: only such a subtitle
  /// can show earlier or later.
  PlaybackTrack? get movableSubtitle {
    final track = _track(subtitles, _subtitleIndex);
    return track?.place is InPicture ? null : track;
  }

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
  /// null plays the original. The choice holds for every item until the app closes, and ends a
  /// conversion for a slow device.
  Future<void> chooseQuality(int? bitrate) async {
    if (bitrate == mediaServers.maxBitrate && !_converting) {
      return;
    }
    _converting = false;
    mediaServers.maxBitrate = bitrate;
    if (_playback == null) {
      notifyListeners();
      return;
    }
    await _again(audioIndex: _audioIndex, subtitleIndex: _subtitleIndex);
  }

  /// Plays the item from its file [id] from here on, in a new session at its place, with the tracks
  /// that one starts with: another file numbers its own.
  Future<void> chooseVersion(String id) async {
    if (_opening || id == _playback?.sourceId) {
      return;
    }
    await _open(position, sourceId: id);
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
    _frameCheck?.cancel();
    _closePreview();
    previewShown.dispose();
    engine.status.removeListener(_onStatus);
    _reports?.stop(position);
    unawaited(engine.dispose());
    super.dispose();
  }
}
