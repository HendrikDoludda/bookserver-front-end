import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/account/devices_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/fake_server.dart';
import '../../support/pushed_screen.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late AccountServer server;
  setUp(() {
    server = AccountServer();
    server.sessions.addAll([
      sessionJson(9, 'Pixel', 'android'),
      sessionJson(11, 'Firefox', 'web', lastUsed: DateTime(2026, 12, 5, 9)),
    ]);
  });

  Future<void> open(WidgetTester tester) async {
    await pumpPushed(
      tester,
      catalog: english,
      screen: DevicesScreen(session: await signedInSession(server.fake)),
    );
  }

  Finder row(String name) => find.widgetWithText(ListTile, name);
  Finder inRow(String name, String text) =>
      find.descendant(of: row(name), matching: find.text(text));
  Finder signOutIn(String name) => find.descendant(
    of: row(name),
    matching: find.widgetWithText(
      TextButton,
      english.text('account.device_sign_out'),
    ),
  );
  List<String> changes() => [
    for (final request in server.fake.requests)
      if (request.method != 'GET') '${request.method} ${request.url.path}',
  ];

  Future<void> signOut(WidgetTester tester, String name) async {
    await tester.tap(signOutIn(name));
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(english.text('account.device_sign_out')),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('each device shows with when it was signed in and last used; this one says so and has no '
      'Sign out', (tester) async {
    await open(tester);

    expect(
      find.text(english.text('account.devices_explanation')),
      findsOneWidget,
    );
    expect(
      inRow('MacBook', english.text('account.this_device')),
      findsOneWidget,
    );
    expect(signOutIn('MacBook'), findsNothing);
    expect(
      inRow(
        'Pixel',
        english.text('account.device_last_used', {
          'time': 'Dec 6, 2026 2:05 PM',
        }),
      ),
      findsOneWidget,
    );
    expect(
      inRow(
        'Firefox',
        english.text('account.device_last_used', {
          'time': 'Dec 5, 2026 9:00 AM',
        }),
      ),
      findsOneWidget,
    );
    for (final name in ['MacBook', 'Pixel', 'Firefox']) {
      expect(
        inRow(
          name,
          english.text('account.device_signed_in', {'date': 'Dec 1, 2026'}),
        ),
        findsOneWidget,
        reason: name,
      );
    }
    expect(signOutIn('Pixel'), findsOneWidget);
    expect(signOutIn('Firefox'), findsOneWidget);
    final icons = {
      for (final name in ['MacBook', 'Pixel', 'Firefox'])
        name: tester
            .widget<Icon>(
              find.descendant(of: row(name), matching: find.byType(Icon)),
            )
            .icon,
    };
    expect(icons, {
      'MacBook': Icons.laptop_mac,
      'Pixel': Icons.phone_android,
      'Firefox': Icons.public,
    });
  });

  testWidgets(
    'Sign out asks first, naming the device, and Cancel sends nothing',
    (tester) async {
      await open(tester);

      await signOut(tester, 'Pixel');

      expect(
        find.text(
          english.text('account.device_sign_out_question', {'device': 'Pixel'}),
        ),
        findsOneWidget,
      );
      expect(
        find.text(english.text('account.device_sign_out_explanation')),
        findsOneWidget,
      );
      await tester.tap(find.text(english.text('manage.cancel')));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);
      expect(row('Pixel'), findsOneWidget);
    },
  );

  testWidgets(
    'a device signed out leaves the list without it being asked for again',
    (tester) async {
      await open(tester);

      await signOut(tester, 'Pixel');
      await confirm(tester);

      expect(changes(), ['DELETE /api/v1/account/sessions/9']);
      expect(row('Pixel'), findsNothing);
      expect(row('Firefox'), findsOneWidget);
      expect(
        server.fake.requests
            .where((request) => request.url.path == '/api/v1/account/sessions')
            .length,
        1,
      );
    },
  );

  testWidgets('a device signed out elsewhere meanwhile leaves the list too', (
    tester,
  ) async {
    await open(tester);
    server.sessions.removeWhere((session) => session['id'] == 9);

    await signOut(tester, 'Pixel');
    await confirm(tester);

    expect(row('Pixel'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a sign-out that fails says why, and the device stays', (
    tester,
  ) async {
    await open(tester);
    server.signOutAnswer = jsonAnswer({'error': 'internal_error'}, 500);

    await signOut(tester, 'Pixel');
    await confirm(tester);

    expect(find.text(english.text('errors.internal_error')), findsOneWidget);
    expect(row('Pixel'), findsOneWidget);
    expect(tester.widget<TextButton>(signOutIn('Pixel')).onPressed, isNotNull);
  });

  testWidgets('Reload shows the list as the server has it now', (tester) async {
    await open(tester);
    server.sessions.add(sessionJson(12, 'iPad', 'ios'));

    await tester.tap(find.byTooltip(english.text('settings.reload')));
    await tester.pumpAndSettle();

    expect(row('iPad'), findsOneWidget);
    expect(
      tester
          .widget<Icon>(
            find.descendant(of: row('iPad'), matching: find.byType(Icon)),
          )
          .icon,
      Icons.phone_iphone,
    );
  });
}
