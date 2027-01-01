import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/metadata_contact_screen.dart';
import 'package:bookserver/ui/manage/provider_key_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/manage_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// Starts the app signed in as an admin, knowing the server's modules, and opens Manage's list
  /// of online sources.
  Future<void> openSources(WidgetTester tester, ManageServer server) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server.fake,
      followAccount: true,
      followModules: true,
    );
    await tester.pumpAndSettle();
    await chooseInUserMenu(tester, english, 'menu.manage');
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('manage.online_sources')));
    await tester.pumpAndSettle();
  }

  /// The list's row of the source [name].
  Finder row(String name) => find.widgetWithText(ListTile, name);

  Finder rowSays(String name, String text) =>
      find.descendant(of: row(name), matching: find.textContaining(text));

  Future<void> save(WidgetTester tester) async {
    await tester.tap(
      find.widgetWithText(TextButton, english.text('manage.save')),
    );
    await tester.pumpAndSettle();
  }

  Finder keyField() =>
      find.widgetWithText(TextField, english.text('manage.provider_key'));

  testWidgets(
    'Manage lists every source with its library types, a keyed one with whether its key is set',
    (tester) async {
      await openSources(tester, ManageServer());

      expect(
        rowSays(
          'AniList',
          english.text('manage.source_types', {'types': 'Manga'}),
        ),
        findsOneWidget,
      );
      expect(
        rowSays('Metron', english.text('manage.key_missing')),
        findsOneWidget,
      );
      expect(
        rowSays('Comic Vine', english.text('manage.key_set')),
        findsOneWidget,
      );
      expect(
        rowSays('AniList', english.text('manage.key_missing')),
        findsNothing,
        reason: 'a source without keys says nothing about one',
      );

      await tester.tap(row('AniList'));
      await tester.pumpAndSettle();
      expect(
        find.byType(ProviderKeyScreen),
        findsNothing,
        reason: 'it has no key to set',
      );

      await tester.scrollUntilVisible(row('Wikidata'), 100);
      expect(
        rowSays(
          'Wikidata',
          english.text('manage.source_types', {
            'types': 'Books, Comics, Manga',
          }),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'setting a key sends it as typed, closes the screen, and the list then says it is set',
    (tester) async {
      final server = ManageServer();
      await openSources(tester, server);
      await tester.tap(row('Metron'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, english.text('manage.save')),
            )
            .onPressed,
        isNull,
        reason: 'nothing typed yet',
      );
      expect(
        find.widgetWithText(OutlinedButton, english.text('manage.remove_key')),
        findsNothing,
        reason: 'no key to remove',
      );
      await tester.enterText(keyField(), ' m-token ');
      await tester.pump();
      await save(tester);

      expect(server.changes, [
        'PUT /api/v1/metadata/providers/metron/key {"key":" m-token "}',
      ]);
      expect(find.byType(ProviderKeyScreen), findsNothing);
      expect(rowSays('Metron', english.text('manage.key_set')), findsOneWidget);
    },
  );

  testWidgets('a key the server refuses says why, and the screen stays', (
    tester,
  ) async {
    final server = ManageServer();
    await openSources(tester, server);
    await tester.tap(row('Metron'));
    await tester.pumpAndSettle();

    await tester.enterText(keyField(), 'schlüssel');
    await tester.pump();
    await save(tester);

    expect(
      find.text(english.text('errors.invalid_provider_key')),
      findsOneWidget,
    );
    expect(find.byType(ProviderKeyScreen), findsOneWidget);
  });

  testWidgets('removing a key asks first, and only Remove removes it', (
    tester,
  ) async {
    final server = ManageServer();
    await openSources(tester, server);
    await tester.tap(row('Comic Vine'));
    await tester.pumpAndSettle();
    final remove = find.widgetWithText(
      OutlinedButton,
      english.text('manage.remove_key'),
    );

    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(
      find.text(
        english.text('manage.remove_key_question', {'provider': 'Comic Vine'}),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text(english.text('manage.cancel')));
    await tester.pumpAndSettle();
    expect(server.changes, isEmpty);

    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, english.text('manage.remove')),
    );
    await tester.pumpAndSettle();

    expect(server.changes, ['DELETE /api/v1/metadata/providers/comicvine/key']);
    expect(
      rowSays('Comic Vine', english.text('manage.key_missing')),
      findsOneWidget,
    );
  });

  String contactName() => english.text('manage.contact');

  Finder contactRow() => row(contactName());

  Finder contactField() =>
      find.widgetWithText(TextField, english.text('manage.contact_field'));

  Finder removeContact() => find.widgetWithText(
    OutlinedButton,
    english.text('manage.remove_contact'),
  );

  testWidgets(
    'Your contact comes first, and says while there is none that lookups go slower',
    (tester) async {
      await openSources(tester, ManageServer());

      expect(
        rowSays(contactName(), english.text('manage.contact_none')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(contactRow()).dy,
        lessThan(tester.getTopLeft(row('AniList')).dy),
      );
    },
  );

  testWidgets(
    'setting a contact sends it as typed, closes the screen, and the list shows it as set in the app',
    (tester) async {
      final server = ManageServer();
      await openSources(tester, server);
      await tester.tap(contactRow());
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, english.text('manage.save')),
            )
            .onPressed,
        isNull,
        reason: 'nothing typed yet',
      );
      expect(removeContact(), findsNothing, reason: 'none to remove');
      expect(
        tester.widget<TextField>(contactField()).obscureText,
        isFalse,
        reason: 'a contact is no secret',
      );
      await tester.enterText(contactField(), ' alice@example.org ');
      await tester.pump();
      await save(tester);

      expect(server.changes, [
        'PUT /api/v1/metadata/contact {"contact":" alice@example.org "}',
      ]);
      expect(find.byType(MetadataContactScreen), findsNothing);
      expect(rowSays(contactName(), 'alice@example.org'), findsOneWidget);
      expect(
        rowSays(contactName(), english.text('manage.contact_from_app')),
        findsOneWidget,
      );
    },
  );

  testWidgets('a contact the server refuses says why, and the screen stays', (
    tester,
  ) async {
    final server = ManageServer();
    await openSources(tester, server);
    await tester.tap(contactRow());
    await tester.pumpAndSettle();

    await tester.enterText(contactField(), 'jörg@example.org');
    await tester.pump();
    await save(tester);

    expect(
      find.text(english.text('errors.invalid_metadata_contact')),
      findsOneWidget,
    );
    expect(find.byType(MetadataContactScreen), findsOneWidget);
    expect(server.appContact, isNull);
  });

  testWidgets(
    'the start-up setting\'s contact is shown with a note, the field starts empty, and there is nothing to remove',
    (tester) async {
      await openSources(
        tester,
        ManageServer(serverContact: 'server@example.org'),
      );
      expect(rowSays(contactName(), 'server@example.org'), findsOneWidget);
      expect(
        rowSays(contactName(), english.text('manage.contact_from_server')),
        findsOneWidget,
      );

      await tester.tap(contactRow());
      await tester.pumpAndSettle();

      expect(find.text('server@example.org'), findsOneWidget);
      expect(
        find.text(english.text('manage.contact_server_note')),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(contactField()).controller!.text, '');
      expect(removeContact(), findsNothing);
    },
  );

  testWidgets(
    'removing the app\'s contact asks first, and then the start-up setting\'s counts again',
    (tester) async {
      final server = ManageServer(
        serverContact: 'server@example.org',
        appContact: 'app@example.org',
      );
      await openSources(tester, server);
      await tester.tap(contactRow());
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(contactField()).controller!.text,
        'app@example.org',
        reason: 'the app\'s own starts in the field',
      );

      await tester.tap(removeContact());
      await tester.pumpAndSettle();
      expect(
        find.text(english.text('manage.remove_contact_question')),
        findsOneWidget,
      );
      await tester.tap(find.text(english.text('manage.cancel')));
      await tester.pumpAndSettle();
      expect(server.changes, isEmpty);

      await tester.tap(removeContact());
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.remove')),
      );
      await tester.pumpAndSettle();

      expect(server.changes, ['DELETE /api/v1/metadata/contact']);
      expect(rowSays(contactName(), 'server@example.org'), findsOneWidget);
      expect(
        rowSays(contactName(), english.text('manage.contact_from_server')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a server from before the contact lists its sources without a contact row',
    (tester) async {
      await openSources(tester, ManageServer(knowsContact: false));

      expect(contactRow(), findsNothing);
      expect(row('AniList'), findsOneWidget);
    },
  );

  /// The key screen of [source] alone, its links opened into [opened].
  Future<void> keyScreen(
    WidgetTester tester,
    MetadataProvider source,
    List<Uri> opened,
  ) async {
    final session = await signedInSession(ManageServer().fake);
    await pumpScreen(
      tester,
      catalog: english,
      screen: ProviderKeyScreen(
        session: session,
        source: source,
        openLink: (link) async {
          opened.add(link);
          return true;
        },
      ),
    );
  }

  MetadataProvider keyed(String name, {bool keySet = false}) =>
      MetadataProvider(
        name: name,
        libraryTypes: const [LibraryType.comics],
        needsKey: true,
        keySet: keySet,
      );

  testWidgets(
    'the key field hides what is typed, and Get a key opens where the source makes one',
    (tester) async {
      final opened = <Uri>[];
      await keyScreen(tester, keyed('metron'), opened);

      expect(tester.widget<TextField>(keyField()).obscureText, isTrue);
      expect(tester.widget<TextField>(keyField()).enableSuggestions, isFalse);
      await tester.tap(
        find.text(english.text('manage.get_key', {'provider': 'Metron'})),
      );

      expect(opened, [Uri.parse('https://metron.cloud/accounts/tokens/')]);
      expect(find.text(english.text('manage.comicvine_terms')), findsNothing);
    },
  );

  testWidgets(
    'Comic Vine\'s key screen says its API is for non-commercial use, and one set says how to replace it',
    (tester) async {
      final opened = <Uri>[];
      await keyScreen(tester, keyed('comicvine', keySet: true), opened);

      expect(find.text(english.text('manage.comicvine_terms')), findsOneWidget);
      expect(
        find.text(english.text('manage.provider_key_replace_help')),
        findsOneWidget,
      );
      await tester.tap(
        find.text(english.text('manage.get_key', {'provider': 'Comic Vine'})),
      );
      expect(opened, [Uri.parse('https://comicvine.gamespot.com/api/')]);
    },
  );

  group('MusicBrainz', () {
    const booksOff = {'books': false, 'music': true, 'video': false};

    Finder musicBrainzSays(String text) => rowSays('MusicBrainz', text);

    Finder fetchTile() =>
        find.widgetWithText(ListTile, english.text('music.fetch_details'));

    testWidgets('with books off, Manage lists the contact and MusicBrainz alone; its pass starts, shows how '
        'far it got, and how it ended', (tester) async {
      final server = ManageServer(
        modules: booksOff,
        appContact: 'admin@example.com',
      );
      await openSources(tester, server);

      expect(
        find.text(english.text('manage.contact')),
        findsOneWidget,
        reason: 'the contact is reachable without books',
      );
      expect(row('AniList'), findsNothing);
      expect(
        server.fake.requests.where(
          (request) => request.url.path == '/api/v1/metadata/providers',
        ),
        isEmpty,
      );
      expect(
        musicBrainzSays(
          english.text('manage.source_types', {
            'types': english.text('manage.type_music'),
          }),
        ),
        findsOneWidget,
      );
      expect(musicBrainzSays(english.text('music.pass_idle')), findsOneWidget);

      await tester.tap(fetchTile());
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('music.fetch_details_started')),
        findsOneWidget,
      );
      expect(
        musicBrainzSays(
          english.text('music.pass_progress', {'done': '0', 'albums': '3'}),
        ),
        findsOneWidget,
      );
      expect(tester.widget<ListTile>(fetchTile()).enabled, isFalse);

      server.albumPass = {
        'current': null,
        'last': finishedAlbumPassJson('completed', matched: 2, unmatched: 1),
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(
        musicBrainzSays(english.text('music.pass_completed')),
        findsOneWidget,
      );
      expect(
        musicBrainzSays(
          english.text('music.pass_counts', {
            'matched': '2',
            'unmatched': '1',
            'failed': '0',
          }),
        ),
        findsOneWidget,
      );
      expect(tester.widget<ListTile>(fetchTile()).enabled, isTrue);
    });

    testWidgets('a pass stopped by MusicBrainz says so', (tester) async {
      await openSources(
        tester,
        ManageServer(
          albumPass: {
            'current': null,
            'last': finishedAlbumPassJson(
              'provider_unavailable',
              matched: 1,
              failed: 6,
            ),
          },
        ),
      );

      expect(row('AniList'), findsOneWidget, reason: 'books is on');
      await tester.scrollUntilVisible(fetchTile(), 200);
      expect(
        musicBrainzSays(english.text('music.pass_provider_unavailable')),
        findsOneWidget,
      );
    });

    testWidgets('without a contact, starting the pass says one is needed', (
      tester,
    ) async {
      await openSources(tester, ManageServer(modules: booksOff));

      await tester.tap(fetchTile());
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('errors.metadata_contact_missing')),
        findsOneWidget,
      );
      expect(musicBrainzSays(english.text('music.pass_idle')), findsOneWidget);
    });

    testWidgets('with music off, MusicBrainz is not listed', (tester) async {
      final server = ManageServer(
        modules: const {'books': true, 'music': false, 'video': true},
      );
      await openSources(tester, server);

      expect(row('AniList'), findsOneWidget);
      expect(row('MusicBrainz'), findsNothing);
      expect(
        server.fake.requests.where(
          (request) => request.url.path.startsWith('/api/v1/music/'),
        ),
        isEmpty,
      );
    });
  });

  group('TMDB', () {
    const videoAlone = {'books': false, 'music': false, 'video': true};
    final keySet = [
      providerJson('tmdb', ['movies', 'shows'], needsKey: true, keySet: true),
    ];

    Finder tmdbSays(String text) => rowSays('TMDB', text);
    Finder tile(String key) => find.widgetWithText(ListTile, english.text(key));

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'with video alone on, TMDB is the only source, and without its key '
      'no pass starts',
      (tester) async {
        final server = ManageServer(modules: videoAlone);
        await openSources(tester, server);

        expect(row('AniList'), findsNothing);
        expect(row('MusicBrainz'), findsNothing);
        expect(
          find.text(english.text('manage.contact')),
          findsNothing,
          reason: 'TMDB asks for none',
        );
        expect(
          tmdbSays(
            english.text('manage.source_types', {'types': 'Movies, Shows'}),
          ),
          findsOneWidget,
        );
        expect(
          row('TVmaze'),
          findsNothing,
          reason: 'its switch stands under TMDB',
        );
        expect(tmdbSays(english.text('manage.key_missing')), findsOneWidget);
        expect(tmdbSays(english.text('media.pass_idle')), findsNothing);
        expect(
          tester.widget<ListTile>(tile('media.fetch_details')).enabled,
          isFalse,
        );
      },
    );

    testWidgets('its key is set like any other, and the pass the server starts '
        'then shows', (tester) async {
      final server = ManageServer(modules: videoAlone);
      await openSources(tester, server);
      await tap(tester, row('TMDB'));
      await tester.enterText(keyField(), 'k' * 32);
      await tester.pump();
      server.videoPass = {
        'current': {
          'started_at': 1,
          'titles': 12,
          'matched': 3,
          'unmatched': 1,
          'failed': 0,
        },
        'last': null,
      };
      await save(tester);

      expect(server.changes, [
        'PUT /api/v1/metadata/providers/tmdb/key {"key":"${'k' * 32}"}',
      ]);
      expect(tmdbSays(english.text('manage.key_set')), findsOneWidget);
      expect(
        tmdbSays(
          english.text('media.pass_progress', {'done': '4', 'titles': '12'}),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<ListTile>(tile('media.fetch_details')).enabled,
        isFalse,
        reason: 'one runs',
      );

      server.videoPass = {
        'current': null,
        'last': {
          'started_at': 1,
          'finished_at': 2,
          'outcome': 'completed',
          'titles': 12,
          'matched': 11,
          'unmatched': 1,
          'failed': 0,
        },
      };
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(tmdbSays(english.text('media.pass_completed')), findsOneWidget);
      expect(
        tmdbSays(
          english.text('media.pass_counts', {
            'matched': '11',
            'unmatched': '1',
            'failed': '0',
          }),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an admin starts the pass', (tester) async {
      final server = ManageServer(modules: videoAlone, providers: keySet);
      await openSources(tester, server);

      await tap(tester, tile('media.fetch_details'));

      expect(server.changes, ['POST /api/v1/video/metadata/scan']);
      expect(
        find.text(english.text('media.fetch_details_started')),
        findsOneWidget,
      );
      // Ends the timer that asks how the pass goes.
      server.videoPass = const {'current': null, 'last': null};
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('the language shows by its own name, and another is sent', (
      tester,
    ) async {
      final server = ManageServer(modules: videoAlone, providers: keySet);
      await openSources(tester, server);
      final language = tile('media.details_language');
      expect(
        find.descendant(of: language, matching: find.textContaining('English')),
        findsWidgets,
      );

      await tap(tester, language);
      await tap(tester, find.text('English'));
      expect(server.changes, isEmpty, reason: 'it is the language already');

      await tap(tester, language);
      await tap(tester, find.text('Deutsch'));
      expect(server.changes, [
        'PUT /api/v1/video/metadata/settings {"language":"de","tvmaze":false}',
      ]);
      expect(
        find.descendant(of: language, matching: find.textContaining('Deutsch')),
        findsOneWidget,
      );
    });

    testWidgets('TVmaze is off until an admin switches it on, and then a pass '
        'starts without a key', (tester) async {
      final server = ManageServer(modules: videoAlone);
      await openSources(tester, server);
      SwitchListTile tvmaze() => tester.widget(
        find.widgetWithText(
          SwitchListTile,
          english.text('media.tvmaze_switch'),
        ),
      );
      expect(tvmaze().value, isFalse);
      expect(find.text(english.text('media.tvmaze_help')), findsOneWidget);

      await tap(tester, find.text(english.text('media.tvmaze_switch')));
      expect(server.changes, [
        'PUT /api/v1/video/metadata/settings {"language":"en","tvmaze":true}',
      ]);
      expect(tvmaze().value, isTrue);

      await tap(tester, tile('media.fetch_details'));
      expect(server.changes.last, 'POST /api/v1/video/metadata/scan');

      await tap(tester, find.text(english.text('media.tvmaze_switch')));
      expect(tvmaze().value, isFalse);
      expect(
        tester.widget<ListTile>(tile('media.fetch_details')).enabled,
        isFalse,
      );
      // Ends the timer that asks how the pass goes.
      server.videoPass = const {'current': null, 'last': null};
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('another language leaves TVmaze on', (tester) async {
      final server = ManageServer(modules: videoAlone, providers: keySet)
        ..asksTvMaze = true;
      await openSources(tester, server);

      await tap(tester, tile('media.details_language'));
      await tap(tester, find.text('Deutsch'));

      expect(server.changes, [
        'PUT /api/v1/video/metadata/settings {"language":"de","tvmaze":true}',
      ]);
    });

    testWidgets('a refused switch stays as it was and says why', (
      tester,
    ) async {
      final server = ManageServer(modules: videoAlone)
        ..videoSettingsRefusal = 'internal_error';
      await openSources(tester, server);

      await tap(tester, find.text(english.text('media.tvmaze_switch')));

      expect(find.text(english.text('errors.internal_error')), findsOneWidget);
      final tvmaze = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(tvmaze.value, isFalse);
      expect(tvmaze.onChanged, isNotNull, reason: 'it can be tried again');
    });

    testWidgets('the titles without details: a tap finds one its entry, and it '
        'leaves the list', (tester) async {
      final server = ManageServer(
        modules: videoAlone,
        providers: keySet,
        unmatchedVideos: [
          {
            'kind': 'movie',
            'id': 2,
            'title': 'Ronin',
            'year': 1998,
            'library_id': 1,
            'left_alone': false,
          },
          {
            'kind': 'show',
            'id': 2,
            'title': 'Home videos',
            'year': null,
            'library_id': 2,
            'left_alone': true,
          },
        ],
        videoCandidates: [
          {
            'source': 'tmdb',
            'entry_id': 8195,
            'tmdb_id': 8195,
            'title': 'Ronin',
            'original_title': null,
            'year': 1998,
            'overview': null,
            'poster_url': null,
          },
        ],
      );
      await openSources(tester, server);
      await tap(tester, tile('media.unmatched'));

      expect(rowSays('Ronin', '1998'), findsOneWidget);
      expect(
        rowSays('Home videos', english.text('media.unmatched_left_alone')),
        findsOneWidget,
      );

      await tap(tester, row('Ronin'));
      await tap(tester, find.text('Ronin'));
      await tap(tester, find.text(english.text('manage.use_metadata')));

      expect(server.changes, [
        'PUT /api/v1/video/movies/2/metadata_source '
            '{"source":"tmdb","entry_id":8195}',
      ]);
      expect(row('Ronin'), findsNothing);
      expect(
        row('Home videos'),
        findsOneWidget,
        reason: 'a show, though it has the same number',
      );
    });

    testWidgets('with every title matched, the list says so', (tester) async {
      await openSources(tester, ManageServer(modules: videoAlone));
      await tap(tester, tile('media.unmatched'));

      expect(find.text(english.text('media.unmatched_empty')), findsOneWidget);
    });

    testWidgets('with video off, TMDB is not listed', (tester) async {
      final server = ManageServer(
        modules: const {'books': true, 'music': true, 'video': false},
      );
      await openSources(tester, server);

      expect(row('TMDB'), findsNothing);
      expect(
        server.fake.requests.where(
          (request) => request.url.path.startsWith('/api/v1/video/'),
        ),
        isEmpty,
      );
    });
  });
}
