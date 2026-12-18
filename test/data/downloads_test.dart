import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../support/fake_server.dart';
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
  /// [twoTracks], by its format, each `track <n>`. [answer] answers first, where it answers.
  FakeServer serverFor(
    Map<int, Map<String, Object?>> books, {
    int userId = 3,
    Future<http.Response?> Function(http.Request request)? answer,
  }) => FakeServer((request) async {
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
  });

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

  /// Every file under [folder], by its path below it.
  Map<String, String> filesIn(Directory folder) => {
    if (folder.existsSync())
      for (final entity in folder.listSync(recursive: true))
        if (entity is File)
          entity.path.substring(folder.path.length + 1): entity
              .readAsStringSync(),
  };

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

    expect(unstamped(filesIn(accountFolder()).keys), {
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

      expect(unstamped(filesIn(accountFolder()).keys), {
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

  test("a track that isn't there, or a track list that isn't one, leaves nothing of an audio "
      'book; a stored one without its track list is no book', () async {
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
      filesIn(accountFolder()).keys.where(
        (path) => path.startsWith('books/') || path.startsWith('staging/'),
      ),
      isEmpty,
    );

    failing = '';
    downloads.download([book(12, format: BookFormat.audioFolder)]);
    await until(() => downloads.count == 1, 'asked again');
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
      filesIn(accountFolder()).keys.where((path) => path.startsWith('books/')),
      isEmpty,
      reason: 'nothing of the failed books',
    );

    failing = '';
    File('${accountFolder().path}/staging').deleteSync();
    downloads.download([book(9, format: BookFormat.cbz)]);
    await until(() => downloads.count == 1, 'a failed download asked again');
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
        everyElement(contains('/8-')),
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
    int kept() =>
        filesIn(accountFolder()).keys
            .where((path) => path.endsWith('book.json'))
            .length;

    refused = true;
    await expectLater(
      session.authorized((api, token) => BrowseApi(api).libraries(token)),
      throwsA(isA<SessionEndedException>()),
    );
    await until(() => !accountFile().existsSync(), 'account.json gone');
    expect((downloads.ready, downloads.count, kept()), (false, 0, 1));

    refused = false;
    final (again, signedInAgain) = await start(server);
    await until(() => signedInAgain.ready, 'the next sign-in');
    expect(signedInAgain.stored(7)?.book.title, 'Berserk 7');

    // What turning two-factor off does.
    await again.logOut(noticeKey: 'two_factor.off_done');
    await until(() => !accountFile().existsSync(), 'account.json gone');
    expect((signedInAgain.ready, kept()), (false, 1));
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
      filesIn(accountFolder()).keys.where((path) => path.endsWith('book.json')),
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
      unstamped(filesIn(accountFolder()).keys).where(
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

  test('a broken book loses only itself; what a stop or a delete left is swept, and of two '
      'copies of a book the newer kept', () async {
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
    expect(unstamped(filesIn(accountFolder()).keys), {
      'books/7-*/book.json',
      'books/7-*/file',
      'series/2-*/series.json',
    });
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
      filesIn(accountFolder()).keys
          .where((path) => !path.endsWith('progress.json')),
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

      expect(downloads.reached(7, (position: 3, total: 10), at: early), isNull);
      expect(
        downloads.reached(
          7,
          (position: 9, total: 10),
          finished: true,
          at: later,
        ),
        isTrue,
      );
      expect(
        downloads.reached(7, (position: 5, total: 10), at: latest),
        isTrue,
        reason: 'the end, still waiting, goes with the place after it',
      );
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
        isFalse,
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
}

http.StreamedResponse _streamed(String body, [int status = 200]) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );
