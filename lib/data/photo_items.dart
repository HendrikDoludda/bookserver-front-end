/// A photo in a photo library, on whichever server it is.
abstract interface class SourcePhoto {
  /// The server's id for it, unique on that server alone.
  String get key;

  /// When it was taken on the camera's own clock, whose time zone nobody knows: kept as UTC, so no
  /// device moves it to another day.
  DateTime get takenAt;

  /// Its size in pixels, as shown.
  int get width;
  int get height;
}

/// An album in a photo library's list.
abstract interface class SourceAlbum {
  /// The server's id for it, unique on that server alone.
  String get key;
  String get name;

  /// The photos in it and in every album below it, those this device can't display too.
  int get totalPhotoCount;

  /// The [SourcePhoto.key] of the photo whose thumbnail stands for it; null without any photo.
  String? get coverPhotoKey;
}
