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
  reports;

  /// The type the server calls [value]; one this version of the app doesn't know counts as
  /// [others].
  static LibraryType fromServer(String value) =>
      values.asNameMap()[value] ?? others;

  /// Whether libraries of this type are filled from folders; reports are written in the app.
  bool get readsFolders => this != reports;

  /// The server module a library of this type belongs to.
  String get module => switch (this) {
    music => 'music',
    photos => 'photos',
    reports => 'reports',
    _ => 'books',
  };
}
