import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:flutter/foundation.dart' show immutable;

/// What kind of stream a [VideoTrack] is.
enum VideoTrackKind { video, audio, subtitle }

/// A track of a video file, in it or in a file beside it, as ffprobe described it to the server.
@immutable
class VideoTrack {
  const VideoTrack({
    required this.id,
    required this.kind,
    required this.codec,
    this.streamIndex,
    this.language,
    this.title,
    this.width,
    this.height,
    this.hdr,
    this.channels,
    this.isDefault = false,
    this.isForced = false,
    this.isHearingImpaired = false,
  });

  final int id;
  final VideoTrackKind kind;

  /// By FFmpeg's name for it.
  final String codec;

  /// Its place among all streams of the file; null for a subtitle in a file of its own.
  final int? streamIndex;

  /// A two-letter code where one exists, else a three-letter one.
  final String? language;
  final String? title;
  final int? width;
  final int? height;

  /// A picture's high dynamic range, as players name it; null for none.
  final String? hdr;
  final int? channels;
  final bool isDefault;
  final bool isForced;
  final bool isHearingImpaired;
}

/// One of the files of a movie or an episode.
@immutable
class VideoFile {
  const VideoFile({
    required this.id,
    required this.container,
    required this.tracks,
    this.version,
    this.length,
    this.bitrate,
    this.chapters = const [],
  });

  final int id;

  /// What sets it apart from the item's other files, as its name says it; null for nothing.
  final String? version;
  final String container;
  final Duration? length;
  final int? bitrate;
  final List<VideoTrack> tracks;
  final List<MediaChapter> chapters;
}

/// A movie, a show or an episode on its own: with its files, the best picture first, unless it is
/// a show.
@immutable
class VideoDetails {
  const VideoDetails({
    required this.item,
    this.files = const [],
    this.premiered,
  });

  final MediaItem item;
  final List<VideoFile> files;

  /// The day an episode named by its date aired, at midnight UTC.
  final DateTime? premiered;
}

/// What a search finds among the book server's movies and shows.
@immutable
class VideoSearchResults {
  const VideoSearchResults({
    this.movies = const [],
    this.shows = const [],
    this.episodes = const [],
  });

  final List<MediaItem> movies;
  final List<MediaItem> shows;
  final List<MediaItem> episodes;

  bool get isEmpty => movies.isEmpty && shows.isEmpty && episodes.isEmpty;
}

/// The path of video file [fileId] on the server.
String videoFilePath(int fileId) => '$_root/files/$fileId/file';

/// The path of the subtitle file that track [trackId] is.
String subtitleFilePath(int trackId) => '$_root/subtitles/$trackId/file';

/// Where every path of the book server's own video starts.
const videoRoot = '$_root/';
const _root = '/api/v1/video';

/// The book server's own movies and shows. An item's id is its path under [videoRoot], such as
/// `movies/5`: the server numbers movies, shows, seasons and episodes each on their own.
class VideoApi {
  const VideoApi(this._client);

  final ApiClient _client;

  /// Library [libraryId]'s movies or shows, whichever [kind] says it holds.
  Future<List<MediaItem>> items(
    String sessionToken,
    int libraryId,
    MediaLibraryKind kind, {
    MediaListing listing = const MediaListing(),
  }) {
    final path = Uri(
      path: '$_root/libraries/$libraryId/${kind.name}',
      queryParameters: {
        'sort': switch (listing.order.forKind(kind, hasRatings: false)) {
          MediaOrder.name => 'title',
          MediaOrder.year => 'year',
          MediaOrder.latestEpisode => 'latest_episode',
          MediaOrder.added || MediaOrder.rating => 'added',
        },
        'direction': listing.descending ? 'desc' : 'asc',
        if (listing.watched != WatchedFilter.all)
          'watched': '${listing.watched == WatchedFilter.watched}',
      },
    ).toString();
    return _list(path, sessionToken, switch (kind) {
      MediaLibraryKind.movies => movieFrom,
      MediaLibraryKind.shows => showFrom,
    });
  }

  /// A movie, a show or an episode, by its id.
  Future<VideoDetails> details(String sessionToken, String itemId) async {
    final json = await _client.getJson(_pathOf(itemId), bearer: sessionToken);
    final item = switch (itemId.split('/').first) {
      'movies' => movieFrom(json),
      'shows' => showFrom(json),
      'episodes' => episodeFrom(json),
      _ => throw const FormatException('A season has no details.'),
    };
    return VideoDetails(
      item: item,
      files: switch (json) {
        {'files': final List<Object?> files} => [
          for (final file in files) _file(file),
        ],
        _ => const [],
      },
      premiered: switch (json) {
        {'aired_on': final String day} => DateTime.tryParse('${day}T00:00:00Z'),
        _ => null,
      },
    );
  }

  /// A show's seasons, the specials first.
  Future<List<MediaItem>> seasons(String sessionToken, String showId) =>
      _list('${_pathOf(showId)}/seasons', sessionToken, seasonFrom);

  /// The episodes of a season, or of a whole show.
  Future<List<MediaItem>> episodes(String sessionToken, String itemId) =>
      _list('${_pathOf(itemId)}/episodes', sessionToken, episodeFrom);

  /// The episode the user goes on with in a show; null before the first and after the last.
  Future<MediaItem?> nextEpisode(String sessionToken, String showId) async {
    final json = await _client.getJson(
      '${_pathOf(showId)}/next_episode',
      bearer: sessionToken,
    );
    return json == null ? null : episodeFrom(json);
  }

  /// The movies and episodes the user goes on with, the latest first.
  Future<List<MediaItem>> continueWatching(String sessionToken) => _list(
    '$_root/continue_watching',
    sessionToken,
    (entry) => switch (entry) {
      {'kind': 'movie'} => movieFrom(entry),
      {'kind': 'episode'} => episodeFrom(entry),
      _ => throw const FormatException('Neither a movie nor an episode.'),
    },
  );

  /// What [query]'s words find. Refused with `invalid_request` for a query of no or more than 200
  /// characters once trimmed.
  Future<VideoSearchResults> search(String query, String sessionToken) async {
    final json = await _client.getJson(
      Uri(path: '$_root/search', queryParameters: {'query': query}).toString(),
      bearer: sessionToken,
    );
    if (json case {
      'movies': final List<Object?> movies,
      'shows': final List<Object?> shows,
      'episodes': final List<Object?> episodes,
    }) {
      return VideoSearchResults(
        movies: [for (final one in movies) movieFrom(one)],
        shows: [for (final one in shows) showFrom(one)],
        episodes: [for (final one in episodes) episodeFrom(one)],
      );
    }
    throw const FormatException('Not a video search answer.');
  }

  /// Tells the server where the user is in a movie or an episode, in its file [fileId]; the server
  /// decides what of it counts.
  Future<void> setPosition(
    String sessionToken,
    String itemId,
    Duration position, {
    int? fileId,
  }) => _client.patchJson(
    '${_pathOf(itemId)}/progress',
    body: {'position_ms': position.inMilliseconds, 'file_id': ?fileId},
    bearer: sessionToken,
  );

  /// Marks an item watched or not; a show or a season, every episode of it.
  Future<void> setWatched(
    String sessionToken,
    String itemId, {
    required bool watched,
  }) => _client.patchJson(
    '${_pathOf(itemId)}/progress',
    body: {'watched': watched},
    bearer: sessionToken,
  );

  Future<List<MediaItem>> _list(
    String path,
    String sessionToken,
    MediaItem Function(Object? entry) read,
  ) async {
    final json = await _client.getJson(path, bearer: sessionToken);
    if (json is! List<Object?>) {
      throw const FormatException('Not a list of videos.');
    }
    return [for (final entry in json) read(entry)];
  }
}

final _itemId = RegExp(r'^(movies|shows|seasons|episodes)/\d+$');

/// The path of an item. Its id can come from another member of a watch room, and must not lead a
/// request anywhere else.
String _pathOf(String itemId) => _itemId.hasMatch(itemId)
    ? '$_root/$itemId'
    : throw const FormatException('Not a video item.');

MediaItem movieFrom(Object? json) => switch (json) {
  {
    'id': final int id,
    'title': final String title,
    'year': final int? year,
    'has_poster': final bool hasPoster,
    'has_backdrop': final bool hasBackdrop,
  } =>
    _watchable(
      json,
      id: 'movies/$id',
      kind: MediaItemKind.movie,
      title: title,
      year: year,
      image: hasPoster ? '$_root/movies/$id/poster' : null,
      backdrop: hasBackdrop ? '$_root/movies/$id/backdrop' : null,
    ),
  _ => throw const FormatException('Not a movie.'),
};

MediaItem showFrom(Object? json) => switch (json) {
  {
    'id': final int id,
    'title': final String title,
    'year': final int? year,
    'has_poster': final bool hasPoster,
    'has_backdrop': final bool hasBackdrop,
    'episode_count': final int episodes,
    'watched_count': final int watched,
  } =>
    MediaItem(
      id: 'shows/$id',
      kind: MediaItemKind.show,
      title: title,
      year: year,
      played: episodes > 0 && watched == episodes,
      watched: watched,
      episodes: episodes,
      image: hasPoster ? '$_root/shows/$id/poster' : null,
      backdrop: hasBackdrop ? '$_root/shows/$id/backdrop' : null,
    ),
  _ => throw const FormatException('Not a show.'),
};

MediaItem seasonFrom(Object? json) => switch (json) {
  {
    'id': final int id,
    'show': final Object show,
    'number': final int number,
    'has_poster': final bool hasPoster,
    'episode_count': final int episodes,
    'watched_count': final int watched,
  } =>
    MediaItem(
      id: 'seasons/$id',
      kind: MediaItemKind.season,
      title: '',
      number: number,
      showId: _showOf(show).id,
      showTitle: _showOf(show).title,
      played: episodes > 0 && watched == episodes,
      watched: watched,
      episodes: episodes,
      image: hasPoster ? '$_root/seasons/$id/poster' : _showOf(show).poster,
    ),
  _ => throw const FormatException('Not a season.'),
};

/// An episode without a title but with the day it aired goes by that day.
MediaItem episodeFrom(Object? json) => switch (json) {
  {
    'id': final int id,
    'show': final Object show,
    'season_number': final int season,
    'number': final int? number,
    'aired_on': final String? airedOn,
    'title': final String? title,
    'has_still': final bool hasStill,
    'file_ids': final List<Object?> files,
  } =>
    _watchable(
      json,
      id: 'episodes/$id',
      kind: MediaItemKind.episode,
      title: title ?? airedOn ?? '',
      number: number,
      season: season,
      showId: _showOf(show).id,
      showTitle: _showOf(show).title,
      image: hasStill ? '$_root/episodes/$id/still' : _showOf(show).backdrop,
      fileIds: [for (final file in files) '$file'],
    ),
  _ => throw const FormatException('Not an episode.'),
};

/// A movie or an episode, with its length and the user's place in it.
MediaItem _watchable(
  Object? json, {
  required String id,
  required MediaItemKind kind,
  required String title,
  int? year,
  int? number,
  int? season,
  String? showId,
  String? showTitle,
  String? image,
  String? backdrop,
  List<String> fileIds = const [],
}) => switch (json) {
  {
    'duration_ms': final int? length,
    'position_ms': final int? position,
    'watched': final bool watched,
  } =>
    MediaItem(
      id: id,
      kind: kind,
      title: title,
      year: year,
      number: number,
      season: season,
      showId: showId,
      showTitle: showTitle,
      length: _ms(length),
      position: _ms(position),
      // One watched again keeps its mark, and has a place to go on from like any other.
      played: watched && position == null,
      image: image,
      backdrop: backdrop,
      fileIds: fileIds,
    ),
  _ => throw const FormatException('Without the progress in it.'),
};

({String id, String title, String? poster, String? backdrop}) _showOf(
  Object json,
) => switch (json) {
  {
    'id': final int id,
    'title': final String title,
    'has_poster': final bool hasPoster,
    'has_backdrop': final bool hasBackdrop,
  } =>
    (
      id: 'shows/$id',
      title: title,
      poster: hasPoster ? '$_root/shows/$id/poster' : null,
      backdrop: hasBackdrop ? '$_root/shows/$id/backdrop' : null,
    ),
  _ => throw const FormatException('Not the show of an episode.'),
};

VideoFile _file(Object? json) => switch (json) {
  {
    'id': final int id,
    'version': final String? version,
    'container': final String container,
    'duration_ms': final int? length,
    'bitrate': final int? bitrate,
    'tracks': final List<Object?> tracks,
    'chapters': final List<Object?> chapters,
  } =>
    VideoFile(
      id: id,
      version: version,
      container: container,
      length: _ms(length),
      bitrate: bitrate,
      tracks: [for (final track in tracks) _track(track)],
      chapters: [
        for (final chapter in chapters)
          switch (chapter) {
            {'start_ms': final int start, 'title': final String? title} =>
              MediaChapter(
                start: Duration(milliseconds: start),
                title: title,
              ),
            _ => throw const FormatException('Not a chapter.'),
          },
      ],
    ),
  _ => throw const FormatException('Not a video file.'),
};

VideoTrack _track(Object? json) => switch (json) {
  {
    'id': final int id,
    'kind': final String kind && ('video' || 'audio' || 'subtitle'),
    'stream_index': final int? streamIndex,
    'codec': final String codec,
    'language': final String? language,
    'title': final String? title,
    'width': final int? width,
    'height': final int? height,
    'hdr': final String? hdr,
    'dolby_vision_profile': final int? dolbyVision,
    'channels': final int? channels,
    'is_default': final bool isDefault,
    'is_forced': final bool isForced,
    'is_hearing_impaired': final bool isHearingImpaired,
  } =>
    VideoTrack(
      id: id,
      kind: VideoTrackKind.values.byName(kind),
      streamIndex: streamIndex,
      codec: codec,
      language: language,
      title: title,
      width: width,
      height: height,
      hdr: dolbyVision != null
          ? 'Dolby Vision'
          : switch (hdr) {
              'hdr10' => 'HDR10',
              'hlg' => 'HLG',
              _ => null,
            },
      channels: channels,
      isDefault: isDefault,
      isForced: isForced,
      isHearingImpaired: isHearingImpaired,
    ),
  _ => throw const FormatException('Not a track.'),
};

Duration? _ms(int? ms) => ms == null ? null : Duration(milliseconds: ms);
