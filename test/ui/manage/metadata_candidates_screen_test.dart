import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/cover_cache.dart';
import '../../support/fake_server.dart';
import '../../support/manage_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// Starts the app signed in as an admin, opens [name] from Manage's list of series, and from its
  /// form the search of its online source.
  Future<void> openSearch(
    WidgetTester tester,
    ManageServer server,
    String name,
  ) async {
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
    await tester.tap(find.text(english.text('manage.series')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(OutlinedButton, english.text('manage.find_metadata')),
    );
    await tester.pumpAndSettle();
  }

  /// What each search asked the server for, in order.
  List<String?> searches(ManageServer server) => [
    for (final request in server.fake.requests)
      if (request.url.path.endsWith('/metadata/candidates'))
        request.url.queryParameters['query'],
  ];

  /// [text] on a found entry's card, not in the search field.
  Finder onCard(String text) =>
      find.descendant(of: find.byType(Card), matching: find.text(text));

  Finder searchField() =>
      find.widgetWithText(TextField, english.text('manage.metadata_search'));

  ManageServer berserkServer({Set<String> covers = const {}}) => ManageServer(
    covers: covers,
    libraries: [
      libraryJson(1, 'Manga', type: 'manga'),
      libraryJson(2, 'Other'),
    ],
    series: [
      seriesJson(4, 'Berserk', libraryIds: [1]),
      seriesJson(5, 'Monster', libraryIds: [2]),
    ],
    candidates: {
      'Berserk': [
        candidateJson(
          '30002',
          'Berserk',
          startYear: 1989,
          authors: ['Kentarou Miura', 'Studio Gaga'],
          description: 'His name is Guts, the Black Swordsman.',
          exactMatch: true,
        ),
        candidateJson(
          '36408',
          'Berserk: The Prototype',
          startYear: 1988,
          endYear: 1988,
        ),
        candidateJson('1', 'Berserk Max', startYear: 1999, endYear: 2007),
      ],
    },
  );

  testWidgets(
    'the search starts with the series\' name and shows each entry it found',
    (tester) async {
      final server = berserkServer();

      await openSearch(tester, server, 'Berserk');

      expect(find.text(english.text('manage.find_metadata')), findsOneWidget);
      expect(searches(server), ['Berserk']);
      expect(onCard('Berserk'), findsOneWidget);
      expect(
        onCard(english.text('browse.year_from', {'start': '1989'})),
        findsOneWidget,
      );
      expect(onCard('Kentarou Miura, Studio Gaga'), findsOneWidget);
      expect(onCard('His name is Guts, the Black Swordsman.'), findsOneWidget);
      expect(
        onCard(english.text('manage.exact_match')),
        findsOneWidget,
        reason: 'only on the entry whose title is the query',
      );
      expect(onCard('Berserk: The Prototype'), findsOneWidget);
      expect(onCard('1988'), findsOneWidget, reason: 'one year, written once');
      expect(
        onCard(english.text('browse.years', {'start': '1999', 'end': '2007'})),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a new search sends what was typed, and one that finds nothing says so',
    (tester) async {
      final server = berserkServer();
      await openSearch(tester, server, 'Berserk');

      await tester.enterText(searchField(), 'Berserk 2');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(searches(server), ['Berserk', 'Berserk 2']);
      expect(find.text(english.text('manage.metadata_empty')), findsOneWidget);
      expect(find.byType(Card), findsNothing);

      await tester.enterText(searchField(), 'Berserk');
      await tester.tap(find.byTooltip(english.text('manage.metadata_search')));
      await tester.pumpAndSettle();

      expect(searches(server), ['Berserk', 'Berserk 2', 'Berserk']);
      expect(find.byType(Card), findsNWidgets(3));
    },
  );

  testWidgets('a refused search says why, in place of the entries', (
    tester,
  ) async {
    final server = berserkServer()
      ..refuse = (request) => request.url.path.endsWith('/metadata/candidates')
          ? jsonAnswer({'error': 'sensitive_item'}, 409)
          : null;

    await openSearch(tester, server, 'Berserk');

    expect(find.text(english.text('errors.sensitive_item')), findsOneWidget);
    expect(find.byType(Card), findsNothing);
    expect(
      find.text(english.text('manage.metadata_empty')),
      findsNothing,
      reason: 'it found nothing because it wasn\'t asked',
    );
  });

  testWidgets('a refused search takes away what the search before found', (
    tester,
  ) async {
    final server = berserkServer();
    await openSearch(tester, server, 'Berserk');
    expect(find.byType(Card), findsNWidgets(3));
    server.refuse = (request) =>
        request.url.path.endsWith('/metadata/candidates')
        ? jsonAnswer({'error': 'provider_unavailable'}, 502)
        : null;

    await tester.enterText(searchField(), 'Berserk Max');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(
      find.text(english.text('errors.provider_unavailable')),
      findsOneWidget,
    );
    expect(
      find.byType(Card),
      findsNothing,
      reason: 'they were found for another search',
    );
  });

  Future<void> pick(WidgetTester tester, String title) async {
    await tester.tap(onCard(title));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'using an entry asks, matches the series to it, and closes the search and the form',
    (tester) async {
      final server = berserkServer();
      await openSearch(tester, server, 'Berserk');

      await pick(tester, 'Berserk');
      expect(
        find.text(
          english.text('manage.use_metadata_question', {'title': 'Berserk'}),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.use_metadata')),
      );
      await tester.pumpAndSettle();

      expect(server.changes, [
        // The entry's id is the searched source's, whatever the series' own is by now.
        'PUT /api/v1/series/4/metadata_source {"external_id":"30002","provider":"anilist"}',
      ]);
      expect(find.text(english.text('manage.find_metadata')), findsNothing);
      expect(find.text(english.text('manage.edit_series')), findsNothing);
      expect(
        find.widgetWithText(ListTile, 'Berserk'),
        findsOneWidget,
        reason: 'back on the list of series',
      );
    },
  );

  testWidgets('a cancelled use sends nothing and keeps the search open', (
    tester,
  ) async {
    final server = berserkServer();
    await openSearch(tester, server, 'Berserk');

    await pick(tester, 'Berserk: The Prototype');
    await tester.tap(
      find.widgetWithText(TextButton, english.text('manage.cancel')),
    );
    await tester.pumpAndSettle();

    expect(server.changes, isEmpty);
    expect(onCard('Berserk: The Prototype'), findsOneWidget);
  });

  testWidgets(
    'a refused use keeps the search and its entries open and says why',
    (tester) async {
      final server = berserkServer()
        ..refuse = (request) => request.method == 'PUT'
            ? jsonAnswer({'error': 'candidate_not_found'}, 404)
            : null;
      await openSearch(tester, server, 'Berserk');

      await pick(tester, 'Berserk');
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.use_metadata')),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('errors.candidate_not_found')),
        findsOneWidget,
      );
      expect(find.byType(Card), findsNWidgets(3));
      expect(find.text(english.text('manage.find_metadata')), findsOneWidget);
    },
  );

  /// Whether the image cache holds no picture of the cover at [path], cached under [key], from
  /// before the series was matched: it was dropped, and at most fetched again since.
  bool noneFromBeforeTheMatch(ManageServer server, Object key, String path) {
    if (!isCached(key)) {
      return true;
    }
    final requests = [
      for (final request in server.fake.requests)
        '${request.method} ${request.url.path}',
    ];
    return requests.lastIndexOf('GET $path') >
        requests.indexOf('PUT /api/v1/series/4/metadata_source');
  }

  testWidgets(
    'using an entry drops the cached covers of the series and of its libraries, and no others',
    (tester) async {
      final server = berserkServer(
        covers: {
          '/api/v1/covers/series/4',
          '/api/v1/covers/library/1',
          '/api/v1/covers/series/5',
          '/api/v1/covers/library/2',
        },
      );
      final session = await signedInSession(server.fake);
      final [berserk, manga, monster, other] = (await tester.runAsync(
        () => cachedCovers(session, [
          (CoverKind.series, 4),
          (CoverKind.library, 1),
          (CoverKind.series, 5),
          (CoverKind.library, 2),
        ]),
      ))!;
      expect([berserk, manga, monster, other].every(isCached), isTrue);
      await openSearch(tester, server, 'Berserk');

      await pick(tester, 'Berserk');
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.use_metadata')),
      );
      await tester.pumpAndSettle();

      // The form shows the series' cover again for a moment as the search closes, which may fetch
      // the new one before the form closes too.
      expect(
        noneFromBeforeTheMatch(server, berserk, '/api/v1/covers/series/4'),
        isTrue,
        reason: 'it shows the new cover',
      );
      expect(
        noneFromBeforeTheMatch(server, manga, '/api/v1/covers/library/1'),
        isTrue,
        reason: 'it may fall back to Berserk',
      );
      expect(isCached(monster), isTrue);
      expect(isCached(other), isTrue);
    },
  );

  testWidgets('an entry\'s cover is loaded only from an https address', (
    tester,
  ) async {
    final server = ManageServer(
      series: [seriesJson(4, 'Berserk')],
      candidates: {
        'Berserk': [
          candidateJson(
            '1',
            'Secure',
            coverUrl: 'https://s4.anilist.co/file/bx1.jpg',
          ),
          candidateJson(
            '2',
            'Plain',
            coverUrl: 'http://s4.anilist.co/file/bx2.jpg',
          ),
          candidateJson('3', 'None'),
        ],
      },
    );

    await openSearch(tester, server, 'Berserk');

    final loaded = [
      for (final image in tester.widgetList<Image>(find.byType(Image)))
        if (image.image case ResizeImage(
          imageProvider: NetworkImage(:final url),
        ))
          url,
    ];
    expect(loaded, ['https://s4.anilist.co/file/bx1.jpg']);
    expect(find.byType(Card), findsNWidgets(3));
  });

  Finder sourcePicker() => find.widgetWithText(
    DropdownButtonFormField<String>,
    english.text('manage.metadata_provider'),
  );

  /// What each search asked the server for: its source and query.
  List<(String?, String?)> sourceSearches(ManageServer server) => [
    for (final request in server.fake.requests)
      if (request.url.path.endsWith('/metadata/candidates'))
        (
          request.url.queryParameters['provider'],
          request.url.queryParameters['query'],
        ),
  ];

  ManageServer severalSources() => ManageServer(
    libraries: [libraryJson(1, 'Manga', type: 'manga')],
    series: [
      seriesJson(4, 'Berserk', libraryIds: [1]),
    ],
    seriesProviders: const ['anilist', 'mangadex', 'mangaupdates', 'wikidata'],
    candidates: {
      'Berserk': [candidateJson('30002', 'Berserk', exactMatch: true)],
      'mangadex:Berserk': [
        candidateJson(
          '801513ba',
          'Berserk',
          description: 'Guts, known as the Black Swordsman.',
          exactMatch: true,
        ),
      ],
      'mangadex:Berserk Max': [candidateJson('42', 'Berserk Max')],
    },
  );

  testWidgets(
    'a series with several sources offers them, its own shown, and another searched when picked',
    (tester) async {
      final server = severalSources();
      await openSearch(tester, server, 'Berserk');

      expect(
        tester.state<FormFieldState<String>>(sourcePicker()).value,
        'anilist',
      );
      await tester.tap(sourcePicker());
      await tester.pumpAndSettle();
      for (final name in ['MangaDex', 'MangaUpdates', 'Wikidata']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      await tester.tap(find.text('MangaDex'));
      await tester.pumpAndSettle();

      expect(sourceSearches(server), [
        (null, 'Berserk'),
        ('mangadex', 'Berserk'),
      ], reason: 'the first asks the series\' own source');
      expect(onCard('Guts, known as the Black Swordsman.'), findsOneWidget);

      await tester.enterText(searchField(), 'Berserk Max');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(sourceSearches(server).last, (
        'mangadex',
        'Berserk Max',
      ), reason: 'a new search keeps the source picked');
      expect(onCard('Berserk Max'), findsOneWidget);
    },
  );

  testWidgets('using an entry of a source picked names that source', (
    tester,
  ) async {
    final server = severalSources();
    await openSearch(tester, server, 'Berserk');
    await tester.tap(sourcePicker());
    await tester.pumpAndSettle();
    await tester.tap(find.text('MangaDex'));
    await tester.pumpAndSettle();

    await pick(tester, 'Berserk');
    await tester.tap(
      find.widgetWithText(FilledButton, english.text('manage.use_metadata')),
    );
    await tester.pumpAndSettle();

    expect(server.changes, [
      'PUT /api/v1/series/4/metadata_source {"external_id":"801513ba","provider":"mangadex"}',
    ]);
  });

  testWidgets('a series with one source has no source to pick', (tester) async {
    await openSearch(tester, berserkServer(), 'Berserk');

    expect(onCard('Berserk'), findsOneWidget);
    expect(sourcePicker(), findsNothing);
  });

  testWidgets(
    'a source that refuses says why, and the picker stays to pick another',
    (tester) async {
      final server = severalSources()
        ..refuse = (request) =>
            request.url.queryParameters['provider'] == 'wikidata'
            ? jsonAnswer({'error': 'provider_unavailable'}, 502)
            : null;
      await openSearch(tester, server, 'Berserk');
      await tester.tap(sourcePicker());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wikidata'));
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('errors.provider_unavailable')),
        findsOneWidget,
      );
      expect(find.byType(Card), findsNothing);
      await tester.tap(sourcePicker());
      await tester.pumpAndSettle();
      await tester.tap(find.text('MangaDex').last);
      await tester.pumpAndSettle();

      expect(onCard('Guts, known as the Black Swordsman.'), findsOneWidget);
    },
  );
}
