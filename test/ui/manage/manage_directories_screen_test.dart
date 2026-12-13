import 'package:bookserver/i18n/catalog.dart';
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

  /// Starts the app signed in as an admin and opens Manage's list of folders.
  Future<void> openFolders(WidgetTester tester, ManageServer server) async {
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
    await tester.tap(find.text(english.text('manage.folders')));
    await tester.pumpAndSettle();
  }

  Finder removeButton(String path) => find.descendant(
    of: find.widgetWithText(ListTile, path),
    matching: find.byTooltip(english.text('manage.remove')),
  );

  Future<void> askToRemove(WidgetTester tester, String path) async {
    await tester.tap(removeButton(path));
    await tester.pumpAndSettle();
  }

  testWidgets('the list shows each folder with the library its series join', (
    tester,
  ) async {
    final server = ManageServer(
      libraries: [libraryJson(1, 'Manga')],
      directories: [
        directoryJson(2, '/books/manga', libraryId: 1),
        directoryJson(3, '/books/inbox'),
      ],
    );
    await openFolders(tester, server);

    expect(find.text('/books/manga'), findsOneWidget);
    expect(
      find.text(english.text('manage.folder_library', {'library': 'Manga'})),
      findsOneWidget,
    );
    expect(find.text('/books/inbox'), findsOneWidget);
    expect(find.text(english.text('manage.folder_no_library')), findsOneWidget);
  });

  testWidgets('a folder the server does not scan says so, and has no scan', (
    tester,
  ) async {
    final server = ManageServer(
      directories: [
        directoryJson(2, '/books/manga'),
        directoryJson(3, '/media/movies', scanned: false),
      ],
    );
    await openFolders(tester, server);

    Finder inLine(String path, Finder finder) => find.descendant(
      of: find.widgetWithText(ListTile, path),
      matching: finder,
    );
    final scan = find.byTooltip(english.text('manage.scan_now'));
    expect(
      inLine(
        '/media/movies',
        find.text(english.text('manage.folder_not_scanned')),
      ),
      findsOne,
    );
    expect(inLine('/media/movies', scan), findsNothing);
    expect(inLine('/books/manga', scan), findsOne);
  });

  testWidgets('without folders, the list says how to start', (tester) async {
    await openFolders(tester, ManageServer());

    expect(find.text(english.text('manage.folders_empty')), findsOneWidget);
  });

  testWidgets('removing a folder asks first, and sends the DELETE only then', (
    tester,
  ) async {
    final server = ManageServer(
      directories: [
        directoryJson(2, '/books/manga'),
        directoryJson(3, '/books/inbox'),
      ],
    );
    await openFolders(tester, server);

    await askToRemove(tester, '/books/manga');
    expect(
      find.text(english.text('manage.remove_folder_explanation')),
      findsOneWidget,
    );
    await tester.tap(
      find.widgetWithText(TextButton, english.text('manage.cancel')),
    );
    await tester.pumpAndSettle();
    expect(server.changes, isEmpty);

    await askToRemove(tester, '/books/manga');
    await tester.tap(
      find.widgetWithText(FilledButton, english.text('manage.remove')),
    );
    await tester.pumpAndSettle();

    expect(server.changes, ['DELETE /api/v1/directories/2']);
    // The list loaded again.
    expect(find.text('/books/manga'), findsNothing);
    expect(find.text('/books/inbox'), findsOneWidget);
  });

  testWidgets('a removal the server refuses says why, and the folder stays', (
    tester,
  ) async {
    final server = ManageServer(directories: [directoryJson(2, '/books/manga')])
      ..refuse = (request) => request.method == 'DELETE' ? notFound() : null;
    await openFolders(tester, server);

    await askToRemove(tester, '/books/manga');
    await tester.tap(
      find.widgetWithText(FilledButton, english.text('manage.remove')),
    );
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.not_found')), findsOneWidget);
    expect(find.text('/books/manga'), findsOneWidget);
  });

  Finder scanButton(String path) => find.descendant(
    of: find.widgetWithText(ListTile, path),
    matching: find.byTooltip(english.text('manage.scan_now')),
  );

  int listAsks(ManageServer server) => server.fake.requests
      .where((request) => request.url.path == '/api/v1/directories')
      .length;

  testWidgets('Scan now asks for a scan of that folder, and says it started', (
    tester,
  ) async {
    final server = ManageServer(
      directories: [
        directoryJson(2, '/books/manga'),
        directoryJson(3, '/books/inbox'),
      ],
    );
    await openFolders(tester, server);

    await tester.tap(scanButton('/books/inbox'));
    await tester.pumpAndSettle();

    expect(server.changes, ['POST /api/v1/directories/3/scan']);
    expect(find.text(english.text('manage.scan_started')), findsOneWidget);
  });

  testWidgets(
    'Scan now of a folder removed meanwhile says so, and the list loads again',
    (tester) async {
      final server = ManageServer(
        directories: [
          directoryJson(2, '/books/manga'),
          directoryJson(3, '/books/inbox'),
        ],
      );
      await openFolders(tester, server);
      // Removed from another device since the list loaded.
      server.directories.removeAt(0);

      await tester.tap(scanButton('/books/manga'));
      await tester.pumpAndSettle();

      expect(find.text(english.text('errors.not_found')), findsOneWidget);
      expect(find.text('/books/manga'), findsNothing);
      expect(find.text('/books/inbox'), findsOneWidget);
    },
  );

  testWidgets('Scan now while a scan runs says so, and the list stays', (
    tester,
  ) async {
    final server = ManageServer(
      directories: [directoryJson(2, '/books/manga')],
      scanStatus: scanStatusJson(current: runningScanJson()),
    );
    await openFolders(tester, server);
    final asked = listAsks(server);

    await tester.tap(scanButton('/books/manga'));
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.scan_in_progress')), findsOneWidget);
    expect(listAsks(server), asked);
    expect(find.text('/books/manga'), findsOneWidget);
  });
}
