import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/book_server_audiobook.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  const dune = Book(id: 5, title: 'Dune', format: BookFormat.audioFolder);
  final tracks = {
    'tracks': [
      {'number': 1, 'file_name': '1.flac', 'duration_ms': 1000},
    ],
    'chapters': <Object?>[],
  };

  /// Book 5 on a server that answers [more] by path besides its tracks.
  Future<BookServerAudiobook> bookOn([
    Map<String, http.Response Function()> more = const {},
  ]) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        final path when more.containsKey(path) => more[path]!(),
        '/api/v1/books/5/tracks' => jsonAnswer(tracks),
        _ => notFound(),
      },
    );
    return BookServerAudiobook(await signedInSession(server), dune);
  }

  test(
    'loads its tracks with their paths; without its details, no place',
    () async {
      final contents = await (await bookOn()).load();

      expect(contents.tracks, [
        (path: '/api/v1/books/5/tracks/1', durationMs: 1000),
      ]);
      expect(contents.fetch, isNotNull);
      expect(contents.place, isNull);
    },
  );

  test('opens where its details say, in proportion to its length', () async {
    final book = await bookOn({
      '/api/v1/books/5': () => jsonAnswer({
        'series': 4,
        'reading_mode': 'ltr',
        'format': 'audio_folder',
        'duration_ms': 1000,
        'progress': {'position': 400, 'total': 1000, 'finished': false},
      }),
    });
    final contents = await book.load();

    expect(contents.durationMs, 1000);
    expect(contents.place!.openAt(1000), 400);
  });

  test("throws when its tracks don't come, whatever its details do", () async {
    final book = await bookOn({
      '/api/v1/books/5/tracks': () => http.Response('', 503),
    });

    await expectLater(book.load(), throwsA(isA<ConnectionException>()));
  });

  test('a book is the same however often it is made, and not the same as one with another '
      'number', () async {
    final book = await bookOn();
    final again = BookServerAudiobook(book.session, dune);
    final other = BookServerAudiobook(
      book.session,
      const Book(id: 6, title: 'Dune', format: BookFormat.audio),
    );

    expect(book.id, again.id);
    expect(book.id, isNot(other.id));
  });
}
