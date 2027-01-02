import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/upload_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  UploadApi apiFor(FakeServer server) =>
      UploadApi(ApiClient(server.client, origin));

  /// A preview exactly as the server sends one.
  Map<String, Object?> previewJson({List<Object?> files = const []}) => {
    'folder': 'Berserk/Extras',
    'new_folders': ['Extras'],
    'room': 12000000000,
    'files': files,
  };

  group('folders', () {
    test('asks for the folders at a path, as the admin', () async {
      final server = FakeServer(
        (_) async => jsonAnswer(['Volume 2', 'Volume 10']),
      );

      final names = await apiFor(server)
          .folders('session-1', 3, 'Berserk/Neue Bände');

      expect(names, ['Volume 2', 'Volume 10']);
      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(
        request.url.toString(),
        'https://books.example.ts.net/api/v1/directories/3/folders'
        '?path=Berserk%2FNeue+B%C3%A4nde',
      );
      expect(request.url.queryParameters['path'], 'Berserk/Neue Bände');
      expect(request.headers['authorization'], 'Bearer session-1');
    });

    test('of the added folder itself sends no path', () async {
      final server = FakeServer((_) async => jsonAnswer(<String>[]));

      expect(await apiFor(server).folders('session-1', 3, ''), isEmpty);
      expect(
        server.requests.single.url.toString(),
        'https://books.example.ts.net/api/v1/directories/3/folders',
      );
    });

    test(
      'a folder that is not there is refused, a list of no names is no list',
      () async {
        final missing = FakeServer(
          (_) async => jsonAnswer({'error': 'not_found'}, 404),
        );
        await expectLater(
          apiFor(missing).folders('session-1', 3, 'Gone'),
          throwsA(isA<ApiException>().having((e) => e.key, 'key', 'not_found')),
        );

        for (final broken in <Object?>[
          {'folders': []},
          [3],
        ]) {
          final server = FakeServer((_) async => jsonAnswer(broken));
          await expectLater(
            apiFor(server).folders('session-1', 3, ''),
            throwsA(isA<FormatException>()),
            reason: '$broken',
          );
        }
      },
    );
  });

  group('preview', () {
    test(
      'sends the folder and the names, and reads every kind of answer',
      () async {
        final server = FakeServer(
          (_) async => jsonAnswer(
            previewJson(
              files: [
                {
                  'name': 'Berserk v03.cbz',
                  'kind': 'book',
                  'title': 'Berserk',
                  'series': {'id': 4, 'name': 'Berserk (Deluxe)'},
                  'volume': 3,
                  'chapter': null,
                },
                {
                  'name': 'Gantz c010.5.cbz',
                  'kind': 'book',
                  'title': 'Gantz',
                  'series': null,
                  'volume': null,
                  'chapter': 10.5,
                },
                {
                  'name': '001.jpg',
                  'kind': 'page',
                  'title': 'Extras',
                  'series': null,
                  'volume': null,
                  'chapter': 12,
                },
                {
                  'name': 'ComicInfo.xml',
                  'kind': 'comic_info',
                  'title': 'Extras',
                  'series': null,
                  'volume': null,
                  'chapter': null,
                },
                {'name': 'Berserk v04.cbr', 'problem': 'unsupported_file_type'},
              ],
            ),
          ),
        );

        final preview = await apiFor(server).preview(
          'session-1',
          3,
          folder: 'berserk/Extras',
          names: [
            'Berserk v03.cbz',
            'Gantz c010.5.cbz',
            '001.jpg',
            'ComicInfo.xml',
            'Berserk v04.cbr',
          ],
        );

        final request = server.requests.single;
        expect(request.method, 'POST');
        expect(
          request.url.toString(),
          'https://books.example.ts.net/api/v1/directories/3/upload_previews',
        );
        expect(request.headers['authorization'], 'Bearer session-1');
        expect(jsonDecode(request.body), {
          'folder': 'berserk/Extras',
          'names': [
            'Berserk v03.cbz',
            'Gantz c010.5.cbz',
            '001.jpg',
            'ComicInfo.xml',
            'Berserk v04.cbr',
          ],
        });

        expect(preview.folder, 'Berserk/Extras');
        expect(preview.newFolders, ['Extras']);
        expect(preview.room, 12000000000);
        final [joins, starts, page, details, refused] = preview.files;
        expect(
          joins,
          isA<BookFile>()
              .having((f) => f.name, 'name', 'Berserk v03.cbz')
              .having((f) => f.kind, 'kind', UploadKind.book)
              .having((f) => f.title, 'title', 'Berserk')
              .having((f) => f.series, 'series', (
                id: 4,
                name: 'Berserk (Deluxe)',
              ))
              .having((f) => f.volume, 'volume', 3)
              .having((f) => f.chapter, 'chapter', isNull),
        );
        expect(
          starts,
          isA<BookFile>()
              .having((f) => f.series, 'series', isNull)
              .having((f) => f.volume, 'volume', isNull)
              .having((f) => f.chapter, 'chapter', 10.5),
        );
        expect(
          page,
          isA<BookFile>()
              .having((f) => f.kind, 'kind', UploadKind.page)
              .having((f) => f.chapter, 'chapter', 12.0),
        );
        expect(
          details,
          isA<BookFile>().having((f) => f.kind, 'kind', UploadKind.comicInfo),
        );
        expect(
          refused,
          isA<RefusedFile>()
              .having((f) => f.name, 'name', 'Berserk v04.cbr')
              .having((f) => f.problem, 'problem', 'unsupported_file_type'),
        );
      },
    );

    test('reads a media file, in a folder the server does not scan', () async {
      final server = FakeServer(
        (_) async => jsonAnswer(
          previewJson(
            files: [
              {
                'name': 'Berserk (1997).mkv',
                'kind': 'media',
                'title': 'Berserk (1997).mkv',
                'series': null,
                'volume': null,
                'chapter': null,
              },
            ],
          ),
        ),
      );

      final preview = await apiFor(server)
          .preview('session-1', 5, folder: '', names: ['Berserk (1997).mkv']);

      expect(
        preview.files.single,
        isA<BookFile>()
            .having((f) => f.kind, 'kind', UploadKind.media)
            .having((f) => f.title, 'title', 'Berserk (1997).mkv')
            .having((f) => f.series, 'series', isNull),
      );
    });

    test("reads an audio book's tracks and its cover image", () async {
      Map<String, Object?> part(String name, String kind) => {
        'name': name,
        'kind': kind,
        'title': 'Dune',
        'series': {'id': 9, 'name': 'Dune'},
        'volume': 1,
        'chapter': null,
      };
      final server = FakeServer(
        (_) async => jsonAnswer(
          previewJson(
            files: [
              part('01 Opening.flac', 'track'),
              part('cover.jpg', 'cover'),
              part('Dune.m4b', 'book'),
            ],
          ),
        ),
      );

      final preview = await apiFor(server).preview(
        'session-1',
        5,
        folder: 'Dune/Dune 1',
        names: ['01 Opening.flac', 'cover.jpg', 'Dune.m4b'],
      );

      expect(
        [
          for (final file in preview.files)
            if (file case BookFile(:final kind, :final series, :final volume))
              (file.name, kind, series, volume),
        ],
        [
          ('01 Opening.flac', UploadKind.track, (id: 9, name: 'Dune'), 1),
          ('cover.jpg', UploadKind.cover, (id: 9, name: 'Dune'), 1),
          ('Dune.m4b', UploadKind.book, (id: 9, name: 'Dune'), 1),
        ],
      );
    });

    test('reads what files become in folders of movies and shows', () async {
      final server = FakeServer(
        (_) async => jsonAnswer(
          previewJson(
            files: [
              {
                'name': 'Heat (1995) - Extended.mkv',
                'kind': 'movie',
                'title': 'Heat',
                'year': 1995,
                'version': 'Extended',
                'is_new': false,
              },
              {
                'name': 'Lost S02E03-E04.mkv',
                'kind': 'episode',
                'show': 'Lost',
                'year': null,
                'season': 2,
                'episodes': [3, 4],
                'aired_on': null,
                'title': null,
                'version': null,
                'is_new_show': false,
                'is_new': true,
              },
              {
                'name': 'The Daily Show 2012-10-02.mkv',
                'kind': 'episode',
                'show': 'The Daily Show',
                'year': null,
                'season': 2012,
                'episodes': <Object?>[],
                'aired_on': '2012-10-02',
                'title': 'A Guest',
                'version': '1080p',
                'is_new_show': true,
                'is_new': true,
              },
              {
                'name': 'Heat (1995).de.srt',
                'kind': 'subtitle',
                'video': 'Heat (1995).mkv',
                'language': 'de',
              },
              {
                'name': 'Ronin.srt',
                'kind': 'subtitle',
                'video': null,
                'language': null,
              },
              {
                'name': 'season02.jpg',
                'kind': 'picture',
                'title': 'Lost',
                'season': 2,
                'episodes': <Object?>[],
                'aired_on': null,
              },
              {
                'name': 'poster.jpg',
                'kind': 'picture',
                'title': null,
                'season': null,
                'episodes': <Object?>[],
                'aired_on': null,
              },
              {'name': 'Lost-trailer.mkv', 'kind': 'trailer', 'title': 'Lost'},
              {'name': 'trailer.mkv', 'kind': 'trailer', 'title': null},
            ],
          ),
        ),
      );

      final preview = await apiFor(server)
          .preview('session-1', 5, folder: '', names: ['any.mkv']);

      final [
        movie,
        two,
        daily,
        subtitle,
        alone,
        season,
        unknown,
        trailer,
        whose,
      ] = preview.files;
      expect(
        movie,
        isA<MovieFile>()
            .having((f) => f.name, 'name', 'Heat (1995) - Extended.mkv')
            .having((f) => f.title, 'title', 'Heat')
            .having((f) => f.year, 'year', 1995)
            .having((f) => f.version, 'version', 'Extended')
            .having((f) => f.isNew, 'isNew', isFalse),
      );
      expect(
        two,
        isA<EpisodeFile>()
            .having((f) => f.show, 'show', 'Lost')
            .having((f) => f.year, 'year', isNull)
            .having((f) => f.place.season, 'season', 2)
            .having((f) => f.place.episodes, 'episodes', [3, 4])
            .having((f) => f.place.airedOn, 'airedOn', isNull)
            .having((f) => f.title, 'title', isNull)
            .having((f) => f.version, 'version', isNull)
            .having((f) => f.isNewShow, 'isNewShow', isFalse)
            .having((f) => f.isNew, 'isNew', isTrue),
      );
      expect(
        daily,
        isA<EpisodeFile>()
            .having((f) => f.place.episodes, 'episodes', isEmpty)
            .having((f) => f.place.airedOn, 'airedOn', DateTime(2012, 10, 2))
            .having((f) => f.title, 'title', 'A Guest')
            .having((f) => f.version, 'version', '1080p')
            .having((f) => f.isNewShow, 'isNewShow', isTrue),
      );
      expect(
        subtitle,
        isA<SubtitleFile>()
            .having((f) => f.video, 'video', 'Heat (1995).mkv')
            .having((f) => f.language, 'language', 'de'),
      );
      expect(
        alone,
        isA<SubtitleFile>()
            .having((f) => f.video, 'video', isNull)
            .having((f) => f.language, 'language', isNull),
      );
      expect(
        season,
        isA<PictureFile>()
            .having((f) => f.title, 'title', 'Lost')
            .having((f) => f.place.season, 'season', 2)
            .having((f) => f.place.episodes, 'episodes', isEmpty),
      );
      expect(
        unknown,
        isA<PictureFile>()
            .having((f) => f.title, 'title', isNull)
            .having((f) => f.place.season, 'season', isNull),
      );
      expect(
        trailer,
        isA<TrailerFile>().having((f) => f.title, 'title', 'Lost'),
      );
      expect(whose, isA<TrailerFile>().having((f) => f.title, 'title', isNull));
    });

    test('a problem with the folder refuses the whole preview', () async {
      final server = FakeServer(
        (_) async => jsonAnswer({'error': 'folder_ambiguous'}, 409),
      );
      await expectLater(
        apiFor(server).preview('session-1', 3, folder: 'berserk', names: []),
        throwsA(
          isA<ApiException>().having((e) => e.key, 'key', 'folder_ambiguous'),
        ),
      );
    });

    test('an answer of another shape is a FormatException', () async {
      final book = {
        'name': 'a.cbz',
        'kind': 'book',
        'title': 'A',
        'series': null,
        'volume': null,
        'chapter': null,
      };
      final picture = {
        'name': 'a.jpg',
        'kind': 'picture',
        'title': 'Lost',
        'season': 1,
        'episodes': [1],
        'aired_on': null,
      };
      for (final broken in <Object?>[
        [],
        previewJson(
          files: [
            {
              'name': 'a.mkv',
              'kind': 'movie',
              'title': 'A',
              'year': '1995',
              'version': null,
              'is_new': true,
            },
          ],
        ),
        previewJson(
          files: [
            {'name': 'a.srt', 'kind': 'subtitle', 'video': 4, 'language': null},
          ],
        ),
        previewJson(
          files: [
            {
              ...picture,
              'episodes': ['1'],
            },
          ],
        ),
        previewJson(
          files: [
            {...picture, 'season': '1'},
          ],
        ),
        previewJson(
          files: [
            {...picture, 'aired_on': 'yesterday'},
          ],
        ),
        {...previewJson(), 'room': '12 GB'},
        {...previewJson(), 'new_folders': null},
        previewJson(
          files: [
            {...book, 'kind': 'video'},
          ],
        ),
        previewJson(
          files: [
            {...book, 'series': 4},
          ],
        ),
        previewJson(
          files: [
            {...book, 'volume': '3'},
          ],
        ),
        previewJson(
          files: [
            {'name': 'a.cbz'},
          ],
        ),
      ]) {
        final server = FakeServer((_) async => jsonAnswer(broken));
        await expectLater(
          apiFor(server).preview('session-1', 3, folder: '', names: ['a.cbz']),
          throwsA(isA<FormatException>()),
          reason: '$broken',
        );
      }
    });
  });

  group('upload', () {
    /// Reads each upload's body and answers it stored at the path [stored] gives.
    ReceivingFakeServer storing({String stored = 'Berserk/Extras/a.cbz'}) =>
        ReceivingFakeServer((_, body) async {
          await body.drain<void>();
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({'path': stored}))),
            201,
          );
        });

    test('PUTs the file under its folders and its name, each written for a URL, and answers where it lies', () async {
      final server = storing(stored: 'Berserk/Neue Bände/Berserk #3 100%.cbz');
      final progress = <int>[];

      final stored = await UploadApi(ApiClient(server.client, origin)).upload(
        'session-1',
        3,
        folder: 'Berserk/Neue Bände',
        name: 'Berserk #3 100%.cbz',
        body: Stream.value(utf8.encode('PK..')),
        length: 4,
        onProgress: progress.add,
      );

      expect(stored, 'Berserk/Neue Bände/Berserk #3 100%.cbz');
      expect(progress, [4]);
      final request = server.requests.single;
      expect(request.method, 'PUT');
      expect(
        request.url.toString(),
        'https://books.example.ts.net/api/v1/directories/3/files/'
        'Berserk/Neue%20B%C3%A4nde/Berserk%20%233%20100%25.cbz',
      );
      expect(request.contentLength, 4);
      expect(request.headers['authorization'], 'Bearer session-1');
    });

    test('into the added folder itself, the path is the name alone', () async {
      final server = storing(stored: 'a.cbz');

      await UploadApi(ApiClient(server.client, origin)).upload(
        'session-1',
        3,
        folder: '',
        name: 'a.cbz',
        body: Stream.value([1]),
        length: 1,
      );

      expect(
        server.requests.single.url.path,
        '/api/v1/directories/3/files/a.cbz',
      );
    });

    test('waits past the client\'s own timeout, as the server syncs and places the file', () async {
      // Answers later than the client waits for anything else, well within an upload's wait.
      final server = ReceivingFakeServer((_, body) async {
        await body.drain<void>();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.StreamedResponse(
          Stream.value(utf8.encode('{"path":"a.cbz"}')),
          201,
        );
      });
      final api = UploadApi(
        ApiClient(
          server.client,
          origin,
          timeout: const Duration(milliseconds: 50),
        ),
      );

      expect(
        await api.upload(
          'session-1',
          3,
          folder: '',
          name: 'a.cbz',
          body: Stream.value([1]),
          length: 1,
        ),
        'a.cbz',
      );
      expect(UploadApi.uploadTimeout, const Duration(minutes: 2));
    });

    test('cancelling stops it', () async {
      final rest = StreamController<List<int>>();
      addTearDown(rest.close);
      final server = storing();
      final cancel = Completer<void>()..complete();

      await expectLater(
        UploadApi(ApiClient(server.client, origin)).upload(
          'session-1',
          3,
          folder: '',
          name: 'a.cbz',
          body: rest.stream,
          length: 4,
          cancel: cancel.future,
        ),
        throwsA(isA<UploadCancelled>()),
      );
    });

    test('a refusal is an ApiException, an answer of another shape a FormatException', () async {
      final taken = ReceivingFakeServer((_, body) async {
        await body.drain<void>();
        return http.StreamedResponse(
          Stream.value(utf8.encode('{"error":"file_taken"}')),
          409,
        );
      });
      await expectLater(
        UploadApi(ApiClient(taken.client, origin)).upload(
          'session-1',
          3,
          folder: '',
          name: 'a.cbz',
          body: Stream.value([1]),
          length: 1,
        ),
        throwsA(isA<ApiException>().having((e) => e.key, 'key', 'file_taken')),
      );

      final odd = ReceivingFakeServer((_, body) async {
        await body.drain<void>();
        return http.StreamedResponse(Stream.value(utf8.encode('{}')), 201);
      });
      await expectLater(
        UploadApi(ApiClient(odd.client, origin)).upload(
          'session-1',
          3,
          folder: '',
          name: 'a.cbz',
          body: Stream.value([1]),
          length: 1,
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
