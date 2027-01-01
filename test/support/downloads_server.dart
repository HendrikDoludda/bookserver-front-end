import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/address_routes.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fake_media_servers.dart';
import 'fake_server.dart';
import 'memory_media_server_store.dart';
import 'memory_session_store.dart';
import 'screens.dart';

/// A book on [downloadsServer]: of [series] — none without — as its volume [volume], in [format],
/// [size] bytes long as the server reports it.
class ServedBook {
  const ServedBook(
    this.id,
    this.title, {
    this.series,
    this.volume,
    this.format = 'pdf',
    this.size = 1024,
  });

  final int id;
  final String title;
  final int? series;
  final int? volume;
  final String format;
  final int? size;

  /// As the app reads it from a list.
  Book get book => bookFrom(listed);

  /// As a list of books sends it.
  Map<String, Object?> get listed => {'id': id, ..._fields};

  /// As its own answer sends it: without its id.
  Map<String, Object?> get details => {
    ..._fields,
    'file_name': '$title.$format',
    'description': null,
    'hand_edited': <String>[],
    'reading_mode': 'rtl',
  };

  Map<String, Object?> get _fields => {
    'title': title,
    'display_title': null,
    'author': 'Unknown Author',
    'format': format,
    'tags': <String>[],
    'has_description': false,
    'language': null,
    'page_count': null,
    'word_count': null,
    'series': series,
    'volume_number': volume,
    'chapter_number': null,
    'page_number': null,
    'last_modified': null,
    'file_size': size,
    'progress': {'position': null, 'total': null, 'finished': false},
  };
}

/// Berserk's volumes 1 and 2, books 7 and 8, PDFs a KiB long.
const berserkBooks = [
  ServedBook(7, 'Berserk 1', series: 2, volume: 1),
  ServedBook(8, 'Berserk 2', series: 2, volume: 2),
];

/// Album 9, Homogenic, as [downloadsServer] serves it: tracks 1 and 2.
const servedAlbum = MusicAlbum(
  id: 9,
  title: 'Homogenic',
  initial: 'H',
  artist: ArtistName(id: 1, name: 'Björk'),
  variousArtists: false,
  year: 1997,
  trackCount: 2,
  durationMs: 2000,
  hasCover: true,
);

/// Playlist 4, Morning, as [downloadsServer] serves it: track 2.
const servedPlaylist = Playlist(
  id: 4,
  name: 'Morning',
  trackCount: 1,
  durationMs: 1000,
);

/// A server for the member 3, with the library "Manga" (1) holding [series] — each name by its
/// id — and their [books]: each file `file <id>`, each page of a CBZ or an image folder — two of
/// them — `page <n>`, each track of an audio book — one in a single file, two in a folder —
/// `track <n>`, and every cover `cover`. Music's [servedAlbum] and [servedPlaylist] answer their
/// tracks, each file `song <id>`, the album's cover `art`. Nothing is started or planned, no series has
/// checkpoints, and every progress save is taken. [filed] gives a series the letter and the folded name the server files it by: its
/// own answer sends both, the library's list the letter. [answer] answers first, where it answers.
FakeServer downloadsServer({
  Map<int, String> series = const {2: 'Berserk'},
  Map<int, ({String initial, String folded})> filed = const {},
  List<ServedBook> books = berserkBooks,
  Future<http.Response?> Function(http.Request request)? answer,
}) => bookServer((request) async {
  final early = await answer?.call(request);
  if (early != null) {
    return early;
  }
  List<ServedBook> booksOf(int seriesId) => [
    for (final book in books)
      if (book.series == seriesId) book,
  ];
  Map<String, Object?> seriesJson(int id, {bool own = false}) => {
    'id': id,
    'name': series[id],
    'book_count': booksOf(id).length,
    'initial': ?filed[id]?.initial,
    if (own) 'folded_name': ?filed[id]?.folded,
  };
  final path = request.url.path;
  if (path.startsWith('/api/v1/covers/')) {
    return http.Response('cover', 200);
  }
  Map<String, Object?> song(int id) => {
    'id': id,
    'title': 'Song $id',
    'album_id': servedAlbum.id,
    'disc_number': null,
    'track_number': id,
    'duration_ms': 1000,
    'artists': const [
      {'id': 1, 'name': 'Björk'},
    ],
  };
  if (RegExp(r'^/api/v1/music/tracks/(\d+)/file$').firstMatch(path)
      case final track?) {
    return http.Response('song ${track[1]}', 200);
  }
  switch (path) {
    case '/api/v1/music/albums/9/tracks':
      return jsonAnswer([song(1), song(2)]);
    case '/api/v1/music/albums/9/cover':
      return http.Response('art', 200);
    case '/api/v1/music/playlists/4/tracks':
      return jsonAnswer([song(2)]);
  }
  switch (path) {
    case '/api/v1/account':
      return jsonAnswer({
        'id': 3,
        'username': 'jo',
        'email': 'jo@example.com',
        'role': 'member',
      });
    case '/api/v1/auth/logout':
      return http.Response('', 204);
    case '/api/v1/libraries':
      return jsonAnswer([
        {'id': 1, 'name': 'Manga', 'series_count': series.length},
      ]);
    case '/api/v1/libraries/1/series':
      return jsonAnswer([for (final id in series.keys) seriesJson(id)]);
    case '/api/v1/books/started' || '/api/v1/series/planned':
      return jsonAnswer([]);
  }
  if (RegExp(r'^/api/v1/series/(\d+)(/books|/checkpoints)?$').firstMatch(path)
      case final match? when series.containsKey(int.parse(match[1]!))) {
    final id = int.parse(match[1]!);
    return switch (match[2]) {
      null => jsonAnswer(seriesJson(id, own: true)),
      '/books' => jsonAnswer([for (final book in booksOf(id)) book.listed]),
      _ => jsonAnswer([]),
    };
  }
  final match = RegExp(
    r'^/api/v1/books/(\d+)(/file|/pages|/pages/(\d+)|/tracks|/tracks/(\d+)|/progress)?$',
  ).firstMatch(path);
  final book = match == null
      ? null
      : books.where((book) => book.id == int.parse(match[1]!)).firstOrNull;
  if (match == null || book == null) {
    return notFound();
  }
  return switch (match[2]) {
    null => jsonAnswer(book.details),
    '/file' => http.Response('file ${book.id}', 200),
    '/pages' => jsonAnswer([
      {'number': 1, 'width': 10, 'height': 15},
      {'number': 2, 'width': 10, 'height': 15},
    ]),
    '/tracks' => jsonAnswer({
      'tracks': [
        for (
          var number = 1;
          number <= (book.format == 'audio' ? 1 : 2);
          number++
        )
          {'number': number, 'file_name': '0$number.flac', 'duration_ms': 1000},
      ],
      'chapters': [],
    }),
    '/progress' => switch (jsonDecode(request.body)) {
      final Map<String, Object?> sent => jsonAnswer({
        'position': sent['position'],
        'total': sent['total'],
        'finished': sent['finished'] ?? false,
      }),
      _ => notFound(),
    },
    _ when match[4] != null => http.Response('track ${match[4]}', 200),
    _ => http.Response('page ${match[3]}', 200),
  };
});

/// A folder of its own for the test's downloads, deleted once it ends.
Directory downloadsFolder() {
  final folder = Directory.systemTemp.createTempSync('bookserver-downloads-');
  addTearDown(() {
    if (folder.existsSync()) {
      folder.deleteSync(recursive: true);
    }
  });
  return folder;
}

/// Every file under [root], also while the app deletes some of them.
List<File> filesUnder(Directory root) {
  while (root.existsSync()) {
    try {
      return root.listSync(recursive: true).whereType<File>().toList();
    } on PathNotFoundException {
      // A folder went between being found and being listed: what is left is listed anew.
    }
  }
  return [];
}

/// The `book.json` of every book downloaded under [root], by every account.
List<File> downloadedBooks(Directory root) => [
  for (final file in filesUnder(root))
    if (file.path.endsWith('/book.json')) file,
];

/// Starts the app signed in to [server] as its member — on [store]'s record if given — its
/// downloads kept in [root], and waits until they are known. Its media servers are as
/// [pumpApp] keeps them.
Future<DownloadsController> pumpAppWithDownloads(
  WidgetTester tester, {
  required Catalog catalog,
  required FakeServer server,
  required Directory root,
  MemorySessionStore? store,
  AddressRoutes? routes,
  MemoryMediaServerStore? mediaStore,
  FakeMediaServers? mediaAdapters,
}) async {
  await pumpApp(
    tester,
    catalog: catalog,
    store: store ?? signedInStore(),
    server: server,
    routes: routes,
    followAccount: true,
    downloadsRoot: root,
    mediaStore: mediaStore,
    mediaAdapters: mediaAdapters,
  );
  await tester.pumpAndSettle();
  final downloads = downloadsOf(tester);
  await runFilesUntil(tester, () => downloads.ready);
  expect(downloads.ready, isTrue, reason: "the account's downloads are known");
  return downloads;
}

/// The `list.json` of every album and playlist downloaded under [root], by every account.
List<File> downloadedMusicLists(Directory root) => [
  for (final file in filesUnder(root))
    if (file.path.endsWith('/list.json')) file,
];

/// The tracks of every album and playlist downloaded under [root], by every account.
List<File> downloadedTracks(Directory root) => [
  for (final file in filesUnder(root))
    if (file.path.contains('/music/tracks/')) file,
];

/// Downloads [servedAlbum] or [servedPlaylist] — the album unless [playlist] — as a menu would, and
/// waits until it is on the device.
Future<void> downloadMusicNow(
  WidgetTester tester,
  DownloadsController downloads, {
  bool playlist = false,
}) async {
  final MusicListKey key;
  if (playlist) {
    key = (kind: MusicListKind.playlist, id: servedPlaylist.id);
    downloads.downloadPlaylist(servedPlaylist);
  } else {
    key = (kind: MusicListKind.album, id: servedAlbum.id);
    downloads.downloadAlbum(servedAlbum);
  }
  await runFilesUntil(tester, () => downloads.storedMusic(key) != null);
  expect(downloads.storedMusic(key), isNotNull, reason: 'downloaded');
}

/// Downloads [books] as a menu would, and waits until they are on the device.
Future<void> downloadNow(
  WidgetTester tester,
  DownloadsController downloads,
  List<ServedBook> books,
) async {
  final count = downloads.count + books.length;
  downloads.download([for (final book in books) book.book]);
  await runFilesUntil(tester, () => downloads.count == count);
  expect(downloads.count, count, reason: 'every book downloaded');
}
