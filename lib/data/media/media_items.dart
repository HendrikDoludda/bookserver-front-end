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

/// What a media item is.
enum MediaItemKind { movie, show, season, episode }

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
  });

  final String id;
  final MediaItemKind kind;
  final String title;
  final int? year;

  /// A season's or an episode's number.
  final int? number;

  /// An episode's season number.
  final int? season;

  /// The show a season or an episode belongs to.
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

/// What an item's own screen and the player show of it beyond its list entry.
@immutable
class MediaDetails {
  const MediaDetails({
    required this.item,
    this.summary,
    this.segments = const [],
  });

  /// The item as the server holds it now.
  final MediaItem item;
  final String? summary;

  /// Its intro and credits, where the server knows them.
  final List<MediaSegment> segments;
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
  });

  /// The server's number for it, which a new session asks for it by.
  final int index;
  final String title;
  final String? language;
  final TrackPlace place;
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
    required this.sessionId,
    this.sourceId,
    this.length,
    this.offset = Duration.zero,
    this.audio = const [],
    this.subtitles = const [],
    this.audioIndex,
    this.subtitleIndex,
  });

  final String itemId;
  final Uri origin;

  /// A path on [origin], with its query; the sign-in is never in it.
  final String path;

  /// What every request of the session sends, the sign-in among them.
  final Map<String, String> headers;

  /// Whether the server converts the item for the player, rather than sending its file.
  final bool transcoding;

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

  // The headers hold the sign-in, so they stay out of every log.
  @override
  String toString() => 'Playback(${transcoding ? 'transcode' : 'direct'})';
}
