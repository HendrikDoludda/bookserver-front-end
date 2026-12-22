import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/manage_users_screen.dart';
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

  /// The texts of the actions [title]'s menu offers, in order; the menu is closed again.
  Future<List<String>> offered(WidgetTester tester, String title) async {
    await tester.tap(menuOf(title));
    await tester.pumpAndSettle();
    final items = [
      for (final item in tester.widgetList<PopupMenuItem<Object?>>(
        find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      ))
        (item.child! as Text).data!,
    ];
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    return items;
  }

  Finder question(String key, String username) =>
      find.text(english.text(key, {'username': username}));

  testWidgets('your own row offers nothing but its role; another offers the help and the removal too, '
      'two-factor only while it is on', (tester) async {
    final server = ManageServer(
      users: [
        userJson(1, 'alice', admin: true, twoFactor: true),
        userJson(2, 'bob', twoFactor: true),
        userJson(3, 'carol', emailVerified: false),
      ],
    );
    await openUsers(tester, server);

    expect(await offered(tester, you('alice')), [
      english.text('manage.make_member'),
    ]);
    expect(await offered(tester, 'bob'), [
      english.text('manage.make_admin'),
      english.text('manage.libraries'),
      english.text('manage.turn_off_two_factor'),
      english.text('manage.reset_password'),
      english.text('manage.disable_user'),
      english.text('manage.delete_user'),
    ]);
    expect(await offered(tester, 'carol'), [
      english.text('manage.make_admin'),
      english.text('manage.libraries'),
      english.text('manage.mark_email_verified'),
      english.text('manage.reset_password'),
      english.text('manage.disable_user'),
      english.text('manage.delete_user'),
    ]);
    for (final (title, marked) in [
      (you('alice'), true),
      ('bob', true),
      ('carol', false),
    ]) {
      expect(
        find.descendant(
          of: row(title),
          matching: find.byTooltip(english.text('manage.two_factor_on')),
        ),
        marked ? findsOneWidget : findsNothing,
        reason: title,
      );
    }
  });

  testWidgets('disabling asks first and Cancel sends nothing; then it marks the row, and Enable takes the '
      'mark off without asking', (tester) async {
    final server = ManageServer(
      users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
    );
    await openUsers(tester, server);

    await choose(tester, 'bob', 'manage.disable_user');
    expect(question('manage.disable_user_question', 'bob'), findsOneWidget);
    expect(question('manage.disable_user_explanation', 'bob'), findsOneWidget);
    await tester.tap(find.text(english.text('manage.cancel')));
    await tester.pumpAndSettle();
    expect(server.changes, isEmpty);
    expect(inRow('bob', english.text('manage.user_disabled')), findsNothing);

    await choose(tester, 'bob', 'manage.disable_user');
    await tester.tap(find.text(english.text('manage.disable_user_confirm')));
    await tester.pumpAndSettle();
    expect(server.changes, ['PUT /api/v1/users/2/disabled']);
    expect(inRow('bob', english.text('manage.user_disabled')), findsOneWidget);
    expect(
      await offered(tester, 'bob'),
      contains(english.text('manage.enable_user')),
    );

    await choose(tester, 'bob', 'manage.enable_user');
    expect(find.byType(AlertDialog), findsNothing);
    expect(server.changes.last, 'DELETE /api/v1/users/2/disabled');
    expect(inRow('bob', english.text('manage.user_disabled')), findsNothing);
    expect(asked(server, '/api/v1/users'), 1);
  });

  testWidgets(
    'deleting asks first, naming what goes, and the row goes without asking for the list again',
    (tester) async {
      final server = ManageServer(
        users: [
          userJson(1, 'alice', admin: true),
          userJson(2, 'bob'),
          userJson(3, 'carol'),
        ],
      );
      await openUsers(tester, server);

      await choose(tester, 'bob', 'manage.delete_user');
      expect(question('manage.delete_user_question', 'bob'), findsOneWidget);
      expect(question('manage.delete_user_explanation', 'bob'), findsOneWidget);
      await tester.tap(find.text(english.text('manage.cancel')));
      await tester.pumpAndSettle();
      expect(server.changes, isEmpty);
      expect(row('bob'), findsOneWidget);

      await choose(tester, 'bob', 'manage.delete_user');
      await tester.tap(find.text(english.text('manage.delete')));
      await tester.pumpAndSettle();

      expect(server.changes, ['DELETE /api/v1/users/2']);
      expect(row('bob'), findsNothing);
      expect(row('carol'), findsOneWidget);
      expect(asked(server, '/api/v1/users'), 1);
    },
  );

  testWidgets('a deleted account stays out of the list a reload answers, and a new account the server lists '
      'under its id shows', (tester) async {
    final server = ManageServer(
      users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
    );
    await openUsers(tester, server);
    await choose(tester, 'bob', 'manage.delete_user');
    await tester.tap(find.text(english.text('manage.delete')));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(english.text('manage.reload')));
    await tester.pumpAndSettle();
    expect(row('bob'), findsNothing);

    // SQLite may hand a deleted row's id to the next new one.
    server.users.add(userJson(2, 'dave'));
    await tester.tap(find.byTooltip(english.text('manage.reload')));
    await tester.pumpAndSettle();
    expect(row('dave'), findsOneWidget);
  });

  testWidgets('a delete the server refuses says why, and the row stays', (
    tester,
  ) async {
    final server = ManageServer(
      users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
    )..refuse = (request) => request.method == 'DELETE' ? notFound() : null;
    await openUsers(tester, server);

    await choose(tester, 'bob', 'manage.delete_user');
    await tester.tap(find.text(english.text('manage.delete')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.not_found')), findsOneWidget);
    expect(row('bob'), findsOneWidget);
    expect(
      tester.widget<PopupMenuButton<Object?>>(menuOf('bob')).enabled,
      isTrue,
    );
  });

  testWidgets('Reset password shows the code once, with when it stops working; Copy copies it, and only '
      'Done closes it', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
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
    final server = ManageServer(
      users: [userJson(1, 'alice', admin: true), userJson(2, 'bob')],
    );
    await openUsers(tester, server);

    await choose(tester, 'bob', 'manage.reset_password');

    expect(server.changes, ['POST /api/v1/users/2/password_reset_code']);
    expect(question('manage.reset_code_title', 'bob'), findsOneWidget);
    expect(find.text('K7M2QX9P'), findsOneWidget);
    expect(
      find.text(
        english.text('manage.reset_code_explanation', {
          'username': 'bob',
          'time': 'Dec 11, 2026 2:30 PM',
        }),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text(english.text('two_factor.copy')));
    await tester.pumpAndSettle();
    expect(copied, 'K7M2QX9P');
    expect(find.text(english.text('two_factor.copied')), findsOneWidget);

    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.text('K7M2QX9P'), findsOneWidget);
    await tester.tap(find.text(english.text('two_factor.done')));
    await tester.pumpAndSettle();
    expect(find.text('K7M2QX9P'), findsNothing);
    expect(row('bob'), findsOneWidget);
  });

  testWidgets(
    'turning two-factor off asks first, then takes the mark off and the action from the menu',
    (tester) async {
      final server = ManageServer(
        users: [
          userJson(1, 'alice', admin: true),
          userJson(2, 'bob', twoFactor: true),
        ],
      );
      await openUsers(tester, server);

      await choose(tester, 'bob', 'manage.turn_off_two_factor');
      expect(
        question('manage.turn_off_two_factor_question', 'bob'),
        findsOneWidget,
      );
      expect(
        question('manage.turn_off_two_factor_explanation', 'bob'),
        findsOneWidget,
      );
      await tester.tap(find.text(english.text('manage.cancel')));
      await tester.pumpAndSettle();
      expect(server.changes, isEmpty);

      await choose(tester, 'bob', 'manage.turn_off_two_factor');
      await tester.tap(
        find.text(english.text('manage.turn_off_two_factor_confirm')),
      );
      await tester.pumpAndSettle();

      expect(server.changes, ['DELETE /api/v1/users/2/two_factor']);
      expect(
        find.descendant(
          of: row('bob'),
          matching: find.byTooltip(english.text('manage.two_factor_on')),
        ),
        findsNothing,
      );
      expect(
        await offered(tester, 'bob'),
        isNot(contains(english.text('manage.turn_off_two_factor'))),
      );
    },
  );
}
