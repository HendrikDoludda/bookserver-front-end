import 'dart:convert';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/account/change_password_screen.dart';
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
    screen: ChangePasswordScreen(session: await signedInSession(server.fake)),
  );

  Finder field(String key) => find.widgetWithText(TextField, english.text(key));
  Finder save() =>
      find.widgetWithText(FilledButton, english.text('account.save'));
  bool saveEnabled(WidgetTester tester) =>
      tester.widget<FilledButton>(save()).onPressed != null;

  Future<void> fill(
    WidgetTester tester, {
    String current = 'correct horse battery',
    String password = 'battery staple horse',
    String repeat = 'battery staple horse',
  }) async {
    await tester.enterText(field('account.current_password'), current);
    await tester.enterText(field('password_reset.new_password'), password);
    await tester.enterText(field('password_reset.new_password_repeat'), repeat);
    await tester.pump();
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('Save waits for all three fields, then sends them and closes '
      'with what changed', (tester) async {
    final popped = await open(tester);
    expect(
      find.text(english.text('password_reset.password_rule')),
      findsOneWidget,
    );
    expect(saveEnabled(tester), isFalse);
    await fill(tester, repeat: '');
    expect(saveEnabled(tester), isFalse);
    await fill(tester);
    expect(saveEnabled(tester), isTrue);

    await tapAndSettle(tester, save());

    final request = server.fake.requests.lastWhere(
      (request) => request.url.path == '/api/v1/account/password',
    );
    expect(request.method, 'PUT');
    expect(jsonDecode(request.body), {
      'current_password': 'correct horse battery',
      'new_password': 'battery staple horse',
      'new_password_repeat': 'battery staple horse',
    });
    expect(popped, ['account.password_changed']);
    expect(find.byType(ChangePasswordScreen), findsNothing);
  });

  testWidgets('a refusal says why and stays', (tester) async {
    for (final (current, repeat, key) in [
      (
        'wrong horse battery',
        'battery staple horse',
        'errors.incorrect_password',
      ),
      (
        'correct horse battery',
        'battery staple hose',
        'errors.passwords_do_not_match',
      ),
    ]) {
      final popped = await open(tester);
      await fill(tester, current: current, repeat: repeat);

      await tapAndSettle(tester, save());

      expect(find.text(english.text(key)), findsOneWidget, reason: key);
      expect(popped, isEmpty);
      expect(find.byType(ChangePasswordScreen), findsOneWidget);
      expect(server.password, 'correct horse battery');
      expect(saveEnabled(tester), isTrue, reason: 'it can be tried again');
    }
  });
}
