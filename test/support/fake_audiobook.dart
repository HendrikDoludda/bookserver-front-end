import 'dart:convert';
import 'dart:typed_data';

import 'package:bookserver/data/audiobook_source.dart';
import 'package:bookserver/data/browse_api.dart' show Place;
import 'package:http/http.dart' as http;

/// An audio book of the server [server], not the book server: two tracks of 1 and 2 s, a chapter
/// at each start, opened at [openedAt] ms of it. [asked] keeps what it was asked for, [kept] every
/// place handed over, `end` before the last and `close` as it closes; [failure], while set,
/// answers every ask.
class FakeAudiobook implements Audiobook {
  FakeAudiobook(
    this.server,
    this.key, {
    this.title = 'Emma',
    this.openedAt = 0,
    this.hasPlace = true,
    this.following,
  });

  final String server;
  @override
  final String key;
  @override
  final String title;
  final int openedAt;
  final bool hasPlace;
  final FakeAudiobook? following;
  final asked = <String>[];
  final kept = <String>[];
  Exception? failure;

  T _answer<T>(String request, T answer) {
    asked.add(request);
    if (failure case final failure?) {
      throw failure;
    }
    return answer;
  }

  @override
  Object get id => (server, key);
  @override
  String? get author => 'Jane Austen';
  @override
  String? get series => null;

  @override
  Future<AudiobookContents> load() async => _answer(
    'load',
    AudiobookContents(
      tracks: [
        (path: '/$key/a', durationMs: 1000),
        (path: '/$key/b', durationMs: 2000),
      ],
      chapters: const [
        (track: 1, startMs: 0, name: 'One'),
        (track: 2, startMs: 0, name: 'Two'),
      ],
      fetch: (method, path, {range, abort}) async => _answer(
        '$method $path',
        http.StreamedResponse(Stream.value(utf8.encode('$server$path')), 200),
      ),
      place: hasPlace ? _FakePlace(this) : null,
    ),
  );

  @override
  Future<Uint8List> cover({required int width}) async =>
      _answer('cover', utf8.encode('cover of $key'));

  @override
  Future<Audiobook?> next() async => _answer('next', following);
}

class _FakePlace implements AudiobookPlace, PlaceKeeper {
  _FakePlace(this._book);

  final FakeAudiobook _book;

  @override
  int openAt(int total) => _book.openedAt;

  @override
  PlaceKeeper keep(Place opening) => this;

  @override
  void moved(int position, int total) => _book.kept.add('$position/$total');

  @override
  void ended(int position, int total) => _book.kept.add('end $position/$total');

  @override
  void saveNow() {}

  @override
  void close() => _book.kept.add('close');
}
