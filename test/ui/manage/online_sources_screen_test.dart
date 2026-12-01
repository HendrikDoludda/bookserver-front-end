import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/i18n/catalog.dart';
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

  /// Starts the app signed in as an admin and opens Manage's list of online sources.
  Future<void> openSources(WidgetTester tester, ManageServer server) async {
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
        rowSays(
          'Wikidata',
          english.text('manage.source_types', {
            'types': 'Books, Comics, Manga',
          }),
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
}
