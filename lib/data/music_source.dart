import 'dart:typed_data';

import 'package:bookserver/data/browse_api.dart' show SortDirection;
import 'package:bookserver/data/music_api.dart'
    show AlbumOrder, ArtistOrder, MusicFilterValues;
import 'package:bookserver/data/music_items.dart';
import 'package:http/http.dart' as http;

/// A server the music screens and the player's queue read from. What it answers — an album, a
/// track — is only good for asking the same source again.
abstract interface class MusicSource {
  /// Tells its server apart from every other, by equality: two servers may use the same keys.
  Object get id;

  /// The main artists of library [libraryKey]'s albums, in [order], running [direction]'s way.
  Future<List<Artist>> artists(
    String libraryKey, {
    required ArtistOrder order,
    required SortDirection direction,
  });

  /// Library [libraryKey]'s albums, in [order], running [direction]'s way.
  Future<List<Album>> albums(
    String libraryKey, {
    required AlbumOrder order,
    required SortDirection direction,
  });

  /// The albums [artist] is a main artist of, oldest first — only library [libraryKey]'s when one
  /// is given.
  Future<List<Album>> albumsOf(ArtistCredit artist, {String? libraryKey});

  /// [album]'s tracks by disc, number, then title.
  Future<List<Track>> tracksOf(Album album);

  /// The cover of the album [albumKey], at least [width] pixels wide where the server has it that
  /// large.
  Future<Uint8List> cover(String albumKey, {required int width});

  /// Opens [track]'s file as the player asks for it: a GET or a HEAD, for the [range] of bytes it
  /// wants; completing [abort] drops it.
  Future<http.StreamedResponse> fetch(
    Track track,
    String method, {
    String? range,
    Future<void>? abort,
  });
}

/// A source that can keep its lists to a genre, and its albums to a decade by its first year.
abstract interface class MusicFilterSource implements MusicSource {
  /// What library [libraryKey]'s lists can be filtered by.
  Future<MusicFilterValues> filtersOf(String libraryKey);

  @override
  Future<List<Artist>> artists(
    String libraryKey, {
    required ArtistOrder order,
    required SortDirection direction,
    String? genre,
  });

  @override
  Future<List<Album>> albums(
    String libraryKey, {
    required AlbumOrder order,
    required SortDirection direction,
    String? genre,
    int? decade,
  });
}
