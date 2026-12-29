/// Someone a track or an album names, on whichever server it is.
abstract interface class ArtistCredit {
  /// The server's id for them, unique on that server alone.
  String get key;
  String get name;
}

/// An artist in a music library's list: a main artist of [albumCount] of its albums.
abstract interface class Artist implements ArtistCredit {
  /// The letter the name is filed under, `#` for a digit, a sign or another script.
  String get initial;
  int get albumCount;
}

/// An album in a music library: its one main artist, else [variousArtists] when it has several.
abstract interface class Album {
  /// The server's id for it, unique on that server alone.
  String get key;
  String get title;

  /// The letter the title is filed under, as [Artist.initial].
  String get initial;
  ArtistCredit? get artist;
  bool get variousArtists;
  int? get year;
  int get trackCount;
  int get durationMs;
  bool get hasCover;

  /// Its genres, joined by ", ".
  String? get genres;

  /// What kind of release it is, such as Album or EP.
  String? get releaseType;
}

/// A track of an album, its artists in their order.
abstract interface class Track {
  /// The server's id for it, unique on that server alone.
  String get key;
  String get title;

  /// The [Album.key] of its album.
  String get albumKey;
  int? get discNumber;
  int? get trackNumber;
  int? get durationMs;
  List<ArtistCredit> get artists;
}
