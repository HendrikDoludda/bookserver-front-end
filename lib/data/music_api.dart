import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart' show SortDirection;
import 'package:bookserver/data/music_items.dart';
import 'package:flutter/foundation.dart' show immutable;

/// An artist as a track or an album names them.
@immutable
class ArtistName implements ArtistCredit {
  const ArtistName({required this.id, required this.name});

  final int id;
  @override
  final String name;

  @override
  String get key => '$id';

  @override
  bool operator ==(Object other) =>
      other is ArtistName && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// An artist in a music library's list: a main artist of [albumCount] of its albums.
class MusicArtist implements Artist {
  const MusicArtist({
    required this.id,
    required this.name,
    required this.initial,
    required this.albumCount,
  });

  final int id;
  @override
  final String name;

  /// The letter the server files the name under, `#` for a digit, a sign or another script.
  @override
  final String initial;
  @override
  final int albumCount;

  @override
  String get key => '$id';
}

/// An album: its one main artist, else [variousArtists] when it has several. Its [year] and cover
/// are its files', else MusicBrainz's.
class MusicAlbum implements Album {
  const MusicAlbum({
    required this.id,
    required this.title,
    required this.initial,
    required this.artist,
    required this.variousArtists,
    required this.year,
    required this.trackCount,
    required this.durationMs,
    required this.hasCover,
    this.genres,
    this.releaseType,
    this.matched,
    this.score,
  });

  final int id;
  @override
  final String title;
  @override
  final String initial;
  @override
  final ArtistName? artist;
  @override
  final bool variousArtists;
  @override
  final int? year;
  @override
  final int trackCount;
  @override
  final int durationMs;
  @override
  final bool hasCover;

  @override
  String get key => '$id';

  /// MusicBrainz's genres, joined by ", ".
  @override
  final String? genres;

  /// MusicBrainz's type of the release, such as Album or EP.
  @override
  final String? releaseType;

  /// How it was matched to a MusicBrainz release; told admins alone.
  final AlbumMatch? matched;

  /// How sure that match is, 0 to 100; told admins alone.
  final int? score;
}

/// Who matched an album to a MusicBrainz release.
enum AlbumMatch {
  admin('admin'),

  /// The bulk pass.
  auto('auto');

  const AlbumMatch(this.serverName);

  final String serverName;
}

/// A MusicBrainz release an admin may match an album to.
class ReleaseCandidate {
  const ReleaseCandidate({
    required this.releaseId,
    required this.title,
    required this.artist,
    required this.year,
    required this.country,
    required this.format,
    required this.trackCount,
    required this.releaseType,
    required this.sameTrackCount,
    required this.coverUrl,
  });

  final String releaseId;
  final String title;
  final String? artist;
  final int? year;
  final String? country;

  /// Its media, such as "2×CD".
  final String? format;
  final int? trackCount;
  final String? releaseType;

  /// It holds as many tracks as the album.
  final bool sameTrackCount;

  /// Its small front cover at the Cover Art Archive, which may have none.
  final String coverUrl;
}

/// What MusicBrainz found for an album, best first, and what it was searched for.
class ReleaseCandidates {
  const ReleaseCandidates({required this.query, required this.candidates});

  final String query;
  final List<ReleaseCandidate> candidates;
}

/// How a bulk pass over the albums ended; null for an end this app doesn't know.
enum AlbumPassOutcome {
  completed('completed'),

  /// MusicBrainz failed five lookups in a row.
  providerUnavailable('provider_unavailable'),
  failed('failed');

  const AlbumPassOutcome(this.serverName);

  final String serverName;
}

/// How far a bulk pass got: of [albums], how many took a release, found none or several, or
/// couldn't be looked up.
class AlbumPassProgress {
  const AlbumPassProgress({
    required this.albums,
    required this.matched,
    required this.unmatched,
    required this.failed,
  });

  final int albums;
  final int matched;
  final int unmatched;
  final int failed;

  int get done => matched + unmatched + failed;
}

/// The bulk pass that runs, and the last that ended, since the server started.
class AlbumPassStatus {
  const AlbumPassStatus({
    required this.running,
    required this.last,
    this.outcome,
  });

  final AlbumPassProgress? running;
  final AlbumPassProgress? last;

  /// How [last] ended.
  final AlbumPassOutcome? outcome;
}

/// A track, its artists in their order.
class MusicTrack implements Track {
  const MusicTrack({
    required this.id,
    required this.title,
    required this.albumId,
    required this.discNumber,
    required this.trackNumber,
    required this.durationMs,
    required this.artists,
  });

  final int id;
  @override
  final String title;
  final int albumId;
  @override
  final int? discNumber;
  @override
  final int? trackNumber;
  @override
  final int? durationMs;
  @override
  final List<ArtistName> artists;

  @override
  String get key => '$id';

  @override
  String get albumKey => '$albumId';
}

/// What a music search finds, best first, at most 50 of each.
class MusicSearchResults {
  const MusicSearchResults({
    required this.artists,
    required this.albums,
    required this.tracks,
  });

  final List<MusicArtist> artists;
  final List<MusicAlbum> albums;
  final List<MusicTrack> tracks;

  bool get isEmpty => artists.isEmpty && albums.isEmpty && tracks.isEmpty;
}

/// One of the signed-in user's playlists.
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.trackCount,
    required this.durationMs,
  });

  final int id;
  final String name;
  final int trackCount;
  final int durationMs;
}

/// The order a music library's artists come in.
enum ArtistOrder {
  name('name', SortDirection.ascending),

  /// By how many albums they are a main artist of.
  albums('albums', SortDirection.descending);

  const ArtistOrder(this.serverName, this.start);

  final String serverName;

  /// The way it runs once picked, as the server runs it without a direction.
  final SortDirection start;
}

/// The order a music library's albums come in; an album without what it goes by comes last.
enum AlbumOrder {
  title('title', SortDirection.ascending),
  artist('artist', SortDirection.ascending),
  year('year', SortDirection.descending),
  added('added', SortDirection.descending);

  const AlbumOrder(this.serverName, this.start);

  final String serverName;
  final SortDirection start;
}

/// The music module's routes: a library's artists and albums, an album's tracks, its cover and a
/// track's file, the search, the signed-in user's playlists, and an admin's MusicBrainz lookups.
class MusicApi {
  MusicApi(this._client);

  final ApiClient _client;

  // Past the server's worst case for a call that asks MusicBrainz: 10 s waiting for its turn, then
  // 20 s for its answer.
  static const lookupTimeout = Duration(seconds: 35);

  // A choice also fetches the release's cover: 20 s more.
  static const choiceTimeout = Duration(seconds: 55);

  /// The address of album [albumId]'s cover; 404 while it has none.
  static String albumCoverPath(int albumId) =>
      '/api/v1/music/albums/$albumId/cover';

  /// The address of track [trackId]'s file, served as it is, with ranges.
  static String trackFilePath(int trackId) =>
      '/api/v1/music/tracks/$trackId/file';

  /// The main artists of library [libraryId]'s albums, in [order], running [direction]'s way —
  /// without one, the way the order starts.
  Future<List<MusicArtist>> artistsOf(
    int libraryId,
    String sessionToken, {
    ArtistOrder order = ArtistOrder.name,
    SortDirection? direction,
  }) => _list(
    _withQuery('/api/v1/music/libraries/$libraryId/artists', {
      if (order != ArtistOrder.name) 'sort': order.serverName,
      if (direction != null && direction != order.start)
        'direction': direction.serverName,
    }),
    sessionToken,
    artistFrom,
  );

  /// Library [libraryId]'s albums, in [order], running [direction]'s way — without one, the way the
  /// order starts.
  Future<List<MusicAlbum>> albumsOf(
    int libraryId,
    String sessionToken, {
    AlbumOrder order = AlbumOrder.title,
    SortDirection? direction,
  }) => _list(
    _withQuery('/api/v1/music/libraries/$libraryId/albums', {
      if (order != AlbumOrder.title) 'sort': order.serverName,
      if (direction != null && direction != order.start)
        'direction': direction.serverName,
    }),
    sessionToken,
    albumFrom,
  );

  /// The albums artist [artistId] is a main artist of, by year then title — only library
  /// [libraryId]'s when one is given.
  Future<List<MusicAlbum>> albumsOfArtist(
    int artistId,
    String sessionToken, {
    int? libraryId,
  }) => _list(
    _withQuery('/api/v1/music/artists/$artistId/albums', {
      if (libraryId != null) 'library': '$libraryId',
    }),
    sessionToken,
    albumFrom,
  );

  /// Album [albumId]'s tracks by disc, number, then title.
  Future<List<MusicTrack>> tracksOf(int albumId, String sessionToken) =>
      _list('/api/v1/music/albums/$albumId/tracks', sessionToken, trackFrom);

  /// The artists, albums and tracks [query]'s words find. Refused with `invalid_request` for a
  /// query of no or more than 200 characters once trimmed.
  Future<MusicSearchResults> search(String query, String sessionToken) async {
    final json = await _client.getJson(
      _withQuery('/api/v1/music/search', {'query': query}),
      bearer: sessionToken,
    );
    if (json case {
      'artists': final List<Object?> artists,
      'albums': final List<Object?> albums,
      'tracks': final List<Object?> tracks,
    }) {
      return MusicSearchResults(
        artists: [for (final one in artists) artistFrom(one)],
        albums: [for (final one in albums) albumFrom(one)],
        tracks: [for (final one in tracks) trackFrom(one)],
      );
    }
    throw const FormatException('Not a music search answer.');
  }

  /// The signed-in user's playlists, by name.
  Future<List<Playlist>> playlists(String sessionToken) =>
      _list('/api/v1/music/playlists', sessionToken, playlistFrom);

  /// Makes an empty playlist named [name]; refused with `invalid_name` for an empty name or one
  /// over 200 characters.
  Future<Playlist> createPlaylist(String sessionToken, String name) async =>
      playlistFrom(
        await _client.postJson(
          '/api/v1/music/playlists',
          body: {'name': name},
          bearer: sessionToken,
        ),
      );

  /// Renames playlist [playlistId] to [name], refused as [createPlaylist]'s.
  Future<Playlist> renamePlaylist(
    String sessionToken,
    int playlistId,
    String name,
  ) async => playlistFrom(
    await _client.patchJson(
      '/api/v1/music/playlists/$playlistId',
      body: {'name': name},
      bearer: sessionToken,
    ),
  );

  Future<void> deletePlaylist(String sessionToken, int playlistId) async {
    await _client.deleteJson(
      '/api/v1/music/playlists/$playlistId',
      bearer: sessionToken,
    );
  }

  /// Playlist [playlistId]'s tracks in its order; a track may be there more than once.
  Future<List<MusicTrack>> playlistTracks(
    String sessionToken,
    int playlistId,
  ) => _list(
    '/api/v1/music/playlists/$playlistId/tracks',
    sessionToken,
    trackFrom,
  );

  /// Makes [trackIds] playlist [playlistId]'s whole order, and answers its tracks as they are now.
  Future<List<MusicTrack>> setPlaylistTracks(
    String sessionToken,
    int playlistId,
    List<int> trackIds,
  ) async {
    final json = await _client.putJson(
      '/api/v1/music/playlists/$playlistId/tracks',
      body: {'tracks': trackIds},
      bearer: sessionToken,
    );
    if (json is! List<Object?>) {
      throw const FormatException('Not a playlist\'s tracks.');
    }
    return [for (final entry in json) trackFrom(entry)];
  }

  /// The MusicBrainz releases found for album [albumId] — for the words of [query], else for its
  /// title and artist. Refused with `metadata_contact_missing` without a contact,
  /// `sensitive_library` for an album of a sensitive library and `invalid_query` for a query of no
  /// or more than 200 characters once trimmed.
  Future<ReleaseCandidates> albumCandidates(
    String sessionToken,
    int albumId, {
    String? query,
  }) async {
    final json = await _client
        .withTimeout(lookupTimeout)
        .getJson(
          _withQuery('/api/v1/music/albums/$albumId/metadata/candidates', {
            'query': ?query,
          }),
          bearer: sessionToken,
        );
    if (json case {
      'query': final String query,
      'candidates': final List<Object?> candidates,
    }) {
      return ReleaseCandidates(
        query: query,
        candidates: [for (final one in candidates) _candidate(one)],
      );
    }
    throw const FormatException('Not the releases found.');
  }

  /// Matches album [albumId] to MusicBrainz's release [releaseId], and answers the album as it is
  /// now. Refused as [albumCandidates] is, and with `candidate_not_found` for a release
  /// MusicBrainz doesn't know.
  Future<MusicAlbum> chooseRelease(
    String sessionToken,
    int albumId,
    String releaseId,
  ) async => albumFrom(
    await _client
        .withTimeout(choiceTimeout)
        .putJson(
          '/api/v1/music/albums/$albumId/metadata_source',
          body: {'release_id': releaseId},
          bearer: sessionToken,
        ),
  );

  /// Forgets album [albumId]'s MusicBrainz match, and answers the album as its files state it.
  Future<MusicAlbum> forgetRelease(String sessionToken, int albumId) async =>
      albumFrom(
        await _client.deleteJson(
          '/api/v1/music/albums/$albumId/metadata_source',
          bearer: sessionToken,
        ),
      );

  /// Starts looking up every album never matched, in the background, and answers the pass's
  /// status. Refused with `metadata_contact_missing` without a contact, and
  /// `metadata_scan_in_progress` while a pass runs.
  Future<AlbumPassStatus> startAlbumPass(String sessionToken) async =>
      _passStatus(
        await _client.postJson(
          '/api/v1/music/metadata/scan',
          bearer: sessionToken,
        ),
      );

  /// The bulk pass that runs, and the last that ended.
  Future<AlbumPassStatus> albumPassStatus(String sessionToken) async =>
      _passStatus(
        await _client.getJson(
          '/api/v1/music/metadata/scan/status',
          bearer: sessionToken,
        ),
      );

  static AlbumPassStatus _passStatus(Object? json) => switch (json) {
    {'current': final Object? current, 'last': final Object? last} =>
      AlbumPassStatus(
        running: current == null ? null : _passProgress(current),
        last: last == null ? null : _passProgress(last),
        outcome: switch (last) {
          {'outcome': final String outcome} =>
            AlbumPassOutcome.values
                .where((one) => one.serverName == outcome)
                .firstOrNull,
          _ => null,
        },
      ),
    _ => throw const FormatException('Not a bulk pass\'s status.'),
  };

  static AlbumPassProgress _passProgress(Object? json) => switch (json) {
    {
      'albums': final int albums,
      'matched': final int matched,
      'unmatched': final int unmatched,
      'failed': final int failed,
    } =>
      AlbumPassProgress(
        albums: albums,
        matched: matched,
        unmatched: unmatched,
        failed: failed,
      ),
    _ => throw const FormatException('Not a bulk pass\'s progress.'),
  };

  static ReleaseCandidate _candidate(Object? json) => switch (json) {
    {
      'release_id': final String releaseId,
      'title': final String title,
      'artist': final String? artist,
      'year': final int? year,
      'country': final String? country,
      'format': final String? format,
      'track_count': final int? trackCount,
      'release_type': final String? releaseType,
      'same_track_count': final bool sameTrackCount,
      'cover_url': final String coverUrl,
    } =>
      ReleaseCandidate(
        releaseId: releaseId,
        title: title,
        artist: artist,
        year: year,
        country: country,
        format: format,
        trackCount: trackCount,
        releaseType: releaseType,
        sameTrackCount: sameTrackCount,
        coverUrl: coverUrl,
      ),
    _ => throw const FormatException('Not a release found.'),
  };

  static MusicArtist artistFrom(Object? json) => switch (json) {
    {
      'id': final int id,
      'name': final String name,
      'initial': final String initial,
      'album_count': final int count,
    } =>
      MusicArtist(id: id, name: name, initial: initial, albumCount: count),
    _ => throw const FormatException('Not an artist.'),
  };

  static MusicAlbum albumFrom(Object? json) => switch (json) {
    {
          'id': final int id,
          'title': final String title,
          'initial': final String initial,
          'artist': final Object? artist,
          'various_artists': final bool various,
          'year': final int? year,
          'track_count': final int trackCount,
          'duration_ms': final int durationMs,
          'has_cover': final bool hasCover,
        } &&
        final Map<Object?, Object?> album =>
      MusicAlbum(
        id: id,
        title: title,
        initial: initial,
        artist: artist == null ? null : _artistName(artist),
        variousArtists: various,
        year: year,
        trackCount: trackCount,
        durationMs: durationMs,
        hasCover: hasCover,
        genres: _optional<String>(album, 'genres'),
        releaseType: _optional<String>(album, 'release_type'),
        matched: switch (_optional<String>(album, 'matched')) {
          final how? =>
            AlbumMatch.values.where((one) => one.serverName == how).firstOrNull,
          null => null,
        },
        score: _optional<int>(album, 'score'),
      ),
    _ => throw const FormatException('Not an album.'),
  };

  /// [key]'s value in [json], null when it is missing — as an album stored before the server sent
  /// it is — or null.
  static T? _optional<T extends Object>(
    Map<Object?, Object?> json,
    String key,
  ) => switch (json[key]) {
    null => null,
    final T value => value,
    _ => throw FormatException('Not the $key expected.'),
  };

  static MusicTrack trackFrom(Object? json) => switch (json) {
    {
      'id': final int id,
      'title': final String title,
      'album_id': final int albumId,
      'disc_number': final int? disc,
      'track_number': final int? number,
      'duration_ms': final int? durationMs,
      'artists': final List<Object?> artists,
    } =>
      MusicTrack(
        id: id,
        title: title,
        albumId: albumId,
        discNumber: disc,
        trackNumber: number,
        durationMs: durationMs,
        artists: [for (final one in artists) _artistName(one)],
      ),
    _ => throw const FormatException('Not a track.'),
  };

  static Playlist playlistFrom(Object? json) => switch (json) {
    {
      'id': final int id,
      'name': final String name,
      'track_count': final int trackCount,
      'duration_ms': final int durationMs,
    } =>
      Playlist(
        id: id,
        name: name,
        trackCount: trackCount,
        durationMs: durationMs,
      ),
    _ => throw const FormatException('Not a playlist.'),
  };

  /// [album] as the server sends it, as [albumFrom] reads it: for a copy kept on the device.
  static Map<String, Object?> albumJson(MusicAlbum album) => {
    'id': album.id,
    'title': album.title,
    'initial': album.initial,
    'artist': switch (album.artist) {
      final artist? => _artistNameJson(artist),
      null => null,
    },
    'various_artists': album.variousArtists,
    'year': album.year,
    'track_count': album.trackCount,
    'duration_ms': album.durationMs,
    'has_cover': album.hasCover,
    'genres': ?album.genres,
    'release_type': ?album.releaseType,
    'matched': ?album.matched?.serverName,
    'score': ?album.score,
  };

  /// [track] as the server sends it, as [trackFrom] reads it.
  static Map<String, Object?> trackJson(MusicTrack track) => {
    'id': track.id,
    'title': track.title,
    'album_id': track.albumId,
    'disc_number': track.discNumber,
    'track_number': track.trackNumber,
    'duration_ms': track.durationMs,
    'artists': [for (final artist in track.artists) _artistNameJson(artist)],
  };

  /// [playlist] as the server sends it, as [playlistFrom] reads it.
  static Map<String, Object?> playlistJson(Playlist playlist) => {
    'id': playlist.id,
    'name': playlist.name,
    'track_count': playlist.trackCount,
    'duration_ms': playlist.durationMs,
  };

  static Map<String, Object?> _artistNameJson(ArtistName artist) => {
    'id': artist.id,
    'name': artist.name,
  };

  static ArtistName _artistName(Object? json) => switch (json) {
    {'id': final int id, 'name': final String name} => ArtistName(
      id: id,
      name: name,
    ),
    _ => throw const FormatException('Not an artist\'s name.'),
  };

  static String _withQuery(String path, Map<String, String> parameters) =>
      parameters.isEmpty
      ? path
      : Uri(path: path, queryParameters: parameters).toString();

  Future<List<T>> _list<T>(
    String path,
    String sessionToken,
    T Function(Object? entry) read,
  ) async {
    final json = await _client.getJson(path, bearer: sessionToken);
    if (json is! List<Object?>) {
      throw FormatException('Not a list: $path');
    }
    return [for (final entry in json) read(entry)];
  }
}
