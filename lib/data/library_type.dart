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
  photos;

  /// The type the server calls [value]; one this version of the app doesn't know counts as
  /// [others].
  static LibraryType fromServer(String value) =>
      values.asNameMap()[value] ?? others;

  /// The server module that reads a library of this type.
  String get module => switch (this) {
    music => 'music',
    photos => 'photos',
    _ => 'books',
  };
}
