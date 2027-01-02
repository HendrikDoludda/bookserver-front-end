import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// The book server's own movies and shows, for the screens and the player the media servers have.
/// It sends each file as it is where the device and the connection take it, and converts it
/// where they don't. Every request goes out with [_session]'s token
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

  // Each playback says whether its own item is converted.
  @override
  bool get converts => true;

  @override
  bool get hasRatings => true;

  @override
  bool get hasScores => true;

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
  Future<MediaFilterValues> filterValues(MediaLibrary library) =>
      _ask((api, token) => api.filterValues(token, int.parse(library.id)));

  @override
  Future<List<MediaCollection>> collections(MediaLibrary library) =>
      _ask((api, token) => api.collections(token, int.parse(library.id)));

  @override
  Future<List<MediaItem>> collectionItems(MediaCollection collection) => _ask(
    (api, token) => api.collectionItems(token, int.parse(collection.id)),
  );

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
    final file = _preferred(found.files, null);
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
            source: RatingSource.values.asNameMap()[about?.source],
          ),
      ],
      scores: found.scores,
      premiered: found.premiered,
      endYear: about?.endedOn?.year,
      status: about?.status,
      people: about?.people ?? const [],
      source: about?.source,
      entryId: about?.entryId,
      imdbId: about?.imdbId,
      collections: found.collections,
      chapters: file?.chapters ?? const [],
      file: file == null ? null : _describe(file),
      trailers: [
        for (final trailer in found.trailers)
          MediaItem(
            id: '${item.id}$_trailers${trailer.file.id}',
            kind: MediaItemKind.trailer,
            title: trailer.name,
            showTitle: found.item.title,
            length: trailer.file.length,
          ),
      ],
    );
  }

  /// Stands in a trailer's id between that of its movie or show and its file's.
  static const _trailers = '/trailers/';

  /// What [item] can be played from, the best picture first.
  Future<List<VideoFile>> _filesOf(MediaItem item) async {
    if (item.kind != MediaItemKind.trailer) {
      return (await _ask((api, token) => api.details(token, item.id))).files;
    }
    final [of, file] = item.id.split(_trailers);
    final found = await _ask((api, token) => api.details(token, of));
    return [
      for (final trailer in found.trailers)
        if ('${trailer.file.id}' == file) trailer.file,
    ];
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
    final files = await _filesOf(item);
    final file =
        files.where((file) => '${file.id}' == sourceId).firstOrNull ??
        _preferred(files, maxBitrate) ??
        (throw const MediaServerRefusedPlayback(null));
    final sounds = _inside(file, VideoTrackKind.audio);
    final heard = sounds.where(_isHeard).firstOrNull;
    var sound =
        sounds.where((track) => track.id == audioIndex).firstOrNull ??
        _sound(sounds);
    // A session that names its sound goes on from an earlier one, where no subtitle is a choice.
    final subtitleId = audioIndex != null || subtitleIndex != null
        ? subtitleIndex
        : file.tracks
              .where(
                (track) =>
                    track.kind == VideoTrackKind.subtitle &&
                    track.isForced &&
                    track.language != null &&
                    track.language == sound?.language &&
                    _isShown(track),
              )
              .firstOrNull
              ?.id;
    Future<VideoStart> started() => _played(
      (api, token) => api.play(
        token,
        file.id,
        capabilities: _capabilities,
        audioId: sound?.id,
        // A file that no longer has it would be refused as a whole.
        subtitleId: file.tracks.any((track) => track.id == subtitleId)
            ? subtitleId
            : null,
        maxBitrate: maxBitrate,
        convert: convert,
      ),
    );
    var answer = await started();
    if (answer.unmet.contains(ConversionReason.audio) && heard != null) {
      sound = heard;
      answer = await started();
    }
    final streamId = answer.streamId;
    final subtitles = _subtitles(file, answer);
    return Playback(
      itemId: item.id,
      origin: _server,
      path: streamId == null
          ? videoFilePath(file.id)
          : convertedStreamPath(streamId),
      headers: const {},
      transcoding: streamId != null,
      converts: answer.convertsPicture,
      conversionReasons: answer.reasons,
      sessionId: streamId ?? newMediaId(),
      sourceId: '${file.id}',
      length: file.length,
      audio: _audio(sounds, sound, answer),
      subtitles: subtitles,
      audioIndex: sound?.id,
      subtitleIndex: subtitles
          .where((track) => track.index == subtitleId)
          .firstOrNull
          ?.index,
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

  /// [call], which the server answers only once it has looked into the file.
  Future<T> _played<T>(
    Future<T> Function(VideoApi api, String token) call,
  ) async {
    try {
      return await _session.authorized(
        (api, token) =>
            call(VideoApi(api.withTimeout(conversionTimeout)), token),
      );
    } on ApiException catch (error) {
      if (error.key == 'video_not_converted') {
        throw MediaServerRefusedPlayback(error.key);
      }
      rethrow;
    }
  }

  /// How long the server may take to begin a converted stream, or to have a part of it ready: it
  /// gives up itself after a minute at most.
  static const conversionTimeout = Duration(seconds: 65);

  /// The file to play when nobody chose: the first, which has the best picture, that fits under
  /// [maxBitrate] and that this device plays with sound, else with a picture, else the first.
  VideoFile? _preferred(List<VideoFile> files, int? maxBitrate) {
    bool fits(VideoFile file) =>
        maxBitrate == null ||
        switch (file.bitrate) {
          final bitrate? => bitrate <= maxBitrate,
          null => false,
        };
    bool plays(VideoFile file) =>
        _showsPicture(file) && _hasPlayableSound(file);
    return files.where((file) => fits(file) && plays(file)).firstOrNull ??
        files.where(plays).firstOrNull ??
        files.where(_showsPicture).firstOrNull ??
        files.firstOrNull;
  }

  /// The sound to play when nobody chose: the default one, or another in its language that this
  /// device decodes, as a disc's lossless sound has one beside it.
  VideoTrack? _sound(List<VideoTrack> sounds) {
    final first =
        sounds.where((track) => track.isDefault).firstOrNull ??
        sounds.firstOrNull;
    if (first == null || _isHeard(first)) {
      return first;
    }
    return sounds
            .where(
              (track) =>
                  _isHeard(track) &&
                  track.language == first.language &&
                  !_commentary.hasMatch(track.title ?? ''),
            )
            .firstOrNull ??
        first;
  }

  static final _commentary = RegExp('[ck]omment', caseSensitive: false);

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

  /// Whether the device shows [subtitle] itself.
  bool _isShown(VideoTrack subtitle) => subtitle.streamIndex == null
      ? _capabilities.subtitleFiles.contains(subtitle.codec)
      : _capabilities.subtitlesInside.contains(subtitleFormat(subtitle.codec));

  /// [sounds] as the session [answer] plays them, of which [playing] is the one it starts with.
  /// One the device doesn't decode is there if the server converts it, or if it is all there is.
  List<PlaybackTrack> _audio(
    List<VideoTrack> sounds,
    VideoTrack? playing,
    VideoStart answer,
  ) {
    final anyHeard = sounds.any(_isHeard);
    return [
      for (final (order, sound) in sounds.indexed)
        if (answer.streamId != null)
          // A converted stream has one sound.
          _shown(
            sound,
            sound == playing ? const InStream(1) : const NewSession(),
          )
        else if (_isHeard(sound) || sound == playing)
          _shown(sound, InStream(order + 1))
        else if (answer.convertsSound)
          _shown(sound, const NewSession())
        else if (!anyHeard)
          _shown(sound, InStream(order + 1)),
    ];
  }

  /// [file]'s subtitles that the session [answer] shows, or one the server draws into the picture.
  List<PlaybackTrack> _subtitles(VideoFile file, VideoStart answer) => [
    for (final (order, subtitle) in _inside(
      file,
      VideoTrackKind.subtitle,
    ).indexed)
      if (_subtitlePlace(subtitle, order, answer) case final place?)
        _shown(subtitle, place),
    for (final subtitle in file.tracks)
      if (subtitle.kind == VideoTrackKind.subtitle &&
          subtitle.streamIndex == null &&
          _isShown(subtitle))
        _shown(subtitle, SubtitleFile(subtitleFilePath(subtitle.id))),
  ];

  /// Where [subtitle] is, the file's subtitle number [order] from 0; null for nowhere.
  TrackPlace? _subtitlePlace(
    VideoTrack subtitle,
    int order,
    VideoStart answer,
  ) {
    if (subtitle.id == answer.drawnSubtitle) {
      return const InPicture();
    }
    if (answer.streamId == null) {
      if (_isShown(subtitle)) {
        return InStream(order + 1);
      }
    } else if (answer.subtitles.indexOf(subtitle.id) case final at
        when at >= 0) {
      return InStream(at + 1);
    }
    return answer.convertsPicture && isPictureSubtitle(subtitle.codec)
        ? const NewSession()
        : null;
  }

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

  /// Keeps the user's place, except in a trailer; the server makes the end of it a watched mark.
  @override
  Future<void> report(
    Playback playback,
    PlaybackEvent event,
    Duration position,
  ) async {
    // Nothing is reached yet as it starts, and a place of 0 would clear the one kept.
    if (event == PlaybackEvent.started ||
        position <= Duration.zero ||
        playback.itemId.contains(_trailers)) {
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
  Future<void> stopTranscode(Playback playback) =>
      _ask((api, token) => api.stop(token, playback.sessionId));

  @override
  Future<http.StreamedResponse> fetch(
    Playback playback,
    String method,
    String path, {
    String? range,
    Future<void>? abort,
  }) => _session.authorized(
    (api, token) =>
        (playback.transcoding ? api.withTimeout(conversionTimeout) : api)
            .stream(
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
