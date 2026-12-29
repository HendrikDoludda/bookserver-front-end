import 'dart:convert';
import 'dart:typed_data';

import 'package:bookserver/data/browse_api.dart' show SortDirection;
import 'package:bookserver/data/music_api.dart' show AlbumOrder, ArtistOrder;
import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/data/music_source.dart';
import 'package:http/http.dart' as http;

class FakeArtist implements Artist {
  const FakeArtist(this.key, this.name, {this.albumCount = 1});

  @override
  final String key;
  @override
  final String name;
  @override
  final int albumCount;
  @override
  String get initial => name[0];
}

class FakeAlbum implements Album {
  const FakeAlbum(this.key, this.title, {this.artist, this.hasCover = false});

  @override
  final String key;
  @override
  final String title;
  @override
  final FakeArtist? artist;
  @override
  final bool hasCover;
  @override
  String get initial => title[0];
  @override
  bool get variousArtists => false;
  @override
  int? get year => 2001;
  @override
  int get trackCount => 2;
  @override
  int get durationMs => 400000;
  @override
  String? get genres => 'Jazz';
  @override
  String? get releaseType => null;
}

class FakeTrack implements Track {
  const FakeTrack(this.key, this.title, {this.albumKey = 'x9'});

  @override
  final String key;
  @override
  final String title;
  @override
  final String albumKey;
  @override
  int? get discNumber => null;
  @override
  int? get trackNumber => null;
  @override
  int? get durationMs => 200000;
  @override
  List<ArtistCredit> get artists => const [];
}

/// A server other than the book server, told apart by [id]: its lists as given, each file
/// `<id> <track>`. [asked] keeps every request; [failure], while set, answers them all.
class FakeMusicSource implements MusicSource {
  FakeMusicSource(
    this.id, {
    this.artistList = const [],
    this.albumList = const [],
    this.trackList = const [],
  });

  @override
  final String id;
  final List<Artist> artistList;
  final List<Album> albumList;
  final List<Track> trackList;
  final asked = <String>[];
  Exception? failure;

  T _answer<T>(String request, T answer) {
    asked.add(request);
    if (failure case final failure?) {
      throw failure;
    }
    return answer;
  }

  @override
  Future<List<Artist>> artists(
    String libraryKey, {
    required ArtistOrder order,
    required SortDirection direction,
  }) async => _answer('artists $libraryKey', artistList);

  @override
  Future<List<Album>> albums(
    String libraryKey, {
    required AlbumOrder order,
    required SortDirection direction,
  }) async => _answer('albums $libraryKey', albumList);

  @override
  Future<List<Album>> albumsOf(
    ArtistCredit artist, {
    String? libraryKey,
  }) async => _answer('albums of ${artist.key} in $libraryKey', albumList);

  @override
  Future<List<Track>> tracksOf(Album album) async =>
      _answer('tracks ${album.key}', trackList);

  @override
  Future<Uint8List> cover(String albumKey, {required int width}) async =>
      _answer('cover $albumKey', utf8.encode('not a picture'));

  @override
  Future<http.StreamedResponse> fetch(
    Track track,
    String method, {
    String? range,
    Future<void>? abort,
  }) async => _answer(
    '$method ${track.key} $range',
    http.StreamedResponse(Stream.value(utf8.encode('$id ${track.key}')), 200),
  );
}
