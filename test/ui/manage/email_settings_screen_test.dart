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

  /// Mail settings as the server shows them, set in the app with a login.
  Map<String, Object?> appSettings() => {
    'host': 'smtp.example.org',
    'port': 587,
    'tls': 'starttls',
    'username': 'books@example.org',
    'password_set': true,
    'from_address': 'books@example.org',
    'from_name': 'Books',
  };

  /// Mail settings as the server shows them, from its start-up settings.
  Map<String, Object?> serverSettings() => {
    'host': 'mail.server.example',
    'port': 465,
    'tls': 'implicit',
    'username': 'server-user',
    'password_set': true,
    'from_address': 'server@example.org',
    'from_name': 'Server',
  };

  /// Starts the app signed in as an admin and opens Manage, on a screen tall enough for the whole
  /// form.
  Future<void> openManage(WidgetTester tester, ManageServer server) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
  }

  Future<void> openEmail(WidgetTester tester, ManageServer server) async {
    await openManage(tester, server);
    await tester.tap(find.text(english.text('manage.email')));
    await tester.pumpAndSettle();
  }

  Finder field(String key) => find.widgetWithText(TextField, english.text(key));

  String typed(WidgetTester tester, String key) =>
      tester.widget<TextField>(field(key)).controller!.text;

  Finder saveButton() =>
      find.widgetWithText(TextButton, english.text('manage.save'));

  Finder testButton() =>
      find.widgetWithText(FilledButton, english.text('manage.email_send_test'));

  Finder removeButton() =>
      find.widgetWithText(OutlinedButton, english.text('manage.remove_email'));

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<ButtonStyleButton>(button).onPressed != null;

  Finder says(String key) => find.text(english.text(key));

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Fills in every field Save needs.
  Future<void> fillIn(
    WidgetTester tester, {
    required String address,
    required String host,
    required String port,
  }) async {
    await tester.enterText(field('manage.email_sender_address'), address);
    await tester.enterText(field('manage.email_sender_name'), 'Books');
    await tester.enterText(field('manage.email_host'), host);
    await tester.enterText(field('manage.email_port'), port);
    await tester.pump();
  }

  /// Picks [key]'s encryption in its field.
  Future<void> chooseEncryption(
    WidgetTester tester,
    String shown,
    String key,
  ) async {
    await tapAndSettle(tester, says(shown));
    await tapAndSettle(tester, says(key).last);
  }

  testWidgets('Manage lists Email after Users', (tester) async {
    await openManage(tester, ManageServer());

    expect(
      tester.getTopLeft(says('manage.email')).dy,
      greaterThan(tester.getTopLeft(says('manage.users')).dy),
    );
  });

  testWidgets('without settings it says so and holds the test mail back, and the username follows the '
      'address until edited', (tester) async {
    final server = ManageServer();
    await openEmail(tester, server);

    expect(says('manage.email_none'), findsOneWidget);
    expect(enabled(tester, testButton()), isFalse);
    expect(
      says('manage.email_unsaved'),
      findsNothing,
      reason: 'there is nothing to test yet',
    );
    expect(enabled(tester, saveButton()), isFalse, reason: 'nothing typed');
    expect(removeButton(), findsNothing);
    expect(
      tester.widget<TextField>(field('manage.email_password')).obscureText,
      isTrue,
    );

    await tester.enterText(
      field('manage.email_sender_address'),
      'books@example.org',
    );
    await tester.pump();
    expect(typed(tester, 'manage.email_username'), 'books@example.org');

    await tester.enterText(field('manage.email_username'), 'books');
    await tester.enterText(
      field('manage.email_sender_address'),
      'mail@example.org',
    );
    await tester.pump();
    expect(
      typed(tester, 'manage.email_username'),
      'books',
      reason: 'an edited username stays',
    );
    expect(server.changes, isEmpty);
  });

  testWidgets('saving sends every field and the password, stays open with the password kept, and a test '
      'mail then goes out', (tester) async {
    final server = ManageServer();
    await openEmail(tester, server);
    await fillIn(
      tester,
      address: 'books@example.org',
      host: 'smtp.example.org',
      port: '587',
    );
    await tester.enterText(field('manage.email_password'), 'app-secret');
    await tester.pump();
    expect(enabled(tester, saveButton()), isTrue);

    await tapAndSettle(tester, saveButton());

    expect(server.changes, [
      'PUT /api/v1/email/settings {"host":"smtp.example.org","port":587,"tls":"starttls",'
          '"username":"books@example.org","password":"app-secret",'
          '"from_address":"books@example.org","from_name":"Books"}',
    ]);
    expect(says('manage.email_saved'), findsOneWidget);
    expect(says('manage.email_from_app'), findsOneWidget);
    expect(typed(tester, 'manage.email_password'), '');
    expect(says('manage.email_password_kept_help'), findsOneWidget);
    expect(enabled(tester, testButton()), isTrue);

    await tapAndSettle(tester, testButton());

    expect(server.changes.last, 'POST /api/v1/email/test_mails');
    expect(says('manage.email_test_sent'), findsOneWidget);
  });

  testWidgets("the app's settings start in the fields, a change holds the test mail back until saved, and "
      'an empty password keeps the one set', (tester) async {
    final server = ManageServer(appEmail: appSettings());
    await openEmail(tester, server);

    expect(says('manage.email_from_app'), findsOneWidget);
    expect(typed(tester, 'manage.email_sender_address'), 'books@example.org');
    expect(typed(tester, 'manage.email_sender_name'), 'Books');
    expect(typed(tester, 'manage.email_host'), 'smtp.example.org');
    expect(typed(tester, 'manage.email_port'), '587');
    expect(says('manage.email_starttls'), findsOneWidget);
    expect(typed(tester, 'manage.email_username'), 'books@example.org');
    expect(typed(tester, 'manage.email_password'), '');
    expect(says('manage.email_password_kept_help'), findsOneWidget);
    expect(enabled(tester, testButton()), isTrue);
    expect(says('manage.email_unsaved'), findsNothing);

    await tester.enterText(field('manage.email_host'), 'smtp2.example.org');
    await tester.pump();
    expect(enabled(tester, testButton()), isFalse);
    expect(says('manage.email_unsaved'), findsOneWidget);

    await tapAndSettle(tester, saveButton());

    expect(server.changes, [
      'PUT /api/v1/email/settings {"host":"smtp2.example.org","port":587,"tls":"starttls",'
          '"username":"books@example.org","from_address":"books@example.org",'
          '"from_name":"Books"}',
    ]);
    expect(server.appEmail?['password_set'], isTrue);
    expect(enabled(tester, testButton()), isTrue);
  });

  testWidgets(
    'without encryption the login is hidden and none is sent, though one was typed',
    (tester) async {
      final server = ManageServer();
      await openEmail(tester, server);
      await fillIn(
        tester,
        address: 'books@localhost',
        host: 'localhost',
        port: '1025',
      );
      expect(typed(tester, 'manage.email_username'), 'books@localhost');

      await chooseEncryption(
        tester,
        'manage.email_starttls',
        'manage.email_no_encryption',
      );
      expect(field('manage.email_username'), findsNothing);
      expect(field('manage.email_password'), findsNothing);

      await tapAndSettle(tester, saveButton());

      expect(server.changes, [
        'PUT /api/v1/email/settings {"host":"localhost","port":1025,"tls":"none",'
            '"username":null,"from_address":"books@localhost","from_name":"Books"}',
      ]);
      expect(says('manage.email_from_app'), findsOneWidget);
      expect(says('manage.email_no_encryption'), findsOneWidget);
    },
  );

  testWidgets('the port takes only digits, five at most', (tester) async {
    await openEmail(tester, ManageServer());

    await tester.enterText(field('manage.email_port'), '58a7-123456');
    await tester.pump();

    expect(typed(tester, 'manage.email_port'), '58712');
  });

  testWidgets(
    'a refusal says why and keeps what was typed; a failed test mail says which step failed',
    (tester) async {
      final server = ManageServer(appEmail: appSettings())
        ..refuse = (request) => switch (request.url.path) {
          '/api/v1/email/settings' when request.method == 'PUT' => jsonAnswer({
            'error': 'invalid_smtp_host',
          }, 400),
          '/api/v1/email/test_mails' => jsonAnswer({
            'error': 'smtp_login_failed',
          }, 502),
          _ => null,
        };
      await openEmail(tester, server);

      await tapAndSettle(tester, testButton());
      expect(says('errors.smtp_login_failed'), findsOneWidget);

      await tester.enterText(field('manage.email_host'), 'smtp example.org');
      await tapAndSettle(tester, saveButton());

      expect(says('errors.invalid_smtp_host'), findsOneWidget);
      expect(
        says('errors.smtp_login_failed'),
        findsNothing,
        reason: 'only the last outcome is said',
      );
      expect(typed(tester, 'manage.email_host'), 'smtp example.org');
      expect(says('manage.email_saved'), findsNothing);
    },
  );

  testWidgets(
    "the start-up settings start in the fields with a note and nothing to remove; saved without "
    'their password, which the app never sees, they ask for one',
    (tester) async {
      final server = ManageServer(serverEmail: serverSettings());
      await openEmail(tester, server);

      expect(says('manage.email_from_server'), findsOneWidget);
      expect(says('manage.email_server_note'), findsOneWidget);
      expect(typed(tester, 'manage.email_host'), 'mail.server.example');
      expect(says('manage.email_implicit'), findsOneWidget);
      expect(typed(tester, 'manage.email_username'), 'server-user');
      expect(says('manage.email_password_help'), findsOneWidget);
      expect(removeButton(), findsNothing);
      expect(
        enabled(tester, testButton()),
        isTrue,
        reason: 'the settings in effect can be tested too',
      );

      await tapAndSettle(tester, saveButton());

      expect(says('errors.smtp_password_missing'), findsOneWidget);
      expect(server.appEmail, isNull);
    },
  );

  testWidgets(
    "removing the app's settings asks first, and then the start-up ones fill the fields",
    (tester) async {
      final server = ManageServer(
        serverEmail: serverSettings(),
        appEmail: appSettings(),
      );
      await openEmail(tester, server);

      await tapAndSettle(tester, removeButton());
      expect(says('manage.remove_email_question'), findsOneWidget);
      await tapAndSettle(tester, says('manage.cancel'));
      expect(server.changes, isEmpty);

      await tapAndSettle(tester, removeButton());
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.remove')),
      );

      expect(server.changes, ['DELETE /api/v1/email/settings']);
      expect(says('manage.email_from_server'), findsOneWidget);
      expect(typed(tester, 'manage.email_host'), 'mail.server.example');
      expect(
        says('manage.email_implicit'),
        findsOneWidget,
        reason: 'the encryption starts afresh as well',
      );
      expect(removeButton(), findsNothing);
    },
  );

  testWidgets(
    'settings set in the app that no longer open are said, and can be removed',
    (tester) async {
      final server = ManageServer(emailUnreadable: true);
      await openEmail(tester, server);

      expect(says('manage.email_unreadable'), findsOneWidget);
      expect(says('manage.email_none'), findsOneWidget);

      await tapAndSettle(tester, removeButton());
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, english.text('manage.remove')),
      );

      expect(server.changes, ['DELETE /api/v1/email/settings']);
      expect(says('manage.email_unreadable'), findsNothing);
      expect(removeButton(), findsNothing);
    },
  );

  testWidgets('a server from before the settings says so', (tester) async {
    await openEmail(tester, ManageServer(knowsEmail: false));

    expect(says('manage.email_unsupported'), findsOneWidget);
    expect(field('manage.email_host'), findsNothing);
    expect(enabled(tester, saveButton()), isFalse);
  });

  testWidgets('settings that fail to load say why, and Reload tries again', (
    tester,
  ) async {
    final server = ManageServer(appEmail: appSettings())
      ..refuse = (request) => request.url.path == '/api/v1/email/settings'
          ? jsonAnswer({'error': 'internal_error'}, 500)
          : null;
    await openEmail(tester, server);

    expect(says('errors.internal_error'), findsOneWidget);
    expect(field('manage.email_host'), findsNothing);

    server.refuse = null;
    await tapAndSettle(
      tester,
      find.widgetWithText(FilledButton, english.text('manage.reload')),
    );

    expect(typed(tester, 'manage.email_host'), 'smtp.example.org');
  });
}
