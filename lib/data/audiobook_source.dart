import 'dart:typed_data';

import 'package:bookserver/data/browse_api.dart' show Place, TrackChapter;
import 'package:bookserver/data/media/loopback_proxy.dart';

/// An audio book on some server, as the player opens it and its screens show it.
abstract interface class Audiobook {
  /// Tells the book apart from every other on any server, by equality.
  Object get id;

  /// The server's id for it, unique on that server alone.
  String get key;
  String get title;
  String? get author;

  /// The name of the series it is in; null outside any.
  String? get series;

  /// Asks its server for what the player needs to play it.
  Future<AudiobookContents> load();

  /// Its cover, at least [width] pixels wide where the server has it that large.
  Future<Uint8List> cover({required int width});

  /// The book after it in its series; null for the last, and for one in no series.
  Future<Audiobook?> next();
}

/// What an [Audiobook] plays: its [tracks] in play order, each with the path the engine opens and
/// its length where the server knows it, and its [chapters] in the book's order.
class AudiobookContents {
  const AudiobookContents({
    required this.tracks,
    required this.chapters,
    required this.fetch,
    this.durationMs,
    this.place,
  });

  final List<({String path, int? durationMs})> tracks;
  final List<TrackChapter> chapters;

  /// Answers the engine for the tracks' paths; null when they are files on the device.
  final PlayerFetch? fetch;

  /// The whole book's length as the server states it.
  final int? durationMs;

  /// The user's place in the book; null when it didn't load, and then none is saved.
  final AudiobookPlace? place;
}

/// The user's place in a book, as its server keeps it.
abstract interface class AudiobookPlace {
  /// Where the book opens, in milliseconds of its [total].
  int openAt(int total);

  /// Keeps the place from now on, the book opened at [opening].
  PlaceKeeper keep(Place opening);
}

/// Takes the place in a book while it plays, in milliseconds of its length, and brings it to where
/// it is kept.
abstract interface class PlaceKeeper {
  /// The place moved to [position] of [total].
  void moved(int position, int total);

  /// The book played to its end, at [position] of [total].
  void ended(int position, int total);

  /// Sends a place still waiting, at once.
  void saveNow();

  /// Sends a place still waiting: the book closes, and no more follow.
  void close();
}
