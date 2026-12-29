import 'dart:typed_data';

import 'package:bookserver/data/photo_items.dart';
import 'package:bookserver/data/photo_source.dart';
import 'package:bookserver/data/photos_api.dart' show PhotoAlbumContents;

import 'images.dart';

class FakeSourcePhoto implements SourcePhoto {
  const FakeSourcePhoto(this.key);

  @override
  final String key;
  @override
  DateTime get takenAt => DateTime.utc(2025, 3, 4, 12);
  @override
  int get width => 4;
  @override
  int get height => 3;
}

class FakeSourceAlbum implements SourceAlbum {
  const FakeSourceAlbum(this.key, this.name, {this.photos = const []});

  @override
  final String key;
  @override
  final String name;
  final List<FakeSourcePhoto> photos;
  @override
  int get totalPhotoCount => photos.length;
  @override
  String? get coverPhotoKey => photos.firstOrNull?.key;
}

/// A server other than the book server, told apart by [id], with [albumList] in its library and
/// neither a timeline nor details. [asked] keeps every request; [failure], while set, answers them
/// all.
class FakePhotoSource implements PhotoSource {
  FakePhotoSource(this.id, {this.albumList = const []});

  @override
  final String id;
  final List<FakeSourceAlbum> albumList;
  final asked = <String>[];
  Exception? failure;
  var hasThumbnails = true;

  T _answer<T>(String request, T answer) {
    asked.add(request);
    if (failure case final failure?) {
      throw failure;
    }
    return answer;
  }

  List<FakeSourcePhoto> _photosOf(SourceAlbum album) =>
      albumList.singleWhere((one) => one.key == album.key).photos;

  @override
  Future<List<SourceAlbum>> albums(String libraryKey) async =>
      _answer('albums $libraryKey', albumList);

  @override
  Future<PhotoAlbumContents> contentsOf(SourceAlbum album) async {
    final count = _photosOf(album).length;
    return _answer(
      'contents ${album.key}',
      PhotoAlbumContents(
        photoCount: count,
        listedCount: count,
        albums: const [],
      ),
    );
  }

  @override
  Future<List<SourcePhoto>> photosIn(
    SourceAlbum album, {
    required int offset,
    required int limit,
  }) async => _answer(
    'photos ${album.key} from $offset',
    _photosOf(album).skip(offset).take(limit).toList(),
  );

  @override
  Future<Uint8List> thumbnail(String photoKey) async => _answer(
    'thumbnail $photoKey',
    hasThumbnails ? onePixelPng : Uint8List(0),
  );

  @override
  Future<Uint8List> original(String photoKey) async =>
      _answer('original $photoKey', onePixelPng);
}
