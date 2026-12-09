import 'dart:convert';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/account/change_username_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/pushed_screen.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late AccountServer server;
  setUp(() => server = AccountServer());

  Future<List<String?>> open(WidgetTester tester) async => pumpPushed(
    tester,
    catalog: english,
    screen: ChangeUsernameScreen(
      session: await signedInSession(server.fake),
      current: 'alice',
    ),
  );

  Finder field() =>
      find.widgetWithText(TextField, english.text('account.new_username'));
  Finder save() =>
      find.widgetWithText(FilledButton, english.text('account.save'));
  bool saveEnabled(WidgetTester tester) =>
      tester.widget<FilledButton>(save()).onPressed != null;

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(field(), text);
    await tester.pump();
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('starts with the name, and Save waits for another', (
    tester,
  ) async {
    await open(tester);

    expect(tester.widget<TextField>(field()).controller!.text, 'alice');
    expect(find.text(english.text('sign_up.username_rule')), findsOneWidget);
    expect(saveEnabled(tester), isFalse);
    for (final same in [' alice ', '   ']) {
      await type(tester, same);
      expect(saveEnabled(tester), isFalse, reason: "'$same'");
    }
    await type(tester, 'alicia');
    expect(saveEnabled(tester), isTrue);
  });

  testWidgets('sends the new name trimmed and closes with what changed', (
    tester,
  ) async {
    final popped = await open(tester);
    await type(tester, ' alicia ');

    await tapAndSettle(tester, save());

    final request = server.fake.requests.lastWhere(
      (request) => request.url.path == '/api/v1/account/username',
    );
    expect(request.method, 'PUT');
    expect(jsonDecode(request.body), {'new_username': 'alicia'});
    expect(server.username, 'alicia');
    expect(popped, ['account.username_changed']);
  });

  testWidgets('a taken name says so and stays', (tester) async {
    final popped = await open(tester);
    await type(tester, 'bob');

    await tapAndSettle(tester, save());

    expect(find.text(english.text('errors.username_taken')), findsOneWidget);
    expect(popped, isEmpty);
    expect(find.byType(ChangeUsernameScreen), findsOneWidget);
    expect(server.username, 'alice');
  });
}
