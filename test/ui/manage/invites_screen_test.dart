import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/invites_screen.dart';
import 'package:flutter/services.dart';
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

  /// Starts the app signed in as alice, an admin, and opens Manage → Users → Invites.
  Future<void> openInvites(WidgetTester tester, ManageServer server) async {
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
    await tester.tap(find.byTooltip(english.text('manage.invites')));
    await tester.pumpAndSettle();
  }

  Finder openSwitch() => find.byType(SwitchListTile);
  bool switchedOn(WidgetTester tester) =>
      tester.widget<SwitchListTile>(openSwitch()).value;

  String worksUntil(String time) =>
      english.text('manage.invite_expires', {'time': time});
  String madeBy(String username, String date) => english.text(
    'manage.invite_made_by',
    {'username': username, 'date': date},
  );

  /// The row of the invite that works until [time].
  Finder row(String time) => find.widgetWithText(ListTile, worksUntil(time));

  /// How often [path] was read.
  int asked(ManageServer server, String path) => server.fake.requests
      .where((request) => request.method == 'GET' && request.url.path == path)
      .length;

  /// Copies go to [copied] instead of the system's clipboard.
  void catchCopies(WidgetTester tester, void Function(String? text) copied) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied((call.arguments as Map<Object?, Object?>)['text'] as String?);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  testWidgets('Invites opens from Users with the sign-up switch, and each open invite with when it '
      'stops working and who made it when', (tester) async {
    final server = ManageServer(
      invites: [
        inviteJson(7, created: DateTime(2026, 12, 1, 10)),
        inviteJson(6, createdBy: 'carol', created: DateTime(2026, 11, 30, 8)),
      ],
    );
    await openInvites(tester, server);

    expect(find.byType(InvitesScreen), findsOneWidget);
    expect(find.text(english.text('manage.sign_up_open')), findsOneWidget);
    expect(
      find.text(english.text('manage.sign_up_open_explanation')),
      findsOneWidget,
    );
    expect(switchedOn(tester), isFalse);
    expect(row('Dec 8, 2026 10:00 AM'), findsOneWidget);
    expect(
      find.descendant(
        of: row('Dec 8, 2026 10:00 AM'),
        matching: find.text(madeBy('alice', 'Dec 1, 2026')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row('Dec 7, 2026 8:00 AM'),
        matching: find.text(madeBy('carol', 'Nov 30, 2026')),
      ),
      findsOneWidget,
    );
    expect(find.text(english.text('manage.invites_empty')), findsNothing);
    expect(asked(server, '/api/v1/invites'), 1);
    expect(asked(server, '/api/v1/settings/sign_up'), 1);
  });

  testWidgets('with no open invites, the switch stays above the text saying so, as it is on the '
      'server', (tester) async {
    await openInvites(tester, ManageServer(signUpOpen: true));

    expect(find.text(english.text('manage.invites_empty')), findsOneWidget);
    expect(switchedOn(tester), isTrue);
    expect(
      tester.getTopLeft(openSwitch()).dy,
      lessThan(
        tester.getTopLeft(find.text(english.text('manage.invites_empty'))).dy,
      ),
    );
  });

  testWidgets('New invite shows its code once, with when it stops working; Copy copies it, only Done '
      'closes it, and the list then holds it', (tester) async {
    String? copied;
    catchCopies(tester, (text) => copied = text);
    final server = ManageServer();
    await openInvites(tester, server);

    await tester.tap(find.byTooltip(english.text('manage.new_invite')));
    await tester.pumpAndSettle();

    expect(server.changes, ['POST /api/v1/invites']);
    expect(find.text(english.text('manage.invite_code_title')), findsOneWidget);
    expect(find.text('ABCDEFGHJKMNPQRS'), findsOneWidget);
    expect(
      find.text(
        english.text('manage.invite_code_explanation', {
          'time': 'Dec 18, 2026 9:00 AM',
        }),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text(english.text('two_factor.copy')));
    await tester.pumpAndSettle();
    expect(copied, 'ABCDEFGHJKMNPQRS');
    expect(find.text(english.text('two_factor.copied')), findsOneWidget);

    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.text('ABCDEFGHJKMNPQRS'), findsOneWidget);
    await tester.tap(find.text(english.text('two_factor.done')));
    await tester.pumpAndSettle();

    expect(find.text('ABCDEFGHJKMNPQRS'), findsNothing);
    expect(row('Dec 18, 2026 9:00 AM'), findsOneWidget);
    expect(find.text(english.text('manage.invites_empty')), findsNothing);
    expect(asked(server, '/api/v1/invites'), 2);
  });

  testWidgets('a refused new invite says why, and shows no code', (
    tester,
  ) async {
    final server = ManageServer()
      ..refuse = (request) => request.method == 'POST' ? notFound() : null;
    await openInvites(tester, server);

    await tester.tap(find.byTooltip(english.text('manage.new_invite')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.not_found')), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(english.text('manage.invites_empty')), findsOneWidget);
  });

  testWidgets('Withdraw invite deletes it, and the list loses it', (
    tester,
  ) async {
    final server = ManageServer(
      invites: [
        inviteJson(7, created: DateTime(2026, 12, 1, 10)),
        inviteJson(6, created: DateTime(2026, 11, 30, 8)),
      ],
    );
    await openInvites(tester, server);

    await tester.tap(
      find.descendant(
        of: row('Dec 8, 2026 10:00 AM'),
        matching: find.byTooltip(english.text('manage.withdraw_invite')),
      ),
    );
    await tester.pumpAndSettle();

    expect(server.changes, ['DELETE /api/v1/invites/7']);
    expect(row('Dec 8, 2026 10:00 AM'), findsNothing);
    expect(row('Dec 7, 2026 8:00 AM'), findsOneWidget);
  });

  testWidgets('withdrawing an invite used meanwhile says so, and the list shows what the server has '
      'now', (tester) async {
    final server = ManageServer(
      invites: [inviteJson(7, created: DateTime(2026, 12, 1, 10))],
    );
    await openInvites(tester, server);
    // Somebody signed up with it meanwhile.
    server.invites.clear();

    await tester.tap(find.byTooltip(english.text('manage.withdraw_invite')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.invite_not_found')), findsOneWidget);
    expect(row('Dec 8, 2026 10:00 AM'), findsNothing);
    expect(find.text(english.text('manage.invites_empty')), findsOneWidget);
  });

  testWidgets(
    'opening sign-up asks first: Cancel sends nothing, and the confirmation opens it',
    (tester) async {
      final server = ManageServer();
      await openInvites(tester, server);

      await tester.tap(openSwitch());
      await tester.pumpAndSettle();
      expect(
        find.text(english.text('manage.open_sign_up_question')),
        findsOneWidget,
      );
      expect(
        find.text(english.text('manage.open_sign_up_explanation')),
        findsOneWidget,
      );
      await tester.tap(find.text(english.text('manage.cancel')));
      await tester.pumpAndSettle();
      expect(server.changes, isEmpty);
      expect(switchedOn(tester), isFalse);

      await tester.tap(openSwitch());
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(english.text('manage.open_sign_up_confirm')).last,
      );
      await tester.pumpAndSettle();

      expect(server.changes, ['PUT /api/v1/settings/sign_up {"open":true}']);
      expect(server.signUpOpen, isTrue);
      expect(switchedOn(tester), isTrue);
    },
  );

  testWidgets('closing sign-up asks nothing', (tester) async {
    final server = ManageServer(signUpOpen: true);
    await openInvites(tester, server);

    await tester.tap(openSwitch());
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(server.changes, ['PUT /api/v1/settings/sign_up {"open":false}']);
    expect(switchedOn(tester), isFalse);
  });

  testWidgets('a refused switch says why, and stays as it was', (tester) async {
    final server = ManageServer(signUpOpen: true)
      ..refuse = (request) => request.method == 'PUT' ? notFound() : null;
    await openInvites(tester, server);

    await tester.tap(openSwitch());
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.not_found')), findsOneWidget);
    expect(switchedOn(tester), isTrue);
  });

  testWidgets(
    'Reload shows the switch and the invites as the server has them now',
    (tester) async {
      final server = ManageServer();
      await openInvites(tester, server);
      // Another admin opened sign-up and made an invite meanwhile.
      server
        ..signUpOpen = true
        ..invites.add(inviteJson(9, createdBy: 'carol'));

      await tester.tap(find.byTooltip(english.text('manage.reload')));
      await tester.pumpAndSettle();

      expect(switchedOn(tester), isTrue);
      expect(row('Dec 8, 2026 10:00 AM'), findsOneWidget);
    },
  );
  testWidgets('a switch answered while the list loads again stays, though that load read it '
      'before', (tester) async {
    final server = ManageServer();
    await openInvites(tester, server);
    final reading = Completer<void>();
    server.hold = (request) =>
        request.method == 'GET' &&
            request.url.path == '/api/v1/settings/sign_up'
        ? reading.future
        : null;

    await tester.tap(find.byTooltip(english.text('manage.reload')));
    // The loading bar never settles: pumped by time.
    await finishTransition(tester);
    await tester.tap(openSwitch());
    await finishTransition(tester);
    await tester.tap(
      find.text(english.text('manage.open_sign_up_confirm')).last,
    );
    await finishTransition(tester);
    expect(switchedOn(tester), isTrue);

    // The switch the load answers was read before the change.
    server.signUpOpen = false;
    reading.complete();
    await tester.pumpAndSettle();

    expect(switchedOn(tester), isTrue);
  });
}
