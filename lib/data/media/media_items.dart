import 'package:bookserver/data/scores.dart';
import 'package:flutter/foundation.dart';

/// What a media library holds.
enum MediaLibraryKind { movies, shows }

/// A media server's library of movies or of shows.
@immutable
class MediaLibrary {
  const MediaLibrary({
    required this.id,
    required this.name,
    required this.kind,
    this.image,
  });

  final String id;
  final String name;
  final MediaLibraryKind kind;

  /// Its picture: a path on the media server, which `MediaServer.image` loads.
  final String? image;
}

/// A group of a library's movies or shows that the server keeps, in an order of its own.
@immutable
class MediaCollection {
  const MediaCollection({
    required this.id,
    required this.title,
    this.count,
    this.image,
    this.byHand = false,
  });

  final String id;
  final String title;

  /// How many movies or shows it holds, as the server counts them.
  final int? count;

  /// Its poster: a path on the media server, which `MediaServer.image` loads.
  final String? image;

  /// Whether an admin of the book server made it, and may rename and delete it here.
  final bool byHand;
}

/// What a media item is.
enum MediaItemKind { movie, show, season, episode, trailer }

/// A movie, a show, one of its seasons or an episode, as a list shows it.
@immutable
class MediaItem {
  const MediaItem({
    required this.id,
    required this.kind,
    required this.title,
    this.year,
    this.number,
    this.season,
    this.showId,
    this.showTitle,
    this.length,
    this.position,
    this.played = false,
    this.watched,
    this.episodes,
    this.image,
    this.backdrop,
    this.sortTitle,
    this.fileIds = const [],
    this.matched = false,
    this.planned,
  });

  final String id;
  final MediaItemKind kind;

  /// Its title; empty for a season or an episode the server knows only by its number.
  final String title;

  /// The title the server sorts it by — "Matrix" for "The Matrix" — where it sends one apart.
  final String? sortTitle;
  final int? year;

  /// A season's or an episode's number.
  final int? number;

  /// An episode's season number.
  final int? season;

  /// The show a season or an episode belongs to; a trailer has the title alone, of its movie or
  /// show.
  final String? showId;
  final String? showTitle;

  /// How long a movie or an episode runs.
  final Duration? length;

  /// Where the user stopped watching, the server's resume place; null when it has none.
  final Duration? position;

  /// Whether the user watched it to the end — a show or a season, every episode of it.
  final bool played;

  /// How many of a show's or a season's episodes the user watched, and how many it has.
  final int? watched;
  final int? episodes;

  /// Its poster, or an episode's still: a path on the media server, which `MediaServer.image`
  /// loads.
  final String? image;

  /// A wide picture of it, such as a movie's backdrop, where the server has one: a path as
  /// [image] is.
  final String? backdrop;

  /// An episode's files, by the ids `Playback.sourceId` names them with: one file may hold
  /// several episodes. Empty from a server that doesn't say.
  final List<String> fileIds;

  /// Whether its details come from an online source's entry, which an admin may have forgotten: only
  /// the book server says so, and to an admin alone.
  final bool matched;

  /// Whether a movie or a show is on the user's plan to watch; null for anything else, and from any
  /// server but the book server.
  final bool? planned;

  /// How far the user is, from 0 to 1, while started; null before that and once finished.
  double? get progress {
    if (played) {
      return null;
    }
    final (done, all) = switch ((position, length, watched, episodes)) {
      (final at?, final length?, _, _) => (
        at.inMilliseconds,
        length.inMilliseconds,
      ),
      (_, _, final watched?, final episodes?) => (watched, episodes),
      _ => (0, 0),
    };
    return done > 0 && done < all ? done / all : null;
  }

  /// Where Resume plays it from: the user's place while they have one and haven't watched it;
  /// null when it plays from the start.
  Duration? get resumeAt => switch (position) {
    final at? when at > Duration.zero && !played => at,
    _ => null,
  };
}

/// The first of a show's [seasons] that isn't the specials, which the servers number 0; else the
/// first; null for none.
MediaItem? firstRegularSeason(List<MediaItem> seasons) =>
    seasons.where((season) => season.number != 0).firstOrNull ??
    seasons.firstOrNull;

/// What a library's items are ordered by.
enum MediaOrder {
  name(startsDescending: false),
  year(startsDescending: true),
  added(startsDescending: true),
  rating(startsDescending: true),

  /// By the score the signed-in user gave each, those without one last.
  myScore(startsDescending: true),

  /// By when a show's newest episode was added; only a show library has it.
  latestEpisode(startsDescending: true);

  const MediaOrder({required this.startsDescending});

  /// Whether a new choice of it runs from the end: the newest, the best rated first.
  final bool startsDescending;

  /// The order a library of [kind] lists by while this one is chosen: a movie library, which has
  /// no episodes, by [added] in place of [latestEpisode], and so does one on a server without
  /// ratings ([hasRatings]) in place of [rating], and without the users' own scores ([hasScores])
  /// in place of [myScore].
  MediaOrder forKind(
    MediaLibraryKind kind, {
    bool hasRatings = true,
    bool hasScores = true,
  }) =>
      (this == latestEpisode && kind == MediaLibraryKind.movies) ||
          (this == rating && !hasRatings) ||
          (this == myScore && !hasScores)
      ? added
      : this;

  /// The orders a library of [kind] offers: those it lists by as they are.
  static List<MediaOrder> offeredFor(
    MediaLibraryKind kind, {
    bool hasRatings = true,
    bool hasScores = true,
  }) => [
    for (final order in values)
      if (order.forKind(kind, hasRatings: hasRatings, hasScores: hasScores) ==
          order)
        order,
  ];
}

/// Which of a library's items show, by whether the user watched them.
enum WatchedFilter { all, unwatched, watched }

/// A genre of a library's items, which a listing can keep to.
@immutable
class MediaGenre {
  const MediaGenre({required this.id, required this.name});

  /// The server's id for it, which a listing asks by.
  final String id;
  final String name;

  @override
  bool operator ==(Object other) => other is MediaGenre && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// How sharp a picture is, as the book server names it, the sharpest first.
enum MediaResolution {
  uhd('4k'),
  qhd('1440p'),
  fullHd('1080p'),
  hd('720p'),

  /// Anything less.
  lower('sd');

  const MediaResolution(this.serverName);

  final String serverName;
}

/// What a library's listing can keep to, each only what some of its items have; all but [genres]
/// stay empty from a server that can't list by them.
class MediaFilterValues {
  const MediaFilterValues({
    required this.genres,
    this.decades = const [],
    this.resolutions = const [],
    this.hdr = false,
    this.audioLanguages = const [],
  });

  final List<MediaGenre> genres;

  /// Each by its first year, the newest first.
  final List<int> decades;
  final List<MediaResolution> resolutions;

  /// Whether any picture is in HDR.
  final bool hdr;

  /// By their codes.
  final List<String> audioLanguages;
}

/// How a library's items are asked for: in [order], from the end when [descending], and only
/// those every filter keeps. One file of an item has to meet [resolution], [hdr] and
/// [audioLanguage] together; only the book server lists by these and by [decade].
@immutable
class MediaListing {
  const MediaListing({
    this.order = MediaOrder.name,
    this.descending = false,
    this.watched = WatchedFilter.all,
    this.genre,
    this.decade,
    this.resolution,
    this.hdr,
    this.audioLanguage,
  });

  final MediaOrder order;
  final bool descending;
  final WatchedFilter watched;
  final MediaGenre? genre;

  /// Its first year.
  final int? decade;
  final MediaResolution? resolution;

  /// Only with HDR, or only without.
  final bool? hdr;
  final String? audioLanguage;

  /// Whether a filter leaves items out.
  bool get filtered =>
      this != MediaListing(order: order, descending: descending);

  /// This with what is given in its place; a filter is given by a function, whose null takes it off.
  MediaListing copyWith({
    MediaOrder? order,
    bool? descending,
    WatchedFilter? watched,
    MediaGenre? Function()? genre,
    int? Function()? decade,
    MediaResolution? Function()? resolution,
    bool? Function()? hdr,
    String? Function()? audioLanguage,
  }) => MediaListing(
    order: order ?? this.order,
    descending: descending ?? this.descending,
    watched: watched ?? this.watched,
    genre: genre == null ? this.genre : genre(),
    decade: decade == null ? this.decade : decade(),
    resolution: resolution == null ? this.resolution : resolution(),
    hdr: hdr == null ? this.hdr : hdr(),
    audioLanguage: audioLanguage == null ? this.audioLanguage : audioLanguage(),
  );

  @override
  bool operator ==(Object other) =>
      other is MediaListing &&
      other.order == order &&
      other.descending == descending &&
      other.watched == watched &&
      other.genre == genre &&
      other.decade == decade &&
      other.resolution == resolution &&
      other.hdr == hdr &&
      other.audioLanguage == audioLanguage;

  @override
  int get hashCode => Object.hash(
    order,
    descending,
    watched,
    genre,
    decade,
    resolution,
    hdr,
    audioLanguage,
  );
}

/// A stretch the player offers to skip.
enum SegmentKind { intro, credits }

@immutable
class MediaSegment {
  const MediaSegment(this.kind, this.start, this.end);

  final SegmentKind kind;
  final Duration start;
  final Duration end;

  bool contains(Duration position) => position >= start && position < end;
}

/// What someone did for an item.
enum PersonKind { actor, guestStar, director, writer, producer, creator, other }

/// Someone in an item's cast or crew.
@immutable
class MediaPerson {
  const MediaPerson({
    this.id,
    required this.name,
    required this.kind,
    this.role,
    this.image,
  });

  /// The book server's number for them, which their page is asked for with; null from any other
  /// server.
  final int? id;
  final String name;
  final PersonKind kind;

  /// The character an actor plays, or a crew member's job as the server names it.
  final String? role;

  /// Their portrait, which `MediaServer.image` loads: a path on the media server, or for Plex a
  /// picture elsewhere that the server fetches.
  final String? image;
}

/// Whose opinion a rating gives.
enum RatingKind { critic, audience }

/// Where a rating comes from, as far as the server says.
enum RatingSource { rottenTomatoes, imdb, tmdb, tvmaze }

@immutable
class MediaRating {
  const MediaRating({required this.kind, required this.score, this.source});

  final RatingKind kind;

  /// From 0 to 10.
  final double score;
  final RatingSource? source;
}

/// A critic's review of an item.
@immutable
class MediaReview {
  const MediaReview({
    required this.critic,
    required this.text,
    this.publication,
    this.fresh,
    this.link,
  });

  final String critic;
  final String text;
  final String? publication;

  /// Whether Rotten Tomatoes counts it fresh or rotten; null when the server doesn't say.
  final bool? fresh;

  /// The whole review, always https.
  final Uri? link;
}

/// A named place in an item, from the server.
@immutable
class MediaChapter {
  const MediaChapter({required this.start, this.title, this.image});

  final Duration start;

  /// Its name; null for one the server left unnamed.
  final String? title;

  /// A picture of it: a path on the media server, which `MediaServer.image` loads.
  final String? image;
}

/// The file the server plays of an item by default, as the server describes it.
@immutable
class MediaFile {
  const MediaFile({
    this.container,
    this.videoCodec,
    this.width,
    this.height,
    this.hdr,
    this.bitrate,
    this.audioCodec,
    this.channels,
    this.audioLanguages = const [],
  });

  final String? container;
  final String? videoCodec;
  final int? width;
  final int? height;

  /// Its high dynamic range as the server names it — HDR10, Dolby Vision, HLG; null for none.
  final String? hdr;

  /// The whole file's, in bits a second.
  final int? bitrate;

  /// The default audio track's codec and channels.
  final String? audioCodec;
  final int? channels;

  /// Its audio tracks' languages in the file's order, each once.
  final List<String> audioLanguages;
}

/// Whether a show still gets new episodes.
enum ShowStatus { running, ended }

/// What an item's own screen and the player show of it beyond its list entry.
@immutable
class MediaDetails {
  const MediaDetails({
    required this.item,
    this.summary,
    this.segments = const [],
    this.tagline,
    this.genres = const [],
    this.studios = const [],
    this.contentRating,
    this.ratings = const [],
    this.scores,
    this.premiered,
    this.endYear,
    this.status,
    this.people = const [],
    this.reviews = const [],
    this.chapters = const [],
    this.file,
    this.source,
    this.entryId,
    this.imdbId,
    this.collections = const [],
    this.trailers = const [],
  });

  /// The item as the server holds it now.
  final MediaItem item;
  final String? summary;

  /// Its intro and credits, where the server knows them.
  final List<MediaSegment> segments;

  final String? tagline;
  final List<String> genres;

  /// A movie's studios, or a show's network.
  final List<String> studios;

  /// Its age rating as the server names it, such as PG-13.
  final String? contentRating;
  final List<MediaRating> ratings;

  /// The users' own scores for a movie or a show; null for anything else, and from any server but
  /// the book server.
  final Scores? scores;

  /// The day a movie came out, a show began or an episode first aired, at midnight UTC.
  final DateTime? premiered;

  /// The year a show's last episode aired, once it ended.
  final int? endYear;
  final ShowStatus? status;

  /// Its cast and crew in the server's order — an episode's guest stars among them.
  final List<MediaPerson> people;
  final List<MediaReview> reviews;
  final List<MediaChapter> chapters;

  /// A movie's or an episode's file; null for a show.
  final MediaFile? file;

  /// The online source the details come from, by the book server's name for it, which the page has
  /// to credit; null from any other server.
  final String? source;

  /// The item's number there, where the server says it.
  final int? entryId;

  /// Its id on IMDb, such as tt0113277.
  final String? imdbId;

  /// The collections a movie or a show is in, where the server says it.
  final List<MediaCollection> collections;

  /// The trailers of a movie or a show, for the player alone: only the book server has them.
  final List<MediaItem> trailers;
}

/// Where the player finds a track of a [Playback].
sealed class TrackPlace {
  const TrackPlace();
}

/// The [number]th track of its kind in the stream played, counting from 1 as libmpv does.
final class InStream extends TrackPlace {
  const InStream(this.number);

  final int number;

  @override
  bool operator ==(Object other) => other is InStream && other.number == number;

  @override
  int get hashCode => number.hashCode;
}

/// A subtitle file beside the stream: [path] on the media server.
final class SubtitleFile extends TrackPlace {
  const SubtitleFile(this.path);

  final String path;

  @override
  bool operator ==(Object other) => other is SubtitleFile && other.path == path;

  @override
  int get hashCode => path.hashCode;
}

/// Drawn into the picture by the server, for the session played.
final class InPicture extends TrackPlace {
  const InPicture();
}

/// Played only by a new session that asks the server for it.
final class NewSession extends TrackPlace {
  const NewSession();
}

/// An audio or subtitle track, as the server names it.
@immutable
class PlaybackTrack {
  const PlaybackTrack({
    required this.index,
    required this.title,
    required this.place,
    this.language,
    this.name,
    this.codec,
    this.channels,
    this.isDefault = false,
    this.forced = false,
    this.hearingImpaired = false,
    this.isExternal = false,
  });

  /// The server's number for it, which a new session asks for it by.
  final int index;
  final String title;
  final String? language;
  final TrackPlace place;

  /// The track's own name in the file, such as Commentary; null when it has none.
  final String? name;

  /// Its format as the server names it, such as AC3 or SRT.
  final String? codec;

  /// An audio track's channels.
  final int? channels;

  /// Whether the file marks it as the one to play when nobody chose.
  final bool isDefault;

  /// A subtitle the file marks to show even to someone who understands the audio.
  final bool forced;

  /// A subtitle that also describes sounds, for deaf and hard-of-hearing viewers.
  final bool hearingImpaired;

  /// A subtitle in its own file beside the video, rather than inside it.
  final bool isExternal;
}

/// One of the files a server has of the item a [Playback] plays.
@immutable
class PlaybackVersion {
  const PlaybackVersion({
    required this.id,
    required this.file,
    this.name,
    this.chapters = const [],
  });

  /// What [Playback.sourceId] names it by.
  final String id;

  /// What sets it apart, as its file is named, such as 4K or Director's Cut; null for none.
  final String? name;
  final MediaFile file;
  final List<MediaChapter> chapters;
}

/// Why a server converts an item rather than sending its file as it is.
enum ConversionReason {
  /// The quality chosen is lower than the file's.
  quality,

  /// The player doesn't read the file's container.
  container,

  /// Nor its video.
  video,

  /// Nor the audio track chosen.
  audio,

  /// A subtitle the player can't show goes into the picture.
  subtitle,

  /// The device decodes the file too slowly, so the user asked for a conversion.
  device,
}

/// What the server tells the player about an item's playing.
enum PlaybackEvent { started, progress, paused, stopped }

/// A session of playing one item: what the player fetches — [path] on [origin], sent with
/// [headers] — whether the server converts it, and its tracks.
@immutable
class Playback {
  const Playback({
    required this.itemId,
    required this.origin,
    required this.path,
    required this.headers,
    required this.transcoding,
    this.converts,
    this.conversionReasons = const {},
    required this.sessionId,
    this.sourceId,
    this.length,
    this.offset = Duration.zero,
    this.audio = const [],
    this.subtitles = const [],
    this.audioIndex,
    this.subtitleIndex,
    this.versions = const [],
  });

  final String itemId;
  final Uri origin;

  /// A path on [origin], with its query; the sign-in is never in it.
  final String path;

  /// What every request of the session sends, the sign-in among them.
  final Map<String, String> headers;

  /// Whether the server converts the item for the player, rather than sending its file.
  final bool transcoding;

  /// Whether the server converts this item's picture when asked; null where it says so only for
  /// all its items at once.
  final bool? converts;

  /// Why it converts, as far as the server or the adapter says.
  final Set<ConversionReason> conversionReasons;

  /// The server's id for the session, which its reports name.
  final String sessionId;

  /// The server's id for the version of the item played, where it has several.
  final String? sourceId;
  final Duration? length;

  /// The place in the item where the stream starts.
  final Duration offset;

  final List<PlaybackTrack> audio;
  final List<PlaybackTrack> subtitles;

  /// The server's numbers of the audio and the subtitle the session starts with; a null subtitle
  /// is none.
  final int? audioIndex;
  final int? subtitleIndex;

  /// The files the item can be played from, the best picture first; empty from a server whose
  /// versions the app doesn't offer.
  final List<PlaybackVersion> versions;

  // The headers hold the sign-in, so they stay out of every log.
  @override
  String toString() => 'Playback(${transcoding ? 'transcode' : 'direct'})';
}
