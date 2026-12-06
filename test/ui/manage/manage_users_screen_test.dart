import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/manage_users_screen.dart';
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

  Future<void> openUsersFromManage(WidgetTester tester) async {
    await tester.tap(find.text(english.text('manage.users')));
    await tester.pumpAndSettle();
  }

  /// Starts the app signed in as alice, the server's account 1, and opens Manage → Users.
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
    await openUsersFromManage(tester);
  }

  String you(String username) =>
      english.text('manage.user_you', {'username': username});

  /// The row of the user whose name — or, for alice, "alice (you)" — is [title].
  Finder row(String title) => find.widgetWithText(ListTile, title);

  Finder inRow(String title, String text) =>
      find.descendant(of: row(title), matching: find.text(text));

  Future<void> choose(WidgetTester tester, String title, String key) async {
    await tester.tap(
      find.descendant(
        of: row(title),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuButton),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text(key)));
    await tester.pumpAndSettle();
  }

  int asked(ManageServer server, String path) =>
      requestedPaths(server.fake).where((asked) => asked == path).length;

  testWidgets('each user shows with their email and its mark, their role, and when they joined and last '
      'signed in', (tester) async {
    final server = ManageServer(
      users: [
        userJson(
          1,
          'alice',
          admin: true,
          created: DateTime(2026, 1, 2),
          lastSignIn: DateTime(2026, 12, 6, 9, 30),
        ),
        userJson(2, 'bob', emailVerified: false, created: DateTime(2026, 3, 4)),
      ],
    );
    await openUsers(tester, server);

    expect(row(you('alice')), findsOneWidget);
    expect(inRow(you('alice'), 'alice@example.com'), findsOneWidget);
    expect(
      find.descendant(
        of: row(you('alice')),
        matching: find.byTooltip(english.text('manage.email_verified')),
      ),
      findsOneWidget,
    );
    expect(
      inRow(you('alice'), english.text('manage.role_admin')),
      findsOneWidget,
    );
    expect(
      inRow(
        you('alice'),
        english.text('manage.user_joined', {'date': 'Jan 2, 2026'}),
      ),
      findsOneWidget,
    );
    expect(
      inRow(
        you('alice'),
        english.text('manage.user_last_sign_in', {'date': 'Dec 6, 2026'}),
      ),
      findsOneWidget,
    );

    expect(inRow('bob', 'bob@example.com'), findsOneWidget);
    expect(
      find.descendant(
        of: row('bob'),
        matching: find.byTooltip(english.text('manage.email_unverified')),
      ),
      findsOneWidget,
    );
    expect(inRow('bob', english.text('manage.role_member')), findsOneWidget);
    expect(
      inRow('bob', english.text('manage.user_joined', {'date': 'Mar 4, 2026'})),
      findsOneWidget,
    );
    expect(
      inRow('bob', english.text('manage.user_never_signed_in')),
      findsOneWidget,
    );
  });

  testWidgets('Make admin sends the role alone, and the answer replaces the row without asking for the list '
      'again', (tester) async {
    final server = ManageServer(
      users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
    );
    await openUsers(tester, server);

    await tester.tap(
      find.descendant(
        of: row('bob'),
        matching: find.byWidgetPredicate((widget) => widget is PopupMenuButton),
      ),
    );
    await tester.pumpAndSettle();
    // A member is offered the one role they don't have, and their email is verified already.
    expect(find.text(english.text('manage.make_member')), findsNothing);
    expect(find.text(english.text('manage.mark_email_verified')), findsNothing);
    await tester.tap(find.text(english.text('manage.make_admin')));
    await tester.pumpAndSettle();

    expect(server.changes, ['PATCH /api/v1/users/2 {"role":"admin"}']);
    expect(inRow('bob', english.text('manage.role_admin')), findsOneWidget);
    expect(asked(server, '/api/v1/users'), 1);
  });

  testWidgets('making another admin a member asks nothing first', (
    tester,
  ) async {
    final server = ManageServer(
      users: [
        userJson(1, 'alice', admin: true),
        userJson(3, 'carol', admin: true),
      ],
    );
    await openUsers(tester, server);

    await choose(tester, 'carol', 'manage.make_member');

    expect(find.byType(AlertDialog), findsNothing);
    expect(server.changes, ['PATCH /api/v1/users/3 {"role":"member"}']);
    expect(inRow('carol', english.text('manage.role_member')), findsOneWidget);
  });

  testWidgets(
    'Mark email as verified sends that alone, and is offered only while it is not verified',
    (tester) async {
      final server = ManageServer(
        users: [
          userJson(1, 'alice', admin: true),
          userJson(2, 'bob', emailVerified: false),
        ],
      );
      await openUsers(tester, server);

      await choose(tester, 'bob', 'manage.mark_email_verified');

      expect(server.changes, ['PATCH /api/v1/users/2 {"email_verified":true}']);
      expect(
        find.descendant(
          of: row('bob'),
          matching: find.byTooltip(english.text('manage.email_verified')),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: row('bob'),
          matching: find.byWidgetPredicate(
            (widget) => widget is PopupMenuButton,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(english.text('manage.make_admin')), findsOneWidget);
      expect(
        find.text(english.text('manage.mark_email_verified')),
        findsNothing,
      );
    },
  );

  testWidgets('making yourself a member asks first, and Cancel sends nothing', (
    tester,
  ) async {
    final server = ManageServer(
      users: [
        userJson(1, 'alice', admin: true),
        userJson(3, 'carol', admin: true),
      ],
    );
    await openUsers(tester, server);

    await choose(tester, you('alice'), 'manage.make_member');

    expect(
      find.text(english.text('manage.demote_yourself_question')),
      findsOneWidget,
    );
    expect(
      find.text(english.text('manage.demote_yourself_explanation')),
      findsOneWidget,
    );
    await tester.tap(find.text(english.text('manage.cancel')));
    await tester.pumpAndSettle();

    expect(server.changes, isEmpty);
    expect(
      inRow(you('alice'), english.text('manage.role_admin')),
      findsOneWidget,
    );
  });

  testWidgets('once you made yourself a member, Manage closes, the account is asked for again and the menu '
      'offers no Manage', (tester) async {
    final server = ManageServer(
      users: [
        userJson(1, 'alice', admin: true),
        userJson(3, 'carol', admin: true),
      ],
    );
    await openUsers(tester, server);
    expect(asked(server, '/api/v1/account'), 1);

    await choose(tester, you('alice'), 'manage.make_member');
    await tester.tap(find.text(english.text('manage.demote_yourself')));
    await tester.pumpAndSettle();

    expect(server.changes, ['PATCH /api/v1/users/1 {"role":"member"}']);
    expect(find.byType(ManageUsersScreen), findsNothing);
    expect(find.text(english.text('manage.title')), findsNothing);
    expect(asked(server, '/api/v1/account'), 2);
    await tester.tap(find.byTooltip(english.text('menu.user')));
    await tester.pumpAndSettle();
    expect(find.text(english.text('menu.settings')), findsOneWidget);
    expect(find.text(english.text('menu.manage')), findsNothing);
  });

  testWidgets(
    'the last admin made a member is refused with its reason, and stays an admin',
    (tester) async {
      final server = ManageServer(
        users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
      );
      await openUsers(tester, server);

      await choose(tester, you('alice'), 'manage.make_member');
      await tester.tap(find.text(english.text('manage.demote_yourself')));
      await tester.pumpAndSettle();

      expect(find.text(english.text('errors.last_admin')), findsOneWidget);
      expect(find.byType(ManageUsersScreen), findsOneWidget);
      expect(
        inRow(you('alice'), english.text('manage.role_admin')),
        findsOneWidget,
      );
      expect(asked(server, '/api/v1/account'), 1);
    },
  );

  testWidgets(
    'a change the server refuses says why, and the menus work again',
    (tester) async {
      final server = ManageServer(
        users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
      )..refuse = (request) => request.method == 'PATCH' ? notFound() : null;
      await openUsers(tester, server);

      await choose(tester, 'bob', 'manage.make_admin');

      expect(find.text(english.text('errors.not_found')), findsOneWidget);
      expect(inRow('bob', english.text('manage.role_member')), findsOneWidget);
      server.refuse = null;
      await choose(tester, 'bob', 'manage.make_admin');
      expect(inRow('bob', english.text('manage.role_admin')), findsOneWidget);
    },
  );

  testWidgets('Reload shows the list as the server has it now', (tester) async {
    final server = ManageServer(
      users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
    );
    await openUsers(tester, server);
    await choose(tester, 'bob', 'manage.make_admin');
    // Another admin made bob a member again meanwhile.
    server.users.last['role'] = 'member';

    await tester.tap(find.byTooltip(english.text('manage.reload')));
    await tester.pumpAndSettle();

    expect(inRow('bob', english.text('manage.role_member')), findsOneWidget);
  });

  testWidgets(
    'on the web page, once you made yourself a member, the page says it is for admins',
    (tester) async {
      final server = ManageServer(
        users: [
          userJson(1, 'alice', admin: true),
          userJson(3, 'carol', admin: true),
        ],
      );
      await pumpAdminApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: server.fake,
      );
      await tester.pumpAndSettle();
      await openUsersFromManage(tester);

      await choose(tester, you('alice'), 'manage.make_member');
      await tester.tap(find.text(english.text('manage.demote_yourself')));
      await tester.pumpAndSettle();

      expect(find.text(english.text('admin_page.admins_only')), findsOneWidget);
      expect(find.byType(ManageUsersScreen), findsNothing);
    },
  );

  Finder menuOf(String title) => find.descendant(
    of: row(title),
    matching: find.byWidgetPredicate((widget) => widget is PopupMenuButton),
  );

  testWidgets('while a change is on its way, no other can be made', (
    tester,
  ) async {
    final server = ManageServer(
      users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
    );
    await openUsers(tester, server);
    final patching = Completer<void>();
    server.hold = (request) =>
        request.method == 'PATCH' ? patching.future : null;

    await choose(tester, 'bob', 'manage.make_admin');

    expect(
      tester.widget<PopupMenuButton<Object?>>(menuOf(you('alice'))).enabled,
      isFalse,
    );
    expect(
      tester.widget<PopupMenuButton<Object?>>(menuOf('bob')).enabled,
      isFalse,
    );
    patching.complete();
    await tester.pumpAndSettle();
    expect(
      tester.widget<PopupMenuButton<Object?>>(menuOf('bob')).enabled,
      isTrue,
    );
  });

  testWidgets(
    'a change answered while the list loads again stays, though that list was read before it',
    (tester) async {
      final server = ManageServer(
        users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
      );
      await openUsers(tester, server);
      final listing = Completer<void>();
      server.hold = (request) =>
          request.method == 'GET' && request.url.path == '/api/v1/users'
          ? listing.future
          : null;

      await tester.tap(find.byTooltip(english.text('manage.reload')));
      // The loading bar never settles: pumped by time.
      await finishTransition(tester);
      await tester.tap(menuOf('bob'));
      await finishTransition(tester);
      await tester.tap(find.text(english.text('manage.make_admin')));
      await finishTransition(tester);
      expect(inRow('bob', english.text('manage.role_admin')), findsOneWidget);

      // The list the load answers was read before the change.
      server.users.last['role'] = 'member';
      listing.complete();
      await tester.pumpAndSettle();

      expect(inRow('bob', english.text('manage.role_admin')), findsOneWidget);
    },
  );
}
