import 'dart:async';

import 'package:bookserver/data/epub_book.dart';
import 'package:flutter/services.dart';

/// Loads the [files] of one font family under the name [family].
typedef FontLoad = Future<void> Function(String family, List<Uint8List> files);

/// The fonts a book brings, each family loaded under a name of the book's own once per run of the
/// app.
class BookFonts {
  BookFonts(this.book, this.id, {FontLoad? loadFont})
    : _loadFont = loadFont ?? _loadWithFontLoader;

  final EpubBook book;

  /// The book's id on the server, which keeps its fonts apart from another book's.
  final int id;

  final FontLoad _loadFont;

  /// The font families loaded in this run of the app, by name: Flutter can't unload a font, so
  /// each is loaded once.
  static final _loaded = <String, Future<void>>{};

  /// The name the book's font [family] is loaded under.
  String nameOf(String family) => 'book$id-$family';

  /// Loads [families] — each family's files in the book — that this run hasn't loaded yet.
  Future<void> load(Map<String, List<String>> families) => Future.wait([
    for (final MapEntry(key: family, value: files) in families.entries)
      _loaded[nameOf(family)] ??= _load(nameOf(family), files),
  ]);

  Future<void> _load(String name, List<String> files) async {
    try {
      await _loadFont(name, [for (final path in files) ?book.read(path)]);
    } on Exception {
      // A font that can't be loaded leaves its text in the default font.
    }
  }
}

Future<void> _loadWithFontLoader(String family, List<Uint8List> files) {
  final loader = FontLoader(family);
  for (final bytes in files) {
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  return loader.load();
}
