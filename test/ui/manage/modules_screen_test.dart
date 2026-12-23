import 'dart:async';

import 'package:bookserver/app.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/manage_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// Starts the app signed in as an admin, following the server's modules, and opens Manage's
  /// Modules.
  Future<void> openModules(WidgetTester tester, ManageServer server) async {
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
    await tester.tap(find.text(english.text('manage.modules')));
    await tester.pumpAndSettle();
  }

  SwitchListTile switchOf(WidgetTester tester, String name) =>
      tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, name));

  bool videoOnInTheApp(WidgetTester tester) => tester
      .widget<BookserverApp>(find.byType(BookserverApp))
      .modules
      .isOn('video');

  testWidgets(
    'lists each module with its switch under what switching one off does; '
    "one this app doesn't know by the server's name",
    (tester) async {
      final server = ManageServer(
        modules: {'books': true, 'video': false, 'photos': true, 'radio': true},
      );
      await openModules(tester, server);

      expect(find.text(english.text('manage.modules_help')), findsOneWidget);
      expect(
        switchOf(tester, english.text('manage.module_books')).value,
        isTrue,
      );
      expect(
        switchOf(tester, english.text('manage.module_video')).value,
        isFalse,
      );
      expect(
        switchOf(tester, english.text('manage.module_photos')).value,
        isTrue,
      );
      expect(switchOf(tester, 'radio').value, isTrue);
      expect(find.text(english.text('manage.module_music')), findsNothing);
    },
  );

  testWidgets(
    'a switch sends its PATCH, shows the answer, and the app follows it at once',
    (tester) async {
      final server = ManageServer();
      await openModules(tester, server);
      expect(videoOnInTheApp(tester), isTrue);

      await tester.tap(find.text(english.text('manage.module_video')));
      await tester.pumpAndSettle();

      expect(server.changes, ['PATCH /api/v1/modules/video {"enabled":false}']);
      expect(
        switchOf(tester, english.text('manage.module_video')).value,
        isFalse,
      );
      expect(videoOnInTheApp(tester), isFalse);
      expect(server.modules['video'], isFalse);

      await tester.tap(find.text(english.text('manage.module_video')));
      await tester.pumpAndSettle();
      expect(videoOnInTheApp(tester), isTrue);
    },
  );

  testWidgets('a refused switch says why and stays as it was', (tester) async {
    final server = ManageServer()
      ..refuse = (request) => request.method == 'PATCH'
          ? jsonAnswer({'error': 'forbidden'}, 403)
          : null;
    await openModules(tester, server);

    await tester.tap(find.text(english.text('manage.module_books')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.forbidden')), findsOneWidget);
    expect(switchOf(tester, english.text('manage.module_books')).value, isTrue);
  });

  testWidgets('a switch on its way holds the others still', (tester) async {
    final server = ManageServer();
    final answer = Completer<void>();
    server.hold = (request) => request.method == 'PATCH' ? answer.future : null;
    await openModules(tester, server);

    await tester.tap(find.text(english.text('manage.module_music')));
    await tester.pump();

    expect(
      switchOf(tester, english.text('manage.module_books')).onChanged,
      isNull,
    );
    answer.complete();
    await tester.pumpAndSettle();
    expect(
      switchOf(tester, english.text('manage.module_books')).onChanged,
      isNotNull,
    );
    expect(
      switchOf(tester, english.text('manage.module_music')).value,
      isFalse,
    );
  });

  testWidgets('a server built without modules says so', (tester) async {
    await openModules(tester, ManageServer(modules: const {}));

    expect(find.text(english.text('manage.modules_empty')), findsOneWidget);
  });
}
