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
    const booksOff = {'books': false, 'music': true, 'video': true};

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
}
