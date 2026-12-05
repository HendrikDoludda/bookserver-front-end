import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/folder_choice_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/manage_server.dart' show directoryJson;
import '../../support/screens.dart';
import '../../support/upload_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  const manga = ManagedDirectory(id: 2, path: '/books/manga', libraryId: null);

  UploadServer mangaServer(Map<String, List<String>> folders) => UploadServer(
    directories: [directoryJson(2, '/books/manga')],
    folders: folders,
  );

  /// Opens the chooser at [start] over another screen; what it closes with lands in the list.
  Future<List<String?>> openChooser(
    WidgetTester tester,
    UploadServer server, {
    String start = '',
  }) async {
    final session = await signedInSession(server.fake);
    final chosen = <String?>[];
    await pumpScreen(
      tester,
      catalog: english,
      screen: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => chosen.add(
                await Navigator.of(context).push<String>(
                  MaterialPageRoute(
                    builder: (_) => FolderChoiceScreen(
                      session: session,
                      directory: manga,
                      start: start,
                    ),
                  ),
                ),
              ),
              child: const Text('Browse'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    return chosen;
  }

  Finder upButton() => find.byTooltip(english.text('manage.folder_up'));

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'the folders open level by level, Up goes back, and Use this folder '
    'closes with the level shown',
    (tester) async {
      final server = mangaServer({
        '2:': ['Vagabond', 'Berserk'],
        '2:Berserk': ['Extras'],
        '2:Berserk/Extras': [],
      });
      final chosen = await openChooser(tester, server);

      expect(find.text('/books/manga'), findsOne);
      expect(
        tester.getTopLeft(find.text('Vagabond')).dy,
        lessThan(tester.getTopLeft(find.text('Berserk')).dy),
        reason: 'listed in the order the server sends',
      );
      expect(upButton(), findsNothing);

      await tapAndSettle(tester, find.text('Berserk'));
      expect(server.foldersAsked, ['2:', '2:Berserk']);
      expect(
        find.widgetWithText(ListTile, '/books/manga'),
        findsOne,
        reason: "the added folder's path under the level's own",
      );
      expect(find.text('Berserk'), findsOne);
      expect(find.text('Vagabond'), findsNothing);
      expect(upButton(), findsOne);

      await tapAndSettle(tester, find.text('Extras'));
      expect(server.foldersAsked.last, '2:Berserk/Extras');
      expect(find.text(english.text('manage.subfolders_empty')), findsOne);
      expect(find.text('Berserk/Extras'), findsOne);

      await tapAndSettle(tester, upButton());
      expect(server.foldersAsked.last, '2:Berserk');
      expect(find.text('Extras'), findsOne);

      await tapAndSettle(
        tester,
        find.text(english.text('manage.use_this_folder')),
      );
      expect(chosen, ['Berserk']);
    },
  );

  testWidgets(
    'at the added folder itself, Use this folder closes with no path',
    (tester) async {
      final chosen = await openChooser(
        tester,
        mangaServer({
          '2:': ['Berserk'],
        }),
      );

      await tapAndSettle(
        tester,
        find.text(english.text('manage.use_this_folder')),
      );

      expect(chosen, ['']);
    },
  );

  testWidgets('Back closes with nothing chosen', (tester) async {
    final chosen = await openChooser(
      tester,
      mangaServer({
        '2:': ['Berserk'],
      }),
    );

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(chosen, [null]);
  });

  testWidgets('it opens at the level it is given, its stray slashes ignored', (
    tester,
  ) async {
    final server = mangaServer({
      '2:Berserk': ['Extras'],
      '2:Berserk/Extras': ['Colour'],
    });
    await openChooser(tester, server, start: '/Berserk//Extras/');

    expect(server.foldersAsked, ['2:Berserk/Extras']);
    expect(find.text('Berserk/Extras'), findsOne);
    expect(find.text('Colour'), findsOne);

    await tapAndSettle(tester, upButton());
    expect(server.foldersAsked.last, '2:Berserk');
  });

  testWidgets('a level that is gone says so, and Reload asks again', (
    tester,
  ) async {
    final folders = {
      '2:': ['Berserk'],
    };
    final server = mangaServer(folders);
    await openChooser(tester, server);

    await tapAndSettle(tester, find.text('Berserk'));
    expect(find.text(english.text('errors.not_found')), findsOne);

    folders['2:Berserk'] = ['Extras'];
    await tapAndSettle(tester, find.text(english.text('manage.reload')));

    expect(server.foldersAsked, ['2:', '2:Berserk', '2:Berserk']);
    expect(find.text('Extras'), findsOne);
  });
}
