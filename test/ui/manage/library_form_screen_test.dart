import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/cover_choice_screen.dart';
import 'package:bookserver/ui/manage/library_form_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/cover_cache.dart';
import '../../support/fake_server.dart';
import '../../support/manage_server.dart';
import '../../support/screens.dart';

void main() {
  test('each library type has a name of its own', () {
    expect(
      {for (final type in LibraryType.values) type: typeTextKey(type)},
      {
        LibraryType.books: 'manage.type_books',
        LibraryType.audiobooks: 'manage.type_audiobooks',
        LibraryType.comics: 'manage.type_comics',
        LibraryType.manga: 'manage.type_manga',
        LibraryType.magazines: 'manage.type_magazines',
        LibraryType.documents: 'manage.type_documents',
        LibraryType.others: 'manage.type_others',
        LibraryType.music: 'manage.type_music',
        LibraryType.photos: 'manage.type_photos',
        LibraryType.reports: 'manage.type_reports',
        LibraryType.movies: 'manage.type_movies',
        LibraryType.shows: 'manage.type_shows',
      },
    );
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// Starts the app signed in as an admin and opens Manage's list of libraries.
  Future<void> openLibraries(
    WidgetTester tester,
    ManageServer server, {
    bool followModules = false,
  }) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server.fake,
      followAccount: true,
      followModules: followModules,
    );
    await tester.pumpAndSettle();
    await chooseInUserMenu(tester, english, 'menu.manage');
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('manage.libraries')));
    await tester.pumpAndSettle();
  }

  Finder field(String labelKey) =>
      find.widgetWithText(TextField, english.text(labelKey));

  Finder seriesBox(String name) => find.widgetWithText(CheckboxListTile, name);

  /// Taps [finder] once the form is scrolled to it: the form is taller than the test's window, and
  /// its list builds only the rows near the screen.
  Future<void> tapInForm(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(
      find.widgetWithText(TextButton, english.text('manage.save')),
    );
    await tester.pumpAndSettle();
  }

  /// Types [text] into the field above the series, found by its icon: its hint goes once text is
  /// in it.
  Future<void> filterSeries(WidgetTester tester, String text) async {
    final filter = find.widgetWithIcon(TextField, Icons.search);
    await tester.scrollUntilVisible(
      filter,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(filter, text);
    await tester.pump();
  }

  Future<void> newLibrary(WidgetTester tester, String name) async {
    await tester.tap(find.byTooltip(english.text('manage.new_library')));
    await tester.pumpAndSettle();
    await tester.enterText(field('manage.name'), name);
  }

  testWidgets('an admin creates a library and puts two series into it', (
    tester,
  ) async {
    final server = ManageServer(
      libraries: [libraryJson(1, 'Manga', type: 'comics')],
      series: [
        seriesJson(4, 'Berserk', libraryIds: [1]),
        seriesJson(5, 'Monster'),
        seriesJson(6, 'Pluto'),
      ],
    );
    await openLibraries(tester, server);

    await newLibrary(tester, 'Favourites');
    await tester.tap(find.text(english.text('manage.type_books')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('manage.type_comics')).last);
    await tester.pumpAndSettle();
    await tester.enterText(field('manage.description'), 'Picked by hand');
    await tapInForm(tester, seriesBox('Berserk'));
    await tapInForm(tester, seriesBox('Monster'));
    await tester.pump();
    await save(tester);

    expect(server.changes, [
      'POST /api/v1/libraries '
          '{"name":"Favourites","library_type":"comics","description":"Picked by hand"}',
      'PUT /api/v1/libraries/100/series/4',
      'PUT /api/v1/libraries/100/series/5',
    ]);
    // Back on the list, which loaded again.
    expect(find.text('Favourites'), findsOneWidget);
    expect(find.text(english.plural('browse.series_count', 2)), findsOneWidget);
  });

  testWidgets('the series in no library come first, marked as such', (
    tester,
  ) async {
    final server = ManageServer(
      libraries: [libraryJson(1, 'Manga')],
      series: [
        seriesJson(4, 'Berserk', libraryIds: [1]),
        seriesJson(5, 'Monster'),
      ],
    );
    await openLibraries(tester, server);

    await newLibrary(tester, 'Favourites');

    final monster = tester.getTopLeft(seriesBox('Monster')).dy;
    final berserk = tester.getTopLeft(seriesBox('Berserk')).dy;
    expect(monster, lessThan(berserk));
    expect(
      find.descendant(
        of: seriesBox('Monster'),
        matching: find.text(english.text('manage.no_library')),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'editing sends only what changed: the name, the cleared description, the series taken out',
    (tester) async {
      final server = ManageServer(
        libraries: [
          libraryJson(
            1,
            'Manga',
            type: 'comics',
            description: 'Japanese comics',
          ),
        ],
        series: [
          seriesJson(4, 'Berserk', libraryIds: [1]),
          seriesJson(5, 'Monster', libraryIds: [1]),
        ],
      );
      await openLibraries(tester, server);
      await tester.tap(find.text('Manga'));
      await tester.pumpAndSettle();
      expect(find.text(english.text('manage.edit_library')), findsOneWidget);

      await tester.enterText(field('manage.name'), 'Manga & more');
      await tester.enterText(field('manage.description'), '');
      await tapInForm(tester, seriesBox('Monster'));
      await tester.pump();
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/libraries/1 {"name":"Manga & more","description":null}',
        'DELETE /api/v1/libraries/1/series/5',
      ]);
      expect(find.text('Manga & more'), findsOneWidget);
    },
  );

  testWidgets(
    'a save that failed after creating changes that library when tried again',
    (tester) async {
      final server = ManageServer(
        series: [seriesJson(4, 'Berserk'), seriesJson(5, 'Monster')],
      );
      var refuseOnce = true;
      server.refuse = (request) {
        if (refuseOnce &&
            request.method == 'PUT' &&
            request.url.path.endsWith('/series/5')) {
          refuseOnce = false;
          return jsonAnswer({'error': 'internal_error'}, 500);
        }
        return null;
      };
      await openLibraries(tester, server);
      await newLibrary(tester, 'Favourites');
      await tapInForm(tester, seriesBox('Berserk'));
      await tapInForm(tester, seriesBox('Monster'));
      await tester.pump();

      await save(tester);
      expect(find.text(english.text('errors.internal_error')), findsOneWidget);
      expect(find.text(english.text('manage.new_library')), findsOneWidget);

      await save(tester);
      expect(server.changes, [
        'POST /api/v1/libraries '
            '{"name":"Favourites","library_type":"books","description":null}',
        'PUT /api/v1/libraries/100/series/4',
        'PUT /api/v1/libraries/100/series/5',
        'PUT /api/v1/libraries/100/series/5',
      ]);
      expect(find.text('Favourites'), findsOneWidget);
    },
  );

  testWidgets('a blank name is refused with its reason, and the form stays', (
    tester,
  ) async {
    final server = ManageServer();
    server.refuse = (request) => request.method == 'POST'
        ? jsonAnswer({'error': 'invalid_name'}, 400)
        : null;
    await openLibraries(tester, server);

    await newLibrary(tester, '   ');
    await save(tester);

    expect(find.text(english.text('errors.invalid_name')), findsOneWidget);
    expect(find.text(english.text('manage.new_library')), findsOneWidget);
  });

  testWidgets('deleting a library asks first, and only Delete deletes it', (
    tester,
  ) async {
    final server = ManageServer(
      libraries: [libraryJson(1, 'Manga')],
      series: [
        seriesJson(4, 'Berserk', libraryIds: [1]),
      ],
    );
    await openLibraries(tester, server);
    await tester.tap(find.text('Manga'));
    await tester.pumpAndSettle();
    Finder deleteButton() =>
        find.widgetWithText(OutlinedButton, english.text('manage.delete'));

    await tapInForm(tester, deleteButton());
    await tester.pumpAndSettle();
    expect(
      find.text(english.text('manage.delete_library_explanation')),
      findsOneWidget,
    );
    await tester.tap(find.text(english.text('manage.cancel')));
    await tester.pumpAndSettle();
    expect(server.changes, isEmpty);

    await tapInForm(tester, deleteButton());
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, english.text('manage.delete')),
    );
    await tester.pumpAndSettle();

    expect(server.changes, ['DELETE /api/v1/libraries/1']);
    expect(find.text(english.text('manage.libraries_empty')), findsOneWidget);
  });

  Future<void> openCoverChoice(WidgetTester tester) async {
    await tapInForm(tester, find.text(english.text('manage.cover')));
    await tester.pumpAndSettle();
  }

  /// Manga holds Berserk; Monster and Pluto are in no library. All three have a cover.
  ManageServer coveredServer() => ManageServer(
    libraries: [libraryJson(1, 'Manga')],
    series: [
      seriesJson(4, 'Berserk', libraryIds: [1]),
      seriesJson(5, 'Monster'),
      seriesJson(6, 'Pluto'),
    ],
    covers: {
      '/api/v1/covers/series/4',
      '/api/v1/covers/series/5',
      '/api/v1/covers/series/6',
    },
  );

  Future<void> openManga(WidgetTester tester, ManageServer server) async {
    await openLibraries(tester, server);
    await tester.tap(find.text('Manga'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'the cover comes from the ticked series, and is set after the series it needs',
    (tester) async {
      final server = coveredServer();
      await openManga(tester, server);
      await tapInForm(tester, seriesBox('Monster'));
      await tester.pump();

      await openCoverChoice(tester);
      expect(cardNamed('Berserk'), findsOneWidget);
      expect(cardNamed('Monster'), findsOneWidget);
      expect(cardNamed('Pluto'), findsNothing, reason: 'not ticked');
      await tester.tap(cardNamed('Monster'));
      await tester.pumpAndSettle();
      await save(tester);

      expect(server.changes, [
        'PUT /api/v1/libraries/1/series/5',
        'PUT /api/v1/libraries/1/cover {"series_id":5}',
      ]);
    },
  );

  testWidgets('unticking the series picked for the cover drops the pick', (
    tester,
  ) async {
    final server = coveredServer();
    await openManga(tester, server);
    await openCoverChoice(tester);
    await tester.tap(cardNamed('Berserk'));
    await tester.pumpAndSettle();
    final pick = find.descendant(
      of: find.byType(CoverField),
      matching: find.text('Berserk'),
    );
    expect(pick, findsOneWidget);

    await tapInForm(tester, seriesBox('Berserk'));
    await tester.pump();
    expect(pick, findsNothing);
    await save(tester);

    expect(server.changes, ['DELETE /api/v1/libraries/1/series/4']);
  });

  testWidgets(
    'typing narrows the series to the names that contain it, ignoring case and accents',
    (tester) async {
      final server = ManageServer(
        libraries: [libraryJson(1, 'Manga')],
        series: [
          seriesJson(4, 'Pokémon Adventures', foldedName: 'pokemon adventures'),
          seriesJson(5, 'Monster'),
          seriesJson(6, 'Pluto'),
        ],
      );
      await openLibraries(tester, server);
      await newLibrary(tester, 'Favourites');

      const names = ['Pokémon Adventures', 'Monster', 'Pluto'];
      for (final (typed, shown) in [
        ('pokemon', ['Pokémon Adventures']),
        ('POKÉ', ['Pokémon Adventures']),
        ('mon', ['Pokémon Adventures', 'Monster']),
        ('', names),
      ]) {
        await filterSeries(tester, typed);
        for (final name in names) {
          expect(
            seriesBox(name),
            shown.contains(name) ? findsOneWidget : findsNothing,
            reason: '"$typed" and $name',
          );
        }
      }
      final none = find.text(english.text('manage.series_filter_none'));
      expect(none, findsNothing);

      await filterSeries(tester, 'digimon');
      expect(none, findsOneWidget);
    },
  );

  testWidgets(
    'a tick changed while the list is narrowed stays once the field is cleared, and is saved',
    (tester) async {
      final server = ManageServer(
        libraries: [libraryJson(1, 'Manga')],
        series: [
          seriesJson(4, 'Berserk', libraryIds: [1]),
          seriesJson(5, 'Monster', libraryIds: [1]),
          seriesJson(6, 'Pluto'),
        ],
      );
      await openManga(tester, server);

      await filterSeries(tester, 'pl');
      await tapInForm(tester, seriesBox('Pluto'));
      await filterSeries(tester, 'mon');
      await tapInForm(tester, seriesBox('Monster'));
      await filterSeries(tester, '');

      bool ticked(String name) =>
          tester.widget<CheckboxListTile>(seriesBox(name)).value!;
      expect(ticked('Berserk'), isTrue, reason: 'hidden, never touched');
      expect(ticked('Monster'), isFalse);
      expect(ticked('Pluto'), isTrue);
      await save(tester);

      expect(server.changes, [
        'PUT /api/v1/libraries/1/series/6',
        'DELETE /api/v1/libraries/1/series/5',
      ]);
    },
  );

  testWidgets(
    'the cover choice offers every ticked series, those the field hides too',
    (tester) async {
      final server = coveredServer();
      await openManga(tester, server);
      await filterSeries(tester, 'pluto');

      await openCoverChoice(tester);

      expect(cardNamed('Berserk'), findsOneWidget, reason: 'ticked, hidden');
      expect(cardNamed('Pluto'), findsNothing, reason: 'shown, not ticked');
    },
  );

  testWidgets('Automatic resets a library\'s cover with DELETE', (
    tester,
  ) async {
    final server = coveredServer();
    await openManga(tester, server);

    await openCoverChoice(tester);
    await tester.tap(cardNamed(english.text('manage.cover_automatic')));
    await tester.pumpAndSettle();
    await save(tester);

    expect(server.changes, ['DELETE /api/v1/libraries/1/cover']);
  });

  testWidgets('saving drops the library\'s cached cover, and no other', (
    tester,
  ) async {
    final server = coveredServer();
    server.covers.add('/api/v1/covers/library/1');
    final session = await signedInSession(server.fake);
    final [manga, berserk] = (await tester.runAsync(
      () => cachedCovers(session, [
        (CoverKind.library, 1),
        (CoverKind.series, 4),
      ]),
    ))!;
    expect([manga, berserk].every(isCached), isTrue);
    await openManga(tester, server);

    await tapInForm(tester, seriesBox('Monster'));
    await tester.pump();
    await save(tester);

    expect(isCached(manga), isFalse, reason: 'its series decide it');
    expect(isCached(berserk), isTrue);
  });

  ManageServer mangaServer({
    bool sensitive = false,
    bool adultMetadata = false,
    bool knowsSensitive = true,
  }) => ManageServer(
    libraries: [
      libraryJson(
        1,
        'Manga',
        type: 'manga',
        sensitive: sensitive,
        adultMetadata: adultMetadata,
        metadataProvider: 'anilist',
      ),
    ],
    series: [
      seriesJson(4, 'Berserk', libraryIds: [1]),
    ],
    knowsSensitive: knowsSensitive,
  );

  Finder sensitiveSwitch() =>
      find.widgetWithText(SwitchListTile, english.text('manage.sensitive'));

  Finder adultSwitch() => find.widgetWithText(
    SwitchListTile,
    english.text('manage.adult_metadata'),
  );

  Finder fetchButton() => find.widgetWithText(
    OutlinedButton,
    english.text('manage.fetch_metadata'),
  );

  Finder rematchButton() => find.widgetWithText(
    OutlinedButton,
    english.text('manage.rematch_metadata'),
  );

  testWidgets(
    'a new library has neither the sensitive and adult switches nor the fetch and re-match buttons',
    (tester) async {
      await openLibraries(tester, mangaServer());

      await newLibrary(tester, 'Comics');

      expect(sensitiveSwitch(), findsNothing);
      expect(adultSwitch(), findsNothing);
      expect(fetchButton(), findsNothing);
      expect(rematchButton(), findsNothing);
    },
  );

  /// A music library as the server answers it: books adds none of its fields.
  Map<String, Object?> musicLibrary() => {
    'id': 2,
    'name': 'Records',
    'library_type': 'music',
    'description': null,
    'is_sensitive': false,
  };

  testWidgets(
    "a music library's form has none of books' parts, and saving sends only what changed",
    (tester) async {
      final server = ManageServer(
        libraries: [musicLibrary()],
        series: [seriesJson(4, 'Berserk')],
      );
      await openLibraries(tester, server);
      await tester.tap(find.text('Records'));
      await tester.pumpAndSettle();

      expect(find.text(english.text('manage.type_music')), findsOneWidget);
      expect(sensitiveSwitch(), findsOneWidget);
      expect(adultSwitch(), findsNothing);
      expect(fetchButton(), findsNothing);
      expect(rematchButton(), findsNothing);
      expect(find.byType(CoverField), findsNothing);
      expect(find.text(english.text('manage.library_series')), findsNothing);
      expect(seriesBox('Berserk'), findsNothing);

      await tester.enterText(field('manage.name'), 'Vinyl');
      await save(tester);

      expect(server.changes, ['PATCH /api/v1/libraries/2 {"name":"Vinyl"}']);
    },
  );

  testWidgets(
    'a new library turned to music before saving takes none of the series ticked for it',
    (tester) async {
      final server = ManageServer(series: [seriesJson(4, 'Berserk')]);
      await openLibraries(tester, server);
      await newLibrary(tester, 'Records');
      await tapInForm(tester, seriesBox('Berserk'));
      await tester.pump();

      await tester.scrollUntilVisible(
        find.text(english.text('manage.type_books')),
        -100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text(english.text('manage.type_books')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('manage.type_music')).last);
      await tester.pumpAndSettle();
      await save(tester);

      expect(server.changes, [
        'POST /api/v1/libraries {"name":"Records","library_type":"music","description":null}',
      ]);
    },
  );

  testWidgets(
    "with books switched off, only music is on offer and books' series aren't asked for",
    (tester) async {
      final server = ManageServer(
        modules: const {'books': false, 'music': true, 'video': true},
      );
      await openLibraries(tester, server, followModules: true);
      await newLibrary(tester, 'Records');

      expect(find.text(english.text('manage.type_music')), findsOneWidget);
      await tester.tap(find.text(english.text('manage.type_music')));
      await tester.pumpAndSettle();
      expect(find.text(english.text('manage.type_books')), findsNothing);
      await tester.tap(find.text(english.text('manage.type_music')).last);
      await tester.pumpAndSettle();
      await save(tester);

      expect(
        server.fake.requests.where((r) => r.url.path == '/api/v1/series'),
        isEmpty,
      );
      expect(server.changes, [
        'POST /api/v1/libraries {"name":"Records","library_type":"music","description":null}',
      ]);
    },
  );

  testWidgets('music is left out of the types while it is switched off', (
    tester,
  ) async {
    final server = ManageServer(
      modules: const {'books': true, 'music': false, 'video': true},
    );
    await openLibraries(tester, server, followModules: true);
    await newLibrary(tester, 'Comics');

    await tester.tap(find.text(english.text('manage.type_books')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('manage.type_manga')), findsWidgets);
    expect(find.text(english.text('manage.type_music')), findsNothing);
  });

  testWidgets('reports are offered only to a library that holds them', (
    tester,
  ) async {
    final server = ManageServer(
      libraries: [
        libraryJson(1, 'Novels'),
        libraryJson(2, 'Notes', type: 'reports'),
      ],
    );
    Future<void> openTypes(String shown) async {
      await tester.tap(find.text(english.text(shown)));
      await tester.pumpAndSettle();
    }

    await openLibraries(tester, server);
    await newLibrary(tester, 'More notes');
    await openTypes('manage.type_books');
    expect(find.text(english.text('manage.type_photos')), findsWidgets);
    expect(find.text(english.text('manage.type_reports')), findsNothing);
    await tester.tap(find.text(english.text('manage.type_photos')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    await openTypes('manage.type_reports');
    await tester.tap(find.text(english.text('manage.type_photos')).last);
    await tester.pumpAndSettle();
    await openTypes('manage.type_photos');
    expect(
      find.text(english.text('manage.type_reports')),
      findsWidgets,
      reason: 'the way back to what it is',
    );
  });

  testWidgets('manga can be picked as a new library\'s type', (tester) async {
    final server = mangaServer();
    await openLibraries(tester, server);
    await newLibrary(tester, 'More manga');

    await tester.tap(find.text(english.text('manage.type_books')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('manage.type_manga')).last);
    await tester.pumpAndSettle();
    await save(tester);

    expect(server.changes, [
      'POST /api/v1/libraries {"name":"More manga","library_type":"manga","description":null}',
    ]);
  });

  testWidgets(
    'the adult switch shows the library\'s setting and is saved with the form',
    (tester) async {
      final server = mangaServer();
      await openManga(tester, server);
      expect(tester.widget<SwitchListTile>(adultSwitch()).value, isFalse);

      await tapInForm(tester, adultSwitch());
      await tester.pump();
      expect(server.changes, isEmpty, reason: 'nothing is sent before Save');
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/libraries/1 {"adult_metadata":true}',
      ]);
    },
  );

  testWidgets(
    'an adult switch turned off again is sent as false, and an unchanged one not at all',
    (tester) async {
      final server = mangaServer(adultMetadata: true);
      await openManga(tester, server);
      expect(tester.widget<SwitchListTile>(adultSwitch()).value, isTrue);

      await tester.enterText(field('manage.name'), 'Manga!');
      await save(tester);
      await tester.tap(find.text('Manga!'));
      await tester.pumpAndSettle();
      await tapInForm(tester, adultSwitch());
      await tester.pump();
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/libraries/1 {"name":"Manga!"}',
        'PATCH /api/v1/libraries/1 {"adult_metadata":false}',
      ]);
    },
  );

  testWidgets(
    "the Sensitive switch shows the library's flag with its note, and is saved with the form",
    (tester) async {
      final server = mangaServer();
      await openManga(tester, server);
      expect(tester.widget<SwitchListTile>(sensitiveSwitch()).value, isFalse);
      expect(
        find.descendant(
          of: sensitiveSwitch(),
          matching: find.text(english.text('manage.sensitive_help')),
        ),
        findsOneWidget,
      );

      await tapInForm(tester, sensitiveSwitch());
      await tester.pump();
      expect(server.changes, isEmpty, reason: 'nothing is sent before Save');
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/libraries/1 {"is_sensitive":true}',
      ]);
    },
  );

  testWidgets(
    'a Sensitive switch turned off again is sent as false, and an unchanged one not at all',
    (tester) async {
      final server = mangaServer(sensitive: true);
      await openManga(tester, server);
      expect(tester.widget<SwitchListTile>(sensitiveSwitch()).value, isTrue);

      await tester.enterText(field('manage.name'), 'Manga!');
      await save(tester);
      await tester.tap(find.text('Manga!'));
      await tester.pumpAndSettle();
      await tapInForm(tester, sensitiveSwitch());
      await tester.pump();
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/libraries/1 {"name":"Manga!"}',
        'PATCH /api/v1/libraries/1 {"is_sensitive":false}',
      ]);
    },
  );

  testWidgets(
    'a server from before the flag shows no Sensitive switch and is sent none',
    (tester) async {
      final server = mangaServer(knowsSensitive: false);
      await openManga(tester, server);

      expect(adultSwitch(), findsOneWidget, reason: 'the form is there');
      expect(sensitiveSwitch(), findsNothing);
      await tester.enterText(field('manage.name'), 'Manga!');
      await save(tester);

      expect(server.changes, ['PATCH /api/v1/libraries/1 {"name":"Manga!"}']);
    },
  );

  testWidgets(
    'Fetch details online starts the library\'s pass, says so, and leaves the form open',
    (tester) async {
      final server = mangaServer();
      await openManga(tester, server);

      await tapInForm(tester, fetchButton());
      await tester.pumpAndSettle();

      expect(server.changes, ['POST /api/v1/libraries/1/metadata/scan']);
      expect(
        find.text(english.text('manage.fetch_metadata_started')),
        findsOneWidget,
      );
      expect(find.text(english.text('manage.edit_library')), findsOneWidget);
    },
  );

  testWidgets('a refused fetch says why, and the form stays', (tester) async {
    final server = mangaServer()
      ..refuse = (request) => request.url.path.endsWith('/metadata/scan')
          ? jsonAnswer({'error': 'metadata_scan_in_progress'}, 409)
          : null;
    await openManga(tester, server);

    await tapInForm(tester, fetchButton());
    await tester.pumpAndSettle();

    expect(
      find.text(english.text('errors.metadata_scan_in_progress')),
      findsOneWidget,
    );
    expect(
      find.text(english.text('manage.fetch_metadata_started')),
      findsNothing,
    );
    expect(find.text(english.text('manage.edit_library')), findsOneWidget);
  });

  testWidgets(
    'a fetch refused for a sensitive library says the library is, not a series',
    (tester) async {
      final server = mangaServer()
        ..refuse = (request) => request.url.path.endsWith('/metadata/scan')
            ? jsonAnswer({'error': 'sensitive_item'}, 409)
            : null;
      await openManga(tester, server);

      await tapInForm(tester, fetchButton());
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('manage.library_sensitive_refused')),
        findsOneWidget,
      );
      expect(find.text(english.text('errors.sensitive_item')), findsNothing);
      expect(find.text(english.text('manage.edit_library')), findsOneWidget);
    },
  );

  /// The dialog that confirms a re-match, found by its explanation.
  Finder rematchDialog() => find.widgetWithText(
    AlertDialog,
    english.text('manage.rematch_metadata_explanation'),
  );

  testWidgets(
    'Re-match details online asks first, and a cancel sends nothing',
    (tester) async {
      final server = mangaServer();
      await openManga(tester, server);

      await tapInForm(tester, rematchButton());
      await tester.pumpAndSettle();

      expect(rematchDialog(), findsOneWidget);
      await tester.tap(find.text(english.text('manage.cancel')));
      await tester.pumpAndSettle();

      expect(rematchDialog(), findsNothing);
      expect(server.changes, isEmpty);
      expect(
        find.text(english.text('manage.rematch_metadata_started')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'a confirmed re-match starts the library\'s re-match, says so, and leaves the form open',
    (tester) async {
      final server = mangaServer();
      await openManga(tester, server);

      await tapInForm(tester, rematchButton());
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          english.text('manage.rematch_metadata_confirm'),
        ),
      );
      await tester.pumpAndSettle();

      expect(server.changes, ['POST /api/v1/libraries/1/metadata/rematch']);
      expect(
        find.text(english.text('manage.rematch_metadata_started')),
        findsOneWidget,
      );
      expect(find.text(english.text('manage.edit_library')), findsOneWidget);
    },
  );

  testWidgets('a refused re-match says why, and the form stays', (
    tester,
  ) async {
    final server = mangaServer()
      ..refuse = (request) => request.url.path.endsWith('/metadata/rematch')
          ? jsonAnswer({'error': 'sensitive_item'}, 409)
          : null;
    await openManga(tester, server);

    await tapInForm(tester, rematchButton());
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(
        FilledButton,
        english.text('manage.rematch_metadata_confirm'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(english.text('manage.library_sensitive_refused')),
      findsOneWidget,
    );
    expect(
      find.text(english.text('errors.sensitive_item')),
      findsNothing,
      reason: 'its text speaks of a series',
    );
    expect(
      find.text(english.text('manage.rematch_metadata_started')),
      findsNothing,
    );
    expect(find.text(english.text('manage.edit_library')), findsOneWidget);
  });

  Finder sourcePicker() => find.widgetWithText(
    DropdownButtonFormField<String>,
    english.text('manage.metadata_provider'),
  );

  /// The source the form's picker holds.
  String? pickedSource(WidgetTester tester) =>
      tester.state<FormFieldState<String>>(sourcePicker()).value;

  Future<void> pickInForm(
    WidgetTester tester,
    Finder field,
    String text,
  ) async {
    await tapInForm(tester, field);
    await tester.pumpAndSettle();
    // The list of types is longer than the screen.
    await tester.ensureVisible(find.text(text).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a saved library offers its type\'s sources, its own picked, one without its key marked',
    (tester) async {
      final server = ManageServer(
        libraries: [
          libraryJson(
            1,
            'Funnies',
            type: 'comics',
            metadataProvider: 'wikidata',
          ),
        ],
      );
      await openLibraries(tester, server);
      await tester.tap(find.text('Funnies'));
      await tester.pumpAndSettle();

      expect(pickedSource(tester), 'wikidata');
      expect(
        find.text(english.text('manage.metadata_provider_help')),
        findsOneWidget,
      );
      await tapInForm(tester, sourcePicker());
      await tester.pumpAndSettle();

      expect(
        find.text(
          english.text('manage.metadata_provider_no_key', {
            'provider': 'Metron',
          }),
        ),
        findsOneWidget,
      );
      expect(find.text('Comic Vine'), findsOneWidget, reason: 'its key is set');
      expect(find.text('AniList'), findsNothing, reason: 'no comics source');
    },
  );

  testWidgets('a source picked is sent with the form, and only then', (
    tester,
  ) async {
    final server = mangaServer();
    await openManga(tester, server);
    expect(pickedSource(tester), 'anilist');

    await pickInForm(tester, sourcePicker(), 'MangaDex');
    expect(server.changes, isEmpty, reason: 'nothing is sent before Save');
    await save(tester);

    expect(server.changes, [
      'PATCH /api/v1/libraries/1 {"metadata_provider":"mangadex"}',
    ]);
  });

  testWidgets(
    'a new type offers its own sources, its default first, and sends no source unless one is picked',
    (tester) async {
      final server = mangaServer();
      await openManga(tester, server);
      final typeField = find.widgetWithText(
        DropdownButtonFormField<LibraryType>,
        english.text('manage.type'),
      );

      await pickInForm(tester, typeField, english.text('manage.type_books'));

      expect(pickedSource(tester), 'openlibrary');
      await save(tester);
      expect(server.changes, [
        'PATCH /api/v1/libraries/1 {"library_type":"books"}',
      ], reason: 'the server drops a source the new type lacks by itself');
    },
  );

  testWidgets(
    'a type no source covers, and a new library, have no source to pick',
    (tester) async {
      final server = ManageServer(
        libraries: [libraryJson(1, 'Papers', type: 'documents')],
      );
      await openLibraries(tester, server);
      await tester.tap(find.text('Papers'));
      await tester.pumpAndSettle();

      expect(adultSwitch(), findsOneWidget, reason: 'the form is there');
      expect(sourcePicker(), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await newLibrary(tester, 'More manga');
      expect(sourcePicker(), findsNothing);
    },
  );

  testWidgets(
    'a library of movies has no source to pick, though one serves its type',
    (tester) async {
      final server = ManageServer(
        libraries: [libraryJson(1, 'Films', type: 'movies')],
      );
      await openLibraries(tester, server);
      await tester.tap(find.text('Films'));
      await tester.pumpAndSettle();

      expect(field('manage.description'), findsOneWidget);
      expect(
        server.providers.any((one) => one['name'] == 'tmdb'),
        isTrue,
        reason: 'the server offers it',
      );
      expect(sourcePicker(), findsNothing);
    },
  );

  testWidgets('a server from before the choice has no source to pick', (
    tester,
  ) async {
    final older = mangaServer()
      ..refuse = (request) =>
          request.url.path == '/api/v1/metadata/providers' ? notFound() : null;
    await openManga(tester, older);

    expect(adultSwitch(), findsOneWidget, reason: 'the form is there');
    expect(sourcePicker(), findsNothing);
  });

  testWidgets(
    'a list of sources that fails for another reason fails the form',
    (tester) async {
      final failing = mangaServer()
        ..refuse = (request) => request.url.path == '/api/v1/metadata/providers'
            ? jsonAnswer({'error': 'internal_error'}, 500)
            : null;
      await openManga(tester, failing);

      expect(find.text(english.text('errors.internal_error')), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, english.text('manage.reload')),
        findsOneWidget,
      );
    },
  );
}
