import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../support/fake_audio_engine.dart';
import '../support/fake_server.dart';
import '../support/memory_preferences_store.dart';
import '../support/screens.dart';

void main() {
  late Directory root;
  setUp(
    () => root = Directory.systemTemp.createTempSync('bookserver-downloads-'),
  );
  tearDown(() => root.deleteSync(recursive: true));

  /// The folder of [userId]'s downloads from the test server.
  Directory accountFolder([int userId = 3]) => Directory(
    '${root.path}/downloads/${Uri.encodeComponent(testOrigin.toString())}/$userId',
  );

  File accountFile() => File(
    '${root.path}/downloads/${Uri.encodeComponent(testOrigin.toString())}/account.json',
  );

  /// Book [id]'s own answer: a [format] book of series [series], [size] bytes long.
  Map<String, Object?> detailsJson(
    int id, {
    String format = 'pdf',
    int? series = 2,
    int? size = 6,
    Map<String, Object?> progress = const {
      'position': null,
      'total': null,
      'finished': false,
    },
  }) => {
    'title': 'Berserk $id',
    'display_title': null,
    'author': 'Kentaro Miura',
    'format': format,
    'tags': <String>[],
    'has_description': false,
    'language': null,
    'page_count': null,
    'word_count': null,
    'series': series,
    'volume_number': id,
    'chapter_number': null,
    'page_number': null,
    'last_modified': null,
    'file_size': size,
    'file_name': 'Berserk $id.$format',
    'description': null,
    'hand_edited': <String>[],
    'reading_mode': 'rtl',
    'progress': progress,
  };

  Book book(int id, {BookFormat format = BookFormat.pdf}) =>
      Book(id: id, title: 'Berserk $id', format: format);

  /// An audio book in one file: its one track, with two chapters marked in it.
  const oneFile = {
    'tracks': [
      {'number': 1, 'file_name': 'Berserk.m4b', 'duration_ms': 5000},
    ],
    'chapters': [
      {'track': 1, 'start_ms': 0, 'name': 'One'},
      {'track': 1, 'start_ms': 2000, 'name': 'Two'},
    ],
  };

  /// An audio book of two tracks on two discs, the second of a length unknown.
  const twoTracks = {
    'tracks': [
      {'number': 1, 'file_name': 'CD1/01.flac', 'duration_ms': 3000},
      {'number': 2, 'file_name': 'CD2/01.flac', 'duration_ms': null},
    ],
    'chapters': [
      {'track': 1, 'start_ms': 0, 'name': null},
      {'track': 2, 'start_ms': 0, 'name': null},
    ],
  };

  /// A server for user [userId] whose books are [books], by id, and their files `file <id>`; a
  /// CBZ's or an image folder's pages `page <n>`; an audio book's tracks [oneFile] or
  /// [twoTracks], by its format, each `track <n>`. [answer] answers first, where it answers, and
  /// [streamed] before it, with a body arriving in parts.
  FakeServer serverFor(
    Map<int, Map<String, Object?>> books, {
    int userId = 3,
    Future<http.Response?> Function(http.Request request)? answer,
    http.StreamedResponse? Function(http.Request request)? streamed,
  }) => FakeServer(
    streamed: switch (streamed) {
      null => null,
      final streamed => (request) => switch (streamed(request)) {
        final answer? => Future.value(answer),
        null => null,
      },
    },
    (request) async {
      final early = await answer?.call(request);
      if (early != null) {
        return early;
      }
      final path = request.url.path;
      if (path == '/api/v1/account') {
        return jsonAnswer({
          'id': userId,
          'username': 'jo',
          'email': 'jo@example.com',
          'role': 'member',
        });
      }
      if (path == '/api/v1/auth/logout') {
        return http.Response('', 204);
      }
      if (path == '/api/v1/series/2') {
        return jsonAnswer({'id': 2, 'name': 'Berserk', 'book_count': 41});
      }
      if (path.startsWith('/api/v1/covers/')) {
        return http.Response.bytes(utf8.encode('cover $path'), 200);
      }
      final match = RegExp(
        r'^/api/v1/books/(\d+)(/file|/pages|/pages/(\d+)|/tracks|/tracks/(\d+)|/progress)?$',
      ).firstMatch(path);
      final details = match == null ? null : books[int.parse(match[1]!)];
      if (match == null || details == null) {
        return notFound();
      }
      return switch (match[2]) {
        null => jsonAnswer(details),
        '/file' => http.Response.bytes(utf8.encode('file ${match[1]}'), 200),
        '/pages' => jsonAnswer([
          {'number': 1, 'width': 10, 'height': 15},
          {'number': 2, 'width': 0, 'height': 0},
        ]),
        '/tracks' => jsonAnswer(
          details['format'] == 'audio' ? oneFile : twoTracks,
        ),
        '/progress' => switch (jsonDecode(request.body)) {
          final Map<String, Object?> sent => jsonAnswer({
            'position': sent['position'],
            'total': sent['total'],
            'finished': sent['finished'] ?? false,
          }),
          _ => notFound(),
        },
        _ when match[4] != null => http.Response.bytes(
          utf8.encode('track ${match[4]}'),
          200,
        ),
        _ => http.Response.bytes(utf8.encode('page ${match[3]}'), 200),
      };
    },
  );

  final controllers = <DownloadsController>[];
  tearDown(() {
    for (final controller in controllers) {
      controller.dispose();
    }
    controllers.clear();
  });

  /// The app on [server], signed in, following its account, with its downloads under [root].
  Future<(SessionController, DownloadsController)> start(
    FakeServer server, {
    bool keepsNothing = false,
    DateTime Function()? clock,
  }) async {
    final session = await signedInSession(server);
    final account = AccountController(session: session)..load();
    final downloads = DownloadsController(
      session: session,
      account: account,
      root: keepsNothing ? null : () async => root,
      clock: clock ?? DateTime.now,
    )..load();
    controllers.add(downloads);
    return (session, downloads);
  }

  /// Waits until [done], for at most five seconds of real time.
  Future<void> until(bool Function() done, [String? what]) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Still waiting${what == null ? '' : ' for $what'}.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// Every file under [folder], by its path below it, once [downloads] has done the disk work
  /// asked for so far.
  Future<Map<String, String>> filesIn(
    DownloadsController downloads,
    Directory folder,
  ) async {
    await downloads.diskWork;
    return {
      if (folder.existsSync())
        for (final entity in folder.listSync(recursive: true))
          if (entity is File)
            entity.path.substring(folder.path.length + 1): entity
                .readAsStringSync(),
    };
  }

  /// A stamp-free name for each of [files]' paths.
  Set<String> unstamped(Iterable<String> paths) => {
    for (final path in paths) path.replaceAll(RegExp(r'-\d+/'), '-*/'),
  };

  List<String> paths(FakeServer server) => [
    for (final request in server.requests) request.url.path,
  ];

  test('the Windows downloads live in the local AppData folder, the others in the support '
      'folder', () {
    expect(downloadsRootFor('windows'), same(getApplicationCacheDirectory));
    for (final platform in ['macos', 'linux', 'android', 'ios']) {
      expect(
        downloadsRootFor(platform),
        same(getApplicationSupportDirectory),
        reason: platform,
      );
    }
  });

  test('a PDF and an EPUB are kept whole, a CBZ and an image folder page by page, each with '
      'its cover, and their series once', () async {
    final server = serverFor({
      7: detailsJson(7),
      8: detailsJson(8, format: 'epub'),
      9: detailsJson(9, format: 'cbz'),
      10: detailsJson(10, format: 'image_comic', series: null),
    });
    final (_, downloads) = await start(server);
    await until(() => downloads.ready, 'the account');

    downloads.download([
      book(7),
      book(8, format: BookFormat.epub),
      book(9, format: BookFormat.cbz),
    ], seriesId: 2);
    downloads.download([book(10, format: BookFormat.imageComic)]);
    await until(() => downloads.count == 4, 'four books');

    expect(unstamped((await filesIn(downloads, accountFolder())).keys), {
      'queue.json',
      for (final id in [7, 8]) ...[
        'books/$id-*/book.json',
        'books/$id-*/file',
        'books/$id-*/cover',
      ],
      for (final id in [9, 10]) ...[
        'books/$id-*/book.json',
        'books/$id-*/pages.json',
        'books/$id-*/pages/1',
        'books/$id-*/pages/2',
        'books/$id-*/cover',
      ],
      'series/2-*/series.json',
      'series/2-*/cover',
    });
    expect(downloads.stored(7)!.file.readAsStringSync(), 'file 7');
    expect(downloads.stored(9)!.pageFile(2).readAsStringSync(), 'page 2');
    expect(
      [
        for (final page in downloads.stored(9)!.pages!)
          (page.number, page.size?.width),
      ],
      [(1, 10.0), (2, null)],
    );
    expect(
      downloads.stored(7)!.cover!.readAsStringSync(),
      'cover /api/v1/covers/book/7',
    );
    expect(downloads.stored(8)!.details.format, BookFormat.epub);
    expect(downloads.stored(10)!.seriesId, isNull);
    expect(downloads.storedSeries(2)!.series.name, 'Berserk');
    expect(
      downloads.storedSeries(2)!.cover!.readAsStringSync(),
      'cover /api/v1/covers/series/2',
    );
    expect(
      paths(server).where((path) => path == '/api/v1/series/2'),
      hasLength(1),
      reason: 'one fetch of the series for its three books',
    );
    expect(jsonDecode(accountFile().readAsStringSync()), {
      'user_id': 3,
    }, reason: "an offline start's word for the account");
  });

  test(
    'an audio book in one file is kept whole with its track list, one of tracks track by '
    'track, each counting up by track; both read back after a restart',
    () async {
      final server = serverFor({
        11: detailsJson(11, format: 'audio', series: null),
        12: detailsJson(12, format: 'audio_folder', series: null),
      });
      final (_, downloads) = await start(server);
      await until(() => downloads.ready, 'the account');
      final percents = <int?>[];
      downloads.addListener(() {
        final percent = downloads.jobOf(12)?.percent;
        if (percent != null && (percents.isEmpty || percents.last != percent)) {
          percents.add(percent);
        }
      });

      downloads.download([
        book(11, format: BookFormat.audio),
        book(12, format: BookFormat.audioFolder),
      ]);
      await until(() => downloads.count == 2, 'both books');

      expect(unstamped((await filesIn(downloads, accountFolder())).keys), {
        'queue.json',
        'books/11-*/book.json',
        'books/11-*/tracks.json',
        'books/11-*/file',
        'books/11-*/cover',
        'books/12-*/book.json',
        'books/12-*/tracks.json',
        'books/12-*/tracks/1',
        'books/12-*/tracks/2',
        'books/12-*/cover',
      });
      expect(percents, [50, 100]);
      expect(
        paths(server).where(
          (path) =>
              path == '/api/v1/books/12/file' ||
              path.startsWith('/api/v1/books/11/tracks/'),
        ),
        isEmpty,
        reason: 'the file of the one, the tracks of the other',
      );

      final (_, again) = await start(server);
      await until(() => again.ready, 'the restart');
      final whole = again.stored(11)!;
      expect(whole.trackFile(1).readAsStringSync(), 'file 11');
      expect(whole.tracks!.tracks.single.durationMs, 5000);
      expect(
        [for (final chapter in whole.tracks!.chapters) chapter.name],
        ['One', 'Two'],
      );
      final discs = again.stored(12)!;
      expect(discs.details.format, BookFormat.audioFolder);
      expect(discs.trackFile(1).readAsStringSync(), 'track 1');
      expect(discs.trackFile(2).readAsStringSync(), 'track 2');
      expect(
        [
          for (final track in discs.tracks!.tracks)
            (track.fileName, track.durationMs),
        ],
        [('CD1/01.flac', 3000), ('CD2/01.flac', null)],
      );
    },
  );

  test("a track that isn't there, or a track list that isn't one, fails an audio book and stores "
      'nothing of it; asked again, it fetches only the tracks it lacks; a stored one without its '
      'track list is no book', () async {
    var failing = 'track';
    final server = serverFor(
      {12: detailsJson(12, format: 'audio_folder', series: null)},
      answer: (request) async => switch ((failing, request.url.path)) {
        ('track', '/api/v1/books/12/tracks/2') => notFound(),
        ('list', '/api/v1/books/12/tracks') => jsonAnswer({'tracks': 'two'}),
        _ => null,
      },
    );
    final (_, downloads) = await start(server);
    await until(() => downloads.ready);

    downloads.download([book(12, format: BookFormat.audioFolder)]);
    await until(() => downloads.jobOf(12)?.phase == DownloadPhase.failed);
    expect(downloads.jobOf(12)!.failure, isA<ApiException>());

    failing = 'list';
    downloads.download([book(12, format: BookFormat.audioFolder)]);
    await until(() => downloads.jobOf(12)?.phase == DownloadPhase.failed);
    expect(downloads.jobOf(12)!.failure, isA<FormatException>());
    expect(
      (await filesIn(
        downloads,
        accountFolder(),
      )).keys.where((path) => path.startsWith('books/')),
      isEmpty,
    );

    failing = '';
    downloads.download([book(12, format: BookFormat.audioFolder)]);
    await until(() => downloads.count == 1, 'asked again');
    expect(
      paths(server)
          .where((path) => path.startsWith('/api/v1/books/12/tracks/')),
      [
        '/api/v1/books/12/tracks/1',
        '/api/v1/books/12/tracks/2',
        '/api/v1/books/12/tracks/2',
      ],
    );
    File('${downloads.stored(12)!.folder.path}/tracks.json').deleteSync();
    final (_, again) = await start(server);
    await until(() => again.ready, 'the restart');
    expect(again.stored(12), isNull);
  });

  test('the books download one after another, in the order asked, and a book asked twice once', () async {
    final server = serverFor({7: detailsJson(7), 8: detailsJson(8)});
    final (_, downloads) = await start(server);
    await until(() => downloads.ready);

    downloads.download([book(8), book(7)]);
    downloads.download([book(7)]);
    expect(
      (downloads.jobOf(8)!.phase, downloads.jobOf(7)!.phase),
      (DownloadPhase.running, DownloadPhase.waiting),
    );
    await until(() => downloads.count == 2);

    expect(paths(server).where((path) => path.endsWith('/file')), [
      '/api/v1/books/8/file',
      '/api/v1/books/7/file',
    ]);
    expect(downloads.jobOf(7), isNull);
  });

  test('a running download counts up in whole percents of the size', () async {
    final body = StreamController<List<int>>();
    final server = StreamingFakeServer((request) async {
      final path = request.url.path;
      if (path == '/api/v1/account') {
        return _streamed(
          jsonEncode({
            'id': 3,
            'username': 'jo',
            'email': 'jo@example.com',
            'role': 'member',
          }),
        );
      }
      if (path == '/api/v1/books/7') {
        return _streamed(jsonEncode(detailsJson(7, series: null, size: 200)));
      }
      if (path == '/api/v1/books/7/file') {
        return http.StreamedResponse(body.stream, 200);
      }
      return _streamed(jsonEncode({'error': 'not_found'}), 404);
    });
    final session = SessionController(
      store: signedInStore(),
      client: server.client,
      platform: 'macos',
    );
    await session.load();
    final downloads = DownloadsController(
      session: session,
      account: AccountController(session: session)..load(),
      root: () async => root,
    )..load();
    controllers.add(downloads);
    await until(() => downloads.ready);
    final percents = <int?>[];
    downloads.addListener(() {
      final percent = downloads.jobOf(7)?.percent;
      if (percent != null && (percents.isEmpty || percents.last != percent)) {
        percents.add(percent);
      }
    });

    downloads.download([book(7)]);
    await until(() => server.requests.any((r) => r.url.path.endsWith('/file')));
    for (final size in [1, 1, 48, 50, 100]) {
      body.add(List.filled(size, 0x25));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await body.close();
    await until(() => downloads.count == 1);

    expect(percents, [0, 1, 25, 50, 100]);
  });

  test("a book without a cover still downloads; a page that isn't there, a lost connection or a "
      "folder that can't be written leave nothing of it", () async {
    var failing = 'cover';
    final server = serverFor(
      {
        7: detailsJson(7, series: null),
        9: detailsJson(9, format: 'cbz', series: null),
      },
      answer: (request) async => switch ((failing, request.url.path)) {
        ('cover', '/api/v1/covers/book/7') => notFound(),
        ('page', '/api/v1/books/9/pages/2') => notFound(),
        ('connection', '/api/v1/books/7/file') => throw http.ClientException(
          'Connection reset by peer',
        ),
        _ => null,
      },
    );
    final (_, downloads) = await start(server);
    await until(() => downloads.ready);

    downloads.download([book(7)]);
    await until(() => downloads.count == 1);
    expect(downloads.stored(7)!.cover, isNull);
    await downloads.delete(7);

    failing = 'page';
    downloads.download([book(9, format: BookFormat.cbz)]);
    await until(() => downloads.jobOf(9)?.phase == DownloadPhase.failed);
    expect(downloads.jobOf(9)!.failure, isA<ApiException>());

    failing = 'connection';
    downloads.download([book(7)]);
    await until(() => downloads.jobOf(7)?.phase == DownloadPhase.failed);
    expect(downloads.jobOf(7)!.failure, isA<ConnectionException>());

    failing = '';
    final staging = Directory('${accountFolder().path}/staging');
    if (staging.existsSync()) {
      staging.deleteSync(recursive: true);
    }
    File(staging.path).writeAsStringSync('in the way');
    downloads.download([book(7)]);
    await until(() => downloads.jobOf(7)?.phase == DownloadPhase.failed);
    expect(downloads.jobOf(7)!.failure, isA<FileSystemException>());

    expect(downloads.count, 0);
    expect(
      (await filesIn(
        downloads,
        accountFolder(),
      )).keys.where((path) => path.startsWith('books/')),
      isEmpty,
      reason: 'nothing of the failed books',
    );

    failing = '';
    File('${accountFolder().path}/staging').deleteSync();
    downloads.download([book(9, format: BookFormat.cbz)]);
    await until(() => downloads.count == 1, 'a failed download asked again');
  });

  group('a download cut off', () {
    File staged(int id, [String file = 'file']) =>
        File('${accountFolder().path}/staging/$id/$file');
    Directory stagingOf(int id) =>
        Directory('${accountFolder().path}/staging/$id');

    test(
      'goes on from where it stopped when asked again, counting on from there',
      () async {
        var broken = true;
        final server = serverFor(
          {7: detailsJson(7, series: null, size: 8)},
          streamed: (request) => request.url.path == '/api/v1/books/7/file'
              ? rangedFile(request, 'abcdefgh', breakAfter: broken ? 4 : null)
              : null,
        );
        final (_, downloads) = await start(server);
        await until(() => downloads.ready);

        downloads.download([book(7)]);
        await until(() => downloads.jobOf(7)?.phase == DownloadPhase.failed);
        expect(downloads.jobOf(7)!.failure, isA<ConnectionException>());
        expect(staged(7).readAsStringSync(), 'abcd');

        broken = false;
        final percents = <int>[];
        downloads.addListener(() {
          if (downloads.jobOf(7)?.percent case final percent?
              when percents.lastOrNull != percent) {
            percents.add(percent);
          }
        });
        downloads.download([book(7)]);
        await until(() => downloads.count == 1);

        expect(downloads.stored(7)!.file.readAsStringSync(), 'abcdefgh');
        expect(percents, [100], reason: 'the last half, counted on from 50 %');
        final asked = server.requests
            .where((request) => request.url.path == '/api/v1/books/7/file')
            .last;
        expect(asked.headers['range'], 'bytes=4-');
        expect(asked.headers['if-match'], '"1"');
        expect(unstamped((await filesIn(downloads, accountFolder())).keys), {
          'queue.json',
          'books/7-*/book.json',
          'books/7-*/file',
          'books/7-*/cover',
        });
      },
    );

    test('of a track goes on from where that track stopped', () async {
      var broken = true;
      final server = serverFor(
        {12: detailsJson(12, format: 'audio_folder', series: null)},
        streamed: (request) => request.url.path == '/api/v1/books/12/tracks/2'
            ? rangedFile(request, 'track 2', breakAfter: broken ? 3 : null)
            : null,
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.download([book(12, format: BookFormat.audioFolder)]);
      await until(() => downloads.jobOf(12)?.phase == DownloadPhase.failed);
      expect(staged(12, 'tracks/2').readAsStringSync(), 'tra');

      broken = false;
      downloads.download([book(12, format: BookFormat.audioFolder)]);
      await until(() => downloads.count == 1);

      expect(downloads.stored(12)!.trackFile(2).readAsStringSync(), 'track 2');
      final asked = server.requests
          .where((request) => request.url.path == '/api/v1/books/12/tracks/2')
          .last;
      expect(asked.headers['range'], 'bytes=3-');
      expect(
        paths(server).where((path) => path == '/api/v1/books/12/tracks/1'),
        hasLength(1),
      );
    });

    test('after its file arrived whole fetches the file not again', () async {
      var seriesFails = true;
      final server = serverFor(
        {7: detailsJson(7)},
        answer: (request) async =>
            seriesFails && request.url.path == '/api/v1/series/2'
            ? jsonAnswer({'error': 'internal'}, 500)
            : null,
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.download([book(7)]);
      await until(() => downloads.jobOf(7)?.phase == DownloadPhase.failed);
      expect(staged(7).readAsStringSync(), 'file 7');

      seriesFails = false;
      downloads.download([book(7)]);
      await until(() => downloads.count == 1);

      expect(
        paths(server).where((path) => path == '/api/v1/books/7/file'),
        hasLength(1),
      );
      expect(downloads.stored(7)!.file.readAsStringSync(), 'file 7');
    });

    test('starts over once its book has changed on the server', () async {
      final books = {
        7: detailsJson(7, series: null, size: 8),
        8: detailsJson(8, series: null, size: 8),
        12: detailsJson(12, format: 'audio_folder', series: null),
      };
      var broken = true;
      Object tracks = twoTracks;
      final server = serverFor(
        books,
        streamed: (request) => switch (request.url.path) {
          '/api/v1/books/7/file' || '/api/v1/books/8/file' => rangedFile(
            request,
            'abcdefgh',
            breakAfter: broken ? 4 : null,
          ),
          _ => null,
        },
        answer: (request) async => switch (request.url.path) {
          '/api/v1/books/12/tracks' => jsonAnswer(tracks),
          '/api/v1/books/12/tracks/2' when broken => notFound(),
          _ => null,
        },
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      final all = [book(7), book(8), book(12, format: BookFormat.audioFolder)];
      downloads.download(all);
      await until(
        () => all.every(
          (book) => downloads.jobOf(book.id)?.phase == DownloadPhase.failed,
        ),
      );
      expect(staged(12, 'tracks/1').readAsStringSync(), 'track 1');

      broken = false;
      books[7] = {...books[7]!, 'last_modified': 1765100000};
      books[8] = {...books[8]!, 'file_size': 9};
      tracks = {
        ...twoTracks,
        'tracks': [
          {'number': 1, 'file_name': 'CD1/01.flac', 'duration_ms': 2500},
          {'number': 2, 'file_name': 'CD2/01.flac', 'duration_ms': null},
        ],
      };
      downloads.download(all);
      await until(() => downloads.count == 3);

      for (final id in [7, 8]) {
        final file = server.requests
            .where((request) => request.url.path == '/api/v1/books/$id/file')
            .last;
        expect(file.headers['range'], isNull, reason: 'book $id');
        expect(downloads.stored(id)!.file.readAsStringSync(), 'abcdefgh');
      }
      expect(
        paths(server).where((path) => path == '/api/v1/books/12/tracks/1'),
        hasLength(2),
      );
      expect(downloads.stored(12)!.tracks!.tracks.first.durationMs, 2500);
    });

    test('stopped by the user — running, waiting or failed — deletes what it fetched; stopped by '
        'the app, it keeps it', () async {
      final hanging = <StreamController<List<int>>>[];
      addTearDown(() async {
        for (final body in hanging) {
          await body.close();
        }
      });
      http.StreamedResponse hang() {
        final body = StreamController<List<int>>()..add(utf8.encode('ab'));
        hanging.add(body);
        return http.StreamedResponse(
          body.stream,
          200,
          headers: {'etag': '"1"'},
        );
      }

      final server = serverFor(
        {
          for (final id in [7, 8, 9, 10])
            id: detailsJson(id, series: null, size: 8),
        },
        streamed: (request) => switch (request.url.path) {
          '/api/v1/books/7/file' || '/api/v1/books/9/file' => rangedFile(
            request,
            'abcdefgh',
            breakAfter: 4,
          ),
          '/api/v1/books/8/file' || '/api/v1/books/10/file' => hang(),
          _ => null,
        },
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);

      downloads.download([book(7)]);
      await until(() => downloads.jobOf(7)?.phase == DownloadPhase.failed);
      downloads.download([book(8)]);
      await until(() => downloads.jobOf(8)?.percent == 25, 'book 8 running');
      downloads.download([book(7)]);
      expect(downloads.jobOf(7)!.phase, DownloadPhase.waiting);
      expect(staged(7).existsSync(), isTrue);

      downloads.cancel(7);
      await until(() => !stagingOf(7).existsSync(), 'the waiting one deleted');
      downloads.cancel(8);
      await until(() => !stagingOf(8).existsSync(), 'the running one deleted');
      downloads.download([book(9)]);
      await until(() => downloads.jobOf(9)?.phase == DownloadPhase.failed);
      expect(staged(9).readAsStringSync(), 'abcd');
      downloads.cancel(9);
      await until(() => !stagingOf(9).existsSync(), 'the failed one deleted');

      downloads.download([book(10)]);
      await until(() => downloads.jobOf(10)?.percent == 25, 'book 10 running');
      downloads.dispose();
      controllers.remove(downloads);
      await until(
        () =>
            switch (jsonDecode(staged(10, 'file.resume').readAsStringSync())) {
              {'length': 2} => true,
              _ => false,
            },
        'book 10 stopped',
      );
      expect(staged(10).readAsStringSync(), 'ab');
    });

    test(
      'of a book the server no longer has is dropped with what it fetched',
      () async {
        final books = {7: detailsJson(7, series: null, size: 8)};
        final server = serverFor(
          books,
          streamed: (request) => request.url.path == '/api/v1/books/7/file'
              ? rangedFile(request, 'abcdefgh', breakAfter: 4)
              : null,
        );
        final (_, downloads) = await start(server);
        await until(() => downloads.ready);
        downloads.download([book(7)]);
        await until(() => downloads.jobOf(7)?.phase == DownloadPhase.failed);
        expect(staged(7).existsSync(), isTrue);

        books.remove(7);
        downloads.download([book(7)]);
        await until(() => downloads.jobOf(7) == null, 'dropped');

        expect(stagingOf(7).existsSync(), isFalse);
        expect(downloads.count, 0);
      },
    );
  });

  group('the queue', () {
    File queueFile() => File('${accountFolder().path}/queue.json');
    Object? queued() => jsonDecode(queueFile().readAsStringSync());
    Map<String, Object?> entry(int id, {int? series, bool failed = false}) => {
      'id': id,
      'series_id': series,
      'failed': failed,
    };

    /// A file of 8 bytes, `abcdefgh`, whose first answer stops after `ab` and waits; [hanging]
    /// keeps that body open until the test ends.
    http.StreamedResponse Function(http.Request request) halting(
      List<StreamController<List<int>>> hanging,
    ) {
      var first = true;
      return (request) {
        if (!first) {
          return rangedFile(request, 'abcdefgh');
        }
        first = false;
        final body = StreamController<List<int>>()..add(utf8.encode('ab'));
        hanging.add(body);
        return http.StreamedResponse(
          body.stream,
          200,
          headers: {'etag': '"1"'},
        );
      };
    }

    test('follows every change to the downloads on their way', () async {
      final hanging = <StreamController<List<int>>>[];
      addTearDown(() async {
        for (final body in hanging) {
          await body.close();
        }
      });
      final halt = halting(hanging);
      final server = serverFor(
        {
          7: detailsJson(7, size: 8),
          8: detailsJson(8, series: null),
          9: detailsJson(9, series: null),
        },
        streamed: (request) =>
            request.url.path == '/api/v1/books/7/file' ? halt(request) : null,
        answer: (request) async =>
            request.url.path == '/api/v1/books/9/file' ? notFound() : null,
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);

      downloads.download([book(7), book(8), book(9)]);
      await until(() => downloads.jobOf(7)?.percent == 25);
      expect(queued(), [entry(7, series: 2), entry(8), entry(9)]);

      downloads.cancel(8);
      await until(() => (queued()! as List).length == 2, 'the cancel');
      expect(queued(), [entry(7, series: 2), entry(9)]);

      hanging.single.add(utf8.encode('cdefgh'));
      await hanging.single.close();
      await until(
        () => jsonEncode(queued()) == jsonEncode([entry(9, failed: true)]),
        'the end of both',
      );

      downloads.cancel(9);
      await until(() => (queued()! as List).isEmpty, 'the last cancel');
    });

    test('outlasts a restart: the download running goes on from what it fetched, then those '
        'waiting after it, in order', () async {
      final hanging = <StreamController<List<int>>>[];
      addTearDown(() async {
        for (final body in hanging) {
          await body.close();
        }
      });
      final halt = halting(hanging);
      final server = serverFor(
        {
          7: detailsJson(7, series: null, size: 8),
          8: detailsJson(8, series: null),
        },
        streamed: (request) =>
            request.url.path == '/api/v1/books/7/file' ? halt(request) : null,
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.download([book(7), book(8)]);
      await until(() => downloads.jobOf(7)?.percent == 25);
      await until(() => queueFile().existsSync());
      downloads.dispose();
      controllers.remove(downloads);
      await until(
        () => switch (jsonDecode(
          File('${accountFolder().path}/staging/7/file.resume')
              .readAsStringSync(),
        )) {
          {'length': 2} => true,
          _ => false,
        },
        'the stop',
      );
      server.requests.clear();

      final (_, again) = await start(server);
      await until(() => again.count == 2, 'both after the restart');

      expect(again.stored(7)!.file.readAsStringSync(), 'abcdefgh');
      final files = [
        for (final request in server.requests)
          if (request.url.path.endsWith('/file')) request,
      ];
      expect(
        [for (final request in files) request.url.path],
        ['/api/v1/books/7/file', '/api/v1/books/8/file'],
      );
      expect(files.first.headers['range'], 'bytes=2-');
    });

    test('keeps a failed download failed over a restart, with what it fetched, until it is asked '
        'for again', () async {
      var broken = true;
      final server = serverFor(
        {7: detailsJson(7, series: null, size: 8)},
        streamed: (request) => request.url.path == '/api/v1/books/7/file'
            ? rangedFile(request, 'abcdefgh', breakAfter: broken ? 4 : null)
            : null,
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.download([book(7)]);
      await until(() => downloads.jobOf(7)?.phase == DownloadPhase.failed);
      await until(
        () =>
            queueFile().existsSync() &&
            jsonEncode(queued()) == jsonEncode([entry(7, failed: true)]),
        'the failure kept',
      );
      downloads.dispose();
      controllers.remove(downloads);
      server.requests.clear();

      final (_, again) = await start(server);
      await until(() => again.ready);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(again.jobOf(7)?.phase, DownloadPhase.failed);
      expect(again.jobOf(7)!.failure, isNull);
      expect(paths(server), isNot(contains('/api/v1/books/7')));

      broken = false;
      again.download([book(7)]);
      await until(() => again.count == 1);
      final file = server.requests
          .where((request) => request.url.path == '/api/v1/books/7/file')
          .single;
      expect(file.headers['range'], 'bytes=4-');
    });

    for (final (name, written, kept) in [
      ('not JSON', '[{"id": 7', <int>[]),
      ('no list', jsonEncode(entry(7)), <int>[]),
      (
        'broken entries, an entry twice and a book downloaded meanwhile',
        jsonEncode([
          entry(9, failed: true),
          {'id': '10', 'series_id': null, 'failed': true},
          {'id': 11, 'failed': true},
          7,
          entry(9),
          entry(8, failed: true),
          entry(12, series: 2, failed: true),
        ]),
        [9, 12],
      ),
    ]) {
      test('read back from $name keeps only what it can', () async {
        File('${accountFolder().path}/books/8-100/book.json')
          ..createSync(recursive: true)
          ..writeAsStringSync(jsonEncode({...detailsJson(8), 'id': 8}));
        File('${accountFolder().path}/books/8-100/file').writeAsStringSync('8');
        queueFile().writeAsStringSync(written);

        final (_, downloads) = await start(serverFor({}));
        await until(() => downloads.ready);

        expect([for (final job in downloads.jobs) job.bookId], kept);
        expect(
          downloads.jobs.every((job) => job.phase == DownloadPhase.failed),
          isTrue,
        );
        expect(downloads.jobOf(12)?.seriesId, kept.isEmpty ? null : 2);
      });
    }

    test(
      'a file in the way of the staging folder is swept at the start',
      () async {
        File('${accountFolder().path}/staging')
          ..createSync(recursive: true)
          ..writeAsStringSync('in the way');

        final (_, downloads) = await start(serverFor({7: detailsJson(7)}));
        await until(() => downloads.ready);
        downloads.download([book(7)]);

        await until(() => downloads.count == 1);
      },
    );
  });

  test(
    'a stopped download, and one cut off by signing out, leave nothing',
    () async {
      final held = Completer<http.Response>();
      final server = serverFor(
        {7: detailsJson(7, series: null), 8: detailsJson(8, series: null)},
        answer: (request) async =>
            request.url.path.endsWith('/file') ? held.future : null,
      );
      final (session, downloads) = await start(server);
      await until(() => downloads.ready);

      downloads.download([book(7), book(8)]);
      await until(() => paths(server).contains('/api/v1/books/7/file'));
      downloads.cancel(7);
      await until(() => paths(server).contains('/api/v1/books/8/file'));
      expect(downloads.jobOf(7), isNull);
      expect(
        Directory('${accountFolder().path}/staging')
            .listSync()
            .map((e) => e.path),
        everyElement(endsWith('/8')),
        reason: 'only the one running',
      );

      await downloads.signOut();

      expect(session.stage, isA<LoggedOut>());
      expect(downloads.jobOf(8), isNull);
      expect(accountFolder().existsSync(), isFalse);
      expect(accountFile().existsSync(), isFalse);
      held.complete(http.Response('late', 200));
    },
  );

  test(
    'signing out sends the places that wait first, then deletes the downloads',
    () async {
      final server = serverFor({7: detailsJson(7, series: null)});
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.download([book(7)]);
      await until(() => downloads.count == 1);
      final reached = DateTime.fromMillisecondsSinceEpoch(1765100000000);
      downloads.reached(7, (position: 3, total: 10), at: reached);

      await downloads.signOut();

      final sent = server.requests.where((r) => r.method == 'PATCH').single;
      expect(jsonDecode(sent.body), {
        'position': 3,
        'total': 10,
        'read_at': 1765100000,
      });
      expect(paths(server).last, '/api/v1/auth/logout');
      expect(accountFolder().existsSync(), isFalse);
      expect(downloads.count, 0);
    },
  );

  test("a session that ends without Sign out — the server refusing it, or two-factor turned off — "
      "keeps the downloads for the account's next sign-in, without the device's word for the "
      "account", () async {
    var refused = false;
    final server = serverFor(
      {7: detailsJson(7, series: null)},
      answer: (_) async =>
          refused ? jsonAnswer({'error': 'unauthorized'}, 401) : null,
    );
    final (session, downloads) = await start(server);
    await until(() => downloads.ready);
    downloads.download([book(7)]);
    await until(() => downloads.count == 1);
    Future<int> kept(DownloadsController controller) async => (await filesIn(
      controller,
      accountFolder(),
    )).keys.where((path) => path.endsWith('book.json')).length;

    refused = true;
    await expectLater(
      session.authorized((api, token) => BrowseApi(api).libraries(token)),
      throwsA(isA<SessionEndedException>()),
    );
    await until(() => !accountFile().existsSync(), 'account.json gone');
    expect(
      (downloads.ready, downloads.count, await kept(downloads)),
      (false, 0, 1),
    );

    refused = false;
    final (again, signedInAgain) = await start(server);
    await until(() => signedInAgain.ready, 'the next sign-in');
    expect(signedInAgain.stored(7)?.book.title, 'Berserk 7');

    // What turning two-factor off does.
    await again.logOut(noticeKey: 'two_factor.off_done');
    await until(() => !accountFile().existsSync(), 'account.json gone');
    expect((signedInAgain.ready, await kept(signedInAgain)), (false, 1));
  });

  test('a server that needs an update hides the downloads, keeping them and the device\'s word for '
      'the account, until it fits again', () async {
    var tooOld = false;
    final server = serverFor(
      {7: detailsJson(7, series: null)},
      answer: (request) async => request.url.path == '/api/v1/server'
          ? serverInfoAnswer(
              current: tooOld ? apiVersion - 1 : apiVersion,
              oldest: tooOld ? apiVersion - 1 : apiVersion,
            )
          : null,
    );
    final (session, downloads) = await start(server);
    await until(() => downloads.ready);
    downloads.download([book(7)]);
    await until(() => downloads.count == 1);

    tooOld = true;
    await session.checkServer();
    expect(session.stage, isA<UpdateNeeded>());
    await until(() => !downloads.ready, 'the downloads hidden');
    // Long enough for the deletion a session's end starts, were one started.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(downloads.count, 0);
    expect(jsonDecode(accountFile().readAsStringSync()), {'user_id': 3});
    expect(
      (await filesIn(
        downloads,
        accountFolder(),
      )).keys.where((path) => path.endsWith('book.json')),
      hasLength(1),
    );

    tooOld = false;
    await session.checkServer();
    await until(() => downloads.ready, 'the downloads back');
    expect(downloads.stored(7)?.book.title, 'Berserk 7');
  });

  test('a book asked for outside its series takes its series from its details, and stops with '
      "the series' delete", () async {
    final file = Completer<http.Response>();
    final server = serverFor(
      {7: detailsJson(7), 8: detailsJson(8)},
      answer: (request) async =>
          request.url.path == '/api/v1/books/8/file' ? await file.future : null,
    );
    final (_, downloads) = await start(server);
    await until(() => downloads.ready);
    downloads.download([book(7)], seriesId: 2);
    await until(() => downloads.count == 1);

    downloads.download([book(8)]);
    expect(downloads.jobOf(8)!.seriesId, isNull, reason: 'before its details');
    await until(() => paths(server).contains('/api/v1/books/8/file'));
    expect(downloads.jobOf(8)!.seriesId, 2);

    await downloads.deleteSeries(2);
    file.complete(http.Response('file 8', 200));
    final staging = Directory('${accountFolder().path}/staging');
    await until(
      () => staging.listSync().isEmpty,
      'the stopped download cleaned up',
    );

    expect(downloads.jobOf(8), isNull);
    expect(downloads.count, 0);
    expect(downloads.storedSeries(2), isNull);
    expect(
      unstamped((await filesIn(downloads, accountFolder())).keys).where(
        (path) => path.startsWith('books/') || path.startsWith('series/'),
      ),
      isEmpty,
    );
  });

  test(
    "another account never sees the downloads, not even before its account answers; an "
    "offline start shows those of the account the device last heard of",
    () async {
      final first = serverFor({7: detailsJson(7, series: null)});
      final (_, downloads) = await start(first);
      await until(() => downloads.ready);
      downloads.download([book(7)]);
      await until(() => downloads.count == 1);
      downloads.dispose();
      controllers.remove(downloads);

      final offline = serverFor(
        {},
        answer: (_) async => throw http.ClientException('Connection refused'),
      );
      final (_, offlineStart) = await start(offline);
      await until(() => offlineStart.ready, "account.json's account");
      expect(offlineStart.stored(7)?.book.title, 'Berserk 7');

      final answer = Completer<http.Response>();
      final other = serverFor(
        {},
        userId: 4,
        answer: (request) async =>
            request.url.path == '/api/v1/account' ? answer.future : null,
      );
      final (_, otherStart) = await start(other);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        (otherStart.ready, otherStart.count),
        (false, 0),
        reason: 'asking',
      );
      answer.complete(
        jsonAnswer({
          'id': 4,
          'username': 'kim',
          'email': 'kim@example.com',
          'role': 'member',
        }),
      );
      await until(() => otherStart.ready);

      expect(otherStart.count, 0);
      expect(jsonDecode(accountFile().readAsStringSync()), {'user_id': 4});
      expect(
        accountFolder().existsSync(),
        isTrue,
        reason: "the first account's downloads wait for it",
      );
    },
  );

  test('a book no reader opens yet is not queued', () async {
    final server = serverFor({7: detailsJson(7)});
    final (_, downloads) = await start(server);
    await until(() => downloads.ready);

    downloads.download([book(10, format: BookFormat.unsupported), book(7)]);

    expect(downloads.jobOf(10), isNull);
    await until(() => downloads.count == 1);
    expect(downloads.stored(7), isNotNull);
    expect(
      paths(server).where((path) => RegExp(r'/10(/|$)').hasMatch(path)),
      isEmpty,
    );
  });

  test(
    'an offline start without the word for the account shows no downloads',
    () async {
      accountFolder().createSync(recursive: true);
      final offline = serverFor(
        {},
        answer: (_) async => throw http.ClientException('Connection refused'),
      );
      final (_, downloads) = await start(offline);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(downloads.ready, isFalse);
    },
  );

  test(
    'downloads stay off for an app that keeps nothing on the device',
    () async {
      final (_, downloads) = await start(
        serverFor({7: detailsJson(7)}),
        keepsNothing: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      downloads.download([book(7)]);

      expect((downloads.ready, downloads.jobOf(7)), (false, null));
      expect(root.listSync(), isEmpty);
    },
  );

  test('a broken book loses only itself; what a stop or a delete left is swept, but for what '
      'the queue keeps; of two copies of a book the newer kept', () async {
    void write(String path, Object? json) =>
        File('${accountFolder().path}/$path')
          ..createSync(recursive: true)
          ..writeAsStringSync(json is String ? json : jsonEncode(json));
    write('books/7-100/book.json', {
      ...detailsJson(7),
      'id': 7,
      'title': 'old',
    });
    write('books/7-100/file', 'old');
    write('books/7-200/book.json', {...detailsJson(7), 'id': 7});
    write('books/7-200/file', 'new');
    write('books/8-100/book.json', '{"broken');
    write('books/11-100/file', 'deleted, all but its locked file');
    write('books/12-100/book.json', {...detailsJson(13), 'id': 13});
    write('books/notes.txt', 'not a book');
    write('staging/9-100/file', 'cut off');
    write('staging/9/file', 'not queued');
    write('staging/series-2-100/series.json', 'cut off');
    write('staging/11/file', 'queued');
    write('staging/11/file.resume', {'etag': '"1"', 'length': 6});
    write('queue.json', [
      {'id': 11, 'series_id': null, 'failed': true},
    ]);
    write('series/2-100/series.json', {
      'id': 2,
      'name': 'Berserk',
      'book_count': 41,
    });
    write('series/5-100/series.json', {
      'id': 5,
      'name': 'Gone',
      'book_count': 1,
    });
    final (_, downloads) = await start(serverFor({}));
    await until(() => downloads.ready);

    expect([for (final book in downloads.books) book.id], [7]);
    expect(downloads.stored(7)!.file.readAsStringSync(), 'new');
    expect(downloads.storedSeries(2), isNotNull);
    expect(downloads.storedSeries(5), isNull);
    expect(unstamped((await filesIn(downloads, accountFolder())).keys), {
      'books/7-*/book.json',
      'books/7-*/file',
      'series/2-*/series.json',
      'staging/11/file',
      'staging/11/file.resume',
      'queue.json',
    });
    expect(downloads.jobOf(11)?.phase, DownloadPhase.failed);
  });

  test('deleting a book deletes its book.json first, then its folder, and its series with the '
      'last of it', () async {
    final server = serverFor({7: detailsJson(7), 8: detailsJson(8)});
    final (_, downloads) = await start(server);
    await until(() => downloads.ready);
    downloads.download([book(7), book(8)], seriesId: 2);
    await until(() => downloads.count == 2);

    await downloads.delete(7);
    expect(
      downloads.storedSeries(2),
      isNotNull,
      reason: 'one book of it is left',
    );
    await downloads.deleteSeries(2);

    expect((downloads.count, downloads.storedSeries(2)), (0, null));
    expect(
      (await filesIn(
        downloads,
        accountFolder(),
      )).keys.where((path) => path != 'progress.json' && path != 'queue.json'),
      isEmpty,
    );
  });

  group("a downloaded book's place", () {
    Future<(FakeServer, DownloadsController)> withBook({
      Future<http.Response?> Function(http.Request request)? answer,
    }) async {
      final server = serverFor({
        7: detailsJson(
          7,
          series: null,
          progress: {'position': 2, 'total': 10, 'finished': false},
        ),
      }, answer: answer);
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.download([book(7)]);
      await until(() => downloads.count == 1);
      return (server, downloads);
    }

    List<Object?> patches(FakeServer server) => [
      for (final request in server.requests)
        if (request.method == 'PATCH') jsonDecode(request.body),
    ];

    final early = DateTime.fromMillisecondsSinceEpoch(1765100000000);
    final later = DateTime.fromMillisecondsSinceEpoch(1765100060000);
    final latest = DateTime.fromMillisecondsSinceEpoch(1765100120000);

    test("starts as the server's, and follows the reader, a mark carried while it waits", () async {
      final (_, downloads) = await withBook();
      expect(downloads.progressOf(7).place, (position: 2, total: 10));

      expect(downloads.reached(7, (position: 3, total: 10), at: early), (
        finished: null,
        restarted: false,
      ));
      expect(
        downloads.reached(
          7,
          (position: 9, total: 10),
          finished: true,
          at: later,
        ),
        (finished: true, restarted: false),
      );
      expect(downloads.reached(7, (position: 5, total: 10), at: latest), (
        finished: true,
        restarted: false,
      ), reason: 'the end, still waiting, goes with the place after it');
      expect(
        (downloads.progressOf(7).place, downloads.progressOf(7).finished),
        ((position: 5, total: 10), true),
      );
      expect(
        downloads.reached(
          8,
          (position: 1, total: 10),
          finished: false,
          at: latest,
        ),
        (finished: false, restarted: false),
        reason: 'a book not downloaded is left alone',
      );
      expect(downloads.progressOf(8), same(Progress.none));
    });

    test('waits until sent with when it was reached, once; a newer place keeps waiting', () async {
      final (server, downloads) = await withBook();
      downloads.reached(7, (position: 3, total: 10), at: early);
      downloads.settled(7, DateTime(2000));

      await downloads.sendWaiting();
      await downloads.sendWaiting();

      expect(patches(server), [
        {'position': 3, 'total': 10, 'read_at': 1765100000},
      ]);
      downloads.reached(7, (position: 4, total: 10), at: later);
      downloads.reached(7, (position: 6, total: 10), at: latest);
      downloads.settled(7, later);
      await downloads.sendWaiting();
      expect(patches(server).last, {
        'position': 6,
        'total': 10,
        'read_at': 1765100120,
      });
    });

    test('a book started again and finished again while it waits says so, after a restart too', () async {
      final (server, downloads) = await withBook();
      const opening = (position: 1, total: 10);
      const end = (position: 9, total: 10);
      downloads.reached(7, opening, finished: false, at: early);
      expect(downloads.reached(7, end, finished: true, at: later), (
        finished: true,
        restarted: true,
      ));
      expect(downloads.reached(7, opening, at: latest), (
        finished: true,
        restarted: true,
      ), reason: 'the finish still waits');
      await downloads.diskWork;
      downloads.dispose();
      controllers.remove(downloads);

      final (_, again) = await start(server);
      await until(() => again.ready);
      await again.sendWaiting();
      expect(patches(server), [
        {
          'position': 1,
          'total': 10,
          'finished': true,
          'read_at': 1765100120,
          'utc_offset': latest.timeZoneOffset.inMinutes,
          'restarted': true,
        },
      ]);
      expect(again.reached(7, end, finished: true, at: latest), (
        finished: true,
        restarted: false,
      ), reason: 'the server has it');
    });

    test('waits while the server is out of reach, and goes once the server refuses it for good', () async {
      var answer = 'offline';
      final (server, downloads) = await withBook(
        answer: (request) async => request.method != 'PATCH'
            ? null
            : switch (answer) {
                'offline' => throw http.ClientException('Connection refused'),
                _ => notFound(),
              },
      );
      downloads.reached(7, (position: 3, total: 10), at: early);

      await downloads.sendWaiting();
      await downloads.sendWaiting();
      answer = 'refused';
      await downloads.sendWaiting();
      await downloads.sendWaiting();

      expect(patches(server), hasLength(3));
      expect(downloads.progressOf(7).place, (position: 3, total: 10));
    });

    test('outlasts a restart, waiting still', () async {
      final (server, downloads) = await withBook();
      downloads.reached(7, (position: 3, total: 10), at: early);
      await until(
        () => File('${accountFolder().path}/progress.json').existsSync(),
      );
      downloads.dispose();
      controllers.remove(downloads);

      final (_, again) = await start(server);
      await until(() => again.ready);
      expect(again.progressOf(7).place, (position: 3, total: 10));
      await again.sendWaiting();

      expect(patches(server), [
        {'position': 3, 'total': 10, 'read_at': 1765100000},
      ]);
    });

    test("opens with the server's details once what waits is sent, else with the stored ones at "
        "the device's place", () async {
      var offline = false;
      final (server, downloads) = await withBook(
        answer: (request) async =>
            offline ? throw http.ClientException('Connection refused') : null,
      );
      downloads.reached(7, (position: 6, total: 10), at: early);
      offline = true;

      final stored = await downloads.detailsFor(7);
      expect(
        (stored.progress.place, stored.mode),
        ((position: 6, total: 10), ReadingMode.rtl),
      );

      offline = false;
      server.requests.clear();
      final details = await downloads.detailsFor(7);
      expect(
        [
          for (final request in server.requests)
            (request.method, request.url.path),
        ],
        [('PATCH', '/api/v1/books/7/progress'), ('GET', '/api/v1/books/7')],
      );
      expect(details.progress.place, (
        position: 2,
        total: 10,
      ), reason: "the server's, whatever it holds");
      expect(downloads.progressOf(7).place, (
        position: 2,
        total: 10,
      ), reason: 'kept for the next time offline');
    });
  });

  test(
    "changing the server counts and deletes every account's downloads from it",
    () async {
      final server = serverFor({7: detailsJson(7, series: null)});
      final (session, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.download([book(7)]);
      await until(() => downloads.count == 1);
      File('${accountFolder(4).path}/books/8-1/book.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      await session.logOut();

      expect(await downloads.countOn(testOrigin), 2);
      expect(await downloads.countOn(Uri.parse('https://other.example')), 0);
      await downloads.deleteServer(testOrigin);

      expect(await downloads.countOn(testOrigin), 0);
      expect(Directory('${root.path}/downloads').listSync(), isEmpty);
    },
  );
  group('music', () {
    Map<String, Object?> song(int id, {int albumId = 9}) => {
      'id': id,
      'title': 'Song $id',
      'album_id': albumId,
      'disc_number': null,
      'track_number': id,
      'duration_ms': 1000 * id,
      'artists': [
        {'id': 1, 'name': 'Björk'},
      ],
    };
    const album = MusicAlbum(
      id: 9,
      title: 'Homogenic',
      initial: 'H',
      artist: ArtistName(id: 1, name: 'Björk'),
      variousArtists: false,
      year: 1997,
      trackCount: 2,
      durationMs: 3000,
      hasCover: true,
    );
    const playlist = Playlist(
      id: 4,
      name: 'Morning',
      trackCount: 1,
      durationMs: 1,
    );
    const albumKey = (kind: MusicListKind.album, id: 9);
    const playlistKey = (kind: MusicListKind.playlist, id: 4);

    /// Album 9's tracks 1 and 2 and its cover; playlist 4 holding track 2, then 3, then 2 again;
    /// each track's file `song <id>`. [answer] answers first, where it answers.
    FakeServer musicServer({
      Future<http.Response?> Function(http.Request request)? answer,
    }) => serverFor(
      {7: detailsJson(7, series: null)},
      answer: (request) async {
        final early = await answer?.call(request);
        if (early != null) {
          return early;
        }
        final path = request.url.path;
        final track = RegExp(r'^/api/v1/music/tracks/(\d+)/file$')
            .firstMatch(path);
        return switch (path) {
          '/api/v1/music/albums/9/tracks' => jsonAnswer([song(1), song(2)]),
          '/api/v1/music/playlists/4/tracks' => jsonAnswer([
            song(2),
            song(3, albumId: 8),
            song(2),
          ]),
          '/api/v1/music/albums/9/cover' => http.Response('art', 200),
          _ when track != null => http.Response.bytes(
            utf8.encode('song ${track[1]}'),
            200,
          ),
          _ => null,
        };
      },
    );

    List<String> trackFetches(FakeServer server) => [
      for (final path in paths(server))
        if (path.startsWith('/api/v1/music/tracks/')) path,
    ];

    bool kept(String path) =>
        File('${accountFolder().path}/$path').existsSync();

    test('an album and a playlist count as one download each, for the account and for every '
        'account on the server, and go with the server', () async {
      final server = musicServer();
      final (session, downloads) = await start(server);
      await until(() => downloads.ready);

      downloads.downloadAlbum(album);
      downloads.downloadPlaylist(playlist);
      await until(
        () => downloads.musicLists.length == 2,
        'the album and the playlist',
      );
      File('${accountFolder(4).path}/music/playlists/6-1/list.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      Directory('${accountFolder(4).path}/music/albums/7-1')
          .createSync(recursive: true);

      expect(downloads.count, 2, reason: 'no book: the album and the playlist');
      await session.logOut();
      expect(
        await downloads.countOn(testOrigin),
        3,
        reason: "another account's playlist counts, its album without a list doesn't",
      );
      await downloads.deleteServer(testOrigin);
      expect(await downloads.countOn(testOrigin), 0);
    });

    test('an album keeps its tracks, its list and its cover; a playlist keeps each of its tracks '
        'once, sharing those already kept, with its counts from the tracks it got', () async {
      final server = musicServer();
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);

      downloads.downloadAlbum(album);
      await until(() => downloads.storedMusic(albumKey) != null, 'the album');
      downloads.downloadPlaylist(playlist);
      await until(
        () => downloads.storedMusic(playlistKey) != null,
        'the playlist',
      );

      final files = await filesIn(downloads, accountFolder());
      expect(unstamped(files.keys), {
        'music/tracks/1',
        'music/tracks/2',
        'music/tracks/3',
        'music/albums/9-*/list.json',
        'music/albums/9-*/cover',
        'music/playlists/4-*/list.json',
        'queue.json',
      });
      expect(files['music/tracks/3'], 'song 3');
      expect(trackFetches(server), [
        '/api/v1/music/tracks/1/file',
        '/api/v1/music/tracks/2/file',
        '/api/v1/music/tracks/3/file',
      ]);

      final stored = downloads.storedMusic(albumKey)!;
      expect(
        (stored.album?.title, stored.playlist, stored.name),
        ('Homogenic', null, 'Homogenic'),
      );
      expect([for (final track in stored.tracks) track.id], [1, 2]);
      expect(stored.cover?.readAsStringSync(), 'art');
      final list = downloads.storedMusic(playlistKey)!;
      expect([for (final track in list.tracks) track.id], [2, 3, 2]);
      expect(list.cover, isNull, reason: 'a playlist has no cover');
      expect((list.playlist?.trackCount, list.playlist?.durationMs), (3, 7000));
      expect(downloads.storedTrack(3)?.readAsStringSync(), 'song 3');
      expect(downloads.storedTrack(5), isNull);
      expect(downloads.musicLists, hasLength(2));
      expect(downloads.isEmpty, isFalse);
    });

    test('a start reads the albums and playlists back', () async {
      final (_, first) = await start(musicServer());
      await until(() => first.ready);
      first.downloadAlbum(album);
      await until(() => first.storedMusic(albumKey) != null);
      await first.diskWork;
      first.dispose();
      controllers.remove(first);

      final (_, again) = await start(musicServer());
      await until(() => again.ready);

      final stored = again.storedMusic(albumKey);
      expect([for (final track in stored?.tracks ?? []) track.id], [1, 2]);
      expect(stored?.hasCover, isTrue);
      expect(again.storedTrack(2)?.readAsStringSync(), 'song 2');
    });

    test(
      "deleting a list deletes the tracks' files no other list holds",
      () async {
        final (_, downloads) = await start(musicServer());
        await until(() => downloads.ready);
        downloads
          ..downloadAlbum(album)
          ..downloadPlaylist(playlist);
        await until(() => downloads.storedMusic(playlistKey) != null);

        await downloads.deleteMusic(albumKey);
        await until(() => !kept('music/tracks/1'), 'the sweep');
        expect(downloads.storedMusic(albumKey), isNull);
        expect(downloads.storedTrack(1), isNull);
        expect(unstamped((await filesIn(downloads, accountFolder())).keys), {
          'music/tracks/2',
          'music/tracks/3',
          'music/playlists/4-*/list.json',
          'queue.json',
        });

        await downloads.deleteMusic(playlistKey);
        await until(() => !kept('music/tracks/2'), 'the second sweep');
        expect(downloads.isEmpty, isTrue);
        expect((await filesIn(downloads, accountFolder())).keys, [
          'queue.json',
        ]);
      },
    );

    test('books and music wait in one queue, in the order asked, and the queue file names each '
        "download's kind", () async {
      final hold = Completer<void>();
      addTearDown(() {
        if (!hold.isCompleted) {
          hold.complete();
        }
      });
      final server = musicServer(
        answer: (request) async {
          if (request.url.path == '/api/v1/books/7/file') {
            await hold.future;
          }
          return null;
        },
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);

      downloads
        ..download([book(7)])
        ..downloadPlaylist(playlist)
        ..downloadAlbum(album);
      await until(
        () => downloads.musicJobOf(albumKey)?.phase == DownloadPhase.waiting,
      );
      await downloads.diskWork;
      expect(
        jsonDecode(
          File('${accountFolder().path}/queue.json').readAsStringSync(),
        ),
        [
          {'id': 7, 'series_id': null, 'failed': false},
          {
            'kind': 'playlist',
            'id': 4,
            'list': MusicApi.playlistJson(playlist),
            'failed': false,
          },
          {
            'kind': 'album',
            'id': 9,
            'list': MusicApi.albumJson(album),
            'failed': false,
          },
        ],
      );

      hold.complete();
      await until(() => downloads.storedMusic(albumKey) != null);
      expect(
        [
          for (final path in paths(server))
            if (path == '/api/v1/books/7/file' ||
                path.startsWith('/api/v1/music/') && path.endsWith('/tracks'))
              path,
        ],
        [
          '/api/v1/books/7/file',
          '/api/v1/music/playlists/4/tracks',
          '/api/v1/music/albums/9/tracks',
        ],
      );
      expect(downloads.books, hasLength(1));
      expect(
        downloads.count,
        3,
        reason: 'the book, the playlist and the album',
      );
    });

    test(
      'a list still waiting when the app stops downloads at the next start',
      () async {
        final hold = Completer<void>();
        addTearDown(() {
          if (!hold.isCompleted) {
            hold.complete();
          }
        });
        final (_, first) = await start(
          musicServer(
            answer: (request) async {
              if (request.url.path == '/api/v1/music/tracks/2/file') {
                await hold.future;
              }
              return null;
            },
          ),
        );
        await until(() => first.ready);
        first.downloadAlbum(album);
        await until(() => kept('music/tracks/1'), 'the first track');
        await first.diskWork;
        first.dispose();
        controllers.remove(first);
        // A stopped app is gone at once; this one still deletes its staging folder, which the next
        // start would share.
        final staging = Directory(
          '${accountFolder().path}/staging/music-album-9',
        );
        await until(() => !staging.existsSync(), 'the stopped download gone');

        final server = musicServer();
        final (_, again) = await start(server);
        await until(() => again.storedMusic(albumKey) != null, 'the album');
        expect(again.storedMusic(albumKey)!.album?.title, 'Homogenic');
      },
    );

    test("a list the server no longer has leaves the queue; a track that doesn't come fails the "
        'list, and asked again it goes on from the tracks it got', () async {
      var failTrack = true;
      final server = musicServer(
        answer: (request) async => switch (request.url.path) {
          '/api/v1/music/playlists/4/tracks' => notFound(),
          '/api/v1/music/tracks/2/file' when failTrack => jsonAnswer({
            'error': 'internal',
          }, 500),
          _ => null,
        },
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);

      downloads.downloadPlaylist(playlist);
      await until(
        () => paths(server).contains('/api/v1/music/playlists/4/tracks'),
      );
      await until(() => downloads.musicJobOf(playlistKey) == null, 'the drop');
      expect(downloads.storedMusic(playlistKey), isNull);

      downloads.downloadAlbum(album);
      await until(
        () => downloads.musicJobOf(albumKey)?.phase == DownloadPhase.failed,
        'the failure',
      );
      expect(downloads.storedMusic(albumKey), isNull);
      expect(downloads.musicJobOf(albumKey)?.failure, isA<ApiException>());

      failTrack = false;
      downloads.downloadAlbum(album);
      await until(() => downloads.storedMusic(albumKey) != null, 'the retry');
      expect(
        trackFetches(server).where((path) => path.contains('/tracks/1/')),
        hasLength(1),
        reason: 'track 1 kept from the failed try',
      );
    });

    test('cancelling takes the list off the queue and sweeps the tracks it fetched', () async {
      final hold = Completer<void>();
      addTearDown(() {
        if (!hold.isCompleted) {
          hold.complete();
        }
      });
      final (_, downloads) = await start(
        musicServer(
          answer: (request) async {
            if (request.url.path == '/api/v1/music/tracks/2/file') {
              await hold.future;
            }
            return null;
          },
        ),
      );
      await until(() => downloads.ready);
      downloads.downloadAlbum(album);
      await until(() => kept('music/tracks/1'), 'the first track');

      downloads.cancelMusic(albumKey);
      expect(downloads.musicJobOf(albumKey), isNull);
      hold.complete();
      await until(() => !kept('music/tracks/1'), 'the sweep');
      expect(downloads.storedMusic(albumKey), isNull);
    });

    test('a queue plays from the device while the downloads hold every one of its tracks, else '
        'every track from the server', () async {
      final (session, downloads) = await start(musicServer());
      await until(() => downloads.ready);
      downloads.downloadAlbum(album);
      await until(() => downloads.storedMusic(albumKey) != null);
      final engine = FakeAudioEngine();
      final preferences = PreferencesController(
        store: MemoryPreferencesStore(),
      );
      await preferences.load();
      final player = AudiobookPlayer(
        session: session,
        engine: engine,
        focus: FakeAudioFocus(),
        preferences: preferences,
        downloads: downloads,
      );
      addTearDown(player.dispose);
      final tracks = downloads.storedMusic(albumKey)!.tracks;

      await player.playTracks(tracks, from: BookServerMusic(player.session));
      final files = [
        for (final track in tracks) downloads.storedTrack(track.id)!.path,
      ];
      expect(engine.calls, contains('open ${files.join(',')} at 0/0'));
      expect(engine.fetch, isNull);

      await player.addToQueue([
        MusicApi.trackFrom(song(3, albumId: 8)),
      ], from: BookServerMusic(player.session));
      expect(
        engine.calls.lastWhere((call) => call.startsWith('open')),
        startsWith('open /0/1,/1/2,/2/3 at 0/'),
      );
      expect(engine.fetch, isNotNull);
    });

    /// [album] as a match gives it: MusicBrainz's genres, and the year sent with them.
    const matched = MusicAlbum(
      id: 9,
      title: 'Homogenic',
      initial: 'H',
      artist: ArtistName(id: 1, name: 'Björk'),
      variousArtists: false,
      year: 1998,
      trackCount: 2,
      durationMs: 3000,
      hasCover: true,
      genres: 'electronic',
      matched: AlbumMatch.admin,
      score: 100,
    );

    /// The folders `music/albums/` holds.
    List<String> albumFolders() => [
      for (final entry in Directory(
        '${accountFolder().path}/music/albums',
      ).listSync())
        entry.uri.pathSegments.where((part) => part.isNotEmpty).last,
    ];

    test("a refresh keeps a downloaded album's new details and cover in a new folder, the old one "
        'gone; a start reads it back', () async {
      var art = 'art';
      final server = musicServer(
        answer: (request) async =>
            request.url.path == '/api/v1/music/albums/9/cover'
            ? http.Response(art, 200)
            : null,
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.downloadAlbum(album);
      await until(() => downloads.storedMusic(albumKey) != null);
      final before = downloads.storedMusic(albumKey)!;
      final tracksFetched = trackFetches(server).length;
      var notified = 0;
      downloads.addListener(() => notified++);

      art = 'new art';
      await downloads.refreshAlbum(matched);

      final after = downloads.storedMusic(albumKey)!;
      expect(after.folder.path, isNot(before.folder.path));
      expect(after.cover?.readAsStringSync(), 'new art');
      expect(after.cover?.path, isNot(before.cover?.path));
      expect((after.album?.year, after.album?.genres), (1998, 'electronic'));
      expect([for (final track in after.tracks) track.id], [1, 2]);
      expect(albumFolders(), [
        after.folder.uri.pathSegments.where((p) => p.isNotEmpty).last,
      ]);
      expect(
        trackFetches(server),
        hasLength(tracksFetched),
        reason: 'no track fetched again',
      );
      expect(notified, greaterThan(0));
      await downloads.diskWork;
      downloads.dispose();
      controllers.remove(downloads);

      final (_, again) = await start(musicServer());
      await until(() => again.ready);
      final read = again.storedMusic(albumKey)!;
      expect((read.album?.year, read.album?.genres), (1998, 'electronic'));
      expect(read.cover?.readAsStringSync(), 'new art');
    });

    test('a refresh whose cover fails keeps the old cover; an album now without one loses it', () async {
      var coverStatus = 200;
      final server = musicServer(
        answer: (request) async =>
            request.url.path == '/api/v1/music/albums/9/cover'
            ? http.Response(coverStatus == 200 ? 'art' : '', coverStatus)
            : null,
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.downloadAlbum(album);
      await until(() => downloads.storedMusic(albumKey) != null);

      coverStatus = 503;
      await downloads.refreshAlbum(matched);
      final kept = downloads.storedMusic(albumKey)!;
      expect(kept.album?.genres, 'electronic');
      expect(kept.cover?.readAsStringSync(), 'art');

      final covers = [
        for (final request in server.requests)
          if (request.url.path == '/api/v1/music/albums/9/cover') request,
      ].length;
      await downloads.refreshAlbum(
        const MusicAlbum(
          id: 9,
          title: 'Homogenic',
          initial: 'H',
          artist: ArtistName(id: 1, name: 'Björk'),
          variousArtists: false,
          year: 1997,
          trackCount: 2,
          durationMs: 3000,
          hasCover: false,
        ),
      );
      final bare = downloads.storedMusic(albumKey)!;
      expect(bare.cover, isNull);
      expect(bare.album?.genres, isNull);
      expect(
        [
          for (final request in server.requests)
            if (request.url.path == '/api/v1/music/albums/9/cover') request,
        ],
        hasLength(covers),
        reason: 'no cover asked for an album without one',
      );
      expect(albumFolders(), hasLength(1));
      expect(File('${bare.folder.path}/cover').existsSync(), isFalse);
    });

    test(
      'a refresh of an album not downloaded asks and keeps nothing',
      () async {
        final server = musicServer();
        final (_, downloads) = await start(server);
        await until(() => downloads.ready);
        final asked = server.requests.length;

        await downloads.refreshAlbum(matched);

        expect(server.requests, hasLength(asked));
        expect(downloads.storedMusic(albumKey), isNull);
        expect(
          Directory('${accountFolder().path}/music/albums').existsSync(),
          isFalse,
        );
      },
    );

    test('a refresh of an album on its way keeps its new details with the queue and in its '
        'download', () async {
      final hold = Completer<void>();
      addTearDown(() {
        if (!hold.isCompleted) {
          hold.complete();
        }
      });
      final server = musicServer(
        answer: (request) async {
          if (request.url.path == '/api/v1/music/tracks/1/file') {
            await hold.future;
          }
          return null;
        },
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.downloadAlbum(album);
      await until(
        () => downloads.musicJobOf(albumKey)?.phase == DownloadPhase.running,
      );

      await downloads.refreshAlbum(matched);
      await downloads.diskWork;
      expect(
        jsonDecode(
          File('${accountFolder().path}/queue.json').readAsStringSync(),
        ),
        [
          {
            'kind': 'album',
            'id': 9,
            'list': MusicApi.albumJson(matched),
            'failed': false,
          },
        ],
      );

      hold.complete();
      await until(() => downloads.storedMusic(albumKey) != null);
      expect(downloads.storedMusic(albumKey)?.album?.genres, 'electronic');
    });

    test('a refresh of an album deleted meanwhile keeps nothing', () async {
      final hold = Completer<void>();
      var holding = false;
      addTearDown(() {
        if (!hold.isCompleted) {
          hold.complete();
        }
      });
      final server = musicServer(
        answer: (request) async {
          if (holding && request.url.path == '/api/v1/music/albums/9/cover') {
            await hold.future;
          }
          return null;
        },
      );
      final (_, downloads) = await start(server);
      await until(() => downloads.ready);
      downloads.downloadAlbum(album);
      await until(() => downloads.storedMusic(albumKey) != null);

      holding = true;
      final refreshed = downloads.refreshAlbum(matched);
      await until(
        () =>
            server.requests
                .where(
                  (request) =>
                      request.url.path == '/api/v1/music/albums/9/cover',
                )
                .length ==
            2,
        'the refresh asking for the cover',
      );
      await downloads.deleteMusic(albumKey);
      hold.complete();
      await refreshed;
      await downloads.diskWork;

      expect(downloads.storedMusic(albumKey), isNull);
      expect(albumFolders(), isEmpty);
      expect(
        Directory('${accountFolder().path}/staging')
            .listSync()
            .map((e) => e.path),
        isNot(contains(contains('refresh-album'))),
      );
    });

    test(
      'of two refreshes, the one asked last is kept, whichever ends first',
      () async {
        final hold = Completer<void>();
        var covers = 0;
        addTearDown(() {
          if (!hold.isCompleted) {
            hold.complete();
          }
        });
        final server = musicServer(
          answer: (request) async {
            if (request.url.path == '/api/v1/music/albums/9/cover' &&
                ++covers == 2) {
              await hold.future;
            }
            return null;
          },
        );
        final (_, downloads) = await start(server);
        await until(() => downloads.ready);
        downloads.downloadAlbum(album);
        await until(() => downloads.storedMusic(albumKey) != null);

        final first = downloads.refreshAlbum(matched);
        await until(
          () => covers == 2,
          'the first refresh asking for the cover',
        );
        await downloads.refreshAlbum(album);
        hold.complete();
        await first;
        await downloads.diskWork;

        expect(downloads.storedMusic(albumKey)?.album?.genres, isNull);
        expect(albumFolders(), hasLength(1));
      },
    );
  });
}

http.StreamedResponse _streamed(String body, [int status = 200]) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );
