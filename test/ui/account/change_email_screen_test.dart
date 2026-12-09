import 'dart:convert';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/account/change_email_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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

  const newAddress = 'alice.new@example.com';

  Future<List<String?>> open(WidgetTester tester) async => pumpPushed(
    tester,
    catalog: english,
    screen: ChangeEmailScreen(
      session: await signedInSession(server.fake),
      current: 'alice@example.com',
    ),
  );

  Finder field(String key) => find.widgetWithText(TextField, english.text(key));
  Finder button(String key) =>
      find.widgetWithText(FilledButton, english.text(key));
  bool enabled(WidgetTester tester, String key) =>
      tester.widget<FilledButton>(button(key)).onPressed != null;
  Finder textButton(String key) =>
      find.widgetWithText(TextButton, english.text(key));

  List<http.Request> emailChanges() => [
    for (final request in server.fake.requests)
      if (request.url.path == '/api/v1/account/email') request,
  ];

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Types [address] and [password] and sends them.
  Future<void> send(
    WidgetTester tester, {
    String address = newAddress,
    String password = 'correct horse battery',
  }) async {
    await tester.enterText(field('account.new_email'), address);
    await tester.enterText(field('account.your_password'), password);
    await tester.pump();
    await tapAndSettle(tester, button('account.send_code'));
  }

  String codeSent(String address) =>
      english.text('account.code_sent', {'email': address});

  testWidgets('shows the address now, and Send code waits for the new one '
      'and the password', (tester) async {
    await open(tester);

    expect(
      find.text(
        english.text('account.current_email', {'email': 'alice@example.com'}),
      ),
      findsOneWidget,
    );
    expect(enabled(tester, 'account.send_code'), isFalse);
    await tester.enterText(field('account.new_email'), newAddress);
    await tester.pump();
    expect(enabled(tester, 'account.send_code'), isFalse);
    await tester.enterText(
      field('account.your_password'),
      'correct horse battery',
    );
    await tester.pump();
    expect(enabled(tester, 'account.send_code'), isTrue);
  });

  testWidgets('asks for the code mailed to the new address, and the right '
      'one closes with what changed', (tester) async {
    final popped = await open(tester);

    await send(tester, address: ' $newAddress ');

    expect(jsonDecode(emailChanges().single.body), {
      'new_email': newAddress,
      'password': 'correct horse battery',
    });
    expect(find.text(codeSent(newAddress)), findsOneWidget);
    expect(field('account.new_email'), findsNothing);
    expect(enabled(tester, 'account.confirm'), isFalse);

    await tester.enterText(field('account.code'), 'WRONG234');
    await tester.pump();
    await tapAndSettle(tester, button('account.confirm'));
    expect(
      find.text(english.text('errors.invalid_or_expired_code')),
      findsOneWidget,
    );
    expect(popped, isEmpty);

    await tester.enterText(field('account.code'), ' ${AccountServer.code} ');
    await tester.pump();
    await tapAndSettle(tester, button('account.confirm'));

    final confirm = server.fake.requests.last;
    expect(confirm.method, 'POST');
    expect(confirm.url.path, '/api/v1/account/email/confirm');
    expect(jsonDecode(confirm.body), {'code': AccountServer.code});
    expect(server.email, newAddress);
    expect(popped, ['account.email_changed']);
  });

  testWidgets('with mail off the address changes at once', (tester) async {
    server.mailOn = false;
    final popped = await open(tester);

    await send(tester);

    expect(server.email, newAddress);
    expect(popped, ['account.email_changed']);
  });

  testWidgets('Send code again asks once more with the same address and '
      'password, says so, and drops what the last try said', (tester) async {
    final wrongCode = find.text(english.text('errors.invalid_or_expired_code'));
    await open(tester);
    await send(tester);
    expect(find.text(english.text('account.code_resent')), findsNothing);
    await tester.enterText(field('account.code'), 'WRONG234');
    await tester.pump();
    await tapAndSettle(tester, button('account.confirm'));
    expect(wrongCode, findsOneWidget);

    await tapAndSettle(tester, textButton('account.send_again'));

    expect(wrongCode, findsNothing);

    final changes = emailChanges();
    expect(changes, hasLength(2));
    expect(jsonDecode(changes.last.body), {
      'new_email': newAddress,
      'password': 'correct horse battery',
    });
    expect(find.text(english.text('account.code_resent')), findsOneWidget);
    expect(find.text(codeSent(newAddress)), findsOneWidget);
  });

  testWidgets('Use another address goes back, and the next code is asked '
      'for afresh', (tester) async {
    await open(tester);
    await send(tester);
    await tester.enterText(field('account.code'), 'ABCD');

    await tapAndSettle(tester, textButton('account.other_address'));

    expect(field('account.code'), findsNothing);
    expect(field('account.new_email'), findsOneWidget);
    await send(tester, address: 'alice.other@example.com');
    expect(find.text(codeSent('alice.other@example.com')), findsOneWidget);
    expect(
      tester.widget<TextField>(field('account.code')).controller!.text,
      isEmpty,
    );
    expect(server.pending, 'alice.other@example.com');
  });

  testWidgets('a refused address or password says why and stays', (
    tester,
  ) async {
    for (final (address, password, key) in [
      ('bob@example.com', 'correct horse battery', 'errors.email_taken'),
      (newAddress, 'wrong horse battery', 'errors.incorrect_password'),
    ]) {
      final popped = await open(tester);

      await send(tester, address: address, password: password);

      expect(find.text(english.text(key)), findsOneWidget, reason: key);
      expect(field('account.new_email'), findsOneWidget);
      expect(popped, isEmpty);
      expect(server.email, 'alice@example.com');
    }
  });
}
