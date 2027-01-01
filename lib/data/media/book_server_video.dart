import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// The book server's own movies and shows, for the screens and the player the media servers have.
/// It sends each file as it is and converts none. Every request goes out with [_session]'s token
/// of that moment: one lasts a quarter of an hour, a film longer.
class BookServerVideo implements MediaServer {
  BookServerVideo(
    this._session,
    this._server, {
    @visibleForTesting PlayerCapabilities? capabilities,
  }) : _capabilities = capabilities ?? capabilitiesFor(defaultTargetPlatform);

  final SessionController _session;

  /// The book server's origin.
  final Uri _server;
  final PlayerCapabilities _capabilities;

  Future<T> _ask<T>(Future<T> Function(VideoApi api, String token) call) =>
      _session.authorized((api, token) => call(VideoApi(api), token));

  @override
  bool get converts => false;

  @override
  bool get hasRatings => true;

  @override
  Future<List<MediaLibrary>> libraries() =>
      _session.authorized((api, token) async {
        final json = await api.getJson('/api/v1/libraries', bearer: token);
        if (json is! List<Object?>) {
          throw const FormatException('Not a list of libraries.');
        }
        return [
          for (final library in json)
            if (library case {
              'id': final int id,
              'name': final String name,
              'library_type': final String type && ('movies' || 'shows'),
            })
              MediaLibrary(
                id: '$id',
                name: name,
                kind: MediaLibraryKind.values.byName(type),
              ),
        ];
      });

  @override
  Future<List<MediaItem>> items(
    MediaLibrary library, {
    MediaListing listing = const MediaListing(),
  }) => _ask(
    (api, token) =>
        api.items(token, int.parse(library.id), library.kind, listing: listing),
  );

  @override
  Future<List<MediaGenre>> genres(MediaLibrary library) =>
      _ask((api, token) => api.genres(token, int.parse(library.id)));

  @override
  Future<List<MediaCollection>> collections(MediaLibrary library) async =>
      const [];

  @override
  Future<List<MediaItem>> collectionItems(MediaCollection collection) async =>
      const [];

  @override
  Future<List<MediaItem>> seasons(MediaItem show) =>
      _ask((api, token) => api.seasons(token, show.id));

  @override
  Future<List<MediaItem>> episodes(MediaItem season) =>
      _ask((api, token) => api.episodes(token, season.id));

  @override
  Future<List<MediaItem>> allEpisodes(MediaItem show) =>
      _ask((api, token) => api.episodes(token, show.id));

  @override
  Future<MediaItem?> nextUp(MediaItem show) =>
      _ask((api, token) => api.nextEpisode(token, show.id));

  @override
  Future<List<MediaItem>> continueWatching() =>
      _ask((api, token) => api.continueWatching(token));

  @override
  Future<void> setPlayed(MediaItem item, {required bool played}) =>
      _ask((api, token) => api.setWatched(token, item.id, watched: played));

  @override
  Future<MediaDetails> details(MediaItem item) async {
    final found = await _ask((api, token) => api.details(token, item.id));
    final file = _preferred(found.files);
    final about = found.about;
    return MediaDetails(
      item: found.item,
      summary: about?.overview,
      tagline: about?.tagline,
      genres: about?.genres ?? const [],
      studios: about?.studios ?? const [],
      contentRating: about?.contentRating,
      ratings: [
        if (found.rating case final score?)
          MediaRating(
            kind: RatingKind.audience,
            score: score,
            source: RatingSource.tmdb,
          ),
      ],
      premiered: found.premiered,
      endYear: about?.endedOn?.year,
      status: about?.status,
      people: about?.people ?? const [],
      source: about?.source,
      imdbId: about?.imdbId,
      chapters: file?.chapters ?? const [],
      file: file == null ? null : _describe(file),
    );
  }

  @override
  Future<Playback> playback(
    MediaItem item, {
    int? maxBitrate,
    int? audioIndex,
    int? subtitleIndex,
    String? sourceId,
    Duration start = Duration.zero,
    bool convert = false,
  }) async {
    if (convert) {
      throw const MediaServerRefusedPlayback(null);
    }
    final files = (await _ask((api, token) => api.details(token, item.id)))
        .files;
    final file =
        files.where((file) => '${file.id}' == sourceId).firstOrNull ??
        _preferred(files) ??
        (throw const MediaServerRefusedPlayback(null));
    final audio = _audio(file);
    final subtitles = _subtitles(file);
    final sound =
        audio.where((track) => track.index == audioIndex).firstOrNull ??
        audio.where((track) => track.isDefault).firstOrNull ??
        audio.firstOrNull;
    // A session that names its sound goes on from an earlier one, where no subtitle is a choice.
    final subtitle = audioIndex != null || subtitleIndex != null
        ? subtitles.where((track) => track.index == subtitleIndex).firstOrNull
        : subtitles
              .where(
                (track) =>
                    track.forced &&
                    track.language != null &&
                    track.language == sound?.language,
              )
              .firstOrNull;
    return Playback(
      itemId: item.id,
      origin: _server,
      path: videoFilePath(file.id),
      headers: const {},
      transcoding: false,
      sessionId: newMediaId(),
      sourceId: '${file.id}',
      length: file.length,
      audio: audio,
      subtitles: subtitles,
      audioIndex: sound?.index,
      subtitleIndex: subtitle?.index,
      versions: [
        for (final file in files)
          PlaybackVersion(
            id: '${file.id}',
            name: file.version,
            file: _describe(file),
            chapters: file.chapters,
          ),
      ],
    );
  }

  /// The file to play when nobody chose: the first, which has the best picture, that this device
  /// plays with sound, else with a picture, else the first.
  VideoFile? _preferred(List<VideoFile> files) =>
      files
          .where((file) => _showsPicture(file) && _hasPlayableSound(file))
          .firstOrNull ??
      files.where(_showsPicture).firstOrNull ??
      files.firstOrNull;

  bool _showsPicture(VideoFile file) => file.tracks
      .where((track) => track.kind == VideoTrackKind.video)
      .every((track) => _capabilities.videoCodecs.contains(track.codec));

  bool _hasPlayableSound(VideoFile file) {
    final sounds = _inside(file, VideoTrackKind.audio);
    return sounds.isEmpty || sounds.any(_isHeard);
  }

  bool _isHeard(VideoTrack sound) =>
      _capabilities.audioCodecs.contains(sound.codec);

  /// [file]'s streams of [kind], in the order libmpv counts them in.
  static List<VideoTrack> _inside(VideoFile file, VideoTrackKind kind) =>
      file.tracks
          .where((track) => track.kind == kind && track.streamIndex != null)
          .toList()
        ..sort((a, b) => a.streamIndex!.compareTo(b.streamIndex!));

  /// The sounds this device decodes, or every one when it decodes none.
  List<PlaybackTrack> _audio(VideoFile file) {
    final sounds = _inside(file, VideoTrackKind.audio);
    final anyHeard = sounds.any(_isHeard);
    return [
      for (final (order, sound) in sounds.indexed)
        if (!anyHeard || _isHeard(sound)) _shown(sound, InStream(order + 1)),
    ];
  }

  /// The subtitles this device shows: in the file, and in files of their own beside it.
  List<PlaybackTrack> _subtitles(VideoFile file) => [
    for (final (order, subtitle) in _inside(
      file,
      VideoTrackKind.subtitle,
    ).indexed)
      if (_capabilities.subtitlesInside.contains(
        _subtitleFormats[subtitle.codec] ?? subtitle.codec,
      ))
        _shown(subtitle, InStream(order + 1)),
    for (final subtitle in file.tracks)
      if (subtitle.kind == VideoTrackKind.subtitle &&
          subtitle.streamIndex == null &&
          _capabilities.subtitleFiles.contains(subtitle.codec))
        _shown(subtitle, SubtitleFile(subtitleFilePath(subtitle.id))),
  ];

  static PlaybackTrack _shown(VideoTrack track, TrackPlace place) =>
      PlaybackTrack(
        index: track.id,
        title: track.title ?? track.language ?? track.codec,
        language: track.language,
        place: place,
        name: track.title,
        codec: track.codec,
        channels: track.channels,
        isDefault: track.isDefault,
        forced: track.isForced,
        hearingImpaired: track.isHearingImpaired,
        isExternal: place is SubtitleFile,
      );

  static MediaFile _describe(VideoFile file) {
    final picture = file.tracks
        .where((track) => track.kind == VideoTrackKind.video)
        .firstOrNull;
    final sounds = _inside(file, VideoTrackKind.audio);
    final sound =
        sounds.where((track) => track.isDefault).firstOrNull ??
        sounds.firstOrNull;
    return MediaFile(
      container: file.container,
      videoCodec: picture?.codec,
      width: picture?.width,
      height: picture?.height,
      hdr: picture?.hdr,
      bitrate: file.bitrate,
      audioCodec: sound?.codec,
      channels: sound?.channels,
      audioLanguages: {for (final sound in sounds) ?sound.language}.toList(),
    );
  }

  /// Keeps the user's place; the server makes the end of it a watched mark.
  @override
  Future<void> report(
    Playback playback,
    PlaybackEvent event,
    Duration position,
  ) async {
    // Nothing is reached yet as it starts, and a place of 0 would clear the one kept.
    if (event == PlaybackEvent.started || position <= Duration.zero) {
      return;
    }
    await _ask(
      (api, token) => api.setPosition(
        token,
        playback.itemId,
        position,
        fileId: switch (playback.sourceId) {
          final id? => int.tryParse(id),
          null => null,
        },
      ),
    );
  }

  @override
  Future<void> stopTranscode(Playback playback) async {}

  @override
  Future<http.StreamedResponse> fetch(
    Playback playback,
    String method,
    String path, {
    String? range,
    Future<void>? abort,
  }) => _session.authorized(
    (api, token) => api.stream(
      _own(path),
      method: method,
      bearer: token,
      headers: {
        // The player gets the length the server states, which a packed answer would outgrow.
        'accept-encoding': 'identity',
        'range': ?range,
      },
      abort: abort,
    ),
  );

  /// As it lies in the folder: the server sends its pictures in their own size.
  @override
  Future<Uint8List> image(String path, {required int width}) => _session
      .authorized((api, token) => api.getBytes(_own(path), bearer: token));

  /// [path], which goes out with the session's token, if it is one of the book server's video.
  static String _own(String path) => path.startsWith(videoRoot)
      ? path
      : throw const FormatException('Not a path of the own video.');

  @override
  Future<void> signOut() async {}
}

/// The names `PlayerCapabilities` has for picture subtitles, by FFmpeg's.
const _subtitleFormats = {
  'hdmv_pgs_subtitle': 'pgssub',
  'dvd_subtitle': 'dvdsub',
  'dvb_subtitle': 'dvbsub',
};
