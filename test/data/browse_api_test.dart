import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  BrowseApi apiFor(FakeServer server) =>
      BrowseApi(ApiClient(server.client, origin));

  /// A book exactly as `GET /api/v1/series/{id}/books` sends one.
  Map<String, Object?> bookJson({
    int id = 7,
    String title = 'The Long Road',
    String format = 'cbz',
    int? volume = 1,
    num? chapter,
  }) => {
    'id': id,
    'title': title,
    'author': 'Unknown Author',
    'format': format,
    'tags': <String>[],
    'description': null,
    'language': null,
    'page_count': null,
    'series': 2,
    'volume_number': volume,
    'chapter_number': chapter,
    'page_number': null,
    'last_modified': null,
    'file_size': null,
  };

  void expectGet(FakeServer server, String path) {
    final request = server.requests.single;
    expect(request.method, 'GET');
    expect(request.url.path, path);
    expect(request.headers['authorization'], 'Bearer session-1');
  }

  test('lists the libraries', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {
          'id': 1,
          'name': '/books',
          'library_type': 'Books',
          'cover_image': null,
          'description': null,
          'series_count': 12,
        },
        {
          'id': 2,
          'name': '/manga',
          'library_type': 'Comics',
          'cover_image': null,
          'description': null,
          'series_count': 0,
        },
      ]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect(
      [
        for (final library in libraries)
          (library.id, library.name, library.seriesCount),
      ],
      [(1, '/books', 12), (2, '/manga', 0)],
    );
    expectGet(server, '/api/v1/libraries');
  });

  test(
    "reads each library's type; one left out or unknown counts as others",
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          {
            'id': 1,
            'name': 'Comics',
            'library_type': 'comics',
            'series_count': 1,
          },
          {'id': 2, 'name': 'Old', 'series_count': 1},
          {
            'id': 3,
            'name': 'Maps',
            'library_type': 'atlases',
            'series_count': 1,
          },
          {
            'id': 4,
            'name': 'Audio',
            'library_type': 'audiobooks',
            'series_count': 1,
          },
        ]),
      );

      final libraries = await apiFor(server).libraries('session-1');

      expect(
        [for (final library in libraries) library.type],
        [
          LibraryType.comics,
          LibraryType.others,
          LibraryType.others,
          LibraryType.audiobooks,
        ],
      );
    },
  );

  test("keeps a music, a photo and a reports library, typed, and leaves out another module's, which has no series count, but no entry without a name", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {'id': 1, 'name': 'Manga', 'series_count': 2},
        {'id': 2, 'name': 'Albums', 'library_type': 'music'},
        {'id': 3, 'name': 'Comics', 'series_count': 0},
        {'id': 4, 'name': 'Clips', 'library_type': 'video'},
        {'id': 5, 'name': 'Trips', 'library_type': 'photos'},
        {'id': 6, 'name': 'Notes', 'library_type': 'reports'},
      ]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect([for (final library in libraries) library.id], [1, 2, 3, 5, 6]);
    expect(libraries[4].type, LibraryType.reports);
    expect(libraries[3].type, LibraryType.photos);
    expect(libraries[1].name, 'Albums');
    expect(libraries[1].type, LibraryType.music);
    expect(libraries[1].seriesCount, 0);

    final nameless = FakeServer(
      (_) async => jsonAnswer([
        {'id': 1, 'series_count': 2},
      ]),
    );
    await expectLater(
      apiFor(nameless).libraries('session-1'),
      throwsFormatException,
    );
  });

  test("lists a library's series", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {
          'id': 4,
          'name': 'alpha',
          'description': null,
          'cover_image': null,
          'start_release_year': null,
          'end_release_year': null,
          'book_count': 7,
        },
      ]),
    );

    final series = await apiFor(server).seriesOf(3, 'session-1');

    expect(
      [for (final one in series) (one.id, one.name, one.bookCount)],
      [(4, 'alpha', 7)],
    );
    expectGet(server, '/api/v1/libraries/3/series');
  });

  test("lists a series' books with their format, volume and chapter", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        bookJson(id: 7, volume: 1),
        bookJson(id: 8, volume: 2, chapter: 12, format: 'image_comic'),
        bookJson(id: 9, title: 'Extras', volume: null, format: 'pdf'),
      ]),
    );

    final books = await apiFor(server).booksOf(2, 'session-1');

    expect(
      [
        for (final book in books)
          (book.id, book.title, book.format, book.volume, book.chapter),
      ],
      [
        (7, 'The Long Road', BookFormat.cbz, 1, null),
        (8, 'The Long Road', BookFormat.imageComic, 2, 12),
        (9, 'Extras', BookFormat.pdf, null, null),
      ],
    );
    expectGet(server, '/api/v1/series/2/books');
  });

  test('a decimal chapter reads as one, and keeps the list whole', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        bookJson(id: 7, volume: null, chapter: 1.5),
        bookJson(id: 8, volume: null, chapter: 12),
      ]),
    );

    final books = await apiFor(server).booksOf(2, 'session-1');

    expect([for (final book in books) book.chapter], [1.5, 12]);
  });

  test(
    "asks for a book's next one, read as the series' list reads it",
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer({
          ...bookJson(id: 8, volume: null, chapter: 1.5),
          'progress': {'position': 3, 'total': 10, 'finished': false},
        }),
      );

      final next = await apiFor(server).nextBook(7, 'session-1');

      expect(
        (next?.id, next?.chapter, next?.format, next?.progress.place?.position),
        (8, 1.5, BookFormat.cbz, 3),
      );
      expectGet(server, '/api/v1/books/7/next');
    },
  );

  test('none after the last book, or for a book in no series', () async {
    final server = FakeServer((_) async => jsonAnswer(null));

    expect(await apiFor(server).nextBook(9, 'session-1'), isNull);
    expectGet(server, '/api/v1/books/9/next');
  });

  test('refuses a next book of another shape', () async {
    for (final answer in <Object?>[
      [bookJson()],
      {...bookJson(), 'volume_number': '1'},
      'Volume 2',
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).nextBook(7, 'session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test(
    "asks for the book of a series the user is on, with their progress in it",
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer({
          ...bookJson(id: 8, volume: 2),
          'progress': {'position': 9, 'total': 10, 'finished': true},
        }),
      );

      final book = await apiFor(server).currentBook(4, 'session-1');

      expect((book?.id, book?.volume, book?.progress.finished), (8, 2, true));
      expect(
        book?.progress.openAt(10),
        0,
        reason: 'a finished one opens at its start',
      );
      expectGet(server, '/api/v1/series/4/current_book');
    },
  );

  test(
    'no current book for a series without books; another shape is refused',
    () async {
      final empty = FakeServer((_) async => jsonAnswer(null));
      expect(await apiFor(empty).currentBook(4, 'session-1'), isNull);

      for (final answer in <Object?>[
        [bookJson()],
        'Volume 2',
      ]) {
        final server = FakeServer((_) async => jsonAnswer(answer));
        await expectLater(
          apiFor(server).currentBook(4, 'session-1'),
          throwsFormatException,
          reason: '$answer',
        );
      }
    },
  );

  test('reads every format the server names, any other as unsupported', () {
    for (final (value, format) in [
      ('pdf', BookFormat.pdf),
      ('epub', BookFormat.epub),
      ('cbz', BookFormat.cbz),
      ('image_comic', BookFormat.imageComic),
      ('audio', BookFormat.audio),
      ('audio_folder', BookFormat.audioFolder),
      ('none', BookFormat.unsupported),
      ('mobi', BookFormat.unsupported),
    ]) {
      expect(BookFormat.fromServer(value), format, reason: value);
    }
  });

  test('only the audio formats are listened to', () {
    expect(
      [
        for (final format in BookFormat.values)
          if (format.isAudio) format,
      ],
      [BookFormat.audio, BookFormat.audioFolder],
    );
  });

  test("a listed book and a book's own answer carry an audio book's length and narrators; none for "
      'any other book, a length that is no count, or a blank narrator', () {
    Map<String, Object?> answer(Object? duration, Object? narrator) => {
      ...bookJson(format: 'audio_folder'),
      'series': 2,
      'reading_mode': 'ltr',
      'duration_ms': duration,
      'narrator': narrator,
    };

    for (final (duration, narrator, expected) in [
      (
        1440806,
        'Scott Brick, Simon Vance',
        (1440806, 'Scott Brick, Simon Vance'),
      ),
      (0, 'Scott Brick', (0, 'Scott Brick')),
      (null, null, (null, null)),
      (-1, '  ', (null, null)),
      ('1440806', 7, (null, null)),
    ]) {
      final listed = bookFrom(answer(duration, narrator));
      final details = bookDetailsFrom(answer(duration, narrator));
      expect(
        (listed.durationMs, listed.narrator),
        expected,
        reason: '$duration',
      );
      expect(
        (details.durationMs, details.narrator),
        expected,
        reason: '$duration',
      );
    }
    final older = bookJson(format: 'cbz');
    expect(
      (bookFrom(older).durationMs, bookFrom(older).narrator),
      (null, null),
    );
  });

  test(
    "a book's details with another progress keep its length and narrators",
    () {
      const details = BookDetails(
        seriesId: 2,
        mode: ReadingMode.ltr,
        format: BookFormat.audio,
        durationMs: 1440806,
        narrator: 'Scott Brick',
      );

      final moved = details.withProgress(
        const Progress(place: (position: 60000, total: 1440806)),
      );

      expect(
        (moved.format, moved.durationMs, moved.narrator, moved.progress.place),
        (
          BookFormat.audio,
          1440806,
          'Scott Brick',
          (position: 60000, total: 1440806),
        ),
      );
    },
  );

  group('an audio book\'s tracks', () {
    Map<String, Object?> track(int number, String name, Object? duration) => {
      'number': number,
      'file_name': name,
      'duration_ms': duration,
    };
    Map<String, Object?> chapter(int track, int start, String? name) => {
      'track': track,
      'start_ms': start,
      'name': name,
    };

    test('are listed in play order with their lengths, and the chapters they mark, with the session', () async {
      final server = FakeServer(
        (_) async => jsonAnswer({
          'tracks': [
            track(1, 'CD1/01 Opening.flac', 1000),
            track(2, 'CD1/02.flac', null),
            track(3, 'CD2/01.flac', -5),
          ],
          'chapters': [
            chapter(1, 0, 'Opening'),
            chapter(2, 0, null),
            chapter(3, 0, 'Arrakis'),
            chapter(3, 0, 'Arrakis, again'),
            chapter(3, 2500, 'Dune'),
          ],
        }),
      );

      final listing = await apiFor(server).tracksOf(5, 'session-1');

      expectGet(server, '/api/v1/books/5/tracks');
      expect(listing.tracks, [
        (number: 1, fileName: 'CD1/01 Opening.flac', durationMs: 1000),
        (number: 2, fileName: 'CD1/02.flac', durationMs: null),
        (number: 3, fileName: 'CD2/01.flac', durationMs: null),
      ]);
      expect(listing.chapters, [
        (track: 1, startMs: 0, name: 'Opening'),
        (track: 2, startMs: 0, name: null),
        (track: 3, startMs: 0, name: 'Arrakis'),
        (track: 3, startMs: 0, name: 'Arrakis, again'),
        (track: 3, startMs: 2500, name: 'Dune'),
      ]);
    });

    test('a book without tracks lists none', () {
      final listing = bookTracksFrom({'tracks': [], 'chapters': []});

      expect(listing.tracks, isEmpty);
      expect(listing.chapters, isEmpty);
    });

    test('each is served at its own path, counted from 1', () {
      expect(trackPath(5, 1), '/api/v1/books/5/tracks/1');
      expect(trackPath(12, 30), '/api/v1/books/12/tracks/30');
    });

    test('an answer of another shape, tracks out of their numbers, or chapters out of the '
        "book's order or its tracks is a FormatException", () async {
      final two = [track(1, '01.flac', 1000), track(2, '02.flac', 1000)];
      for (final broken in <Object?>[
        [],
        {'tracks': two},
        {'chapters': []},
        {'tracks': two, 'chapters': null},
        {
          'tracks': [track(0, '00.flac', 1000), track(1, '01.flac', 1000)],
          'chapters': [],
        },
        {
          'tracks': [track(1, '01.flac', 1000), track(3, '03.flac', 1000)],
          'chapters': [],
        },
        {
          'tracks': [track(2, '02.flac', 1000), track(1, '01.flac', 1000)],
          'chapters': [],
        },
        {
          'tracks': [
            {'number': 1, 'duration_ms': 1000},
          ],
          'chapters': [],
        },
        {
          'tracks': [
            {'number': '1', 'file_name': '01.flac', 'duration_ms': 1000},
          ],
          'chapters': [],
        },
        {
          'tracks': two,
          'chapters': [chapter(0, 0, null)],
        },
        {
          'tracks': two,
          'chapters': [chapter(3, 0, null)],
        },
        {
          'tracks': two,
          'chapters': [chapter(1, -1, null)],
        },
        {
          'tracks': two,
          'chapters': [chapter(2, 0, 'B'), chapter(1, 500, 'A')],
        },
        {
          'tracks': two,
          'chapters': [chapter(1, 500, 'B'), chapter(1, 499, 'A')],
        },
        {
          'tracks': two,
          'chapters': [
            {'track': 1, 'start_ms': 0, 'name': 7},
          ],
        },
        {
          'tracks': two,
          'chapters': [
            {'track': 1, 'start_ms': 0},
          ],
        },
      ]) {
        final server = FakeServer((_) async => jsonAnswer(broken));
        await expectLater(
          apiFor(server).tracksOf(5, 'session-1'),
          throwsA(isA<FormatException>()),
          reason: '$broken',
        );
      }
    });
  });

  test(
    "lists a book's pages, each with its size where the server could read it",
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          {'number': 1, 'width': 1200, 'height': 1800},
          {'number': 2, 'width': 2400, 'height': 1800},
          {'number': 3, 'width': null, 'height': null},
          {'number': 4, 'width': 0, 'height': 1800},
          {'number': 5, 'width': 1200, 'height': '1800'},
          {'number': 6},
        ]),
      );

      final pages = await apiFor(server).pagesOf(5, 'session-1');

      expect(
        [for (final page in pages) (page.number, page.size)],
        [
          (1, const Size(1200, 1800)),
          (2, const Size(2400, 1800)),
          (3, null),
          (4, null),
          (5, null),
          (6, null),
        ],
      );
      expectGet(server, '/api/v1/books/5/pages');
    },
  );

  test("reads a book's chapters added by hand, in the server's order, with the session", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {'id': 3, 'book_id': 5, 'name': 'Prologue', 'page': 0},
        {'id': 1, 'book_id': 5, 'name': 'Chapter 1', 'page': 4},
      ]),
    );

    final chapters = await apiFor(server).chaptersOf(5, 'session-1');

    expect(chapters, [
      (id: 3, name: 'Prologue', page: 0),
      (id: 1, name: 'Chapter 1', page: 4),
    ]);
    expectGet(server, '/api/v1/books/5/chapters');
  });

  test('a server older than chapters answers 404', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'not_found'}, 404),
    );

    await expectLater(
      apiFor(server).chaptersOf(5, 'session-1'),
      throwsA(
        isA<ApiException>().having((error) => error.status, 'status', 404),
      ),
    );
  });

  /// A book exactly as `GET /api/v1/books/{id}` sends one.
  Map<String, Object?> detailsJson({int? series = 2, String mode = 'rtl'}) => {
    ...bookJson(),
    'series': series,
    'reading_mode': mode,
  };

  test(
    "reads a book's series and the mode the user reads it in, with the session",
    () async {
      final server = FakeServer((_) async => jsonAnswer(detailsJson()));

      final details = await apiFor(server).book(7, 'session-1');

      expect((details.seriesId, details.mode), (2, ReadingMode.rtl));
      expectGet(server, '/api/v1/books/7');
    },
  );

  test(
    "a book's own answer brings its description, and a blank one none",
    () async {
      for (final (description, expected) in <(Object?, String?)>[
        ('Guts returns.', 'Guts returns.'),
        ('  \n ', null),
        (null, null),
      ]) {
        final server = FakeServer(
          (_) async =>
              jsonAnswer({...detailsJson(), 'description': description}),
        );

        final details = await apiFor(server).book(7, 'session-1');

        expect(details.description, expected, reason: '$description');
      }
      final older = FakeServer((_) async => jsonAnswer(detailsJson()));
      expect((await apiFor(older).book(7, 'session-1')).description, isNull);
    },
  );

  test("a list's book brings its display title, shown in place of its title; a blank one and an "
      "older server's none", () async {
    Map<String, Object?> book(int id, [Object? displayTitle = 'absent']) => {
      'id': id,
      'title': 'Harry Potter',
      'format': 'epub',
      'volume_number': id,
      'chapter_number': null,
      if (displayTitle != 'absent') 'display_title': displayTitle,
    };
    final server = FakeServer(
      (_) async => jsonAnswer([
        book(1, "Harry Potter and the Philosopher's Stone"),
        book(2, null),
        book(3, '  '),
        book(4),
      ]),
    );

    final books = await apiFor(server).booksOf(2, 'session-1');

    expect(
      [for (final book in books) (book.displayTitle, book.shownTitle)],
      [
        (
          "Harry Potter and the Philosopher's Stone",
          "Harry Potter and the Philosopher's Stone",
        ),
        (null, 'Harry Potter'),
        (null, 'Harry Potter'),
        (null, 'Harry Potter'),
      ],
    );
  });

  test(
    "a book's own answer brings its file's name, format, size and length",
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer({
          ...detailsJson(),
          'format': 'cbz',
          'file_name': 'Hellboy V1.cbz',
          'file_size': 45200000,
          'page_count': 212,
          'word_count': null,
        }),
      );

      final details = await apiFor(server).book(7, 'session-1');

      expect(
        (
          details.format,
          details.fileName,
          details.fileSize,
          details.pageCount,
          details.wordCount,
        ),
        (BookFormat.cbz, 'Hellboy V1.cbz', 45200000, 212, null),
      );
    },
  );

  test("a flowing EPUB's own answer brings its words; an older server's none of the file's details", () async {
    final flowing = FakeServer(
      (_) async => jsonAnswer({
        ...detailsJson(),
        'format': 'epub',
        'page_count': null,
        'word_count': 69859,
      }),
    );
    final older = FakeServer(
      (_) async =>
          jsonAnswer({'series': 2, 'reading_mode': 'rtl', 'format': 'cbr'}),
    );

    final epub = await apiFor(flowing).book(7, 'session-1');
    final old = await apiFor(older).book(7, 'session-1');

    expect((epub.pageCount, epub.wordCount), (null, 69859));
    expect(
      (old.format, old.fileName, old.fileSize, old.pageCount, old.wordCount),
      (BookFormat.unsupported, null, null, null, null),
    );
  });

  test("a book's own answer brings its details and the fields set by hand, but the names this app "
      "doesn't know", () async {
    final server = FakeServer(
      (_) async => jsonAnswer({
        ...detailsJson(),
        'display_title': 'The Black Swordsman',
        'author': 'Kentaro Miura, Kouji Mori',
        'tags': ['Seinen', 7, 'Dark Fantasy'],
        'volume_number': 41,
        'chapter_number': 351.5,
        'hand_edited': ['authors', 'volume_number', 'a_field_to_come', 3],
      }),
    );

    final details = await apiFor(server).book(7, 'session-1');

    expect(
      (details.displayTitle, details.author, details.volume, details.chapter),
      ('The Black Swordsman', 'Kentaro Miura, Kouji Mori', 41, 351.5),
    );
    expect(details.tags, [
      'Seinen',
      'Dark Fantasy',
    ], reason: 'only the tags that are text');
    expect(details.handEdited, {HandField.authors, HandField.volume});
  });

  test(
    "an older server's book answer brings no details and nothing set by hand",
    () async {
      final server = FakeServer(
        (_) async =>
            jsonAnswer({'series': 2, 'reading_mode': 'rtl', 'format': 'cbz'}),
      );

      final details = await apiFor(server).book(7, 'session-1');

      expect(
        (details.displayTitle, details.author, details.volume, details.chapter),
        (null, null, null, null),
      );
      expect(details.tags, isEmpty);
      expect(details.handEdited, isEmpty);
    },
  );

  test('every field the server sets by hand has its name', () {
    expect({
      for (final field in HandField.values)
        HandField.fromServer(field.serverName),
    }, HandField.values.toSet());
    expect(HandField.fromServer('title'), isNull);
  });

  test('a book outside any series has no series id', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(detailsJson(series: null, mode: 'continuous')),
    );

    final details = await apiFor(server).book(7, 'session-1');

    expect((details.seriesId, details.mode), (null, ReadingMode.continuous));
  });

  test('reads every mode the server names, and none for one it may add', () {
    for (final (value, mode) in [
      ('rtl', ReadingMode.rtl),
      ('ltr', ReadingMode.ltr),
      ('continuous', ReadingMode.continuous),
      ('webtoon', null),
      ('RTL', null),
    ]) {
      expect(ReadingMode.fromServer(value), mode, reason: value);
    }
  });

  test('refuses a book of another shape', () async {
    for (final answer in <Object?>[
      [detailsJson()],
      {...detailsJson()}..remove('reading_mode'),
      {...detailsJson()}..remove('series'),
      {...detailsJson(), 'series': '2'},
      {...detailsJson(), 'reading_mode': null},
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).book(7, 'session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test(
    "saves the mode for a series as the server names it, with the session",
    () async {
      for (final (mode, name) in [
        (ReadingMode.rtl, 'rtl'),
        (ReadingMode.ltr, 'ltr'),
        (ReadingMode.continuous, 'continuous'),
      ]) {
        final server = FakeServer((_) async => jsonAnswer({'mode': name}));

        await apiFor(server).setReadingMode(3, mode, 'session-1');

        final request = server.requests.single;
        expect(request.method, 'PUT');
        expect(request.url.path, '/api/v1/series/3/reading_mode');
        expect(request.headers['authorization'], 'Bearer session-1');
        expect(jsonDecode(request.body), {'mode': name});
      }
    },
  );

  test('a refused save throws its key', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'not_found'}, 404),
    );

    await expectLater(
      apiFor(server).setReadingMode(3, ReadingMode.rtl, 'session-1'),
      throwsA(
        isA<ApiException>()
            .having((error) => error.status, 'status', 404)
            .having((error) => error.key, 'key', 'not_found'),
      ),
    );
  });

  test("series and books carry the signed-in user's progress", () async {
    final server = FakeServer(
      (request) async => request.url.path.endsWith('/series')
          ? jsonAnswer([
              {'id': 4, 'name': 'alpha', 'book_count': 7, 'finished_count': 3},
              {'id': 5, 'name': 'beta', 'book_count': 2},
            ])
          : jsonAnswer([
              {
                ...bookJson(id: 7),
                'progress': {'position': 4, 'total': 200, 'finished': false},
              },
              {
                ...bookJson(id: 8),
                'progress': {'position': null, 'total': null, 'finished': true},
              },
              bookJson(id: 9),
            ]),
    );
    final api = apiFor(server);

    final series = await api.seriesOf(3, 'session-1');
    final books = await api.booksOf(2, 'session-1');

    expect(
      [for (final one in series) one.finishedCount],
      [3, 0],
      reason: 'a series without the count has none finished',
    );
    expect(
      [for (final book in books) (book.progress.place, book.progress.finished)],
      [((position: 4, total: 200), false), (null, true), (null, false)],
    );
  });

  test("a book's details carry the signed-in user's progress", () async {
    final server = FakeServer(
      (_) async => jsonAnswer({
        ...bookJson(),
        'reading_mode': 'ltr',
        'progress': {'position': 9, 'total': 10, 'finished': true},
      }),
    );

    final details = await apiFor(server).book(7, 'session-1');

    expect(details.progress.place, (position: 9, total: 10));
    expect(details.progress.finished, isTrue);
  });

  test('saveProgress patches the place, the mark, or both', () async {
    final server = FakeServer(
      (_) async =>
          jsonAnswer({'position': null, 'total': null, 'finished': false}),
    );
    final api = apiFor(server);

    await api.saveProgress(7, 'session-1', place: (position: 4, total: 200));
    await api.saveProgress(7, 'session-1', finished: true);
    await api.saveProgress(
      7,
      'session-1',
      place: (position: 0, total: 200),
      finished: false,
    );

    expect([
      for (final request in server.requests) (request.method, request.url.path),
    ], everyElement(('PATCH', '/api/v1/books/7/progress')));
    expect(
      [for (final request in server.requests) jsonDecode(request.body)],
      [
        {'position': 4, 'total': 200},
        {'finished': true},
        {'position': 0, 'total': 200, 'finished': false},
      ],
    );
    expect(
      server.requests.map((request) => request.headers['authorization']),
      everyElement('Bearer session-1'),
    );
  });

  test('saveProgress sends the moment a place was reached in whole seconds, and answers the '
      'progress as the server stored it', () async {
    final answers = [
      {'position': 4, 'total': 200, 'finished': false},
      {'position': 9, 'total': 10, 'finished': true},
      {'position': null, 'total': null, 'finished': true},
    ];
    final server = FakeServer((_) async => jsonAnswer(answers.removeAt(0)));
    final api = apiFor(server);
    final reached = DateTime.fromMillisecondsSinceEpoch(1765100000999);

    final sent = await api.saveProgress(
      7,
      'session-1',
      place: (position: 4, total: 200),
      readAt: reached,
    );
    final kept = await api.saveProgress(
      7,
      'session-1',
      place: (position: 2, total: 10),
      finished: false,
      readAt: reached,
    );
    final marked = await api.saveProgress(7, 'session-1', finished: true);

    expect(
      [for (final request in server.requests) jsonDecode(request.body)],
      [
        {'position': 4, 'total': 200, 'read_at': 1765100000},
        {'position': 2, 'total': 10, 'finished': false, 'read_at': 1765100000},
        {'finished': true},
      ],
    );
    expect((sent.place, sent.finished), ((position: 4, total: 200), false));
    expect(
      (kept.place, kept.finished),
      ((position: 9, total: 10), true),
      reason: "a place reached later on another device stays the server's",
    );
    expect((marked.place, marked.finished), (null, true));
  });

  test(
    'a save answered with no progress throws, though the server took it',
    () async {
      for (final answer in <Object?>[
        null,
        {'position': 4, 'total': 200},
        {'position': 4, 'total': 200, 'finished': 'yes'},
        [],
      ]) {
        final server = FakeServer((_) async => jsonAnswer(answer));

        await expectLater(
          apiFor(server)
              .saveProgress(7, 'session-1', place: (position: 4, total: 200)),
          throwsFormatException,
          reason: '$answer',
        );
      }
    },
  );

  test(
    'a stored book answer, its id added, reads as the book and its details',
    () async {
      final answer = {
        ...detailsJson(),
        'format': 'pdf',
        'display_title': 'The Black Swordsman',
        'file_name': 'Berserk 01.pdf',
        'file_size': 52000000,
        'page_count': 224,
        'progress': {'position': 12, 'total': 224, 'finished': false},
      }..remove('id');
      final server = FakeServer((_) async => jsonAnswer(answer));

      final stored = jsonDecode(
        jsonEncode({
          ...?await apiFor(server).bookAnswer(7, 'session-1') as Map?,
          'id': 7,
        }),
      );
      final book = bookFrom(stored);
      final details = bookDetailsFrom(stored);

      expectGet(server, '/api/v1/books/7');
      expect(
        (book.id, book.title, book.shownTitle, book.format, book.volume),
        (7, 'The Long Road', 'The Black Swordsman', BookFormat.pdf, 1),
      );
      expect(book.fileSize, 52000000);
      expect(book.progress.place, (position: 12, total: 224));
      expect(
        (details.seriesId, details.mode, details.fileName, details.pageCount),
        (2, ReadingMode.rtl, 'Berserk 01.pdf', 224),
      );
      expect(
        () => bookFrom(answer),
        throwsFormatException,
        reason: "the server's own answer names no id",
      );
    },
  );

  test(
    "a listed book's size is its file's; none when missing or not a count",
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          {...bookJson(id: 7), 'file_size': 45200000},
          {...bookJson(id: 8), 'file_size': null},
          {...bookJson(id: 9), 'file_size': -1},
          {...bookJson(id: 10)}..remove('file_size'),
        ]),
      );

      final books = await apiFor(server).booksOf(2, 'session-1');

      expect(
        [for (final book in books) book.fileSize],
        [45200000, null, null, null],
      );
    },
  );

  test('a stored page list reads as the server sent it', () async {
    final pages = [
      {'number': 1, 'width': 1200, 'height': 1800},
      {'number': 2, 'width': 0, 'height': 0},
    ];
    final server = FakeServer((_) async => jsonAnswer(pages));

    final stored = jsonDecode(
      jsonEncode(await apiFor(server).pagesAnswer(7, 'session-1')),
    );

    expectGet(server, '/api/v1/books/7/pages');
    expect(
      [for (final page in pagesFrom(stored)) (page.number, page.size)],
      [(1, const Size(1200, 1800)), (2, null)],
    );
  });

  test('a book opens at its place, moved in proportion to another total', () {
    expect(Progress.none.openAt(10), 0, reason: 'never opened');
    expect(const Progress(place: (position: 4, total: 10)).openAt(10), 4);
    expect(
      const Progress(
        place: (position: 4, total: 10),
        finished: true,
      ).openAt(10),
      0,
      reason: 'a finished book starts again',
    );
    expect(const Progress(place: (position: 100, total: 400)).openAt(500), 125);
    expect(const Progress(place: (position: 399, total: 400)).openAt(100), 99);
    expect(const Progress(place: (position: 9, total: 10)).openAt(5), 4);
    expect(const Progress(place: (position: 3, total: 10)).openAt(0), 0);
  });

  test("a book opened at another place opens there, a flowing EPUB's block moved in proportion", () {
    const left = Progress(place: (position: 8, total: 10));
    expect(openingOf(left, null, 10), 8, reason: "the user's own place");
    expect(openingOf(left, (position: 2, total: null), 10), 2);
    expect(
      openingOf(left, (position: 12, total: null), 10),
      9,
      reason: 'a page past the end opens the last',
    );
    expect(openingOf(left, (position: 100, total: 400), 500), 125);
    expect(openingOf(left, (position: 50, total: 200), 200), 50);
    expect(
      openingOf(
        const Progress(place: (position: 8, total: 10), finished: true),
        (position: 3, total: null),
        10,
      ),
      3,
      reason: 'a finished book opens there too',
    );
    expect(openingOf(left, (position: 3, total: null), 0), 0);
  });

  test('a listed book carries its page count, and has pages unless it is an EPUB without any or an '
      'audio book', () {
    Book listed(String format, int? pages) =>
        bookFrom({...bookJson(format: format), 'page_count': pages});

    expect(listed('cbz', 24).pageCount, 24);
    expect(listed('epub', null).pageCount, isNull);
    expect(
      [
        for (final (format, pages) in [
          ('cbz', 24),
          ('cbz', null),
          ('pdf', null),
          ('epub', 30),
          ('epub', null),
          ('audio', null),
          ('audio_folder', null),
          ('audio', 24),
        ])
          listed(format, pages).hasPages,
      ],
      [true, true, true, true, false, false, false, false],
    );
  });

  test(
    "reads a series' checkpoints in the server's order, with the session",
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          {
            'id': 4,
            'book_id': 7,
            'position': 12,
            'total': null,
            'name': 'The Golden Age',
            'description': 'Guts joins the Band of the Hawk.',
            'parent_id': null,
          },
          {
            'id': 2,
            'book_id': 8,
            'position': 40,
            'total': 900,
            'name': 'The Eclipse',
            'description': null,
            'parent_id': 4,
          },
        ]),
      );

      final checkpoints = await apiFor(server).checkpointsOf(4, 'session-1');

      expect(checkpoints, [
        (
          id: 4,
          bookId: 7,
          position: 12,
          total: null,
          name: 'The Golden Age',
          description: 'Guts joins the Band of the Hawk.',
          parentId: null,
        ),
        (
          id: 2,
          bookId: 8,
          position: 40,
          total: 900,
          name: 'The Eclipse',
          description: null,
          parentId: 4,
        ),
      ]);
      expectGet(server, '/api/v1/series/4/checkpoints');
    },
  );

  test("libraries carry their books and the user's finished ones", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {
          'id': 1,
          'name': 'Manga',
          'series_count': 2,
          'book_count': 12,
          'finished_count': 5,
        },
        {'id': 2, 'name': 'Comics', 'series_count': 1},
      ]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect(
      [
        for (final library in libraries)
          (library.bookCount, library.finishedCount),
      ],
      [(12, 5), (0, 0)],
      reason: 'a library without the counts has none',
    );
  });

  test('lists the started books, each with its series name', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {
          ...bookJson(id: 8, volume: 3),
          'series_name': 'Monster',
          'progress': {'position': 4, 'total': 10, 'finished': false},
        },
        {...bookJson(id: 9), 'series_name': null},
      ]),
    );

    final books = await apiFor(server).startedBooks('session-1');

    expect(
      [
        for (final book in books)
          (book.id, book.seriesName, book.progress.place),
      ],
      [(8, 'Monster', (position: 4, total: 10)), (9, null, null)],
    );
    expectGet(server, '/api/v1/books/started');
  });

  test("a series' books carry no series name", () async {
    final server = FakeServer((_) async => jsonAnswer([bookJson(id: 7)]));

    final books = await apiFor(server).booksOf(2, 'session-1');

    expect(books.single.seriesName, isNull);
  });

  test('names the cover of a book, a series and a library', () {
    expect(coverPath(CoverKind.book, 1), '/api/v1/covers/book/1');
    expect(coverPath(CoverKind.series, 2), '/api/v1/covers/series/2');
    expect(coverPath(CoverKind.library, 3), '/api/v1/covers/library/3');
  });

  test("names a book's page by its number", () {
    expect(pagePath(5, 1), '/api/v1/books/5/pages/1');
    expect(pagePath(5, 12), '/api/v1/books/5/pages/12');
  });

  test('an empty list is empty', () async {
    final server = FakeServer((_) async => jsonAnswer([]));
    final api = apiFor(server);
    expect(await api.libraries('session-1'), isEmpty);
    expect(await api.seriesOf(1, 'session-1'), isEmpty);
    expect(await api.booksOf(1, 'session-1'), isEmpty);
    expect(await api.pagesOf(1, 'session-1'), isEmpty);
    expect(await api.chaptersOf(1, 'session-1'), isEmpty);
    expect(await api.checkpointsOf(1, 'session-1'), isEmpty);
  });

  test('refuses an answer of another shape', () async {
    const checkpoint = {
      'id': 1,
      'book_id': 7,
      'position': 12,
      'total': 900,
      'name': 'The Golden Age',
      'description': null,
      'parent_id': null,
    };
    final calls = <String, Future<Object?> Function(BrowseApi api)>{
      'libraries': (api) => api.libraries('session-1'),
      'series': (api) => api.seriesOf(1, 'session-1'),
      'books': (api) => api.booksOf(1, 'session-1'),
      'pages': (api) => api.pagesOf(1, 'session-1'),
      'chapters': (api) => api.chaptersOf(1, 'session-1'),
      'checkpoints': (api) => api.checkpointsOf(1, 'session-1'),
    };
    final wrong = <String, List<Object?>>{
      'libraries': [
        {'id': '1', 'name': '/books', 'series_count': 1},
        {'id': 1, 'series_count': 1},
        {'id': 1, 'name': '/books', 'series_count': '1'},
      ],
      'series': [
        {'id': 1, 'name': null, 'book_count': 1},
        {'name': 'alpha', 'book_count': 1},
        {'id': 1, 'name': 'alpha'},
        {'id': 1, 'name': 'alpha', 'book_count': null},
      ],
      'books': [
        {...bookJson(), 'volume_number': '1'},
        {...bookJson(), 'format': 3},
        {...bookJson()}..remove('chapter_number'),
      ],
      'pages': [
        {'number': '1'},
        {'page': 1},
        {'number': '1', 'width': 1200, 'height': 1800},
      ],
      'chapters': [
        {'id': '1', 'name': 'Prologue', 'page': 0},
        {'id': 1, 'page': 0},
        {'id': 1, 'name': 'Prologue'},
        {'id': 1, 'name': 'Prologue', 'page': 1.5},
      ],
      'checkpoints': [
        {...checkpoint, 'id': '1'},
        {...checkpoint}..remove('total'),
        {...checkpoint}..remove('parent_id'),
        {...checkpoint, 'name': null},
        {...checkpoint, 'description': 3},
        {...checkpoint, 'position': -1},
        {...checkpoint, 'position': 900, 'total': 900},
        {...checkpoint, 'total': 0, 'position': 0},
      ],
    };
    for (final MapEntry(key: name, value: call) in calls.entries) {
      final answers = <Object?>[
        {'not': 'a list'},
        for (final entry in wrong[name]!) [entry],
      ];
      for (final answer in answers) {
        final server = FakeServer((_) async => jsonAnswer(answer));
        await expectLater(
          call(apiFor(server)),
          throwsFormatException,
          reason: '$name: $answer',
        );
      }
    }
  });

  test(
    "a series carries its description and years, a book its author and tags",
    () async {
      final server = FakeServer(
        (request) async => request.url.path.endsWith('/series')
            ? jsonAnswer([
                {
                  'id': 4,
                  'name': 'Berserk',
                  'description': 'His name is Guts.',
                  'start_release_year': 1989,
                  'end_release_year': 2021,
                  'book_count': 41,
                  'score': 87,
                },
              ])
            : jsonAnswer([
                {
                  ...bookJson(),
                  'author': 'Kentarou Miura',
                  'tags': ['Action', 'Dark Fantasy'],
                },
              ]),
      );
      final api = apiFor(server);

      final [series] = await api.seriesOf(3, 'session-1');
      final [book] = await api.booksOf(4, 'session-1');

      expect(
        (series.description, series.startYear, series.endYear, series.score),
        ('His name is Guts.', 1989, 2021, 87),
      );
      expect(book.author, 'Kentarou Miura');
      expect(book.tags, ['Action', 'Dark Fantasy']);
    },
  );

  test(
    'a series or a book without them, as older servers send it, has none',
    () async {
      final server = FakeServer(
        (request) async => request.url.path.endsWith('/series')
            ? jsonAnswer([
                {'id': 4, 'name': 'Berserk', 'book_count': 41},
                {
                  'id': 5,
                  'name': 'Monster',
                  'description': null,
                  'start_release_year': null,
                  'end_release_year': null,
                  'book_count': 18,
                  'score': null,
                },
              ])
            : jsonAnswer([
                {...bookJson()}
                  ..remove('author')
                  ..remove('tags'),
                {
                  ...bookJson(id: 8),
                  'tags': ['Drama', 3, null],
                },
              ]),
      );
      final api = apiFor(server);

      final series = await api.seriesOf(3, 'session-1');
      final [bare, odd] = await api.booksOf(4, 'session-1');

      for (final one in series) {
        expect(
          (one.description, one.startYear, one.endYear, one.score),
          (null, null, null, null),
          reason: one.name,
        );
      }
      expect(bare.author, isNull);
      expect(bare.tags, isEmpty);
      expect(odd.tags, ['Drama'], reason: 'only the tags that are text');
    },
  );

  test("a library's series are asked for in their order and through their filters, the defaults "
      'left out', () async {
    final server = FakeServer((_) async => jsonAnswer([]));
    final api = apiFor(server);

    await api.seriesOf(3, 'session-1');
    await api.seriesOf(
      3,
      'session-1',
      order: SeriesOrder.added,
      filters: const SeriesFilters(
        read: ReadFilter.unfinished,
        tag: 'Dark Fantasy',
        author: 'Naoki Urasawa',
      ),
    );
    await api.seriesOf(
      3,
      'session-1',
      filters: const SeriesFilters(read: ReadFilter.finished),
    );

    expect([
      for (final request in server.requests) request.url.path,
    ], everyElement('/api/v1/libraries/3/series'));
    expect(server.requests[0].url.hasQuery, isFalse);
    expect(server.requests[1].url.queryParameters, {
      'sort': 'added',
      'finished': 'false',
      'tag': 'Dark Fantasy',
      'author': 'Naoki Urasawa',
    });
    expect(server.requests[2].url.queryParameters, {'finished': 'true'});
  });

  test("a series' books are asked for in their order and through their filter, the defaults left "
      'out', () async {
    final server = FakeServer((_) async => jsonAnswer([]));
    final api = apiFor(server);

    await api.booksOf(4, 'session-1', order: BookOrder.readingOrder);
    await api.booksOf(
      4,
      'session-1',
      order: BookOrder.title,
      read: ReadFilter.finished,
    );
    await api.booksOf(
      4,
      'session-1',
      order: BookOrder.added,
      read: ReadFilter.unfinished,
    );

    expect([
      for (final request in server.requests) request.url.path,
    ], everyElement('/api/v1/series/4/books'));
    expect(server.requests[0].url.hasQuery, isFalse);
    expect(server.requests[1].url.queryParameters, {
      'sort': 'title',
      'finished': 'true',
    });
    expect(server.requests[2].url.queryParameters, {
      'sort': 'added',
      'finished': 'false',
    });
  });

  test('the new orders and a direction go to the server by its names, a start direction left '
      'out', () async {
    final server = FakeServer((_) async => jsonAnswer([]));
    final api = apiFor(server);

    await api.seriesOf(3, 'session-1', order: SeriesOrder.year);
    await api.seriesOf(
      3,
      'session-1',
      order: SeriesOrder.books,
      direction: SortDirection.ascending,
    );
    await api.seriesOf(
      3,
      'session-1',
      order: SeriesOrder.score,
      direction: SortDirection.descending,
    );
    await api.seriesOf(3, 'session-1', direction: SortDirection.descending);
    await api.seriesOf(3, 'session-1', direction: SortDirection.ascending);
    await api.seriesOf(3, 'session-1', order: SeriesOrder.myScore);
    await api.seriesOf(
      3,
      'session-1',
      order: SeriesOrder.myScore,
      direction: SortDirection.ascending,
    );
    await api.booksOf(4, 'session-1', direction: SortDirection.descending);
    await api.booksOf(
      4,
      'session-1',
      order: BookOrder.added,
      direction: SortDirection.ascending,
    );
    await api.booksOf(
      4,
      'session-1',
      order: BookOrder.title,
      direction: SortDirection.ascending,
    );
    await api.seriesOf(3, 'session-1', order: SeriesOrder.modified);
    await api.seriesOf(
      3,
      'session-1',
      order: SeriesOrder.modified,
      direction: SortDirection.ascending,
    );
    await api.booksOf(4, 'session-1', order: BookOrder.modified);
    await api.booksOf(
      4,
      'session-1',
      order: BookOrder.modified,
      direction: SortDirection.ascending,
    );

    expect(
      [for (final request in server.requests) request.url.queryParameters],
      [
        {'sort': 'year'},
        {'sort': 'books', 'direction': 'asc'},
        {'sort': 'score'},
        {'direction': 'desc'},
        <String, String>{},
        {'sort': 'my_score'},
        {'sort': 'my_score', 'direction': 'asc'},
        {'direction': 'desc'},
        {'sort': 'added', 'direction': 'asc'},
        {'sort': 'title'},
        {'sort': 'modified'},
        {'sort': 'modified', 'direction': 'asc'},
        {'sort': 'modified'},
        {'sort': 'modified', 'direction': 'asc'},
      ],
    );
  });

  test('each order starts the way the server starts it', () {
    expect(
      {for (final order in SeriesOrder.values) order: order.start},
      {
        SeriesOrder.name: SortDirection.ascending,
        SeriesOrder.added: SortDirection.descending,
        SeriesOrder.year: SortDirection.descending,
        SeriesOrder.books: SortDirection.descending,
        SeriesOrder.score: SortDirection.descending,
        SeriesOrder.myScore: SortDirection.descending,
        SeriesOrder.modified: SortDirection.descending,
      },
    );
    expect(
      {for (final order in BookOrder.values) order: order.start},
      {
        BookOrder.readingOrder: SortDirection.ascending,
        BookOrder.title: SortDirection.ascending,
        BookOrder.added: SortDirection.descending,
        BookOrder.modified: SortDirection.descending,
      },
    );
  });

  test("lists a library's tags and authors", () async {
    final server = FakeServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries/3/tags' => jsonAnswer(['Action', 'Dark Fantasy']),
        '/api/v1/libraries/3/authors' => jsonAnswer(['Kentarou Miura']),
        _ => jsonAnswer({'error': 'not_found'}, 404),
      },
    );
    final api = apiFor(server);

    expect(await api.libraryTags(3, 'session-1'), ['Action', 'Dark Fantasy']);
    expect(await api.libraryAuthors(3, 'session-1'), ['Kentarou Miura']);
    expect(
      [
        for (final request in server.requests)
          (request.method, request.url.path, request.headers['authorization']),
      ],
      [
        ('GET', '/api/v1/libraries/3/tags', 'Bearer session-1'),
        ('GET', '/api/v1/libraries/3/authors', 'Bearer session-1'),
      ],
    );
  });

  test('refuses tags or authors that are not all text', () async {
    for (final answer in <Object?>[
      ['Action', 7],
      [null],
      {'not': 'a list'},
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).libraryTags(3, 'session-1'),
        throwsFormatException,
        reason: '$answer',
      );
      await expectLater(
        apiFor(server).libraryAuthors(3, 'session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('series filters are on while any one is, and change one at a time', () {
    const all = SeriesFilters(
      read: ReadFilter.unfinished,
      tag: 'Action',
      author: 'Kentarou Miura',
    );

    expect(SeriesFilters.none.any, isFalse);
    expect(SeriesFilters.none.withRead(ReadFilter.finished).any, isTrue);
    expect(SeriesFilters.none.withTag('Action').any, isTrue);
    expect(SeriesFilters.none.withAuthor('Kentarou Miura').any, isTrue);
    expect(
      all.withTag(null),
      const SeriesFilters(
        read: ReadFilter.unfinished,
        author: 'Kentarou Miura',
      ),
    );
    expect(
      all.withRead(ReadFilter.all).withTag(null).withAuthor(null),
      SeriesFilters.none,
    );
  });

  test("a series carries the letter the server lists it under, none from a server that doesn't", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {'id': 1, 'name': 'Über Alles', 'book_count': 1, 'initial': 'U'},
        {'id': 2, 'name': 'ベルセルク', 'book_count': 1, 'initial': '#'},
        {'id': 3, 'name': 'Berserk', 'book_count': 1},
      ]),
    );

    final series = await apiFor(server).seriesOf(3, 'session-1');

    expect([for (final one in series) one.initial], ['U', '#', null]);
  });

  test("a series' own answer carries the name the server sorts it by, none from a server that "
      "doesn't", () async {
    Future<Series> ownAnswer(Map<String, Object?> filed) => apiFor(
      FakeServer(
        (_) async =>
            jsonAnswer({'id': 4, 'name': 'Élan', 'book_count': 3, ...filed}),
      ),
    ).series(4, 'session-1');

    final filed = await ownAnswer({'initial': 'E', 'folded_name': 'elan'});
    final older = await ownAnswer({});

    expect((filed.initial, filed.foldedName), ('E', 'elan'));
    expect((older.initial, older.foldedName), (null, null));
  });

  test("a series' own answer brings its description and its books' authors and tags", () async {
    final server = FakeServer(
      (_) async => jsonAnswer({
        'id': 4,
        'name': 'Pluto',
        'description': 'A robot detective.',
        'start_release_year': 2003,
        'end_release_year': 2009,
        'book_count': 3,
        'finished_count': 2,
        'score': 87,
        'metadata_provider': 'mangaupdates',
        'authors': ['Naoki Urasawa', 'Takashi Nagasaki'],
        'tags': ['Sci-Fi', 7, 'Mystery'],
      }),
    );

    final series = await apiFor(server).series(4, 'session-1');

    expect(series.metadataProvider, 'mangaupdates');

    expectGet(server, '/api/v1/series/4');
    expect(
      (
        series.id,
        series.name,
        series.description,
        series.startYear,
        series.endYear,
        series.bookCount,
        series.finishedCount,
        series.score,
      ),
      (4, 'Pluto', 'A robot detective.', 2003, 2009, 3, 2, 87),
    );
    expect(series.authors, ['Naoki Urasawa', 'Takashi Nagasaki']);
    expect(series.tags, [
      'Sci-Fi',
      'Mystery',
    ], reason: 'only the tags that are text');
  });

  test("a series' own answer names its fields set by hand; a list's series have none", () async {
    final own = FakeServer(
      (_) async => jsonAnswer({
        'id': 4,
        'name': 'Pluto',
        'book_count': 3,
        'hand_edited': ['description', 'cover', 'start_release_year'],
      }),
    );
    final list = FakeServer(
      (_) async => jsonAnswer([
        {'id': 4, 'name': 'Pluto', 'book_count': 3},
      ]),
    );

    final series = await apiFor(own).series(4, 'session-1');
    final [listed] = await apiFor(list).seriesOf(3, 'session-1');

    expect(series.handEdited, {
      HandField.description,
      HandField.cover,
      HandField.startYear,
    });
    expect(listed.handEdited, isEmpty);
  });

  test("a series' own answer says whether it is sensitive by its own flag or a library's; an "
      "older server's doesn't", () async {
    Future<Series> ownAnswer(Map<String, Object?> flags) => apiFor(
      FakeServer(
        (_) async =>
            jsonAnswer({'id': 4, 'name': 'Pluto', 'book_count': 3, ...flags}),
      ),
    ).series(4, 'session-1');

    final marked = await ownAnswer({
      'is_sensitive': true,
      'library_sensitive': false,
    });
    final throughLibrary = await ownAnswer({
      'is_sensitive': false,
      'library_sensitive': true,
    });
    final older = await ownAnswer({});

    expect((marked.sensitive, marked.librarySensitive), (true, false));
    expect(
      (throughLibrary.sensitive, throughLibrary.librarySensitive),
      (false, true),
    );
    expect((older.sensitive, older.librarySensitive), (null, false));
  });

  test("a search sends its words and reads the series it found, with their libraries, and the "
      'books', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({
        'series': [
          {
            'id': 4,
            'name': 'Berserk',
            'book_count': 3,
            'finished_count': 1,
            'initial': 'B',
            'library_ids': [3, 9],
          },
        ],
        'books': [
          {
            ...bookJson(id: 7, title: 'Harry Potter', volume: 4),
            'display_title': 'Harry Potter and the Goblet of Fire',
            'series_name': 'Harry Potter',
          },
        ],
      }),
    );

    final results = await apiFor(server).search('kentaro miura', 'session-1');

    final request = server.requests.single;
    expect(request.url.path, '/api/v1/search');
    expect(request.url.queryParameters, {'query': 'kentaro miura'});
    expect(request.headers['authorization'], 'Bearer session-1');
    final [series] = results.series;
    expect(
      (series.id, series.name, series.bookCount, series.finishedCount),
      (4, 'Berserk', 3, 1),
    );
    expect(series.libraryIds, [3, 9]);
    final [book] = results.books;
    expect(
      (book.id, book.shownTitle, book.seriesName, book.volume),
      (7, 'Harry Potter and the Goblet of Fire', 'Harry Potter', 4),
    );
  });

  test('refuses a search answer of another shape', () async {
    for (final answer in <Object?>[
      [],
      {'series': []},
      {
        'series': [
          {'id': 4},
        ],
        'books': [],
      },
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).search('berserk', 'session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test("a list's series carry no authors or tags", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {'id': 4, 'name': 'Pluto', 'book_count': 3},
      ]),
    );

    final [series] = await apiFor(server).seriesOf(3, 'session-1');

    expect(series.authors, isEmpty);
    expect(series.tags, isEmpty);
    expect(series.metadataProvider, isNull, reason: 'nor a source');
  });

  test('refuses a series of another shape', () async {
    for (final answer in <Object?>[
      [],
      {'id': 4},
      {'id': '4', 'name': 'Pluto', 'book_count': 1},
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).series(4, 'session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('a series says whether it is planned, and nothing from a server without plans', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {'id': 4, 'name': 'Pluto', 'book_count': 3, 'planned': true},
        {'id': 5, 'name': 'Monster', 'book_count': 1, 'planned': false},
        {'id': 6, 'name': 'Berserk', 'book_count': 2},
      ]),
    );

    final series = await apiFor(server).seriesOf(3, 'session-1');

    expect([for (final one in series) one.planned], [true, false, null]);
  });

  test('lists the planned series in the order the server sends, with their libraries', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {
          'id': 5,
          'name': 'Monster',
          'book_count': 18,
          'finished_count': 2,
          'initial': 'M',
          'planned': true,
          'library_ids': [3, 1],
        },
        {
          'id': 4,
          'name': 'Pluto',
          'book_count': 8,
          'planned': true,
          'library_ids': [1],
        },
      ]),
    );

    final series = await apiFor(server).plannedSeries('session-1');

    expect(
      [
        for (final one in series)
          (one.id, one.name, one.bookCount, one.planned),
      ],
      [(5, 'Monster', 18, true), (4, 'Pluto', 8, true)],
    );
    // Apart from the record, which compares a list inside it by identity.
    expect(
      [for (final one in series) one.libraryIds],
      [
        [3, 1],
        [1],
      ],
    );
    expect(series.first.finishedCount, 2);
    expectGet(server, '/api/v1/series/planned');
  });

  test(
    'setPlanned puts a series on the plan, and deletes it from there',
    () async {
      final server = FakeServer((_) async => http.Response('', 204));
      final api = apiFor(server);

      await api.setPlanned(4, 'session-1', planned: true);
      await api.setPlanned(4, 'session-1', planned: false);

      expect(
        [
          for (final request in server.requests)
            (request.method, request.url.path, request.body),
        ],
        [
          ('PUT', '/api/v1/series/4/planned', ''),
          ('DELETE', '/api/v1/series/4/planned', ''),
        ],
      );
      for (final request in server.requests) {
        expect(request.headers['authorization'], 'Bearer session-1');
      }
    },
  );

  test(
    "setLibraryMode puts a library's mode, and deletes it for none",
    () async {
      final server = FakeServer(
        (request) async => request.method == 'PUT'
            ? jsonAnswer({'mode': 'continuous'})
            : http.Response('', 204),
      );
      final api = apiFor(server);

      await api.setLibraryMode(3, ReadingMode.continuous, 'session-1');
      await api.setLibraryMode(3, null, 'session-1');

      expect(
        [
          for (final request in server.requests)
            (request.method, request.url.path, request.body),
        ],
        [
          ('PUT', '/api/v1/libraries/3/reading_mode', '{"mode":"continuous"}'),
          ('DELETE', '/api/v1/libraries/3/reading_mode', ''),
        ],
      );
      for (final request in server.requests) {
        expect(request.headers['authorization'], 'Bearer session-1');
      }
    },
  );

  test("a library carries the user's mode for it; none, or one this app doesn't know, is null", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {'id': 1, 'name': 'Manga', 'series_count': 1, 'reading_mode': 'rtl'},
        {'id': 2, 'name': 'Comics', 'series_count': 1, 'reading_mode': null},
        {'id': 3, 'name': 'Old', 'series_count': 1},
        {'id': 4, 'name': 'New', 'series_count': 1, 'reading_mode': 'zigzag'},
      ]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect(
      [for (final library in libraries) library.mode],
      [ReadingMode.rtl, null, null, null],
    );
  });

  test(
    "a series' own answer brings the users' scores; a list's series have none",
    () async {
      Future<Series> ownAnswer(Map<String, Object?> scores) => apiFor(
        FakeServer(
          (_) async => jsonAnswer({
            'id': 4,
            'name': 'Pluto',
            'book_count': 3,
            ...scores,
          }),
        ),
      ).series(4, 'session-1');
      (int?, double?, int)? read(Series series) => switch (series.scores) {
        final scores? => (scores.mine, scores.average, scores.count),
        null => null,
      };

      expect(
        read(
          await ownAnswer({
            'my_score': 8,
            'average_score': 7.5,
            'score_count': 2,
          }),
        ),
        (8, 7.5, 2),
      );
      expect(
        read(
          await ownAnswer({
            'my_score': null,
            'average_score': 8,
            'score_count': 1,
          }),
        ),
        (null, 8.0, 1),
        reason: 'JSON may write 8.0 as 8',
      );
      expect(
        read(
          await ownAnswer({
            'my_score': null,
            'average_score': null,
            'score_count': 0,
          }),
        ),
        (null, null, 0),
      );
      final list = await apiFor(
        FakeServer(
          (_) async => jsonAnswer([
            {'id': 4, 'name': 'Pluto', 'book_count': 3},
          ]),
        ),
      ).seriesOf(3, 'session-1');
      expect(list.single.scores, isNull);
    },
  );

  test("setMyScore puts the user's score, deletes it for none, and answers the scores", () async {
    final server = FakeServer(
      (request) async => request.method == 'PUT'
          ? jsonAnswer({'my_score': 9, 'average_score': 8.0, 'score_count': 2})
          : jsonAnswer({
              'my_score': null,
              'average_score': 7.0,
              'score_count': 1,
            }),
    );
    final api = apiFor(server);

    final set = await api.setMyScore(4, 'session-1', score: 9);
    final removed = await api.setMyScore(4, 'session-1', score: null);

    expect((set.mine, set.average, set.count), (9, 8.0, 2));
    expect((removed.mine, removed.average, removed.count), (null, 7.0, 1));
    expect(
      [
        for (final request in server.requests)
          (request.method, request.url.path, request.body),
      ],
      [
        ('PUT', '/api/v1/series/4/my_score', '{"score":9}'),
        ('DELETE', '/api/v1/series/4/my_score', ''),
      ],
    );
    for (final request in server.requests) {
      expect(request.headers['authorization'], 'Bearer session-1');
    }
  });

  test('an answer to a score that is no scores is a FormatException', () async {
    final server = FakeServer((_) async => jsonAnswer({'my_score': 9}));

    await expectLater(
      apiFor(server).setMyScore(4, 'session-1', score: 9),
      throwsFormatException,
    );
  });

  test('a refused score throws its key', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'invalid_score'}, 400),
    );

    await expectLater(
      apiFor(server).setMyScore(4, 'session-1', score: 11),
      throwsA(
        isA<ApiException>()
            .having((error) => error.status, 'status', 400)
            .having((error) => error.key, 'key', 'invalid_score'),
      ),
    );
  });

  test('a refused plan throws its key', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'not_found'}, 404),
    );

    for (final planned in [true, false]) {
      await expectLater(
        apiFor(server).setPlanned(999, 'session-1', planned: planned),
        throwsA(
          isA<ApiException>()
              .having((error) => error.status, 'status', 404)
              .having((error) => error.key, 'key', 'not_found'),
        ),
        reason: 'planned: $planned',
      );
    }
  });
}
