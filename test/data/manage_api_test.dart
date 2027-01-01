import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  ManageApi apiFor(FakeServer server) =>
      ManageApi(ApiClient(server.client, origin));

  /// A library exactly as the server sends one.
  Map<String, Object?> library({
    int id = 3,
    String type = 'comics',
    String? description = 'Picked by hand',
  }) => {
    'id': id,
    'name': 'Favourites',
    'library_type': type,
    'description': description,
    'series_count': 2,
  };

  /// A series exactly as `GET /api/v1/series` sends one.
  Map<String, Object?> series({List<Object?> libraryIds = const [3]}) => {
    'id': 4,
    'name': 'Berserk',
    'description': null,
    'start_release_year': 1989,
    'end_release_year': null,
    'book_count': 41,
    'folded_name': 'berserk',
    'library_ids': libraryIds,
  };

  http.Request onlyRequest(FakeServer server) => server.requests.single;

  test('libraries reads every field, with the session', () async {
    final server = FakeServer((_) async => jsonAnswer([library()]));

    final libraries = await apiFor(server).libraries('session-1');

    final favourites = libraries.single;
    expect(favourites.id, 3);
    expect(favourites.name, 'Favourites');
    expect(favourites.type, LibraryType.comics);
    expect(favourites.description, 'Picked by hand');
    expect(favourites.seriesCount, 2);
    expect(onlyRequest(server).url.path, '/api/v1/libraries');
    expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
  });

  test("another module's library reads without a series count, and is still listed", () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        library(),
        {...library(type: 'music'), 'id': 5}..remove('series_count'),
      ]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect(
      [for (final one in libraries) (one.id, one.seriesCount)],
      [(3, 2), (5, null)],
    );
  });

  test('a type this app does not know reads as others', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([library(type: 'atlases')]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect(libraries.single.type, LibraryType.others);
  });

  test('a manga library reads as one, and is sent as one', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([library(type: 'manga')]),
    );
    final api = apiFor(server);

    final [manga] = await api.libraries('session-1');
    await api.changeLibrary('session-1', 3, type: LibraryType.manga);

    expect(manga.type, LibraryType.manga);
    expect(jsonDecode(server.requests.last.body), {'library_type': 'manga'});
  });

  test('an audiobooks library reads as one, and is sent as one', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([library(type: 'audiobooks')]),
    );
    final api = apiFor(server);

    final [audiobooks] = await api.libraries('session-1');
    await api.changeLibrary('session-1', 3, type: LibraryType.audiobooks);

    expect(audiobooks.type, LibraryType.audiobooks);
    expect(jsonDecode(server.requests.last.body), {
      'library_type': 'audiobooks',
    });
  });

  test('a library says whether its lookups find adult entries; an older server, no', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {...library(), 'adult_metadata': true},
        {...library(id: 4), 'adult_metadata': false},
        library(id: 5),
      ]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect(
      [for (final one in libraries) one.adultMetadata],
      [true, false, false],
    );
  });

  test('a library says whether it is sensitive; an older server, or one sending no bool, nothing', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {...library(), 'is_sensitive': true},
        {...library(id: 4), 'is_sensitive': false},
        library(id: 5),
        {...library(id: 6), 'is_sensitive': 1},
      ]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect(
      [for (final one in libraries) one.sensitive],
      [true, false, null, null],
    );
  });

  test('a library names the source its series are looked up through; an older server, none', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {...library(), 'metadata_provider': 'wikidata'},
        {...library(id: 4, type: 'others'), 'metadata_provider': null},
        library(id: 5),
      ]),
    );

    final libraries = await apiFor(server).libraries('session-1');

    expect(
      [for (final one in libraries) one.metadataProvider],
      ['wikidata', null, null],
    );
  });

  test('fetchLibraryMetadata starts the library\'s pass with a POST', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'current': null, 'last': null}, 202),
    );

    await apiFor(server).fetchLibraryMetadata('session-1', 3);

    expect(onlyRequest(server).method, 'POST');
    expect(onlyRequest(server).url.path, '/api/v1/libraries/3/metadata/scan');
    expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
  });

  test(
    'rematchLibraryMetadata starts the library\'s re-match with a POST',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer({'current': null, 'last': null}, 202),
      );

      await apiFor(server).rematchLibraryMetadata('session-1', 3);

      expect(onlyRequest(server).method, 'POST');
      expect(
        onlyRequest(server).url.path,
        '/api/v1/libraries/3/metadata/rematch',
      );
      expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
    },
  );

  test(
    'the calls that ask an online source wait past the client\'s own timeout',
    () async {
      // Answers later than the client waits for anything else, well within the sources' wait.
      final server = FakeServer((request) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return switch (request.method) {
          'PUT' => http.Response('', 204),
          _ when request.url.path.endsWith('/candidates') => jsonAnswer({
            'provider': 'anilist',
            'candidates': [],
          }),
          _ => jsonAnswer([library()]),
        };
      });
      final api = ManageApi(
        ApiClient(
          server.client,
          origin,
          timeout: const Duration(milliseconds: 50),
        ),
      );

      expect(
        (await api.metadataCandidates('session-1', 4)).candidates,
        isEmpty,
      );
      await api.chooseMetadataSource('session-1', 4, '30002');
      await expectLater(
        api.libraries('session-1'),
        throwsA(isA<ConnectionException>()),
        reason: 'every other call keeps the client\'s timeout',
      );
      expect(ManageApi.sourceTimeout, const Duration(seconds: 35));
    },
  );

  test('createLibrary posts every field and answers the new library', () async {
    final server = FakeServer((_) async => jsonAnswer(library(), 201));

    final created = await apiFor(server).createLibrary(
      'session-1',
      name: 'Favourites',
      type: LibraryType.comics,
      description: null,
    );

    expect(created.id, 3);
    final request = onlyRequest(server);
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/libraries');
    expect(jsonDecode(request.body), {
      'name': 'Favourites',
      'library_type': 'comics',
      'description': null,
    });
  });

  test('changeLibrary sends only the fields given, and null to clear the description', () async {
    for (final (changes, body) in <(Future<void> Function(ManageApi), Object)>[
      (
        (api) => api.changeLibrary('session-1', 3, name: 'Manga'),
        {'name': 'Manga'},
      ),
      (
        (api) => api.changeLibrary('session-1', 3, type: LibraryType.books),
        {'library_type': 'books'},
      ),
      (
        (api) =>
            api.changeLibrary('session-1', 3, description: const Change(null)),
        {'description': null},
      ),
      (
        (api) => api.changeLibrary(
          'session-1',
          3,
          description: const Change('Japanese comics'),
        ),
        {'description': 'Japanese comics'},
      ),
      (
        (api) => api.changeLibrary('session-1', 3, sensitive: true),
        {'is_sensitive': true},
      ),
      (
        (api) => api.changeLibrary('session-1', 3, sensitive: false),
        {'is_sensitive': false},
      ),
      (
        (api) => api.changeLibrary('session-1', 3, adultMetadata: true),
        {'adult_metadata': true},
      ),
      (
        (api) => api.changeLibrary('session-1', 3, adultMetadata: false),
        {'adult_metadata': false},
      ),
      (
        (api) =>
            api.changeLibrary('session-1', 3, metadataProvider: 'mangadex'),
        {'metadata_provider': 'mangadex'},
      ),
    ]) {
      final server = FakeServer((_) async => jsonAnswer(library()));

      await changes(apiFor(server));

      final request = onlyRequest(server);
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/libraries/3');
      expect(jsonDecode(request.body), body);
    }
  });

  test('allSeries reads every field and the libraries each is in', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([series(), series(libraryIds: const [])]),
    );

    final listed = await apiFor(server).allSeries('session-1');

    final berserk = listed.first;
    expect(berserk.id, 4);
    expect(berserk.name, 'Berserk');
    expect(berserk.description, isNull);
    expect(berserk.startYear, 1989);
    expect(berserk.endYear, isNull);
    expect(berserk.bookCount, 41);
    expect(berserk.libraryIds, [3]);
    expect(berserk.foldedName, 'berserk');
    expect(listed.last.libraryIds, isEmpty);
    expect(onlyRequest(server).url.path, '/api/v1/series');
  });

  test(
    'a series\' folded name comes from the server, else its name lowercased',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          {...series(), 'name': 'Pokémon', 'folded_name': 'pokemon'},
          {...series(), 'name': 'Pokémon'}..remove('folded_name'),
        ]),
      );

      final listed = await apiFor(server).allSeries('session-1');

      expect(listed.first.foldedName, 'pokemon');
      expect(
        listed.last.foldedName,
        'pokémon',
        reason: 'a server from before folded names',
      );
    },
  );

  test('nameContains ignores case and, through the folded name, accents', () {
    const pokemon = ManagedSeries(
      id: 4,
      name: 'Pokémon Adventures',
      description: null,
      startYear: null,
      endYear: null,
      bookCount: 1,
      libraryIds: [],
      foldedName: 'pokemon adventures',
    );

    for (final typed in ['pokemon', 'POKÉ', '  adventures ', 'mon adv', '']) {
      expect(pokemon.nameContains(typed), isTrue, reason: typed);
    }
    for (final typed in ['digimon', 'pokemonadventures']) {
      expect(pokemon.nameContains(typed), isFalse, reason: typed);
    }
  });

  test('a series or library in the wrong shape is a FormatException', () async {
    for (final (call, answer) in <(Future<void> Function(ManageApi), Object?)>[
      (
        (api) => api.allSeries('session-1'),
        [
          series(libraryIds: ['3']),
        ],
      ),
      (
        (api) => api.allSeries('session-1'),
        [
          <String, Object?>{'id': 4},
        ],
      ),
      (
        (api) => api.libraries('session-1'),
        [
          <String, Object?>{'id': 3},
        ],
      ),
      ((api) => api.libraries('session-1'), {'id': 3}),
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(call(apiFor(server)), throwsFormatException);
    }
  });

  test('a series goes into a library with PUT and out with DELETE', () async {
    final server = FakeServer((_) async => http.Response('', 204));
    final api = apiFor(server);

    await api.addSeries('session-1', 3, 4);
    await api.removeSeries('session-1', 3, 4);

    expect(
      [
        for (final request in server.requests)
          '${request.method} ${request.url.path}',
      ],
      [
        'PUT /api/v1/libraries/3/series/4',
        'DELETE /api/v1/libraries/3/series/4',
      ],
    );
  });

  test(
    'changeSeries sends only the fields given; Change(null) clears one',
    () async {
      final server = FakeServer((_) async => jsonAnswer(series()));

      await apiFor(server).changeSeries(
        'session-1',
        4,
        name: 'Berserk',
        startYear: const Change(null),
        endYear: const Change(2021),
      );

      final request = onlyRequest(server);
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/series/4');
      expect(jsonDecode(request.body), {
        'name': 'Berserk',
        'start_release_year': null,
        'end_release_year': 2021,
      });
    },
  );

  test(
    'changeSeries sends the sensitive flag on its own, on and off',
    () async {
      for (final on in [true, false]) {
        final server = FakeServer((_) async => jsonAnswer(series()));

        await apiFor(server).changeSeries('session-1', 4, sensitive: on);

        final request = onlyRequest(server);
        expect(request.method, 'PATCH');
        expect(request.url.path, '/api/v1/series/4');
        expect(jsonDecode(request.body), {'is_sensitive': on});
      }
    },
  );

  test(
    'changeBook sends only the fields given, Change(null) as null, to the book',
    () async {
      final server = FakeServer((_) async => jsonAnswer(const {}));

      await apiFor(server).changeBook(
        'session-1',
        7,
        authors: const Change(['Kentaro Miura', 'Kouji Mori']),
        description: const Change(null),
        tags: const Change(null),
        chapter: const Change(12.5),
      );

      final request = onlyRequest(server);
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/books/7');
      expect(request.headers['authorization'], 'Bearer session-1');
      expect(jsonDecode(request.body), {
        'authors': ['Kentaro Miura', 'Kouji Mori'],
        'description': null,
        'tags': null,
        'chapter_number': 12.5,
      });
    },
  );

  test("changeBook passes the server's refusal on", () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'invalid_book_details'}, 400),
    );

    await expectLater(
      apiFor(server).changeBook('session-1', 7, volume: const Change(-1)),
      throwsA(
        isA<ApiException>()
            .having((e) => e.status, 'status', 400)
            .having((e) => e.key, 'key', 'invalid_book_details'),
      ),
    );
  });

  test("adds, changes and removes a book's chapter with the session, the page counted from 0, and "
      'reads the chapter the server answers', () async {
    final server = FakeServer(
      (request) async => switch (request.method) {
        'POST' => jsonAnswer({
          'id': 3,
          'book_id': 7,
          'name': 'The Fall',
          'page': 9,
        }, 201),
        'PATCH' => jsonAnswer({
          'id': 3,
          'book_id': 7,
          'name': 'Foreword',
          'page': 0,
        }),
        _ => http.Response('', 204),
      },
    );
    final api = apiFor(server);

    final added = await api.addChapter(
      'session-1',
      7,
      name: 'The Fall',
      page: 9,
    );
    final changed = await api.changeChapter(
      'session-1',
      3,
      name: 'Foreword',
      page: 0,
    );
    await api.removeChapter('session-1', 3);

    expect(added, (id: 3, name: 'The Fall', page: 9));
    expect(changed, (id: 3, name: 'Foreword', page: 0));
    expect(
      [
        for (final request in server.requests)
          [
            request.method,
            request.url.path,
            request.headers['authorization'],
            request.body.isEmpty ? null : jsonDecode(request.body),
          ],
      ],
      [
        [
          'POST',
          '/api/v1/books/7/chapters',
          'Bearer session-1',
          {'name': 'The Fall', 'page': 9},
        ],
        [
          'PATCH',
          '/api/v1/chapters/3',
          'Bearer session-1',
          {'name': 'Foreword', 'page': 0},
        ],
        ['DELETE', '/api/v1/chapters/3', 'Bearer session-1', null],
      ],
    );
  });

  test("a chapter's refusal passes the server's key on, and an answer of another shape is no "
      'chapter', () async {
    final refusing = FakeServer(
      (_) async => jsonAnswer({'error': 'invalid_chapter_page'}, 400),
    );
    await expectLater(
      apiFor(refusing).addChapter('session-1', 7, name: 'The Fall', page: 99),
      throwsA(
        isA<ApiException>()
            .having((e) => e.status, 'status', 400)
            .having((e) => e.key, 'key', 'invalid_chapter_page'),
      ),
    );

    final odd = FakeServer(
      (_) async => jsonAnswer({'id': '3', 'name': 'The Fall', 'page': 9}),
    );
    await expectLater(
      apiFor(odd).changeChapter('session-1', 3, name: 'The Fall', page: 9),
      throwsFormatException,
    );
  });

  test(
    'checkpoints are added with only the fields given, changed with every field — a cleared one as '
    'null, the page only when given — and removed, each with the session',
    () async {
      final server = FakeServer(
        (request) async => switch (request.method) {
          'DELETE' => http.Response('', 204),
          _ => jsonAnswer({
            'id': 5,
            'book_id': 7,
            'position': 9,
            'total': null,
            'name': 'The Golden Age',
            'description': null,
            'parent_id': null,
          }, request.method == 'POST' ? 201 : 200),
        },
      );
      final api = apiFor(server);

      final added = await api.addCheckpoint(
        'session-1',
        7,
        name: 'The Golden Age',
        description: null,
        position: 9,
      );
      await api.addCheckpoint(
        'session-1',
        8,
        name: 'The Eclipse',
        description: 'Everything ends.',
        position: 40,
        total: 900,
        parentId: 5,
      );
      await api.changeCheckpoint(
        'session-1',
        5,
        name: 'Golden Age',
        description: null,
        parentId: null,
        page: 3,
      );
      await api.changeCheckpoint(
        'session-1',
        6,
        name: 'The Eclipse',
        description: 'It ends.',
        parentId: 5,
      );
      await api.removeCheckpoint('session-1', 5);

      expect(added, (
        id: 5,
        bookId: 7,
        position: 9,
        total: null,
        name: 'The Golden Age',
        description: null,
        parentId: null,
      ));
      expect(
        [
          for (final request in server.requests)
            [
              request.method,
              request.url.path,
              request.headers['authorization'],
              request.body.isEmpty ? null : jsonDecode(request.body),
            ],
        ],
        [
          [
            'POST',
            '/api/v1/books/7/checkpoints',
            'Bearer session-1',
            {'name': 'The Golden Age', 'position': 9},
          ],
          [
            'POST',
            '/api/v1/books/8/checkpoints',
            'Bearer session-1',
            {
              'name': 'The Eclipse',
              'description': 'Everything ends.',
              'position': 40,
              'total': 900,
              'parent_id': 5,
            },
          ],
          [
            'PATCH',
            '/api/v1/checkpoints/5',
            'Bearer session-1',
            {
              'name': 'Golden Age',
              'description': null,
              'parent_id': null,
              'position': 3,
            },
          ],
          [
            'PATCH',
            '/api/v1/checkpoints/6',
            'Bearer session-1',
            {'name': 'The Eclipse', 'description': 'It ends.', 'parent_id': 5},
          ],
          ['DELETE', '/api/v1/checkpoints/5', 'Bearer session-1', null],
        ],
      );
    },
  );

  test("a refused checkpoint throws the server's key", () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'invalid_checkpoint_parent'}, 400),
    );

    await expectLater(
      apiFor(server).addCheckpoint(
        'session-1',
        7,
        name: 'The Eclipse',
        description: null,
        position: 0,
        parentId: 6,
      ),
      throwsA(
        isA<ApiException>()
            .having((e) => e.status, 'status', 400)
            .having((e) => e.key, 'key', 'invalid_checkpoint_parent'),
      ),
    );
  });

  test('deleting passes the server\'s refusal on', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'series_not_empty'}, 409),
    );

    await expectLater(
      apiFor(server).deleteSeries('session-1', 4),
      throwsA(
        isA<ApiException>()
            .having((e) => e.status, 'status', 409)
            .having((e) => e.key, 'key', 'series_not_empty'),
      ),
    );
    expect(onlyRequest(server).method, 'DELETE');
    expect(onlyRequest(server).url.path, '/api/v1/series/4');
  });

  test(
    'mergeSeries posts the merged series to the kept one\'s merges',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer(series()..remove('library_ids')),
      );

      await apiFor(server).mergeSeries('session-1', 4, 7);

      final request = onlyRequest(server);
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/series/4/merges');
      expect(jsonDecode(request.body), {'series_id': 7});
      expect(request.headers['authorization'], 'Bearer session-1');
    },
  );

  test('merging passes the server\'s refusal on', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'invalid_request'}, 400),
    );

    await expectLater(
      apiFor(server).mergeSeries('session-1', 4, 4),
      throwsA(
        isA<ApiException>()
            .having((e) => e.status, 'status', 400)
            .having((e) => e.key, 'key', 'invalid_request'),
      ),
    );
  });

  test('deleteLibrary sends a DELETE for the library', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).deleteLibrary('session-1', 3);

    expect(onlyRequest(server).method, 'DELETE');
    expect(onlyRequest(server).url.path, '/api/v1/libraries/3');
  });

  test(
    'a cover is chosen with PUT and its id, and reset with DELETE',
    () async {
      final server = FakeServer((_) async => http.Response('', 204));
      final api = apiFor(server);

      await api.chooseSeriesCover('session-1', 4, 12);
      await api.resetSeriesCover('session-1', 4);
      await api.chooseLibraryCover('session-1', 3, 4);
      await api.resetLibraryCover('session-1', 3);

      expect(
        [
          for (final request in server.requests)
            '${request.method} ${request.url.path} ${request.body}'.trim(),
        ],
        [
          'PUT /api/v1/series/4/cover {"book_id":12}',
          'DELETE /api/v1/series/4/cover',
          'PUT /api/v1/libraries/3/cover {"series_id":4}',
          'DELETE /api/v1/libraries/3/cover',
        ],
      );
      expect(
        server.requests.map((request) => request.headers['authorization']),
        everyElement('Bearer session-1'),
      );
    },
  );

  test('a refused cover passes the server\'s answer on', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'invalid_request'}, 400),
    );

    await expectLater(
      apiFor(server).chooseSeriesCover('session-1', 4, 99),
      throwsA(
        isA<ApiException>()
            .having((e) => e.status, 'status', 400)
            .having((e) => e.key, 'key', 'invalid_request'),
      ),
    );
  });

  /// A folder exactly as `GET /api/v1/directories` sends one.
  Map<String, Object?> directory({
    Object? libraryId = 3,
    Object? scanned = true,
  }) => {
    'id': 7,
    'path': '/books/Manga',
    'library_id': libraryId,
    'scanned': scanned,
  };

  test('directories reads each folder, its library or none, and whether it is scanned', () async {
    final server = FakeServer(
      (_) async =>
          jsonAnswer([directory(), directory(libraryId: null, scanned: false)]),
    );

    final directories = await apiFor(server).directories('session-1');

    expect(
      [
        for (final one in directories)
          (one.id, one.path, one.libraryId, one.scanned),
      ],
      [(7, '/books/Manga', 3, true), (7, '/books/Manga', null, false)],
    );
    expect(onlyRequest(server).url.path, '/api/v1/directories');
    expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
  });

  test(
    "a folder names its library's type, or none when it has none or the server "
    'is older',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          {...directory(), 'library_type': 'movies'},
          {...directory(libraryId: null), 'library_type': null},
          directory(),
        ]),
      );

      final directories = await apiFor(server).directories('session-1');

      expect(
        [for (final one in directories) one.libraryType],
        [LibraryType.movies, null, null],
      );
    },
  );

  test(
    'addDirectory sends a type and a name only with a library of its own',
    () async {
      final server = FakeServer((_) async => jsonAnswer(directory(), 201));
      final api = apiFor(server);

      final added = await api.addDirectory(
        'session-1',
        path: '/books/Manga',
        libraryType: LibraryType.comics,
        libraryName: 'Manga',
      );
      await api.addDirectory(
        'session-1',
        path: '/books/Manga',
        libraryType: LibraryType.books,
      );
      await api.addDirectory('session-1', path: '/books/inbox');
      await api.addDirectory(
        'session-1',
        path: '/media/movies',
        scanned: false,
      );
      await api.addDirectory('session-1', path: '/home/Notes', libraryId: 9);

      expect((added.id, added.libraryId), (7, 3));
      expect([
        for (final request in server.requests) request.method,
      ], List.filled(5, 'POST'));
      expect(
        [for (final request in server.requests) jsonDecode(request.body)],
        [
          {
            'path': '/books/Manga',
            'scanned': true,
            'create_library': true,
            'library_type': 'comics',
            'library_name': 'Manga',
          },
          {
            'path': '/books/Manga',
            'scanned': true,
            'create_library': true,
            'library_type': 'books',
          },
          {'path': '/books/inbox', 'scanned': true, 'create_library': false},
          {'path': '/media/movies', 'scanned': false, 'create_library': false},
          {
            'path': '/home/Notes',
            'scanned': true,
            'create_library': false,
            'library_id': 9,
          },
        ],
      );
    },
  );

  test('removeDirectory sends a DELETE for the folder', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).removeDirectory('session-1', 7);

    expect(onlyRequest(server).method, 'DELETE');
    expect(onlyRequest(server).url.path, '/api/v1/directories/7');
  });

  test('a folder in the wrong shape is a FormatException', () async {
    for (final answer in <Object?>[
      [
        <String, Object?>{'id': 7, 'path': '/books/Manga'},
      ],
      [directory(libraryId: 'Manga')],
      [directory(scanned: null)],
      [
        {...directory(), 'id': '7'},
      ],
      directory(),
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).directories('session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  /// An entry exactly as `GET /api/v1/series/{id}/metadata/candidates` sends one.
  Map<String, Object?> candidate() => {
    'external_id': '30002',
    'title': 'Berserk',
    'alternative_titles': ['ベルセルク', 'Berserk Max'],
    'start_year': 1989,
    'end_year': null,
    'description': 'His name is Guts.',
    'cover_url': 'https://s4.anilist.co/file/bx30002.jpg',
    'authors': ['Kentarou Miura', 'Studio Gaga'],
    'tags': ['Action', 'Seinen'],
    'exact_match': true,
  };

  test('metadataCandidates reads every field of every entry', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({
        'provider': 'anilist',
        'query': 'Berserk',
        'candidates': [
          candidate(),
          {
            ...candidate(),
            'external_id': '36408',
            'end_year': 1988,
            'description': null,
            'cover_url': null,
            'authors': <String>[],
            'exact_match': false,
          },
        ],
      }),
    );

    final found = await apiFor(server).metadataCandidates('session-1', 4);
    final [berserk, prototype] = found.candidates;

    expect(found.provider, 'anilist');
    expect(found.providers, [
      'anilist',
    ], reason: 'a server from before the choice names only the series\' own');

    expect(berserk.externalId, '30002');
    expect(berserk.title, 'Berserk');
    expect(berserk.alternativeTitles, ['ベルセルク', 'Berserk Max']);
    expect((berserk.startYear, berserk.endYear), (1989, null));
    expect(berserk.description, 'His name is Guts.');
    expect(berserk.coverUrl, 'https://s4.anilist.co/file/bx30002.jpg');
    expect(berserk.authors, ['Kentarou Miura', 'Studio Gaga']);
    expect(berserk.tags, ['Action', 'Seinen']);
    expect(berserk.exactMatch, isTrue);
    expect(prototype.externalId, '36408');
    expect(prototype.endYear, 1988);
    expect(prototype.description, isNull);
    expect(prototype.coverUrl, isNull);
    expect(prototype.authors, isEmpty);
    expect(prototype.exactMatch, isFalse);
    expect(onlyRequest(server).method, 'GET');
    expect(
      onlyRequest(server).url.toString(),
      'https://books.example.ts.net/api/v1/series/4/metadata/candidates',
      reason: 'without a query, the server searches the series\' name',
    );
    expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
  });

  test(
    'metadataCandidates sends the query encoded, whatever it holds',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer({'provider': 'anilist', 'candidates': []}),
      );

      final found = await apiFor(server)
          .metadataCandidates('session-1', 4, query: 'Berserk & co?=#1 ベルセルク');

      expect(found.candidates, isEmpty);
      expect(
        onlyRequest(server).url.path,
        '/api/v1/series/4/metadata/candidates',
      );
      expect(onlyRequest(server).url.queryParameters, {
        'query': 'Berserk & co?=#1 ベルセルク',
      });
    },
  );

  test('chooseMetadataSource sends the entry\'s id with a PUT', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).chooseMetadataSource('session-1', 4, '30002');

    expect(onlyRequest(server).method, 'PUT');
    expect(onlyRequest(server).url.path, '/api/v1/series/4/metadata_source');
    expect(jsonDecode(onlyRequest(server).body), {'external_id': '30002'});
    expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
  });

  test('metadataCandidates asks the source given, and reads the sources the series may use', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({
        'provider': 'mangadex',
        'providers': ['anilist', 'mangadex', 'mangaupdates', 'wikidata'],
        'query': 'Berserk',
        'candidates': [candidate()],
      }),
    );

    final found = await apiFor(server)
        .metadataCandidates('session-1', 4, provider: 'mangadex');

    expect(found.provider, 'mangadex');
    expect(found.providers, [
      'anilist',
      'mangadex',
      'mangaupdates',
      'wikidata',
    ]);
    expect(found.candidates.single.externalId, '30002');
    expect(onlyRequest(server).url.queryParameters, {'provider': 'mangadex'});
  });

  test(
    'chooseMetadataSource names the source given, and none when not',
    () async {
      for (final (provider, body) in <(String?, Object)>[
        ('mangadex', {'external_id': '30002', 'provider': 'mangadex'}),
        (null, {'external_id': '30002'}),
      ]) {
        final server = FakeServer((_) async => http.Response('', 204));

        await apiFor(server)
            .chooseMetadataSource('session-1', 4, '30002', provider: provider);

        expect(jsonDecode(onlyRequest(server).body), body, reason: '$provider');
      }
    },
  );

  test('setProviderKey puts the key as typed, for the source named', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).setProviderKey('session-1', 'metron', ' m-token ');

    final request = onlyRequest(server);
    expect(request.method, 'PUT');
    expect(request.url.path, '/api/v1/metadata/providers/metron/key');
    expect(jsonDecode(request.body), {'key': ' m-token '});
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('removeProviderKey deletes the source\'s key, its name kept to one path segment', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).removeProviderKey('session-1', 'comic/vine');

    final request = onlyRequest(server);
    expect(request.method, 'DELETE');
    expect(
      request.url.path,
      '/api/v1/metadata/providers/comic%2Fvine/key',
      reason: 'a name is no path',
    );
  });

  test(
    'metadataProviders reads each source with its library types and key',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          {
            'name': 'anilist',
            'library_types': ['manga'],
            'needs_key': false,
            'key_set': false,
          },
          {
            'name': 'metron',
            'library_types': ['comics', 'atlases'],
            'needs_key': true,
            'key_set': true,
          },
        ]),
      );

      final [anilist, metron] = await apiFor(server)
          .metadataProviders('session-1');

      expect(anilist.name, 'anilist');
      expect(anilist.libraryTypes, [LibraryType.manga]);
      expect((anilist.needsKey, anilist.keySet), (false, false));
      expect(metron.libraryTypes, [LibraryType.comics, LibraryType.others]);
      expect((metron.needsKey, metron.keySet), (true, true));
      expect(onlyRequest(server).url.path, '/api/v1/metadata/providers');
      expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
    },
  );

  test('metadataContact reads the contact and where it comes from, and none as null', () async {
    for (final (answer, expected)
        in <(Map<String, Object?>, (String, ContactSource)?)>[
          ({'contact': null, 'from': null}, null),
          (
            {'contact': 'a@example.org', 'from': 'app'},
            ('a@example.org', ContactSource.app),
          ),
          (
            {'contact': 's@example.org', 'from': 'server'},
            ('s@example.org', ContactSource.server),
          ),
        ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));

      final contact = await apiFor(server).metadataContact('session-1');

      expect(
        contact == null ? null : (contact.contact, contact.from),
        expected,
        reason: '$answer',
      );
      expect(onlyRequest(server).url.path, '/api/v1/metadata/contact');
      expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
    }
  });

  test('a contact in the wrong shape is a FormatException', () async {
    for (final answer in <Object?>[
      <Object?>[],
      {'contact': 'a@example.org'},
      {'contact': 'a@example.org', 'from': null},
      {'contact': null, 'from': 'app'},
      {'contact': 'a@example.org', 'from': 'environment'},
      {'contact': 7, 'from': 'app'},
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).metadataContact('session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('setMetadataContact puts the contact as typed', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).setMetadataContact('session-1', ' a@example.org ');

    final request = onlyRequest(server);
    expect(request.method, 'PUT');
    expect(request.url.path, '/api/v1/metadata/contact');
    expect(jsonDecode(request.body), {'contact': ' a@example.org '});
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('removeMetadataContact deletes the contact set in the app', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).removeMetadataContact('session-1');

    final request = onlyRequest(server);
    expect(request.method, 'DELETE');
    expect(request.url.path, '/api/v1/metadata/contact');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  /// Mail settings exactly as `GET /api/v1/email/settings` sends them, from the app.
  Map<String, Object?> emailSettings() => {
    'source': 'app',
    'host': 'smtp.example.org',
    'port': 587,
    'tls': 'starttls',
    'username': 'books@example.org',
    'password_set': true,
    'from_address': 'books@example.org',
    'from_name': 'Bücher',
    'app_unreadable': false,
  };

  test('emailSettings reads every field and where they come from, with the session', () async {
    final server = FakeServer((_) async => jsonAnswer(emailSettings()));

    final settings = await apiFor(server).emailSettings('session-1');

    expect(settings.source, EmailSource.app);
    expect(settings.host, 'smtp.example.org');
    expect(settings.port, 587);
    expect(settings.encryption, SmtpEncryption.starttls);
    expect(settings.username, 'books@example.org');
    expect(settings.passwordSet, isTrue);
    expect(settings.senderAddress, 'books@example.org');
    expect(settings.senderName, 'Bücher');
    expect(settings.appUnreadable, isFalse);
    expect(onlyRequest(server).url.path, '/api/v1/email/settings');
    expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
  });

  test('the start-up settings read as the server\'s, every encryption by its name, and none as '
      'null fields', () async {
    for (final (tls, expected) in [
      ('starttls', SmtpEncryption.starttls),
      ('implicit', SmtpEncryption.implicit),
      ('none', SmtpEncryption.none),
    ]) {
      final server = FakeServer(
        (_) async => jsonAnswer({
          ...emailSettings(),
          'source': 'server',
          'tls': tls,
          'username': null,
          'password_set': false,
        }),
      );
      final settings = await apiFor(server).emailSettings('session-1');
      expect(settings.source, EmailSource.server);
      expect(settings.encryption, expected, reason: tls);
      expect(settings.username, isNull);
      expect(settings.passwordSet, isFalse);
    }

    final off = FakeServer(
      (_) async => jsonAnswer({
        'source': null,
        'host': null,
        'port': null,
        'tls': null,
        'username': null,
        'password_set': false,
        'from_address': null,
        'from_name': null,
        'app_unreadable': true,
      }),
    );
    final settings = await apiFor(off).emailSettings('session-1');
    expect(settings.source, isNull);
    expect(settings.host, isNull);
    expect(settings.port, isNull);
    expect(settings.encryption, isNull);
    expect(settings.senderAddress, isNull);
    expect(settings.appUnreadable, isTrue);
  });

  test('mail settings in the wrong shape are a FormatException', () async {
    for (final answer in <Object?>[
      <Object?>[],
      {...emailSettings()}..remove('app_unreadable'),
      {...emailSettings()}..remove('username'),
      {...emailSettings(), 'source': 'environment'},
      {...emailSettings(), 'tls': 'ssl'},
      {...emailSettings(), 'port': '587'},
      {...emailSettings(), 'password_set': null},
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).emailSettings('session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('setEmailSettings puts every field as typed, the encryption by its name, and leaves out a '
      'password not given', () async {
    final server = FakeServer((_) async => http.Response('', 204));
    final api = apiFor(server);

    await api.setEmailSettings(
      'session-1',
      host: ' smtp.example.org ',
      port: 465,
      encryption: SmtpEncryption.implicit,
      username: 'books@example.org',
      password: ' secret ',
      senderAddress: 'books@example.org',
      senderName: 'Bücher',
    );
    await api.setEmailSettings(
      'session-1',
      host: 'localhost',
      port: 1025,
      encryption: SmtpEncryption.none,
      username: null,
      senderAddress: 'books@localhost',
      senderName: 'Books',
    );

    final [withLogin, withoutLogin] = server.requests;
    expect(withLogin.method, 'PUT');
    expect(withLogin.url.path, '/api/v1/email/settings');
    expect(withLogin.headers['authorization'], 'Bearer session-1');
    expect(jsonDecode(withLogin.body), {
      'host': ' smtp.example.org ',
      'port': 465,
      'tls': 'implicit',
      'username': 'books@example.org',
      'password': ' secret ',
      'from_address': 'books@example.org',
      'from_name': 'Bücher',
    });
    expect(jsonDecode(withoutLogin.body), {
      'host': 'localhost',
      'port': 1025,
      'tls': 'none',
      'username': null,
      'from_address': 'books@localhost',
      'from_name': 'Books',
    });
  });

  test("setEmailSettings passes the server's refusal on", () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'plaintext_smtp_login'}, 400),
    );

    await expectLater(
      apiFor(server).setEmailSettings(
        'session-1',
        host: 'localhost',
        port: 1025,
        encryption: SmtpEncryption.none,
        username: 'books',
        password: 'secret',
        senderAddress: 'books@localhost',
        senderName: 'Books',
      ),
      throwsA(
        isA<ApiException>().having(
          (error) => error.key,
          'key',
          'plaintext_smtp_login',
        ),
      ),
    );
  });

  test('removeEmailSettings deletes the settings set in the app', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).removeEmailSettings('session-1');

    final request = onlyRequest(server);
    expect(request.method, 'DELETE');
    expect(request.url.path, '/api/v1/email/settings');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test(
    'sendTestMail posts with the session and passes the step that failed on',
    () async {
      final sent = FakeServer((_) async => http.Response('', 204));
      await apiFor(sent).sendTestMail('session-1');
      final request = onlyRequest(sent);
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/email/test_mails');
      expect(request.headers['authorization'], 'Bearer session-1');

      for (final (status, key) in [
        (502, 'smtp_login_failed'),
        (429, 'test_mail_too_soon'),
        (503, 'email_not_configured'),
      ]) {
        final refused = FakeServer(
          (_) async => jsonAnswer({'error': key}, status),
        );
        await expectLater(
          apiFor(refused).sendTestMail('session-1'),
          throwsA(
            isA<ApiException>()
                .having((error) => error.status, 'status', status)
                .having((error) => error.key, 'key', key),
          ),
        );
      }
    },
  );

  test('the test mail waits past the client\'s own timeout', () async {
    // Answers later than the client waits for anything else, well within the test mail's wait.
    final server = FakeServer((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return request.method == 'POST'
          ? http.Response('', 204)
          : jsonAnswer(emailSettings());
    });
    final api = ManageApi(
      ApiClient(
        server.client,
        origin,
        timeout: const Duration(milliseconds: 50),
      ),
    );

    await api.sendTestMail('session-1');
    await expectLater(
      api.emailSettings('session-1'),
      throwsA(isA<ConnectionException>()),
      reason: 'the settings keep the client\'s timeout',
    );
    expect(ManageApi.testMailTimeout, const Duration(seconds: 35));
  });

  test('sources in the wrong shape are a FormatException', () async {
    for (final answer in <Object?>[
      {'name': 'anilist'},
      [
        {
          'name': 'anilist',
          'library_types': 'manga',
          'needs_key': false,
          'key_set': false,
        },
      ],
      [
        {
          'name': 'anilist',
          'library_types': ['manga'],
          'needs_key': 'no',
          'key_set': false,
        },
      ],
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).metadataProviders('session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('candidates in the wrong shape are a FormatException', () async {
    for (final answer in <Object?>[
      [candidate()],
      {'provider': 'anilist', 'candidates': null},
      {
        'provider': 'anilist',
        'candidates': [
          {...candidate(), 'external_id': 30002},
        ],
      },
      {
        'provider': 'anilist',
        'candidates': [
          {...candidate(), 'authors': 'Kentarou Miura'},
        ],
      },
      {
        'provider': 'anilist',
        'candidates': [
          {
            ...candidate(),
            'tags': [1],
          },
        ],
      },
      {
        'provider': 'anilist',
        'candidates': [
          {...candidate()}..remove('exact_match'),
        ],
      },
      {'candidates': []},
      {'provider': 3, 'candidates': []},
      {'provider': 'anilist', 'providers': 'anilist', 'candidates': []},
      {
        'provider': 'anilist',
        'providers': [1],
        'candidates': [],
      },
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).metadataCandidates('session-1', 4),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  /// A language exactly as the server sends one.
  Map<String, Object?> language({
    String code = 'pl',
    String? icon = '🇵🇱',
    bool isDefault = false,
    bool enabled = false,
  }) => {
    'code': code,
    'display_name': 'Polski',
    'icon': icon,
    'is_default': isDefault,
    'enabled': enabled,
    'sort_order': 3,
    'translated': 12,
    'total': 448,
  };

  /// A key exactly as the translation editor's calls send one.
  Map<String, Object?> languageText({
    String name = 'book_count.few',
    String? english,
    String? hint,
    String? text = '{count} książki',
  }) => {
    'namespace': 'browse',
    'name': name,
    'english': english,
    'hint': hint,
    'text': text,
  };

  test(
    'languages reads every field of every language, with the session',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          language(code: 'en', icon: null, isDefault: true, enabled: true),
          language(),
        ]),
      );

      final languages = await apiFor(server).languages('session-1');

      expect(onlyRequest(server).url.path, '/api/v1/locales/managed');
      expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
      final [english, polish] = languages;
      expect(english.code, 'en');
      expect(english.icon, isNull);
      expect(english.isDefault, isTrue);
      expect(english.enabled, isTrue);
      expect(english.isSource, isTrue);
      expect(polish.code, 'pl');
      expect(polish.displayName, 'Polski');
      expect(polish.icon, '🇵🇱');
      expect(polish.isDefault, isFalse);
      expect(polish.enabled, isFalse);
      expect(polish.sortOrder, 3);
      expect(polish.translated, 12);
      expect(polish.total, 448);
      expect(polish.isSource, isFalse);
    },
  );

  test(
    'addLanguage posts the code, the name and an icon only when given',
    () async {
      for (final (icon, body) in <(String?, Object)>[
        ('🇵🇱', {'code': 'pl', 'display_name': 'Polski', 'icon': '🇵🇱'}),
        (null, {'code': 'pl', 'display_name': 'Polski'}),
      ]) {
        final server = FakeServer((_) async => jsonAnswer(language(), 201));

        final added = await apiFor(server).addLanguage(
          'session-1',
          code: 'pl',
          displayName: 'Polski',
          icon: icon,
        );

        final request = onlyRequest(server);
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/locales');
        expect(request.headers['authorization'], 'Bearer session-1');
        expect(jsonDecode(request.body), body);
        expect(added.code, 'pl');
      }
    },
  );

  test('changeLanguage sends only the fields given, null to clear the icon, and only true for '
      'the default', () async {
    for (final (changes, body)
        in <(Future<ManagedLanguage> Function(ManageApi), Object)>[
          (
            (api) => api.changeLanguage(
              'session-1',
              'pl',
              displayName: 'Polszczyzna',
            ),
            {'display_name': 'Polszczyzna'},
          ),
          (
            (api) =>
                api.changeLanguage('session-1', 'pl', icon: const Change(null)),
            {'icon': null},
          ),
          (
            (api) =>
                api.changeLanguage('session-1', 'pl', icon: const Change('🦬')),
            {'icon': '🦬'},
          ),
          (
            (api) => api.changeLanguage('session-1', 'pl', enabled: true),
            {'enabled': true},
          ),
          (
            (api) => api.changeLanguage('session-1', 'pl', enabled: false),
            {'enabled': false},
          ),
          (
            (api) => api.changeLanguage('session-1', 'pl', makeDefault: true),
            {'is_default': true},
          ),
          (
            (api) => api.changeLanguage('session-1', 'pl', sortOrder: 0),
            {'sort_order': 0},
          ),
          (
            (api) => api.changeLanguage(
              'session-1',
              'pl',
              enabled: true,
              makeDefault: true,
              sortOrder: 7,
            ),
            {'enabled': true, 'is_default': true, 'sort_order': 7},
          ),
        ]) {
      final server = FakeServer((_) async => jsonAnswer(language()));

      final changed = await changes(apiFor(server));

      final request = onlyRequest(server);
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/locales/pl');
      expect(request.headers['authorization'], 'Bearer session-1');
      expect(jsonDecode(request.body), body);
      expect(changed.code, 'pl');
    }
  });

  test(
    'languageTexts reads every key, an English text and a hint or none',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer([
          languageText(
            name: 'author',
            english: 'Author',
            hint: 'On a book card.',
            text: null,
          ),
          languageText(),
        ]),
      );

      final texts = await apiFor(server).languageTexts('session-1', 'pt-BR');

      expect(onlyRequest(server).url.path, '/api/v1/locales/pt-BR/texts');
      expect(onlyRequest(server).headers['authorization'], 'Bearer session-1');
      final [author, few] = texts;
      expect(author.namespace, 'browse');
      expect(author.name, 'author');
      expect(author.english, 'Author');
      expect(author.hint, 'On a book card.');
      expect(author.text, isNull);
      expect(few.name, 'book_count.few');
      expect(few.english, isNull);
      expect(few.hint, isNull);
      expect(few.text, '{count} książki');
    },
  );

  test('saveText puts the text for the key named as the catalog names it, and reads the answer', () async {
    final server = FakeServer((_) async => jsonAnswer(languageText()));

    final saved = await apiFor(server).saveText(
      'session-1',
      'pl',
      'browse',
      'book_count.few',
      '{count} książki',
    );

    final request = onlyRequest(server);
    expect(request.method, 'PUT');
    expect(request.url.path, '/api/v1/locales/pl/texts/browse/book_count.few');
    expect(request.headers['authorization'], 'Bearer session-1');
    expect(jsonDecode(request.body), {'text': '{count} książki'});
    expect(saved.text, '{count} książki');
  });

  test('removeText deletes the text and reads the key as it is now', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(
        languageText(name: 'author', english: 'Author', text: 'Autor'),
      ),
    );

    final now = await apiFor(server)
        .removeText('session-1', 'de', 'browse', 'author');

    final request = onlyRequest(server);
    expect(request.method, 'DELETE');
    expect(request.url.path, '/api/v1/locales/de/texts/browse/author');
    expect(request.headers['authorization'], 'Bearer session-1');
    expect(now.text, 'Autor', reason: "a shipped language's own text is back");
  });

  test('a code, a namespace and a name each stay one path segment', () async {
    final server = FakeServer((_) async => jsonAnswer(languageText()));

    await apiFor(server).saveText('session-1', 'p/l', 'a/b', 'c?d', 'x');

    expect(
      onlyRequest(server).url.path,
      '/api/v1/locales/p%2Fl/texts/a%2Fb/c%3Fd',
    );
    expect(onlyRequest(server).url.query, isEmpty);
  });

  test("a language's or a text's refusal passes the server's key on", () async {
    for (final (call, key) in <(Future<Object> Function(ManageApi), String)>[
      (
        (api) =>
            api.addLanguage('session-1', code: 'pl', displayName: 'Polski'),
        'language_taken',
      ),
      (
        (api) => api.changeLanguage('session-1', 'en', enabled: false),
        'default_language_disabled',
      ),
      (
        (api) =>
            api.saveText('session-1', 'pl', 'browse', 'book_count.one', 'x'),
        'placeholder_mismatch',
      ),
      (
        (api) => api.removeText('session-1', 'en', 'browse', 'author'),
        'source_language_read_only',
      ),
    ]) {
      final server = FakeServer((_) async => jsonAnswer({'error': key}, 409));
      await expectLater(
        call(apiFor(server)),
        throwsA(isA<ApiException>().having((error) => error.key, 'key', key)),
      );
    }
  });

  test(
    'a language or a text in the wrong shape is a FormatException',
    () async {
      for (final answer in <Object?>[
        {...language()}..remove('total'),
        {...language(), 'icon': 7},
        {...language(), 'enabled': 'yes'},
        {...language(), 'sort_order': 1.5},
        'pl',
      ]) {
        final server = FakeServer((_) async => jsonAnswer([answer]));
        await expectLater(
          apiFor(server).languages('session-1'),
          throwsFormatException,
          reason: '$answer',
        );
      }
      for (final answer in <Object?>[
        {...languageText()}..remove('english'),
        {...languageText(), 'text': 3},
        {...languageText(), 'namespace': null},
        <Object?>[],
      ]) {
        final server = FakeServer((_) async => jsonAnswer(answer));
        await expectLater(
          apiFor(server).saveText('session-1', 'pl', 'browse', 'x', 'y'),
          throwsFormatException,
          reason: '$answer',
        );
      }
      final notAList = FakeServer((_) async => jsonAnswer(languageText()));
      await expectLater(
        apiFor(notAList).languageTexts('session-1', 'pl'),
        throwsFormatException,
      );
    },
  );
}
