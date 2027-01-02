import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/online_pass.dart';
import 'package:bookserver/data/scores.dart';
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

/// A trailer of a movie or a show, [name] being its file's.
typedef VideoTrailer = ({String name, VideoFile file});

/// A movie, a show or an episode on its own: with its files, the best picture first, unless it is
/// a show, and what its online source says of it.
@immutable
class VideoDetails {
  const VideoDetails({
    required this.item,
    this.files = const [],
    this.premiered,
    this.rating,
    this.scores,
    this.about,
    this.collections = const [],
    this.trailers = const [],
  });

  final MediaItem item;
  final List<VideoFile> files;

  /// The day it came out or aired, at midnight UTC.
  final DateTime? premiered;

  /// Its online source's, from 0 to 10, once enough people gave one.
  final double? rating;

  /// The users' own; null for an episode.
  final Scores? scores;

  /// Null while it is matched to no entry of an online source.
  final VideoAbout? about;

  /// Those it is in, by name; none for an episode.
  final List<MediaCollection> collections;

  /// By name; none for an episode, and from a server older than them.
  final List<VideoTrailer> trailers;
}

/// A collection an admin may put a movie or a show in.
@immutable
class CollectionChoice {
  const CollectionChoice({
    required this.id,
    required this.name,
    required this.contains,
  });

  final int id;
  final String name;

  /// Whether the movie or the show is in it.
  final bool contains;
}

/// What the online source [source] says of a movie, a show or an episode.
@immutable
class VideoAbout {
  const VideoAbout({
    required this.source,
    this.entryId,
    this.overview,
    this.tagline,
    this.contentRating,
    this.imdbId,
    this.endedOn,
    this.status,
    this.studios = const [],
    this.genres = const [],
    this.people = const [],
  });

  final String source;

  /// The title's number there; null for an episode.
  final int? entryId;
  final String? overview;
  final String? tagline;
  final String? contentRating;
  final String? imdbId;

  /// The day a show's last episode aired, once it ended.
  final DateTime? endedOn;
  final ShowStatus? status;
  final List<String> studios;
  final List<String> genres;
  final List<MediaPerson> people;
}

/// An entry of the online source [source] that may be a movie's or a show's.
@immutable
class VideoCandidate {
  const VideoCandidate({
    required this.source,
    required this.entryId,
    required this.title,
    this.originalTitle,
    this.year,
    this.overview,
    this.posterUrl,
  });

  final String source;

  /// Its number there.
  final int entryId;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? overview;

  /// At the source's own image host.
  final String? posterUrl;
}

/// What the online source found for a movie or a show, best first, and what it was searched for.
@immutable
class VideoCandidates {
  const VideoCandidates({required this.query, required this.candidates});

  final String query;
  final List<VideoCandidate> candidates;
}

/// How the details of movies and shows are looked up.
@immutable
class VideoDetailsSettings {
  const VideoDetailsSettings({
    required this.language,
    required this.tvmaze,
    required this.showsFrom,
  });

  /// What TMDB's details are fetched in, such as `de` or `pt-BR`.
  final String language;

  /// Whether TVmaze is asked for the shows TMDB has no certain entry for.
  final bool tvmaze;

  /// The sources that can be asked for a show now, in the order the server asks them.
  final List<String> showsFrom;
}

/// A movie or a show that is matched to no entry of an online source.
@immutable
class UnmatchedVideo {
  const UnmatchedVideo({required this.item, required this.leftAlone});

  final MediaItem item;

  /// An admin forgot its details, so no pass looks it up.
  final bool leftAlone;
}

/// How the book server has a file played.
@immutable
class VideoStart {
  const VideoStart({
    required this.streamId,
    required this.reasons,
    required this.unmet,
    required this.convertsPicture,
    required this.convertsSound,
    required this.subtitles,
    this.drawnSubtitle,
  });

  /// The converted stream's id; null for the file as it is.
  final String? streamId;

  /// Why it is converted.
  final Set<ConversionReason> reasons;

  /// What doesn't suit the device or the connection, and the server doesn't convert.
  final Set<ConversionReason> unmet;

  /// Whether the server converts the file's picture, asked for or not.
  final bool convertsPicture;

  /// Whether it converts a sound of the file the device doesn't decode.
  final bool convertsSound;

  /// The ids of the subtitle tracks inside the converted stream, in their order there.
  final List<int> subtitles;

  /// The id of the subtitle track drawn into its picture.
  final int? drawnSubtitle;
}

/// Whose picture the server converts; the names are the server's.
enum ConvertedPictures { off, hd, all }

/// What an admin sets about converting, and what the server's computer can do.
@immutable
class ConversionSettings {
  const ConversionSettings({
    required this.pictures,
    required this.atOnce,
    required this.encoder,
    required this.convertsHdr,
  });

  final ConvertedPictures pictures;

  /// How many pictures are converted at a time.
  final int atOnce;

  /// What converts them, by the server's name, such as `nvenc`, or `software` for the processor;
  /// null on a server that converts nothing.
  final String? encoder;
  final bool convertsHdr;
}

/// A movie or an episode the server converts at the moment.
@immutable
class RunningConversion {
  const RunningConversion({
    required this.id,
    required this.username,
    required this.title,
    required this.picture,
    required this.running,
    this.season,
    this.episode,
  });

  final String id;
  final String username;

  /// The movie's or the show's.
  final String title;
  final int? season;
  final int? episode;

  /// Whether its picture is converted, or only its sound.
  final bool picture;
  final Duration running;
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

/// A movie or a show someone is credited in, with every part they have in it.
@immutable
class PersonTitle {
  const PersonTitle({required this.item, required this.parts});

  final MediaItem item;
  final List<MediaPerson> parts;
}

/// A movie or a show the book server got lately.
@immutable
class AddedTitle {
  const AddedTitle({required this.item, this.newEpisodes});

  final MediaItem item;

  /// How many episodes a show got at the last; null for a movie.
  final int? newEpisodes;
}

/// Someone credited in the book server's movies and shows.
@immutable
class VideoPerson {
  const VideoPerson({
    required this.person,
    required this.titles,
    this.sameName = const [],
  });

  final MediaPerson person;

  /// The newest first.
  final List<PersonTitle> titles;

  /// The others of the same name: perhaps the same person, whom another source numbers apart.
  final List<MediaPerson> sameName;
}

/// The path of video file [fileId] on the server.
String videoFilePath(int fileId) => '$_root/files/$fileId/file';

/// The path of the subtitle file that track [trackId] is.
String subtitleFilePath(int trackId) => '$_root/subtitles/$trackId/file';

/// The path of the converted stream [streamId]; its parts lie beside it.
String convertedStreamPath(String streamId) =>
    '$_root/playbacks/$streamId/playlist.m3u8';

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
        'sort': switch (listing.order.forKind(kind)) {
          MediaOrder.name => 'title',
          MediaOrder.year => 'year',
          MediaOrder.latestEpisode => 'latest_episode',
          MediaOrder.added => 'added',
          MediaOrder.rating => 'rating',
          MediaOrder.myScore => 'my_score',
        },
        'direction': listing.descending ? 'desc' : 'asc',
        if (listing.watched != WatchedFilter.all)
          'watched': '${listing.watched == WatchedFilter.watched}',
        'genre': ?listing.genre?.id,
        'decade': ?listing.decade?.toString(),
        'resolution': ?listing.resolution?.serverName,
        'hdr': ?listing.hdr?.toString(),
        'audio_language': ?listing.audioLanguage,
      },
    ).toString();
    return _list(path, sessionToken, switch (kind) {
      MediaLibraryKind.movies => movieFrom,
      MediaLibraryKind.shows => showFrom,
    });
  }

  /// What library [libraryId]'s movies or shows can be filtered by.
  Future<MediaFilterValues> filterValues(
    String sessionToken,
    int libraryId,
  ) async {
    final json = await _client.getJson(
      '$_root/libraries/$libraryId/filters',
      bearer: sessionToken,
    );
    if (json case {
      'genres': final List<Object?> genres,
      'decades': final List<Object?> decades,
      'resolutions': final List<Object?> resolutions,
      'hdr': final bool hdr,
      'audio_languages': final List<Object?> languages,
    }) {
      return MediaFilterValues(
        genres: [
          for (final genre in genres)
            switch (genre) {
              {'id': final int id, 'name': final String name} => MediaGenre(
                id: '$id',
                name: name,
              ),
              _ => throw const FormatException('Not a genre.'),
            },
        ],
        decades: [for (final decade in decades) _filterValue(decade)],
        // One a later server tells apart can't be named here, so it isn't offered.
        resolutions: [
          for (final resolution in MediaResolution.values)
            if (resolutions.contains(resolution.serverName)) resolution,
        ],
        hdr: hdr,
        audioLanguages: [for (final code in languages) _filterValue(code)],
      );
    }
    throw const FormatException("Not a library's filters.");
  }

  static T _filterValue<T>(Object? value) => switch (value) {
    final T value => value,
    _ => throw const FormatException('Not a value to filter by.'),
  };

  /// A movie, a show or an episode, by its id.
  Future<VideoDetails> details(String sessionToken, String itemId) async {
    final json = await _client.getJson(_pathOf(itemId), bearer: sessionToken);
    return _details(itemId, json);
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

  /// The movies and shows on the user's plan to watch, the last added first.
  Future<List<MediaItem>> planned(String sessionToken) =>
      _list('$_root/planned', sessionToken, _movieOrShow);

  /// The movies and shows added last over all libraries but the sensitive ones, the newest first.
  Future<List<AddedTitle>> recentlyAdded(String sessionToken) => _list(
    '$_root/recently_added',
    sessionToken,
    (entry) => switch (entry) {
      {'new_episodes': final int? episodes} => AddedTitle(
        item: _movieOrShow(entry),
        newEpisodes: episodes,
      ),
      _ => throw const FormatException('Not a title added lately.'),
    },
  );

  /// The movies like the movie [itemId], or the shows like that show, the most alike first.
  Future<List<MediaItem>> similar(String sessionToken, String itemId) =>
      _list('${_pathOf(itemId)}/similar', sessionToken, _movieOrShow);

  /// The movies and shows suggested to the user by what they watched last and scored well.
  Future<List<MediaItem>> recommended(String sessionToken) =>
      _list('$_root/recommended', sessionToken, _movieOrShow);

  /// Puts the movie or the show [itemId] on the user's plan to watch, or takes it off; either is
  /// fine when it already is. The server takes it off by itself once the user watched it.
  Future<void> setPlanned(
    String sessionToken,
    String itemId, {
    required bool planned,
  }) async {
    final path = '${_pathOf(itemId)}/planned';
    if (planned) {
      await _client.putJson(path, bearer: sessionToken);
    } else {
      await _client.deleteJson(path, bearer: sessionToken);
    }
  }

  /// The collections of a library, by name.
  Future<List<MediaCollection>> collections(
    String sessionToken,
    int libraryId,
  ) async => _collections(
    await _client.getJson(
      '$_root/libraries/$libraryId/collections',
      bearer: sessionToken,
    ),
  );

  /// The movies and shows of the collection [id], by release.
  Future<List<MediaItem>> collectionItems(String sessionToken, int id) async {
    final json = await _client.getJson(
      '$_root/collections/$id',
      bearer: sessionToken,
    );
    return switch (json) {
      {'titles': final List<Object?> titles} => [
        for (final title in titles) _movieOrShow(title),
      ],
      _ => throw const FormatException('Not a collection.'),
    };
  }

  /// For admins: the collections the movie or the show [itemId] can be put in, by name.
  Future<List<CollectionChoice>> collectionChoices(
    String sessionToken,
    String itemId,
  ) async {
    final json = await _client.getJson(
      '${_pathOf(itemId)}/collections',
      bearer: sessionToken,
    );
    return switch (json) {
      final List<Object?> choices => [
        for (final choice in choices) _collectionChoice(choice),
      ],
      _ => throw const FormatException('Not a list of collections.'),
    };
  }

  /// For admins: makes the collection [name] in the library of [itemId], with [itemId] in it.
  /// Refused with `invalid_name`, as [renameCollection] is.
  Future<CollectionChoice> createCollection(
    String sessionToken,
    String itemId,
    String name,
  ) async => _collectionChoice(
    await _client.postJson(
      '${_pathOf(itemId)}/collections',
      body: {'name': name},
      bearer: sessionToken,
    ),
  );

  /// For admins: puts the movie or the show [itemId] in the collection [id], or takes it out;
  /// either is fine when it already is.
  Future<void> setInCollection(
    String sessionToken,
    String itemId,
    int id, {
    required bool contains,
  }) async {
    final path = '${_pathOf(itemId)}/collections/$id';
    if (contains) {
      await _client.putJson(path, bearer: sessionToken);
    } else {
      await _client.deleteJson(path, bearer: sessionToken);
    }
  }

  /// For admins: a collection made by hand is called [name] from now on.
  Future<void> renameCollection(String sessionToken, int id, String name) =>
      _client.patchJson(
        '$_root/collections/$id',
        body: {'name': name},
        bearer: sessionToken,
      );

  /// For admins: deletes a collection made by hand; its movies and shows stay.
  Future<void> deleteCollection(String sessionToken, int id) =>
      _client.deleteJson('$_root/collections/$id', bearer: sessionToken);

  /// The person [personId] with the movies and shows they are in.
  Future<VideoPerson> person(String sessionToken, int personId) async =>
      _personPage(
        await _client.getJson('$_root/people/$personId', bearer: sessionToken),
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

  /// Asks how a device that plays what [capabilities] list plays file [fileId], with the sound
  /// [audioId] and the subtitle [subtitleId], at most [maxBitrate] bits a second; a stream to
  /// convert starts with it. [convert] asks for a picture that is easy to decode.
  /// Refused with `video_not_converted` when the server doesn't convert that picture,
  /// `too_many_conversions`, `conversion_failed` and `conversion_drive_full`.
  Future<VideoStart> play(
    String sessionToken,
    int fileId, {
    required PlayerCapabilities capabilities,
    int? audioId,
    int? subtitleId,
    int? maxBitrate,
    bool convert = false,
  }) async => _start(
    await _client.postJson(
      '$_root/files/$fileId/playbacks',
      body: {
        'device': {
          'containers': {
            for (final container in capabilities.containers)
              ?_containers[container],
          }.toList(),
          'video_codecs': capabilities.videoCodecs,
          'audio_codecs': capabilities.audioCodecs,
          'subtitle_codecs': [
            for (final format in capabilities.subtitlesInside)
              _pictureSubtitles[format] ?? format,
          ],
        },
        'audio_track_id': audioId,
        'subtitle_track_id': subtitleId,
        'max_bitrate': maxBitrate,
        'convert': convert,
      },
      bearer: sessionToken,
    ),
  );

  /// Ends the converted stream [streamId].
  Future<void> stop(String sessionToken, String streamId) =>
      _client.deleteJson('$_root/playbacks/$streamId', bearer: sessionToken);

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

  /// Gives the movie or the show [itemId] the signed-in user's [score], 1 to 10, or takes theirs
  /// off when it is null, either fine when it already is; answers its scores as the server then
  /// has them.
  Future<Scores> setMyScore(
    String sessionToken,
    String itemId, {
    required int? score,
  }) async {
    final path = '${_pathOf(itemId)}/my_score';
    return scoresFrom(
      score == null
          ? await _client.deleteJson(path, bearer: sessionToken)
          : await _client.putJson(
              path,
              body: {'score': score},
              bearer: sessionToken,
            ),
    );
  }

  /// What [source] finds for the movie or the show [itemId]: for the title and the year of its
  /// files, or for [query]'s words. For admins, as every call below.
  Future<VideoCandidates> candidates(
    String sessionToken,
    String itemId, {
    required String source,
    String? query,
  }) async {
    final json = await _client.getJson(
      Uri(
        path: '${_pathOf(itemId)}/metadata/candidates',
        queryParameters: {'source': source, 'query': ?query},
      ).toString(),
      bearer: sessionToken,
    );
    return switch (json) {
      {
        'query': final String query,
        'candidates': final List<Object?> candidates,
      } =>
        VideoCandidates(
          query: query,
          candidates: [for (final one in candidates) _candidate(one)],
        ),
      _ => throw const FormatException('Not what a search found.'),
    };
  }

  /// Matches the movie or the show [itemId] to [entry].
  Future<void> chooseEntry(
    String sessionToken,
    String itemId,
    VideoCandidate entry,
  ) => _client.putJson(
    '${_pathOf(itemId)}/metadata_source',
    body: {'source': entry.source, 'entry_id': entry.entryId},
    bearer: sessionToken,
  );

  /// Forgets all the source said of the movie or the show [itemId]; no pass looks it up again.
  Future<void> forgetEntry(String sessionToken, String itemId) => _client
      .deleteJson('${_pathOf(itemId)}/metadata_source', bearer: sessionToken);

  /// The movies, then the shows, that are matched to no entry.
  Future<List<UnmatchedVideo>> unmatched(String sessionToken) async {
    final json = await _client.getJson(
      '$_root/metadata/unmatched',
      bearer: sessionToken,
    );
    if (json is! List<Object?>) {
      throw const FormatException('Not a list of unmatched titles.');
    }
    return [for (final one in json) _unmatched(one)];
  }

  /// Starts a pass that looks up every title without current details. Refused with
  /// `provider_key_missing` while no source can be asked and `metadata_scan_in_progress` while one runs.
  Future<OnlinePassStatus> startPass(String sessionToken) async =>
      OnlinePassStatus.fromJson(
        await _client.postJson('$_root/metadata/scan', bearer: sessionToken),
        counted: 'titles',
      );

  /// The pass that runs, and the last that ended.
  Future<OnlinePassStatus> passStatus(String sessionToken) async =>
      OnlinePassStatus.fromJson(
        await _client.getJson(
          '$_root/metadata/scan/status',
          bearer: sessionToken,
        ),
        counted: 'titles',
      );

  Future<VideoDetailsSettings> detailsSettings(String sessionToken) async =>
      _detailsSettings(
        await _client.getJson('$_root/metadata/settings', bearer: sessionToken),
      );

  /// Has TMDB's details fetched in [language] from now on, those already here again, and TVmaze
  /// asked or not; either starts a pass.
  Future<VideoDetailsSettings> setDetailsSettings(
    String sessionToken, {
    required String language,
    required bool tvmaze,
  }) async => _detailsSettings(
    await _client.putJson(
      '$_root/metadata/settings',
      body: {'language': language, 'tvmaze': tvmaze},
      bearer: sessionToken,
    ),
  );

  /// What is converted, and with what.
  Future<ConversionSettings> conversionSettings(String sessionToken) async =>
      _conversionSettings(
        await _client.getJson(
          '$_root/conversion_settings',
          bearer: sessionToken,
        ),
      );

  /// Has the server convert [pictures], [atOnce] at a time, from the next playback on.
  Future<ConversionSettings> setConversionSettings(
    String sessionToken, {
    required ConvertedPictures pictures,
    required int atOnce,
  }) async => _conversionSettings(
    await _client.putJson(
      '$_root/conversion_settings',
      body: {'pictures': pictures.name, 'at_once': atOnce},
      bearer: sessionToken,
    ),
  );

  /// What is converted at the moment, the longest first.
  Future<List<RunningConversion>> conversions(String sessionToken) async {
    final json = await _client.getJson(
      '$_root/conversions',
      bearer: sessionToken,
    );
    if (json is! List<Object?>) {
      throw const FormatException('Not a list of conversions.');
    }
    return [for (final one in json) _runningConversion(one)];
  }

  /// Ends the conversion [id], whoever watches it.
  Future<void> endConversion(String sessionToken, String id) =>
      _client.deleteJson('$_root/conversions/$id', bearer: sessionToken);

  static VideoDetailsSettings _detailsSettings(Object? json) => switch (json) {
    {
      'language': final String language,
      'tvmaze': final bool tvmaze,
      'shows_from': final List<Object?> showsFrom,
    } =>
      VideoDetailsSettings(
        language: language,
        tvmaze: tvmaze,
        showsFrom: [for (final source in showsFrom) '$source'],
      ),
    _ => throw const FormatException('Not the metadata settings.'),
  };

  Future<List<T>> _list<T>(
    String path,
    String sessionToken,
    T Function(Object? entry) read,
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

/// The path of a picture with its [tag], which is another one once the picture is: the app's image
/// cache then asks for it again. Null without a picture, which has no tag.
String? _picture(String path, String? tag) =>
    tag == null ? null : '$_root/$path?v=${Uri.encodeQueryComponent(tag)}';

MediaItem movieFrom(Object? json) => switch (json) {
  {
    'id': final int id,
    'title': final String title,
    'year': final int? year,
    'poster_tag': final String? poster,
    'backdrop_tag': final String? backdrop,
  } =>
    _watchable(
      json,
      id: 'movies/$id',
      kind: MediaItemKind.movie,
      title: title,
      year: year,
      image: _picture('movies/$id/poster', poster),
      backdrop: _picture('movies/$id/backdrop', backdrop),
    ),
  _ => throw const FormatException('Not a movie.'),
};

MediaItem showFrom(Object? json) => switch (json) {
  {
    'id': final int id,
    'title': final String title,
    'year': final int? year,
    'poster_tag': final String? poster,
    'backdrop_tag': final String? backdrop,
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
      image: _picture('shows/$id/poster', poster),
      backdrop: _picture('shows/$id/backdrop', backdrop),
      matched: _isMatched(json),
      planned: _isPlanned(json),
    ),
  _ => throw const FormatException('Not a show.'),
};

/// An entry of a list that holds both, by its `kind`.
MediaItem _movieOrShow(Object? json) => switch (json) {
  {'kind': 'movie'} => movieFrom(json),
  {'kind': 'show'} => showFrom(json),
  _ => throw const FormatException('Neither a movie nor a show.'),
};

List<MediaCollection> _collections(Object? json) => switch (json) {
  final List<Object?> collections => [
    for (final collection in collections)
      switch (collection) {
        {
          'id': final int id,
          'name': final String name,
          'by_hand': final bool byHand,
          'title_count': final int count,
          'poster_tag': final String? poster,
        } =>
          MediaCollection(
            id: '$id',
            title: name,
            count: count,
            image: _picture('collections/$id/poster', poster),
            byHand: byHand,
          ),
        _ => throw const FormatException('Not a collection.'),
      },
  ],
  _ => throw const FormatException('Not a list of collections.'),
};

CollectionChoice _collectionChoice(Object? json) => switch (json) {
  {
    'id': final int id,
    'name': final String name,
    'contains': final bool contains,
  } =>
    CollectionChoice(id: id, name: name, contains: contains),
  _ => throw const FormatException('Not a collection to choose.'),
};

MediaItem seasonFrom(Object? json) => switch (json) {
  {
    'id': final int id,
    'show': final Object show,
    'number': final int number,
    'title': final String? title,
    'poster_tag': final String? poster,
    'episode_count': final int episodes,
    'watched_count': final int watched,
  } =>
    MediaItem(
      id: 'seasons/$id',
      kind: MediaItemKind.season,
      title: title ?? '',
      number: number,
      showId: _showOf(show).id,
      showTitle: _showOf(show).title,
      played: episodes > 0 && watched == episodes,
      watched: watched,
      episodes: episodes,
      image: _picture('seasons/$id/poster', poster) ?? _showOf(show).poster,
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
    'still_tag': final String? still,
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
      image: _picture('episodes/$id/still', still) ?? _showOf(show).backdrop,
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
      matched: _isMatched(json),
      planned: _isPlanned(json),
    ),
  _ => throw const FormatException('Without the progress in it.'),
};

/// Null where the answer doesn't say: an episode's.
bool? _isPlanned(Object? json) => switch (json) {
  {'planned': final bool planned} => planned,
  _ => null,
};

/// Only an admin is told of a match, and only once there is one.
bool _isMatched(Object? json) => json is Map && json['matched'] != null;

({String id, String title, String? poster, String? backdrop}) _showOf(
  Object json,
) => switch (json) {
  {
    'id': final int id,
    'title': final String title,
    'poster_tag': final String? poster,
    'backdrop_tag': final String? backdrop,
  } =>
    (
      id: 'shows/$id',
      title: title,
      poster: _picture('shows/$id/poster', poster),
      backdrop: _picture('shows/$id/backdrop', backdrop),
    ),
  _ => throw const FormatException('Not the show of an episode.'),
};

/// The answer of the item [itemId] on its own.
VideoDetails _details(String itemId, Object? json) => VideoDetails(
  item: switch (itemId.split('/').first) {
    'movies' => movieFrom(json),
    'shows' => showFrom(json),
    'episodes' => episodeFrom(json),
    _ => throw const FormatException('A season has no details.'),
  },
  files: switch (json) {
    {'files': final List<Object?> files} => [
      for (final file in files) _file(file),
    ],
    _ => const [],
  },
  premiered: switch (json) {
    {'aired_on': final String day} ||
    {'details': {'released_on': final String day}} => _day(day),
    _ => null,
  },
  rating: switch (json) {
    {'rating': final num rating} => rating.toDouble(),
    _ => null,
  },
  scores: switch (json) {
    {'score_count': int _} => scoresFrom(json),
    _ => null,
  },
  about: switch (json) {
    {'details': final Map<String, Object?> details} => _about(details),
    _ => null,
  },
  collections: switch (json) {
    {'collections': final Object collections} => _collections(collections),
    _ => const [],
  },
  trailers: switch (json) {
    {'trailers': final List<Object?> trailers} => [
      for (final trailer in trailers)
        switch (trailer) {
          {'name': final String name} => (name: name, file: _file(trailer)),
          _ => throw const FormatException('Not a trailer.'),
        },
    ],
    _ => const [],
  },
);

DateTime? _day(String? day) =>
    day == null ? null : DateTime.tryParse('${day}T00:00:00Z');

/// A movie's and a show's details have every field, an episode's only its source and overview.
VideoAbout _about(Map<String, Object?> json) => switch (json) {
  {
    'source': final String source,
    'entry_id': final int entryId,
    'overview': final String? overview,
    'tagline': final String? tagline,
    'content_rating': final String? contentRating,
    'imdb_id': final String? imdbId,
    'ended_on': final String? endedOn,
    'status': final String? status,
    'studios': final List<Object?> studios,
    'genres': final List<Object?> genres,
    'people': final List<Object?> people,
  } =>
    VideoAbout(
      source: source,
      entryId: entryId,
      overview: overview,
      tagline: tagline,
      contentRating: contentRating,
      imdbId: imdbId,
      endedOn: _day(endedOn),
      status: ShowStatus.values.asNameMap()[status],
      studios: [for (final studio in studios) '$studio'],
      genres: [
        for (final genre in genres)
          switch (genre) {
            {'name': final String name} => name,
            _ => throw const FormatException('Not a genre.'),
          },
      ],
      people: [for (final person in people) _person(person)],
    ),
  {'source': final String source, 'overview': final String? overview} =>
    VideoAbout(source: source, overview: overview),
  _ => throw const FormatException('Not what a source says.'),
};

MediaPerson _person(Object? json) => switch (json) {
  {
    'id': final int id,
    'name': final String name,
    'kind': final String kind,
    'role': final String? role,
    'portrait_tag': final String? portrait,
  } =>
    MediaPerson(
      id: id,
      name: name,
      kind: PersonKind.values.asNameMap()[kind] ?? PersonKind.other,
      role: role,
      image: _picture('people/$id/portrait', portrait),
    ),
  _ => throw const FormatException('Not a person.'),
};

VideoPerson _personPage(Object? json) => switch (json) {
  {
    'titles': final List<Object?> titles,
    'same_name': final List<Object?> sameName,
  } =>
    VideoPerson(
      person: _personNamed(json),
      titles: [for (final title in titles) _personTitle(title)],
      sameName: [for (final one in sameName) _personNamed(one)],
    ),
  _ => throw const FormatException("Not a person's page."),
};

/// Someone apart from any one title, where they have no part.
MediaPerson _personNamed(Object? json) => switch (json) {
  final Map<String, Object?> named => _person({
    ...named,
    'kind': PersonKind.other.name,
    'role': null,
  }),
  _ => throw const FormatException('Not a person.'),
};

PersonTitle _personTitle(Object? json) => switch (json) {
  {'credits': final List<Object?> credits} => PersonTitle(
    item: _movieOrShow(json),
    parts: [
      for (final credit in credits)
        switch (credit) {
          {'kind': final String kind, 'role': final String? role} =>
            MediaPerson(
              name: '',
              kind: PersonKind.values.asNameMap()[kind] ?? PersonKind.other,
              role: role,
            ),
          _ => throw const FormatException('Not a credit.'),
        },
    ],
  ),
  _ => throw const FormatException("Not a person's title."),
};

VideoCandidate _candidate(Object? json) => switch (json) {
  {
    'source': final String source,
    'entry_id': final int entryId,
    'title': final String title,
    'original_title': final String? originalTitle,
    'year': final int? year,
    'overview': final String? overview,
    'poster_url': final String? posterUrl,
  } =>
    VideoCandidate(
      source: source,
      entryId: entryId,
      title: title,
      originalTitle: originalTitle,
      year: year,
      overview: overview,
      posterUrl: posterUrl,
    ),
  _ => throw const FormatException('Not a candidate.'),
};

UnmatchedVideo _unmatched(Object? json) => switch (json) {
  {
    'kind': final String kind && ('movie' || 'show'),
    'id': final int id,
    'title': final String title,
    'year': final int? year,
    'left_alone': final bool leftAlone,
  } =>
    UnmatchedVideo(
      item: MediaItem(
        id: '${kind}s/$id',
        kind: MediaItemKind.values.byName(kind),
        title: title,
        year: year,
      ),
      leftAlone: leftAlone,
    ),
  _ => throw const FormatException('Not an unmatched title.'),
};

/// The containers the server tells apart, by the names `PlayerCapabilities` has for them.
const _containers = {
  'mkv': 'matroska',
  'webm': 'matroska',
  'mp4': 'mp4',
  'm4v': 'mp4',
  'mov': 'mp4',
  'ts': 'mpegts',
  'm2ts': 'mpegts',
  'avi': 'avi',
};

/// FFmpeg's names for picture subtitles, by those `PlayerCapabilities` has.
const _pictureSubtitles = {
  'pgssub': 'hdmv_pgs_subtitle',
  'dvdsub': 'dvd_subtitle',
  'dvbsub': 'dvb_subtitle',
};

/// [codec], FFmpeg's name for a subtitle's format, as `PlayerCapabilities` names it.
String subtitleFormat(String codec) =>
    _pictureSubtitles.entries
        .where((entry) => entry.value == codec)
        .firstOrNull
        ?.key ??
    codec;

/// Whether subtitles in [codec] are pictures, which the server can draw into a film's.
bool isPictureSubtitle(String codec) =>
    _pictureSubtitles.values.contains(codec);

VideoStart _start(Object? json) => switch (json) {
  {
    'playback_id': final String? streamId,
    'reasons': final List<Object?> reasons,
    'unmet': final List<Object?> unmet,
    'converts_picture': final bool convertsPicture,
    'converts_sound': final bool convertsSound,
    'subtitle_track_ids': final List<Object?> subtitles,
    'drawn_subtitle_track_id': final int? drawn,
  } =>
    VideoStart(
      streamId: streamId,
      reasons: {for (final reason in reasons) ?_reasons[reason]},
      unmet: {for (final reason in unmet) ?_reasons[reason]},
      convertsPicture: convertsPicture,
      convertsSound: convertsSound,
      subtitles: [
        for (final id in subtitles)
          id is int ? id : throw const FormatException('Not a track.'),
      ],
      drawnSubtitle: drawn,
    ),
  _ => throw const FormatException('Not how a file is played.'),
};

ConversionSettings _conversionSettings(Object? json) => switch (json) {
  {
    'pictures': final String pictures && ('off' || 'hd' || 'all'),
    'at_once': final int atOnce,
    'encoder': final String? encoder,
    'converts_hdr': final bool convertsHdr,
  } =>
    ConversionSettings(
      pictures: ConvertedPictures.values.byName(pictures),
      atOnce: atOnce,
      encoder: encoder,
      convertsHdr: convertsHdr,
    ),
  _ => throw const FormatException('Not the conversion settings.'),
};

RunningConversion _runningConversion(Object? json) => switch (json) {
  {
    'id': final String id,
    'username': final String username,
    'title': final String title,
    'season_number': final int? season,
    'episode_number': final int? episode,
    'picture': final bool picture,
    'running_seconds': final int seconds,
  } =>
    RunningConversion(
      id: id,
      username: username,
      title: title,
      season: season,
      episode: episode,
      picture: picture,
      running: Duration(seconds: seconds),
    ),
  _ => throw const FormatException('Not a conversion.'),
};

const _reasons = {
  'container': ConversionReason.container,
  'video_codec': ConversionReason.video,
  'audio_codec': ConversionReason.audio,
  'bitrate': ConversionReason.quality,
  'subtitle': ConversionReason.subtitle,
  'device': ConversionReason.device,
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
