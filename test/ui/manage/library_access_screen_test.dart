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

  ManageServer serverWith({
    Map<String, Object?>? access,
    List<Map<String, Object?>>? libraries,
  }) => ManageServer(
    users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
    libraries:
        libraries ?? [libraryJson(1, 'Comics'), libraryJson(2, 'Novels')],
    libraryAccess: {2: ?access},
  );

  Finder menuOf(String name) => find.descendant(
    of: find.widgetWithText(ListTile, name),
    matching: find.byWidgetPredicate((widget) => widget is PopupMenuButton),
  );

  /// Starts the app signed in as the admin alice and opens Manage → Users.
  Future<void> openUsers(WidgetTester tester, ManageServer server) async {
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
    await tester.tap(find.text(english.text('manage.users')));
    await tester.pumpAndSettle();
  }

  /// Opens the libraries of the member bob.
  Future<void> openAccess(WidgetTester tester, ManageServer server) async {
    await openUsers(tester, server);
    await tester.tap(menuOf('bob'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('manage.libraries')));
    await tester.pumpAndSettle();
  }

  Finder all() =>
      find.widgetWithText(SwitchListTile, english.text('manage.all_libraries'));
  bool allOn(WidgetTester tester) => tester.widget<SwitchListTile>(all()).value;
  Finder box(String library) => find.widgetWithText(CheckboxListTile, library);
  bool? ticked(WidgetTester tester, String library) =>
      tester.widget<CheckboxListTile>(box(library)).value;
  final noneSeen = find.textContaining('sees no library');

  testWidgets("only a member's menu has it, since an admin sees everything", (
    tester,
  ) async {
    await openUsers(tester, serverWith());

    await tester.tap(
      menuOf(english.text('manage.user_you', {'username': 'alice'})),
    );
    await tester.pumpAndSettle();

    expect(find.text(english.text('manage.make_member')), findsOneWidget);
    expect(find.text(english.text('manage.libraries')), findsNothing);
  });

  testWidgets('a member who sees all has the switch on and no list', (
    tester,
  ) async {
    await openAccess(tester, serverWith());

    expect(
      find.text(english.text('manage.user_libraries', {'username': 'bob'})),
      findsOneWidget,
    );
    expect(allOn(tester), isTrue);
    expect(find.byType(CheckboxListTile), findsNothing);
  });

  testWidgets('switched off, nothing is seen until a library is ticked; '
      'each change is saved', (tester) async {
    final server = serverWith();
    await openAccess(tester, server);

    await tester.tap(all());
    await tester.pumpAndSettle();
    expect(allOn(tester), isFalse);
    expect(noneSeen, findsOneWidget);
    expect(ticked(tester, 'Comics'), isFalse);

    await tester.tap(box('Novels'));
    await tester.pumpAndSettle();
    expect(ticked(tester, 'Novels'), isTrue);
    expect(ticked(tester, 'Comics'), isFalse);
    expect(noneSeen, findsNothing);

    await tester.tap(box('Novels'));
    await tester.pumpAndSettle();
    expect(ticked(tester, 'Novels'), isFalse);

    const path = 'PUT /api/v1/users/2/library_access';
    expect(server.changes, [
      '$path {"all":false,"library_ids":[]}',
      '$path {"all":false,"library_ids":[2]}',
      '$path {"all":false,"library_ids":[]}',
    ]);
  });

  testWidgets('switched on again, the ticks are kept for the next time', (
    tester,
  ) async {
    final server = serverWith(
      access: {
        'all': false,
        'library_ids': [1],
      },
    );
    await openAccess(tester, server);
    expect(ticked(tester, 'Comics'), isTrue);

    await tester.tap(all());
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);

    await tester.tap(all());
    await tester.pumpAndSettle();
    expect(ticked(tester, 'Comics'), isTrue);
    expect(ticked(tester, 'Novels'), isFalse);
  });

  testWidgets('a refused change says so and leaves the ticks as they were', (
    tester,
  ) async {
    final server = serverWith(access: {'all': false, 'library_ids': <int>[]});
    await openAccess(tester, server);

    // Another admin deleted it meanwhile.
    server.libraries.removeWhere((one) => one['id'] == 1);
    await tester.tap(box('Comics'));
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsOneWidget);
    expect(ticked(tester, 'Comics'), isFalse);

    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(box('Comics'), findsNothing);
    expect(box('Novels'), findsOneWidget);
  });

  testWidgets('without a library the switch still works', (tester) async {
    final server = serverWith(libraries: const []);
    await openAccess(tester, server);

    await tester.tap(all());
    await tester.pumpAndSettle();

    expect(allOn(tester), isFalse);
    expect(noneSeen, findsOneWidget);
  });
}
