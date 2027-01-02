import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/file_picking.dart';
import 'package:bookserver/ui/manage/upload_screen.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/manage_server.dart' show directoryJson;
import '../../support/memory_preferences_store.dart';
import '../../support/screens.dart';
import '../../support/upload_server.dart';

/// The system's picker: each pick answers the next of the picks it was given, none once they ran
/// out.
class _FakePicking extends FilePicking {
  _FakePicking(List<List<PickedFile>> picks) : _picks = [...picks];

  final List<List<PickedFile>> _picks;

  /// When set, a pick fails with it.
  Exception? failure;

  /// When set, a pick says the system copies the files, and waits for it.
  Completer<void>? copying;

  /// How often the copies were deleted.
  var forgotten = 0;

  @override
  Future<List<PickedFile>> pick({void Function()? preparing}) async {
    if (failure case final failure?) {
      throw failure;
    }
    if (copying case final copying?) {
      preparing?.call();
      await copying.future;
    }
    return _picks.isEmpty ? const [] : _picks.removeAt(0);
  }

  @override
  Future<void> forget() async => forgotten++;

  /// When set, a drop's files are read once it completes.
  Completer<void>? reading;

  /// Takes a dropped folder as one only when it comes as [DropItemDirectory], as on macOS: the
  /// real check asks the disk.
  @override
  Future<Dropped> dropped(List<DropItem> items) async {
    if (reading case final reading?) {
      await reading.future;
    }
    return (
      files: [
        for (final item in items)
          if (item is! DropItemDirectory)
            PickedFile(
              name: item.name,
              size: await item.length(),
              open: item.openRead,
            ),
      ],
      folders: [
        for (final item in items)
          if (item is DropItemDirectory) item.name,
      ],
    );
  }
}

/// A screen that opens [screen] over itself, as Manage does.
class _Host extends StatelessWidget {
  const _Host(this.screen);

  final Widget screen;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () =>
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => screen)),
        child: const Text('Open the upload'),
      ),
    ),
  );
}

/// A picked file whose bytes are [bytes], else its name's.
PickedFile picked(String name, {List<int>? bytes}) {
  final content = bytes ?? utf8.encode(name);
  return PickedFile(
    name: name,
    size: content.length,
    open: () => Stream.value(content),
  );
}

/// A file dropped onto the screen whose bytes are [bytes], else its name's.
DropItem droppedFile(String name, {List<int>? bytes}) => DropItemFile.fromData(
  Uint8List.fromList(bytes ?? utf8.encode(name)),
  path: '/dropped/$name',
);

DropItem droppedFolder(String name) =>
    DropItemDirectory('/dropped/$name', const []);

final _nowhere = DropEventDetails(
  localPosition: Offset.zero,
  globalPosition: Offset.zero,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// An admin's server with the added folder 2, `/books/manga`, holding the folders [folders].
  UploadServer mangaServer({
    Map<String, List<String>> folders = const {},
    Map<String, Map<String, Object?>> previews = const {},
    int room = 1000000000,
  }) => UploadServer(
    directories: [directoryJson(2, '/books/manga')],
    folders: folders,
    previews: previews,
    room: room,
  );

  /// Opens the upload screen over another, as Manage does, with a picker answering [picks].
  Future<_FakePicking> openUpload(
    WidgetTester tester,
    UploadServer server, {
    List<List<PickedFile>> picks = const [],
    PreferencesController? preferences,
  }) async {
    // Tall enough that every line of a test's list is built.
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final picking = _FakePicking(picks);
    final session = await signedInSession(server.fake);
    await pumpScreen(
      tester,
      catalog: english,
      preferences: preferences,
      screen: _Host(UploadScreen(session: session, picking: picking)),
    );
    await tester.tap(find.text('Open the upload'));
    await tester.pumpAndSettle();
    return picking;
  }

  Finder addButton() => find.text(english.text('manage.add_files'));

  Future<void> addFiles(WidgetTester tester) async {
    await tester.tap(addButton());
    await tester.pumpAndSettle();
  }

  Finder folderField() =>
      find.widgetWithText(TextField, english.text('manage.upload_folder'));

  /// Types [folder] and waits until the pause after typing has passed and its preview answered.
  Future<void> typeFolder(WidgetTester tester, String folder) async {
    await tester.enterText(folderField(), folder);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Finder uploadButton(int count) => find.widgetWithText(
    FilledButton,
    english.plural('manage.upload_send', count),
  );

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<ButtonStyleButton>(button).enabled;

  Finder line(String name) => find.widgetWithText(ListTile, name);

  Finder lineSays(String name, String text) =>
      find.descendant(of: line(name), matching: find.text(text));

  Future<void> upload(WidgetTester tester, int count) async {
    await tester.tap(uploadButton(count));
    await tester.pumpAndSettle();
  }

  String volume(int number) =>
      english.text('browse.volume', {'number': '$number'});

  String arrived(String path) =>
      english.text('manage.upload_arrived', {'path': path});

  testWidgets(
    'each file says what the scan will make of it, or why it would be refused',
    (tester) async {
      final server = mangaServer(
        previews: {
          'Berserk v03.cbz': bookPreviewJson(
            'Berserk',
            series: (7, 'Berserk'),
            volume: 3,
          ),
          'Berserk c010.5.cbz': bookPreviewJson(
            'Berserk',
            series: (7, 'Berserk'),
            chapter: 10.5,
          ),
          'Berserk Extras.pdf': bookPreviewJson(
            'Berserk Extras',
            series: (7, 'Berserk'),
          ),
          'Vagabond.cbz': bookPreviewJson('Vagabond'),
          'Vagabond v02.cbz': bookPreviewJson('Vagabond', volume: 2),
          'notes.txt': refusedPreviewJson('unsupported_file_type'),
          'odd.cbz': refusedPreviewJson('a_problem_this_app_does_not_know'),
        },
      );
      const names = [
        'Berserk v03.cbz',
        'Berserk c010.5.cbz',
        'Berserk Extras.pdf',
        'Vagabond.cbz',
        'Vagabond v02.cbz',
        'notes.txt',
        'odd.cbz',
      ];
      await openUpload(
        tester,
        server,
        picks: [
          [for (final name in names) picked(name)],
        ],
      );
      expect(find.text(english.text('manage.upload_files_empty')), findsOne);

      await addFiles(tester);

      expect(server.previewed.last.directory, 2);
      expect(server.previewed.last.folder, '');
      expect(server.previewed.last.names, names);
      expect(
        lineSays(
          'Berserk v03.cbz',
          english.text('manage.upload_joins_as', {
            'series': 'Berserk',
            'name': volume(3),
          }),
        ),
        findsOne,
      );
      expect(
        lineSays(
          'Berserk c010.5.cbz',
          english.text('manage.upload_joins_as', {
            'series': 'Berserk',
            'name': english.text('browse.chapter', {'number': '10.5'}),
          }),
        ),
        findsOne,
      );
      expect(
        lineSays(
          'Berserk Extras.pdf',
          english.text('manage.upload_joins', {'series': 'Berserk'}),
        ),
        findsOne,
      );
      expect(
        lineSays(
          'Vagabond.cbz',
          english.text('manage.upload_new_series', {'title': 'Vagabond'}),
        ),
        findsOne,
      );
      expect(
        lineSays(
          'Vagabond v02.cbz',
          english.text('manage.upload_new_series_as', {
            'title': 'Vagabond',
            'name': volume(2),
          }),
        ),
        findsOne,
      );
      expect(
        lineSays('notes.txt', english.text('errors.unsupported_file_type')),
        findsOne,
      );
      expect(
        lineSays('odd.cbz', english.text('connection.unexpected_answer')),
        findsOne,
      );
      expect(
        find.byTooltip(english.text('manage.file_book')),
        findsNWidgets(5),
      );
      expect(find.text(english.text('manage.upload_into_itself')), findsOne);
      expect(
        find.text(
          english.text('manage.upload_room', {
            'size': english.text('browse.size_gb', {'size': '1'}),
          }),
        ),
        findsOne,
      );
      // Only the files the server would take go up.
      expect(enabled(tester, uploadButton(5)), isTrue);
    },
  );

  testWidgets("an audio book's tracks and its cover image say what they are", (
    tester,
  ) async {
    final server = mangaServer(
      folders: {
        '2:': ['Dune'],
        '2:Dune': [],
      },
      previews: {
        '01 Opening.flac': bookPreviewJson(
          'Dune',
          series: (9, 'Dune'),
          kind: 'track',
        ),
        'cover.jpg': bookPreviewJson(
          'Dune',
          series: (9, 'Dune'),
          kind: 'cover',
        ),
      },
    );
    await openUpload(
      tester,
      server,
      picks: [
        [picked('01 Opening.flac'), picked('cover.jpg')],
      ],
    );
    await typeFolder(tester, 'Dune/Dune 1');

    await addFiles(tester);

    expect(find.byTooltip(english.text('manage.file_track')), findsOne);
    expect(find.byTooltip(english.text('manage.file_cover')), findsOne);
    expect(find.byTooltip(english.text('manage.file_page')), findsNothing);
    expect(
      find.text(english.text('manage.upload_joins', {'series': 'Dune'})),
      findsNWidgets(2),
    );
  });

  testWidgets(
    'in a folder the server does not scan, media files are stored as they are',
    (tester) async {
      final server = UploadServer(
        directories: [directoryJson(5, '/media/movies', scanned: false)],
        previews: {
          'Berserk (1997).mkv': bookPreviewJson(
            'Berserk (1997).mkv',
            kind: 'media',
          ),
          'Berserk (1997).en.srt': bookPreviewJson(
            'Berserk (1997).en.srt',
            kind: 'media',
          ),
          'notes.txt': refusedPreviewJson('not_a_media_file'),
        },
      );
      const names = [
        'Berserk (1997).mkv',
        'Berserk (1997).en.srt',
        'notes.txt',
      ];
      await openUpload(
        tester,
        server,
        picks: [
          [for (final name in names) picked(name)],
        ],
      );
      expect(
        find.text(english.text('manage.upload_files_empty_media')),
        findsOne,
      );

      await addFiles(tester);

      for (final name in names.take(2)) {
        expect(lineSays(name, english.text('manage.upload_media')), findsOne);
      }
      expect(
        find.byTooltip(english.text('manage.file_media')),
        findsNWidgets(2),
      );
      expect(
        lineSays('notes.txt', english.text('errors.not_a_media_file')),
        findsOne,
      );

      await upload(tester, 2);

      expect(server.stored.keys, [
        '5:Berserk (1997).mkv',
        '5:Berserk (1997).en.srt',
      ]);
      expect(find.text(english.text('manage.upload_media_note')), findsOne);
      expect(find.text(english.text('manage.upload_scan_note')), findsNothing);
    },
  );

  testWidgets(
    'in a folder of movies, each file says its movie, or what it belongs to',
    (tester) async {
      final previews = {
        'Heat (1995).mkv': moviePreviewJson('Heat', year: 1995),
        'Ronin.mkv': moviePreviewJson('Ronin'),
        'Alien (1979) - Extended.mkv': moviePreviewJson(
          'Alien',
          year: 1979,
          version: 'Extended',
          isNew: false,
        ),
        'Heat (1995).de.srt': subtitlePreviewJson(
          video: 'Heat (1995).mkv',
          language: 'de',
        ),
        'Ronin.srt': subtitlePreviewJson(video: 'Ronin.mkv'),
        'Casino.srt': subtitlePreviewJson(),
        'Heat (1995)-poster.jpg': picturePreviewJson(title: 'Heat'),
        'Casino.jpg': picturePreviewJson(),
        'Heat-trailer.mkv': trailerPreviewJson(title: 'Heat'),
        'trailer.mkv': trailerPreviewJson(),
        'sample.mkv': refusedPreviewJson('left_out_of_scan'),
      };
      final server = UploadServer(
        directories: [directoryJson(4, '/media/movies', libraryType: 'movies')],
        previews: previews,
      );
      await openUpload(
        tester,
        server,
        picks: [
          [for (final name in previews.keys) picked(name)],
        ],
      );
      expect(
        find.text(english.text('manage.upload_files_empty_movies')),
        findsOne,
      );
      expect(
        find.text(english.text('manage.upload_folder_help_movies')),
        findsOne,
      );

      await addFiles(tester);

      final says = {
        'Heat (1995).mkv': 'New movie: Heat (1995)',
        'Ronin.mkv': 'New movie: Ronin',
        'Alien (1979) - Extended.mkv':
            'Alien (1979) · Extended · Another version',
        'Heat (1995).de.srt': 'Subtitle for Heat (1995).mkv · Deutsch',
        'Ronin.srt': 'Subtitle for Ronin.mkv',
        'Casino.srt': english.text('manage.upload_subtitle_alone'),
        'Heat (1995)-poster.jpg': 'Picture for Heat',
        'Casino.jpg': english.text('manage.upload_picture_alone'),
        'Heat-trailer.mkv': 'Trailer for Heat',
        'trailer.mkv': english.text('manage.upload_trailer_alone'),
        'sample.mkv': english.text('errors.left_out_of_scan'),
      };
      for (final MapEntry(key: name, value: text) in says.entries) {
        expect(lineSays(name, text), findsOne, reason: name);
      }
      expect(
        find.byTooltip(english.text('manage.file_video')),
        findsNWidgets(3),
      );
      expect(
        find.byTooltip(english.text('manage.file_subtitle')),
        findsNWidgets(3),
      );
      expect(
        find.byTooltip(english.text('manage.file_picture')),
        findsNWidgets(2),
      );
      expect(
        find.byTooltip(english.text('manage.file_trailer')),
        findsNWidgets(2),
      );

      // Those that belong to nothing yet go up too.
      await upload(tester, 10);

      expect(server.stored, hasLength(10));
      expect(
        find.text(english.text('manage.upload_scan_note_videos')),
        findsOne,
      );
      expect(find.text(english.text('manage.upload_scan_note')), findsNothing);
    },
  );

  testWidgets('in a folder of shows, each file says its show and episode', (
    tester,
  ) async {
    final previews = {
      'Breaking Bad (2008) S01E02.mkv': episodePreviewJson(
        'Breaking Bad',
        year: 2008,
        season: 1,
        episodes: [2],
        title: "Cat's in the Bag",
        isNewShow: true,
      ),
      'Lost S02E03-E04.mkv': episodePreviewJson(
        'Lost',
        season: 2,
        episodes: [3, 4],
      ),
      'Lost S02E05 - 720p.mkv': episodePreviewJson(
        'Lost',
        season: 2,
        episodes: [5],
        version: '720p',
        isNew: false,
      ),
      'The Daily Show 2012-10-02.mkv': episodePreviewJson(
        'The Daily Show',
        season: 2012,
        airedOn: '2012-10-02',
      ),
      'poster.jpg': picturePreviewJson(title: 'Lost'),
      'season02.jpg': picturePreviewJson(title: 'Lost', season: 2),
      'season-specials.jpg': picturePreviewJson(title: 'Lost', season: 0),
      'Lost S02E03.jpg': picturePreviewJson(
        title: 'Lost',
        season: 2,
        episodes: [3],
      ),
    };
    final server = UploadServer(
      directories: [directoryJson(4, '/media/shows', libraryType: 'shows')],
      previews: previews,
    );
    await openUpload(
      tester,
      server,
      picks: [
        [for (final name in previews.keys) picked(name)],
      ],
    );
    expect(
      find.text(english.text('manage.upload_files_empty_shows')),
      findsOne,
    );
    expect(
      find.text(english.text('manage.upload_folder_help_shows')),
      findsOne,
    );

    await addFiles(tester);

    final says = {
      'Breaking Bad (2008) S01E02.mkv':
          "New show: Breaking Bad (2008) · Season 1, episode 2 · Cat's in the "
          'Bag',
      'Lost S02E03-E04.mkv': 'Lost · Season 2, episodes 3, 4',
      'Lost S02E05 - 720p.mkv':
          'Lost · Season 2, episode 5 · 720p · Another version',
      'The Daily Show 2012-10-02.mkv': 'The Daily Show · Oct 2, 2012',
      'poster.jpg': 'Picture for Lost',
      'season02.jpg': 'Picture for Lost · Season 2',
      'season-specials.jpg': 'Picture for Lost · Specials',
      'Lost S02E03.jpg': 'Picture for Lost · Season 2, episode 3',
    };
    for (final MapEntry(key: name, value: text) in says.entries) {
      expect(lineSays(name, text), findsOne, reason: name);
    }
  });

  testWidgets(
    'an episode whose name the server does not recognise can go up once it is '
    'renamed',
    (tester) async {
      final server = UploadServer(
        directories: [directoryJson(4, '/media/shows', libraryType: 'shows')],
        previews: {
          'pilot.mkv': refusedPreviewJson('episode_not_recognised'),
          'Lost S01E01.mkv': episodePreviewJson(
            'Lost',
            season: 1,
            episodes: [1],
          ),
        },
      );
      await openUpload(
        tester,
        server,
        picks: [
          [picked('pilot.mkv')],
        ],
      );
      await addFiles(tester);
      expect(
        lineSays('pilot.mkv', english.text('errors.episode_not_recognised')),
        findsOne,
      );
      expect(enabled(tester, uploadButton(0)), isFalse);

      await tester.tap(find.byTooltip(english.text('manage.rename')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Lost S01E01.mkv',
      );
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.rename')),
      );
      await tester.pumpAndSettle();

      expect(
        lineSays('Lost S01E01.mkv', 'Lost · Season 1, episode 1'),
        findsOne,
      );
      await upload(tester, 1);
      expect(server.uploads, ['4:Lost S01E01.mkv']);
    },
  );

  testWidgets('pages and the book details beside them say what they are', (
    tester,
  ) async {
    final server = mangaServer(
      folders: {
        '2:': ['Berserk'],
        '2:Berserk': [],
      },
      previews: {
        '001.jpg': bookPreviewJson(
          'Extras',
          series: (7, 'Berserk'),
          kind: 'page',
        ),
        'ComicInfo.xml': bookPreviewJson(
          'Extras',
          series: (7, 'Berserk'),
          kind: 'comic_info',
        ),
      },
    );
    await openUpload(
      tester,
      server,
      picks: [
        [picked('001.jpg'), picked('ComicInfo.xml')],
      ],
    );
    await typeFolder(tester, 'Berserk/Extras');

    await addFiles(tester);

    expect(server.previewed.last.folder, 'Berserk/Extras');
    expect(find.byTooltip(english.text('manage.file_page')), findsOne);
    expect(find.byTooltip(english.text('manage.file_comic_info')), findsOne);
    expect(find.byTooltip(english.text('manage.file_book')), findsNothing);
    expect(
      find.text(english.text('manage.upload_joins', {'series': 'Berserk'})),
      findsNWidgets(2),
    );
  });

  testWidgets(
    'a folder typed is previewed once typing pauses, spelled as on disk, its '
    'new folders named, and Upload waits for it',
    (tester) async {
      final server = mangaServer(
        folders: {
          '2:': ['Berserk', 'Vagabond'],
          '2:Berserk': ['Extras'],
        },
      );
      await openUpload(
        tester,
        server,
        picks: [
          [picked('Berserk v03.cbz')],
        ],
      );
      await addFiles(tester);
      final asked = server.previewed.length;
      expect(enabled(tester, uploadButton(1)), isTrue);

      await tester.enterText(folderField(), 'b');
      await tester.pump();
      await tester.enterText(folderField(), 'berserk/Ne');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(folderField(), 'berserk/New');
      await tester.pump(const Duration(milliseconds: 299));

      expect(server.previewed, hasLength(asked));
      // Upload would still send the files where the last preview pointed.
      expect(enabled(tester, uploadButton(1)), isFalse);

      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();

      expect(server.previewed, hasLength(asked + 1));
      expect(server.previewed.last.folder, 'berserk/New');
      expect(server.previewed.last.names, ['Berserk v03.cbz']);
      expect(
        find.text(
          english.text('manage.upload_into_new', {
            'folder': 'Berserk/New',
            'new': 'New',
          }),
        ),
        findsOne,
      );
      expect(enabled(tester, uploadButton(1)), isTrue);

      await typeFolder(tester, 'BERSERK/extras');
      expect(
        find.text(
          english.text('manage.upload_into', {'folder': 'Berserk/Extras'}),
        ),
        findsOne,
      );

      await typeFolder(tester, 'Hunter/Volumes');
      expect(
        find.text(
          english.text('manage.upload_into_new', {
            'folder': 'Hunter/Volumes',
            'new': 'Hunter/Volumes',
          }),
        ),
        findsOne,
      );

      await upload(tester, 1);
      expect(server.uploads, ['2:Hunter/Volumes/Berserk v03.cbz']);
    },
  );

  testWidgets(
    "a preview's late answer for an older folder is dropped, so the files "
    'go where the folder field says',
    (tester) async {
      final server = mangaServer();
      await openUpload(
        tester,
        server,
        picks: [
          [picked('Berserk v03.cbz')],
        ],
      );
      await addFiles(tester);
      final older = Completer<void>();
      final newer = Completer<void>();
      server.previewHolds.addAll([older, newer]);

      await tester.enterText(folderField(), 'Alpha');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(folderField(), 'Beta');
      await tester.pump(const Duration(milliseconds: 300));
      expect(enabled(tester, uploadButton(1)), isFalse);

      newer.complete();
      await tester.pump();
      older.complete();
      await tester.pumpAndSettle();

      expect(
        find.text(
          english.text('manage.upload_into_new', {
            'folder': 'Beta',
            'new': 'Beta',
          }),
        ),
        findsOne,
      );
      await upload(tester, 1);
      expect(server.uploads, ['2:Beta/Berserk v03.cbz']);
    },
  );

  testWidgets('while a preview is on its way, Upload waits for it', (
    tester,
  ) async {
    final server = mangaServer();
    await openUpload(
      tester,
      server,
      picks: [
        [picked('Berserk v03.cbz')],
      ],
    );
    await addFiles(tester);
    final held = Completer<void>();
    server.previewHolds.add(held);

    await tester.tap(find.byTooltip(english.text('manage.reload')));
    await tester.pump();
    expect(enabled(tester, uploadButton(1)), isFalse);

    held.complete();
    await tester.pumpAndSettle();
    expect(enabled(tester, uploadButton(1)), isTrue);
  });

  testWidgets(
    'a folder the server refuses says why under the field, and nothing can '
    'be uploaded into it',
    (tester) async {
      final server = mangaServer();
      server.refuse = (request) =>
          request.url.path.endsWith('/upload_previews') &&
              request.body.contains('"CON"')
          ? jsonAnswer({'error': 'invalid_folder_name'}, 400)
          : null;
      await openUpload(
        tester,
        server,
        picks: [
          [picked('Berserk v03.cbz')],
        ],
      );
      await addFiles(tester);

      await typeFolder(tester, 'CON');

      expect(find.text(english.text('errors.invalid_folder_name')), findsOne);
      expect(enabled(tester, uploadButton(0)), isFalse);
      // The file's last preview was for another folder.
      expect(
        lineSays(
          'Berserk v03.cbz',
          english.text('manage.upload_new_series', {'title': 'Berserk v03'}),
        ),
        findsNothing,
      );

      await typeFolder(tester, 'Berserk');
      expect(
        find.text(english.text('errors.invalid_folder_name')),
        findsNothing,
      );
      expect(enabled(tester, uploadButton(1)), isTrue);
    },
  );

  testWidgets(
    'the room left is shown, and a warning when the files need more',
    (tester) async {
      final server = mangaServer(room: 1500);
      await openUpload(
        tester,
        server,
        picks: [
          [
            picked('a.cbz', bytes: List.filled(1000, 1)),
            picked('b.cbz', bytes: List.filled(1000, 2)),
          ],
        ],
      );
      await addFiles(tester);

      String kb(String size) => english.text('browse.size_kb', {'size': size});
      expect(
        find.text(english.text('manage.upload_room', {'size': kb('1.5')})),
        findsOne,
      );
      final short = find.text(
        english.text('manage.upload_room_short', {
          'need': kb('2'),
          'room': kb('1.5'),
        }),
      );
      expect(short, findsOne);

      await tester.tap(
        find.descendant(
          of: line('b.cbz'),
          matching: find.byTooltip(english.text('manage.remove')),
        ),
      );
      await tester.pumpAndSettle();
      expect(short, findsNothing);
    },
  );

  testWidgets(
    'renaming a file previews its new name, and the file goes up under it',
    (tester) async {
      final server = mangaServer(
        previews: {
          'Berserk v03.cbz': bookPreviewJson(
            'Berserk',
            series: (7, 'Berserk'),
            volume: 3,
          ),
        },
      );
      await openUpload(
        tester,
        server,
        picks: [
          [picked('scan_0003.cbz')],
        ],
      );
      await addFiles(tester);
      expect(
        lineSays(
          'scan_0003.cbz',
          english.text('manage.upload_new_series', {'title': 'scan_0003'}),
        ),
        findsOne,
      );
      final asked = server.previewed.length;
      Finder renameButton() => find.descendant(
        of: line('scan_0003.cbz'),
        matching: find.byTooltip(english.text('manage.rename')),
      );
      final nameField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );

      await tester.tap(renameButton());
      await tester.pumpAndSettle();
      // The name before its extension is chosen, to type over.
      expect(
        tester.widget<TextField>(nameField).controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 9),
      );
      await tester.tap(
        find.widgetWithText(TextButton, english.text('manage.cancel')),
      );
      await tester.pumpAndSettle();
      expect(server.previewed, hasLength(asked));

      await tester.tap(renameButton());
      await tester.pumpAndSettle();
      await tester.enterText(nameField, '');
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.rename')),
      );
      await tester.pumpAndSettle();
      expect(server.previewed, hasLength(asked));
      expect(line('scan_0003.cbz'), findsOne);

      await tester.tap(renameButton());
      await tester.pumpAndSettle();
      await tester.enterText(nameField, 'Berserk v03.cbz');
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.rename')),
      );
      await tester.pumpAndSettle();

      expect(server.previewed, hasLength(asked + 1));
      expect(server.previewed.last.names, ['Berserk v03.cbz']);
      expect(line('scan_0003.cbz'), findsNothing);
      expect(
        lineSays(
          'Berserk v03.cbz',
          english.text('manage.upload_joins_as', {
            'series': 'Berserk',
            'name': volume(3),
          }),
        ),
        findsOne,
      );

      await upload(tester, 1);
      expect(server.uploads, ['2:Berserk v03.cbz']);
      expect(server.stored['2:Berserk v03.cbz'], utf8.encode('scan_0003.cbz'));
    },
  );

  testWidgets('removing a file takes it off the list and out of the preview', (
    tester,
  ) async {
    final server = mangaServer();
    await openUpload(
      tester,
      server,
      picks: [
        [picked('a.cbz'), picked('b.cbz')],
        [picked('c.cbz')],
      ],
    );
    await addFiles(tester);
    expect(uploadButton(2), findsOne);

    await tester.tap(
      find.descendant(
        of: line('a.cbz'),
        matching: find.byTooltip(english.text('manage.remove')),
      ),
    );
    await tester.pumpAndSettle();

    expect(line('a.cbz'), findsNothing);
    expect(server.previewed.last.names, ['b.cbz']);
    expect(uploadButton(1), findsOne);

    // Files added later join the list.
    await addFiles(tester);
    expect(server.previewed.last.names, ['b.cbz', 'c.cbz']);
    expect(uploadButton(2), findsOne);
  });

  testWidgets(
    'Upload sends the files one after another into the folder, each line '
    'ending where its file lies',
    (tester) async {
      final server = mangaServer(
        folders: {
          '2:': ['Berserk'],
        },
        previews: {'notes.txt': refusedPreviewJson('unsupported_file_type')},
      );
      await openUpload(
        tester,
        server,
        picks: [
          [
            picked('Berserk v03.cbz'),
            picked('notes.txt'),
            picked('Berserk v04.cbz'),
          ],
        ],
      );
      await addFiles(tester);
      await typeFolder(tester, 'berserk');

      await upload(tester, 2);

      expect(server.uploads, [
        '2:Berserk/Berserk v03.cbz',
        '2:Berserk/Berserk v04.cbz',
      ]);
      expect(
        server.stored['2:Berserk/Berserk v03.cbz'],
        utf8.encode('Berserk v03.cbz'),
      );
      expect(
        server.stored['2:Berserk/Berserk v04.cbz'],
        utf8.encode('Berserk v04.cbz'),
      );
      expect(
        server.fake.requests.last.headers['authorization'],
        'Bearer session-1',
      );
      expect(
        lineSays('Berserk v03.cbz', arrived('Berserk/Berserk v03.cbz')),
        findsOne,
      );
      expect(
        lineSays('Berserk v04.cbz', arrived('Berserk/Berserk v04.cbz')),
        findsOne,
      );
      expect(
        lineSays('notes.txt', english.text('errors.unsupported_file_type')),
        findsOne,
      );
      expect(find.text(english.text('manage.upload_scan_note')), findsOne);
      // An uploaded file is done with: no more previews, renames or removals.
      expect(server.previewed.last.names, ['notes.txt']);
      expect(
        find.descendant(
          of: line('Berserk v03.cbz'),
          matching: find.byType(IconButton),
        ),
        findsNothing,
      );
      expect(enabled(tester, uploadButton(0)), isFalse);
    },
  );

  testWidgets(
    'a file the server refuses says why, the rest go on, and Upload sends '
    'again only what failed',
    (tester) async {
      final server = mangaServer();
      var refusing = true;
      server.refuse = (request) =>
          refusing &&
              request.method == 'PUT' &&
              request.url.pathSegments.last == 'b.cbz'
          ? jsonAnswer({'error': 'upload_incomplete'}, 400)
          : null;
      await openUpload(
        tester,
        server,
        picks: [
          [picked('a.cbz'), picked('b.cbz'), picked('c.cbz')],
        ],
      );
      await addFiles(tester);

      await upload(tester, 3);

      expect(server.uploads, ['2:a.cbz', '2:b.cbz', '2:c.cbz']);
      expect(lineSays('a.cbz', arrived('a.cbz')), findsOne);
      expect(
        lineSays('b.cbz', english.text('errors.upload_incomplete')),
        findsOne,
      );
      expect(lineSays('c.cbz', arrived('c.cbz')), findsOne);
      expect(server.stored.keys, ['2:a.cbz', '2:c.cbz']);

      refusing = false;
      await upload(tester, 1);

      expect(server.uploads, ['2:a.cbz', '2:b.cbz', '2:c.cbz', '2:b.cbz']);
      expect(lineSays('b.cbz', arrived('b.cbz')), findsOne);
      expect(server.stored['2:b.cbz'], utf8.encode('b.cbz'));
    },
  );

  testWidgets(
    'after a broken connection, a file whose name is now taken arrived: '
    'only the answer was lost',
    (tester) async {
      final server = mangaServer();
      server.refuse = (request) {
        if (request.method == 'PUT') {
          server.stored['2:a.cbz'] = request.bodyBytes;
          throw http.ClientException('Connection closed');
        }
        return null;
      };
      await openUpload(
        tester,
        server,
        picks: [
          [picked('a.cbz')],
        ],
      );
      await addFiles(tester);
      final asked = server.previewed.length;

      await upload(tester, 1);

      // Asked once for the file alone, and once more for what is left.
      expect(server.previewed[asked].names, ['a.cbz']);
      expect(lineSays('a.cbz', arrived('a.cbz')), findsOne);
      expect(find.text(english.text('manage.upload_scan_note')), findsOne);
    },
  );

  testWidgets(
    'after a broken connection, a file the drive no longer has room for '
    'says so',
    (tester) async {
      final server = mangaServer();
      server.refuse = (request) {
        if (request.method == 'PUT') {
          server.room = 3;
          throw http.ClientException('Connection reset by peer');
        }
        return null;
      };
      await openUpload(
        tester,
        server,
        picks: [
          [picked('a.cbz')],
        ],
      );
      await addFiles(tester);

      await upload(tester, 1);

      expect(
        lineSays('a.cbz', english.text('errors.insufficient_storage')),
        findsOne,
      );
      expect(server.stored, isEmpty);
    },
  );

  testWidgets(
    'after a broken connection, a file that did not arrive says the server '
    "couldn't be reached, and can be sent again",
    (tester) async {
      final server = mangaServer();
      var breaking = true;
      server.refuse = (request) {
        if (breaking && request.method == 'PUT') {
          throw http.ClientException('Connection reset by peer');
        }
        return null;
      };
      await openUpload(
        tester,
        server,
        picks: [
          [picked('a.cbz'), picked('b.cbz')],
        ],
      );
      await addFiles(tester);

      await upload(tester, 2);

      expect(
        lineSays('a.cbz', english.text('connection.unreachable')),
        findsOne,
      );
      expect(
        lineSays('b.cbz', english.text('connection.unreachable')),
        findsOne,
      );

      breaking = false;
      await upload(tester, 2);
      expect(lineSays('a.cbz', arrived('a.cbz')), findsOne);
      expect(lineSays('b.cbz', arrived('b.cbz')), findsOne);
    },
  );

  testWidgets('when the server is gone altogether, a broken connection says it '
      "couldn't be reached", (tester) async {
    final server = mangaServer();
    var gone = false;
    server.refuse = (request) {
      if (request.method == 'PUT') {
        gone = true;
      }
      if (gone) {
        throw http.ClientException('Connection refused');
      }
      return null;
    };
    await openUpload(
      tester,
      server,
      picks: [
        [picked('a.cbz')],
      ],
    );
    await addFiles(tester);

    await upload(tester, 1);

    expect(lineSays('a.cbz', english.text('connection.unreachable')), findsOne);
  });

  testWidgets(
    "a file that can't be read is said so, and the files after it go on",
    (tester) async {
      final server = mangaServer();
      await openUpload(
        tester,
        server,
        picks: [
          [
            const PickedFile(name: 'unknown.cbz', size: null, open: _never),
            PickedFile(
              name: 'gone.cbz',
              size: 10,
              open: () => Stream.error(
                const FileSystemException('Gone', '/picked/gone.cbz'),
              ),
            ),
            picked('a.cbz'),
          ],
        ],
      );
      await addFiles(tester);
      final unreadable = english.text('manage.upload_unreadable');
      expect(lineSays('unknown.cbz', unreadable), findsOne);
      // Renaming won't help a file that can't be read; removing it does.
      expect(
        find.descendant(
          of: line('unknown.cbz'),
          matching: find.byTooltip(english.text('manage.rename')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: line('unknown.cbz'),
          matching: find.byTooltip(english.text('manage.remove')),
        ),
        findsOne,
      );

      await upload(tester, 2);

      expect(lineSays('gone.cbz', unreadable), findsOne);
      expect(lineSays('a.cbz', arrived('a.cbz')), findsOne);
      expect(server.uploads, ['2:a.cbz']);
      expect(uploadButton(0), findsOne);
    },
  );

  testWidgets(
    'when the session ran out during an upload, the file is read again from '
    'its start and sent whole',
    (tester) async {
      final server = mangaServer();
      var refused = false;
      server.refuse = (request) {
        if (request.url.path == '/api/v1/auth/refresh') {
          return jsonAnswer(
            tokensJson(session: 'session-2', refresh: 'refresh-2'),
          );
        }
        if (request.method == 'PUT' && !refused) {
          refused = true;
          return jsonAnswer({'error': 'invalid_session'}, 401);
        }
        return null;
      };
      final bytes = utf8.encode('the whole book');
      var opened = 0;
      await openUpload(
        tester,
        server,
        picks: [
          [
            PickedFile(
              name: 'a.cbz',
              size: bytes.length,
              open: () {
                opened++;
                return Stream.value(bytes);
              },
            ),
          ],
        ],
      );
      await addFiles(tester);

      await upload(tester, 1);

      expect(opened, 2);
      expect(server.uploads, ['2:a.cbz', '2:a.cbz']);
      expect(server.stored['2:a.cbz'], bytes);
      expect(
        server.fake.requests
            .where((request) => request.method == 'PUT')
            .last
            .headers['authorization'],
        'Bearer session-2',
      );
      expect(lineSays('a.cbz', arrived('a.cbz')), findsOne);
    },
  );

  testWidgets(
    'while a file goes up, its line shows how much was sent, and nothing '
    'else can change',
    (tester) async {
      final server = mangaServer();
      final rest = Completer<void>();
      Stream<List<int>> halves() async* {
        yield [1, 2];
        await rest.future;
        yield [3, 4];
      }

      await openUpload(
        tester,
        server,
        picks: [
          [PickedFile(name: 'a.cbz', size: 4, open: halves), picked('b.cbz')],
        ],
      );
      await addFiles(tester);

      await tester.tap(uploadButton(2));
      await tester.pump();
      await tester.pump();

      final bar = find.descendant(
        of: line('a.cbz'),
        matching: find.byType(LinearProgressIndicator),
      );
      expect(tester.widget<LinearProgressIndicator>(bar).value, 0.5);
      expect(
        find.descendant(
          of: line('b.cbz'),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsNothing,
      );
      final sending = find.widgetWithText(
        FilledButton,
        english.text('manage.uploading'),
      );
      expect(enabled(tester, sending), isFalse);
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.ancestor(
                of: addButton(),
                matching: find.byType(OutlinedButton),
              ),
            )
            .enabled,
        isFalse,
      );
      expect(tester.widget<TextField>(folderField()).enabled, isFalse);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(
                OutlinedButton,
                english.text('manage.browse_folders'),
              ),
            )
            .enabled,
        isFalse,
      );
      expect(find.byTooltip(english.text('manage.remove')), findsNothing);
      expect(find.byTooltip(english.text('manage.rename')), findsNothing);

      rest.complete();
      await tester.pumpAndSettle();

      expect(lineSays('a.cbz', arrived('a.cbz')), findsOne);
      expect(lineSays('b.cbz', arrived('b.cbz')), findsOne);
      expect(server.stored['2:a.cbz'], [1, 2, 3, 4]);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    'leaving while a file goes up asks first: Keep uploading stays, Stop '
    'uploading stops the rest and closes',
    (tester) async {
      final server = mangaServer();
      final held = Completer<void>();
      server.hold = held;
      final picking = await openUpload(
        tester,
        server,
        picks: [
          [picked('a.cbz'), picked('b.cbz')],
        ],
      );
      await addFiles(tester);
      await tester.tap(uploadButton(2));
      await tester.pump();

      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(english.text('manage.upload_leave_question')), findsOne);
      await tester.tap(find.text(english.text('manage.upload_keep')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text(english.text('manage.upload_leave_question')),
        findsNothing,
      );
      expect(find.text(english.text('manage.uploading')), findsOne);

      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text(english.text('manage.upload_leave')));
      await tester.pumpAndSettle();

      expect(find.text('Open the upload'), findsOne);
      expect(server.uploads, ['2:a.cbz']);
      expect(picking.forgotten, 1);
      held.complete();
      await tester.pumpAndSettle();
      expect(server.uploads, ['2:a.cbz']);
    },
  );

  testWidgets('leaving while nothing goes up closes at once', (tester) async {
    final server = mangaServer();
    final picking = await openUpload(
      tester,
      server,
      picks: [
        [picked('a.cbz')],
      ],
    );
    await addFiles(tester);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('Open the upload'), findsOne);
    expect(
      find.text(english.text('manage.upload_leave_question')),
      findsNothing,
    );
    expect(picking.forgotten, 1);
  });

  testWidgets('closing without picking anything leaves the picker alone', (
    tester,
  ) async {
    final picking = await openUpload(tester, mangaServer());

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(picking.forgotten, 0);
  });

  testWidgets(
    'while the system copies the picked files, the list says it prepares them',
    (tester) async {
      final server = mangaServer();
      final picking = await openUpload(
        tester,
        server,
        picks: [
          [picked('a.cbz')],
        ],
      );
      final copying = Completer<void>();
      picking.copying = copying;

      await tester.tap(addButton());
      await tester.pump();
      expect(find.text(english.text('manage.upload_preparing')), findsOne);
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.ancestor(
                of: addButton(),
                matching: find.byType(OutlinedButton),
              ),
            )
            .enabled,
        isFalse,
      );

      copying.complete();
      await tester.pumpAndSettle();
      expect(find.text(english.text('manage.upload_preparing')), findsNothing);
      expect(line('a.cbz'), findsOne);
    },
  );

  testWidgets("a picker that doesn't open says so", (tester) async {
    final picking = await openUpload(tester, mangaServer());
    picking.failure = const FormatException('No file chooser portal');

    await addFiles(tester);

    expect(find.text(english.text('manage.picker_unavailable')), findsOne);
    expect(
      tester
          .widget<ButtonStyleButton>(
            find.ancestor(
              of: addButton(),
              matching: find.byType(OutlinedButton),
            ),
          )
          .enabled,
      isTrue,
    );
  });

  testWidgets('more files than one preview takes are previewed in parts', (
    tester,
  ) async {
    final server = mangaServer();
    await openUpload(
      tester,
      server,
      picks: [
        [for (var index = 1; index <= 501; index++) picked('$index.jpg')],
      ],
    );

    await addFiles(tester);

    final parts = server.previewed.reversed.take(2).toList().reversed.toList();
    expect([for (final part in parts) part.names.length], [500, 1]);
    expect(parts.last.names, ['501.jpg']);
    expect(uploadButton(501), findsOne);
  });

  testWidgets('choosing another added folder previews the files there', (
    tester,
  ) async {
    final server = UploadServer(
      directories: [
        directoryJson(2, '/books/manga'),
        directoryJson(3, '/books/comics'),
      ],
    );
    await openUpload(
      tester,
      server,
      picks: [
        [picked('a.cbz')],
      ],
    );
    await addFiles(tester);
    expect(server.previewed.last.directory, 2);

    await tester.tap(find.text('/books/manga'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('/books/comics').last);
    await tester.pumpAndSettle();

    expect(server.previewed.last.directory, 3);
    expect(server.previewed.last.names, ['a.cbz']);
    await upload(tester, 1);
    expect(server.uploads, ['3:a.cbz']);
  });

  testWidgets(
    'Browse puts the folder chosen into the field, starting where the typed '
    'folder exists',
    (tester) async {
      final server = mangaServer(
        folders: {
          '2:': ['Berserk', 'Vagabond'],
          '2:Berserk': ['Extras'],
          '2:Berserk/Extras': [],
        },
      );
      await openUpload(
        tester,
        server,
        picks: [
          [picked('a.cbz')],
        ],
      );
      await addFiles(tester);
      await typeFolder(tester, 'berserk/New');

      await tester.tap(find.text(english.text('manage.browse_folders')));
      await tester.pumpAndSettle();
      expect(server.foldersAsked, ['2:Berserk']);
      expect(find.text('Extras'), findsOne);

      await tester.tap(find.text('Extras'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('manage.use_this_folder')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(folderField()).controller!.text,
        'Berserk/Extras',
      );
      expect(server.previewed.last.folder, 'Berserk/Extras');
      expect(
        find.text(
          english.text('manage.upload_into', {'folder': 'Berserk/Extras'}),
        ),
        findsOne,
      );
    },
  );

  testWidgets('Back from Browse leaves the folder as it was', (tester) async {
    final server = mangaServer(
      folders: {
        '2:': ['Berserk'],
      },
    );
    await openUpload(tester, server);
    await typeFolder(tester, 'Vagabond');
    final asked = server.previewed.length;

    await tester.tap(find.text(english.text('manage.browse_folders')));
    await tester.pumpAndSettle();
    expect(server.foldersAsked, ['2:']);
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(folderField()).controller!.text,
      'Vagabond',
    );
    expect(server.previewed, hasLength(asked));
  });

  testWidgets('without an added folder, it says to add one first', (
    tester,
  ) async {
    await openUpload(tester, UploadServer());

    expect(find.text(english.text('manage.upload_no_folders')), findsOne);
    expect(addButton(), findsNothing);
  });

  testWidgets(
    'added folders that fail to load say why, and Reload asks again',
    (tester) async {
      final server = mangaServer();
      var failing = true;
      server.refuse = (request) =>
          failing && request.url.path == '/api/v1/directories'
          ? http.Response('', 502)
          : null;
      await openUpload(tester, server);

      expect(find.text(english.text('connection.unreachable')), findsOne);
      expect(addButton(), findsNothing);

      failing = false;
      await tester.tap(find.text(english.text('manage.reload')));
      await tester.pumpAndSettle();

      expect(find.text('/books/manga'), findsOne);
      expect(addButton(), findsOne);
    },
  );

  void onPlatform(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  group('the buttons', () {
    Future<bool> uploadOnTheLeft(
      WidgetTester tester, {
      Handedness handedness = Handedness.right,
    }) async {
      final preferences = PreferencesController(
        store: MemoryPreferencesStore()
          ..preferences = Preferences(handedness: handedness),
      );
      await preferences.load();
      await openUpload(tester, mangaServer(), preferences: preferences);
      return tester.getCenter(uploadButton(0)).dx <
          tester.getCenter(addButton()).dx;
    }

    testWidgets('on a right-handed phone, Upload sits on the right', (
      tester,
    ) async {
      onPlatform(TargetPlatform.android);

      expect(await uploadOnTheLeft(tester), isFalse);
    });

    testWidgets('on a left-handed phone, Upload sits on the left', (
      tester,
    ) async {
      onPlatform(TargetPlatform.iOS);

      expect(
        await uploadOnTheLeft(tester, handedness: Handedness.left),
        isTrue,
      );
    });

    testWidgets('on a desktop, Upload sits on the right whatever the hand', (
      tester,
    ) async {
      onPlatform(TargetPlatform.macOS);

      expect(
        await uploadOnTheLeft(tester, handedness: Handedness.left),
        isFalse,
      );
    });
  });

  group('dropping files', () {
    DropTarget dropTarget(WidgetTester tester) =>
        tester.widget<DropTarget>(find.byType(DropTarget));

    Finder hint() => find.text(english.text('manage.drop_files'));

    /// Drags [items] over the screen and drops them, as the system reports it: leaving first.
    Future<void> drop(WidgetTester tester, List<DropItem> items) async {
      dropTarget(tester).onDragEntered!(_nowhere);
      await tester.pump();
      dropTarget(tester).onDragExited!(_nowhere);
      dropTarget(tester).onDragDone!(
        DropDoneDetails(
          files: items,
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a desktop takes files dropped onto the screen', (
      tester,
    ) async {
      await openUpload(tester, mangaServer());

      expect(find.byType(DropTarget), findsOne);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets(
      'a phone or tablet takes no dropped files',
      (tester) async {
        await openUpload(tester, mangaServer());

        expect(find.byType(DropTarget), findsNothing);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets(
      'files dragged over the screen are told where to go, until they leave',
      (tester) async {
        onPlatform(TargetPlatform.macOS);
        await openUpload(tester, mangaServer());
        expect(hint(), findsNothing);

        dropTarget(tester).onDragEntered!(_nowhere);
        await tester.pump();
        expect(hint(), findsOne);

        dropTarget(tester).onDragExited!(_nowhere);
        await tester.pump();
        expect(hint(), findsNothing);
      },
    );

    testWidgets(
      'dropped files join the picked ones, are previewed with them and go up '
      'with their own bytes',
      (tester) async {
        onPlatform(TargetPlatform.macOS);
        final server = mangaServer();
        await openUpload(
          tester,
          server,
          picks: [
            [picked('a.cbz')],
          ],
        );
        await addFiles(tester);

        await drop(tester, [
          droppedFile('b.cbz', bytes: [1, 2, 3]),
          droppedFile('c.cbz'),
        ]);

        expect(server.previewed.last.names, ['a.cbz', 'b.cbz', 'c.cbz']);
        expect(hint(), findsNothing);
        await upload(tester, 3);
        expect(server.uploads, ['2:a.cbz', '2:b.cbz', '2:c.cbz']);
        expect(server.stored['2:b.cbz'], [1, 2, 3]);
        expect(server.stored['2:c.cbz'], utf8.encode('c.cbz'));
      },
    );

    testWidgets(
      'dropped folders are left out and said so, while the files dropped with '
      'them join',
      (tester) async {
        onPlatform(TargetPlatform.macOS);
        final server = mangaServer();
        await openUpload(tester, server);
        final asked = server.previewed.length;

        await drop(tester, [droppedFolder('Extras')]);

        expect(
          find.text(english.plural('manage.dropped_folders', 1)),
          findsOne,
        );
        expect(server.previewed, hasLength(asked));

        await drop(tester, [
          droppedFolder('Extras'),
          droppedFile('a.cbz'),
          droppedFolder('Pages'),
        ]);

        expect(
          find.text(english.plural('manage.dropped_folders', 2)),
          findsOne,
        );
        expect(
          find.text(english.plural('manage.dropped_folders', 1)),
          findsNothing,
        );
        expect(server.previewed.last.names, ['a.cbz']);
        expect(line('Extras'), findsNothing);
        expect(line('Pages'), findsNothing);
      },
    );

    testWidgets(
      'twenty books dropped, one of them taken: nineteen go up, the taken one '
      'says so, and once renamed Upload sends it',
      (tester) async {
        onPlatform(TargetPlatform.macOS);
        final server = mangaServer();
        server.stored['2:Berserk v07.cbz'] = [0];
        final names = [
          for (var number = 1; number <= 20; number++)
            'Berserk v${'$number'.padLeft(2, '0')}.cbz',
        ];
        await openUpload(tester, server);

        await drop(tester, [for (final name in names) droppedFile(name)]);

        expect(
          lineSays('Berserk v07.cbz', english.text('errors.file_taken')),
          findsOne,
        );
        await upload(tester, 19);
        expect(server.uploads, [
          for (final name in names)
            if (name != 'Berserk v07.cbz') '2:$name',
        ]);
        expect(server.stored['2:Berserk v07.cbz'], [0]);
        expect(
          lineSays('Berserk v07.cbz', english.text('errors.file_taken')),
          findsOne,
        );

        await tester.tap(
          find.descendant(
            of: line('Berserk v07.cbz'),
            matching: find.byTooltip(english.text('manage.rename')),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          'Berserk v07 (2).cbz',
        );
        await tester.tap(
          find.widgetWithText(FilledButton, english.text('manage.rename')),
        );
        await tester.pumpAndSettle();
        await upload(tester, 1);

        expect(server.uploads.last, '2:Berserk v07 (2).cbz');
        expect(
          server.stored['2:Berserk v07 (2).cbz'],
          utf8.encode('Berserk v07.cbz'),
        );
        expect(
          lineSays('Berserk v07 (2).cbz', arrived('Berserk v07 (2).cbz')),
          findsOne,
        );
      },
    );

    testWidgets(
      'files whose drop ends after Upload was pressed join, and are previewed '
      'once the upload ends',
      (tester) async {
        onPlatform(TargetPlatform.macOS);
        final server = mangaServer();
        final held = Completer<void>();
        server.hold = held;
        final picking = await openUpload(
          tester,
          server,
          picks: [
            [picked('a.cbz')],
          ],
        );
        await addFiles(tester);
        final reading = Completer<void>();
        picking.reading = reading;

        dropTarget(tester).onDragDone!(
          DropDoneDetails(
            files: [droppedFile('b.cbz')],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await tester.pump();
        await tester.tap(uploadButton(1));
        await tester.pump();
        final asked = server.previewed.length;
        reading.complete();
        await tester.pump();

        expect(line('b.cbz'), findsOne);
        expect(server.previewed, hasLength(asked));

        held.complete();
        await tester.pumpAndSettle();

        expect(server.uploads, ['2:a.cbz']);
        expect(server.previewed.last.names, ['b.cbz']);
        expect(enabled(tester, uploadButton(1)), isTrue);
      },
    );

    testWidgets('while files go up, nothing dropped joins', (tester) async {
      onPlatform(TargetPlatform.macOS);
      final server = mangaServer();
      final held = Completer<void>();
      server.hold = held;
      await openUpload(
        tester,
        server,
        picks: [
          [picked('a.cbz')],
        ],
      );
      await addFiles(tester);
      await tester.tap(uploadButton(1));
      await tester.pump();

      dropTarget(tester).onDragEntered!(_nowhere);
      await tester.pump();
      expect(hint(), findsNothing);
      dropTarget(tester).onDragExited!(_nowhere);
      dropTarget(tester).onDragDone!(
        DropDoneDetails(
          files: [droppedFile('b.cbz')],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      held.complete();
      await tester.pumpAndSettle();

      expect(line('b.cbz'), findsNothing);
      expect(server.uploads, ['2:a.cbz']);
    });

    testWidgets(
      'closing after a drop deletes the copies made for it, even of a folder '
      'left out',
      (tester) async {
        onPlatform(TargetPlatform.macOS);
        final picking = await openUpload(tester, mangaServer());

        await drop(tester, [droppedFolder('Extras')]);
        expect(picking.forgotten, 0);
        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(picking.forgotten, 1);
      },
    );

    testWidgets('without an added folder, nothing dropped joins', (
      tester,
    ) async {
      onPlatform(TargetPlatform.macOS);
      final server = UploadServer();
      await openUpload(tester, server);

      dropTarget(tester).onDragEntered!(_nowhere);
      await tester.pump();
      expect(hint(), findsNothing);
      await drop(tester, [droppedFile('a.cbz')]);

      expect(line('a.cbz'), findsNothing);
      expect(server.previewed, isEmpty);
    });
  });

  testWidgets("Manage's Upload opens the upload screen", (tester) async {
    final server = mangaServer();
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server.fake,
      followAccount: true,
    );
    await tester.pumpAndSettle();
    await chooseInUserMenu(tester, english, 'menu.manage');
    await tester.pumpAndSettle();

    await tester.tap(find.text(english.text('manage.upload')));
    await tester.pumpAndSettle();

    expect(find.text('/books/manga'), findsOne);
    expect(folderField(), findsOne);
    expect(server.previewed.single.names, isEmpty);
  });
}

Stream<List<int>> _never() => const Stream.empty();
