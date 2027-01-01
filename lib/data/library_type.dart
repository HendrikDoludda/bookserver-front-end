/// What a library holds, by the server's name for it.
enum LibraryType {
  books,
  audiobooks,
  comics,
  manga,
  magazines,
  documents,
  others,
  music,
  photos,
  reports,
  movies,
  shows;

  /// The type the server calls [value]; one this version of the app doesn't know counts as
  /// [others].
  static LibraryType fromServer(String value) =>
      values.asNameMap()[value] ?? others;

  /// Whether a library of this type is made by adding its one folder, never without it.
  bool get hasOneFolder => this == reports;

  /// The server module a library of this type belongs to.
  String get module => switch (this) {
    music => 'music',
    photos => 'photos',
    reports => 'reports',
    movies || shows => 'video',
    _ => 'books',
  };
}
