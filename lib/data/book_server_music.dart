import 'dart:typed_data';

import 'package:bookserver/data/browse_api.dart' show SortDirection;
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/data/music_source.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:http/http.dart' as http;

/// The book server's music, asked for with [session]; an album kept in [downloads] has its tracks
/// without the server, and its cover from the device.
class BookServerMusic implements MusicFilterSource {
  const BookServerMusic(this.session, {this.downloads});

  final SessionController session;
  final DownloadsController? downloads;

  @override
  Object get id => switch (session.stage) {
    LoggedIn(:final server) => server,
    _ => BookServerMusic,
  };

  @override
  Future<MusicFilterValues> filtersOf(String libraryKey) => session.authorized(
    (api, token) => MusicApi(api).filtersOf(int.parse(libraryKey), token),
  );

  @override
  Future<List<MusicArtist>> artists(
    String libraryKey, {
    required ArtistOrder order,
    required SortDirection direction,
    String? genre,
  }) => session.authorized(
    (api, token) => MusicApi(api).artistsOf(
      int.parse(libraryKey),
      token,
      order: order,
      direction: direction,
      genre: genre,
    ),
  );

  @override
  Future<List<MusicAlbum>> albums(
    String libraryKey, {
    required AlbumOrder order,
    required SortDirection direction,
    String? genre,
    int? decade,
  }) => session.authorized(
    (api, token) => MusicApi(api).albumsOf(
      int.parse(libraryKey),
      token,
      order: order,
      direction: direction,
      genre: genre,
      decade: decade,
    ),
  );

  @override
  Future<List<MusicAlbum>> albumsOf(
    ArtistCredit artist, {
    String? libraryKey,
  }) => session.authorized(
    (api, token) => MusicApi(api).albumsOfArtist(
      int.parse(artist.key),
      token,
      libraryId: libraryKey == null ? null : int.parse(libraryKey),
    ),
  );

  /// The server's, else — while it doesn't answer — those of the album's download.
  @override
  Future<List<MusicTrack>> tracksOf(Album album) => tracksOrStored(
    () => session.authorized(
      (api, token) => MusicApi(api).tracksOf(int.parse(album.key), token),
    ),
    storedAlbum(album.key),
  );

  @override
  Future<Uint8List> cover(String albumKey, {required int width}) async =>
      await storedAlbum(albumKey)?.cover?.readAsBytes() ??
      await session.authorized(
        (api, token) => api.getBytes(
          MusicApi.albumCoverPath(int.parse(albumKey)),
          bearer: token,
        ),
      );

  @override
  Future<http.StreamedResponse> fetch(
    Track track,
    String method, {
    String? range,
    Future<void>? abort,
  }) => session.authorized(
    (api, token) => api.stream(
      MusicApi.trackFilePath(int.parse(track.key)),
      bearer: token,
      headers: {'range': ?range},
    ),
  );

  /// The download of the album [albumKey]; null while it has none.
  StoredMusicList? storedAlbum(String albumKey) => downloads?.storedMusic((
    kind: MusicListKind.album,
    id: int.parse(albumKey),
  ));
}

/// The tracks [load] answers; when that fails, [stored]'s, if there is one.
Future<List<MusicTrack>> tracksOrStored(
  Future<List<MusicTrack>> Function() load,
  StoredMusicList? stored,
) async {
  try {
    return await load();
  } on Exception {
    if (stored == null) {
      rethrow;
    }
    return stored.tracks;
  }
}
