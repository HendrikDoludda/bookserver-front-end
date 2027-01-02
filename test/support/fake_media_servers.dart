import 'dart:convert';
import 'dart:typed_data';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:http/http.dart' as http;

import 'images.dart';

/// Stands in for the media servers' adapters: each record's server holds what [contentOf] gives
/// it. Keeps the token of each sign-out asked for, in the order asked, and answers it as
/// [answerSignOut] does — at once without it; keeps every other call in [calls].
class FakeMediaServers {
  FakeMediaServers({this.answerSignOut});

  final Future<void> Function(MediaServerRecord record)? answerSignOut;

  /// The tokens whose sessions the app asked to end, in the order asked.
  final signedOut = <String?>[];

  /// Every call but a sign-out, as `<record id> <call> <what it named>`.
  final calls = <String>[];

  /// The sessions started so far, on any server: each is `session-<its number>`.
  var _sessions = 0;

  final _content = <String, FakeMediaContent>{};

  /// What the server of record [id] holds; nothing until a test fills it.
  FakeMediaContent contentOf(String id) =>
      _content.putIfAbsent(id, FakeMediaContent.new);

  MediaServer connect(MediaServerRecord record) =>
      _FakeMediaServer(this, record);
}

/// What a fake media server holds and how it answers.
class FakeMediaContent {
  List<MediaLibrary> libraries = [];

  /// By library id.
  final items = <String, List<MediaItem>>{};

  /// By show id.
  final seasons = <String, List<MediaItem>>{};

  /// By season id.
  final episodes = <String, List<MediaItem>>{};

  /// By item id; an item without its own has just the item.
  final details = <String, MediaDetails>{};

  /// A show's next episode, by show id; a show without one has none.
  final nextUp = <String, MediaItem>{};

  /// What Continue watching lists, in order.
  var continueWatching = <MediaItem>[];

  /// What each library can be filtered by, by its id.
  final filterValues = <String, MediaFilterValues>{};

  /// Each library's collections, by its id.
  final collections = <String, List<MediaCollection>>{};

  /// Each collection's movies and shows, by its id.
  final collectionItems = <String, List<MediaItem>>{};

  /// What every call throws while set.
  Exception? failure;

  /// What one call throws, by the call as `calls` writes it without the record, such as
  /// `all episodes columbo`.
  final failures = <String, Exception>{};

  /// Holds every call until completed, when set.
  Future<void>? hold;

  /// The paths of the pictures it has; any other fails to load.
  final images = <String>{};

  /// The audio and the subtitle tracks of an item's sessions, by item id; a session starts with
  /// the first audio track and no subtitle unless asked for others.
  final audio = <String, List<PlaybackTrack>>{};
  final subtitles = <String, List<PlaybackTrack>>{};

  /// What a session's start throws while set.
  Exception? playbackFailure;

  /// Whether the server turns down converting an item for a slow device.
  var refusesConversion = false;

  /// What the server can do; all of it until a test says otherwise.
  var converts = true;

  /// What its sessions say of converting their own item; null where it speaks for all at once.
  bool? convertsItem;
  var hasRatings = true;
  var hasScores = false;

  /// The files an item can be played from, by item id; a session plays the first unless asked for
  /// another.
  final versions = <String, List<PlaybackVersion>>{};

  /// What the player fetches, by path: its text; any other path is a 404.
  final files = <String, String>{};
}

class _FakeMediaServer implements MediaServer {
  _FakeMediaServer(this._servers, this._record);

  final FakeMediaServers _servers;
  final MediaServerRecord _record;

  FakeMediaContent get _content => _servers.contentOf(_record.id);

  Future<T> _answer<T>(String call, T Function() answer) async {
    _servers.calls.add('${_record.id} $call');
    await _content.hold;
    if (_content.failure ?? _content.failures[call] case final failure?) {
      throw failure;
    }
    return answer();
  }

  @override
  bool get converts => _content.converts;

  @override
  bool get hasRatings => _content.hasRatings;

  @override
  bool get hasScores => _content.hasScores;

  @override
  Future<List<MediaLibrary>> libraries() =>
      _answer('libraries', () => _content.libraries);

  @override
  Future<List<MediaItem>> items(
    MediaLibrary library, {
    MediaListing listing = const MediaListing(),
  }) => _answer(
    [
      'items ${library.id}',
      if (listing != const MediaListing()) ...[
        'order=${listing.order.name}',
        if (listing.descending) 'descending',
        if (listing.watched != WatchedFilter.all) listing.watched.name,
        if (listing.genre case final genre?) 'genre=${genre.id}',
      ],
    ].join(' '),
    () => _content.items[library.id] ?? const [],
  );

  @override
  Future<MediaFilterValues> filterValues(MediaLibrary library) => _answer(
    'filters ${library.id}',
    () =>
        _content.filterValues[library.id] ??
        const MediaFilterValues(genres: []),
  );

  @override
  Future<List<MediaCollection>> collections(MediaLibrary library) => _answer(
    'collections ${library.id}',
    () => _content.collections[library.id] ?? const [],
  );

  @override
  Future<List<MediaItem>> collectionItems(MediaCollection collection) =>
      _answer(
        'collection ${collection.id}',
        () => _content.collectionItems[collection.id] ?? const [],
      );

  @override
  Future<List<MediaItem>> seasons(MediaItem show) => _answer(
    'seasons ${show.id}',
    () => _content.seasons[show.id] ?? const [],
  );

  @override
  Future<List<MediaItem>> episodes(MediaItem season) => _answer(
    'episodes ${season.id}',
    () => _content.episodes[season.id] ?? const [],
  );

  /// Its seasons' episodes, season by season.
  @override
  Future<List<MediaItem>> allEpisodes(MediaItem show) => _answer(
    'all episodes ${show.id}',
    () => [
      for (final season in _content.seasons[show.id] ?? const <MediaItem>[])
        ...?_content.episodes[season.id],
    ],
  );

  @override
  Future<MediaItem?> nextUp(MediaItem show) =>
      _answer('next up ${show.id}', () => _content.nextUp[show.id]);

  @override
  Future<List<MediaItem>> continueWatching() =>
      _answer('continue watching', () => _content.continueWatching);

  @override
  Future<void> setPlayed(MediaItem item, {required bool played}) =>
      _answer('${played ? 'played' : 'unplayed'} ${item.id}', () {});

  @override
  Future<MediaDetails> details(MediaItem item) => _answer(
    'details ${item.id}',
    () => _content.details[item.id] ?? MediaDetails(item: item),
  );

  @override
  Future<Playback> playback(
    MediaItem item, {
    int? maxBitrate,
    int? audioIndex,
    int? subtitleIndex,
    String? sourceId,
    Duration start = Duration.zero,
    bool convert = false,
  }) => _answer('playback ${item.id} bitrate=$maxBitrate audio=$audioIndex '
      'subtitle=$subtitleIndex source=$sourceId start=${start.inSeconds}'
      '${convert ? ' convert' : ''}', () {
    if (_content.playbackFailure case final failure?) {
      throw failure;
    }
    if (convert && _content.refusesConversion) {
      throw const MediaServerRefusedPlayback(null);
    }
    final audio = _content.audio[item.id] ?? const <PlaybackTrack>[];
    final subtitles = _content.subtitles[item.id] ?? const <PlaybackTrack>[];
    final chosenAudio = audioIndex ?? audio.firstOrNull?.index;
    // As a real server does: a track only a conversion carries takes one, which holds just the
    // audio asked for and draws an image subtitle into the picture.
    final converts =
        convert ||
        maxBitrate != null ||
        [
          ...audio.where((track) => track.index == chosenAudio),
          ...subtitles.where((track) => track.index == subtitleIndex),
        ].any((track) => track.place is NewSession);
    PlaybackTrack placed(PlaybackTrack track, TrackPlace place) =>
        PlaybackTrack(
          index: track.index,
          title: track.title,
          language: track.language,
          place: place,
          name: track.name,
          codec: track.codec,
          channels: track.channels,
          isDefault: track.isDefault,
          forced: track.forced,
          hearingImpaired: track.hearingImpaired,
          isExternal: track.isExternal,
        );
    final versions = _content.versions[item.id] ?? const <PlaybackVersion>[];
    final session = 'session-${++_servers._sessions}';
    return Playback(
      itemId: item.id,
      origin: _record.addresses.first,
      path:
          '/play/${item.id}/$session'
          '${maxBitrate == null ? '' : '?bitrate=$maxBitrate'}',
      headers: {'x-token': ?_record.token},
      transcoding: converts,
      converts: _content.convertsItem,
      conversionReasons: {
        if (convert) ConversionReason.device,
        if (converts && maxBitrate != null) ConversionReason.quality,
        if (converts &&
            audio.any(
              (track) =>
                  track.index == chosenAudio && track.place is NewSession,
            ))
          ConversionReason.audio,
        if (converts &&
            subtitles.any(
              (track) =>
                  track.index == subtitleIndex && track.place is NewSession,
            ))
          ConversionReason.subtitle,
      },
      sessionId: session,
      sourceId:
          versions.where((version) => version.id == sourceId).firstOrNull?.id ??
          versions.firstOrNull?.id ??
          'source-${item.id}',
      versions: versions,
      length: item.length,
      audio: converts
          ? [
              for (final track in audio)
                placed(
                  track,
                  track.index == chosenAudio
                      ? const InStream(1)
                      : const NewSession(),
                ),
            ]
          : audio,
      subtitles: converts
          ? [
              for (final track in subtitles)
                track.place is SubtitleFile
                    ? track
                    : placed(
                        track,
                        track.index == subtitleIndex
                            ? const InPicture()
                            : const NewSession(),
                      ),
            ]
          : subtitles,
      audioIndex: chosenAudio,
      subtitleIndex: subtitleIndex,
    );
  });

  @override
  Future<void> report(
    Playback playback,
    PlaybackEvent event,
    Duration position,
  ) => _answer(
    'report ${playback.sessionId} ${event.name} ${position.inSeconds}',
    () {},
  );

  @override
  Future<void> stopTranscode(Playback playback) =>
      _answer('stop ${playback.sessionId}', () {});

  @override
  Future<http.StreamedResponse> fetch(
    Playback playback,
    String method,
    String path, {
    String? range,
    Future<void>? abort,
  }) => _answer('fetch ${playback.sessionId} $method $path range=$range', () {
    final file = _content.files[path];
    final body = file == null || method == 'HEAD'
        ? const <int>[]
        : utf8.encode(file);
    return http.StreamedResponse(
      Stream.value(body),
      file == null ? 404 : 200,
      contentLength: file == null ? 0 : utf8.encode(file).length,
      headers: {'content-type': 'text/plain'},
    );
  });

  @override
  Future<Uint8List> image(String path, {required int width}) =>
      _answer('image $path', () {
        if (!_content.images.contains(path)) {
          throw const FormatException('No such picture');
        }
        return onePixelPng;
      });

  @override
  Future<void> signOut() async {
    _servers.signedOut.add(_record.accountToken ?? _record.token);
    await _servers.answerSignOut?.call(_record);
  }
}

/// A record of [kind] named [name], signed in with [token] — signed out without one.
MediaServerRecord mediaRecord(
  String id, {
  MediaServerKind kind = MediaServerKind.jellyfin,
  String name = 'Living room',
  String? token = 'token-1',
  String? accountToken,
  String? serverId,
}) => MediaServerRecord(
  id: id,
  kind: kind,
  name: name,
  serverId: serverId ?? 'server-$id',
  addresses: [Uri.parse('https://media-$id.example.net')],
  deviceId: 'device-$id',
  userId: kind == MediaServerKind.plex ? null : 'user-$id',
  token: token,
  accountToken: accountToken,
);
