import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bookserver/app.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/session.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/report_actions.dart';
import 'package:bookserver/ui/reports/report_preview.dart';
import 'package:bookserver/ui/reports/report_screen.dart';
import 'package:bookserver/ui/reports/word_screen.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/settings_screen.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_routes.dart';
import '../../support/fake_server.dart';
import '../../support/memory_session_store.dart';
import '../../support/report_server.dart';
import '../../support/screens.dart';

/// The system's dialog for saving a file: it takes one, is closed, or throws [failure].
class _FakeSaver extends FilePickerPlatform {
  final saved = <(String, List<int>)>[];
  var asked = 0;
  var closed = false;
  Exception? failure;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    asked++;
    if (failure case final failure?) {
      throw failure;
    }
    if (closed) {
      return null;
    }
    saved.add((fileName, bytes));
    return Uri.file('/chosen/$fileName');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late Directory folder;
  late ReportServer reports;
  late List<Object?> libraries;

  /// The folders an admin's app is told of; a member's never asks.
  late List<Object?> directories;
  late String role;
  late List<String> added;
  setUp(() {
    directories = [];
    role = 'member';
    added = [];
    folder = Directory.systemTemp.createTempSync('report_screens');
    reports = ReportServer();
    libraries = [
      {'id': 3, 'name': 'Manga', 'series_count': 1},
      {'id': ReportServer.library, 'name': 'Notes', 'library_type': 'reports'},
    ];
  });
  tearDown(() => folder.deleteSync(recursive: true));

  FakeServer server() => bookServerWith(
    reports,
    (path) => switch (path) {
      '/api/v1/directories' => jsonAnswer(directories),
      '/api/v1/libraries' => jsonAnswer(libraries),
      '/api/v1/account' => jsonAnswer({
        'id': 1,
        'username': 'alice',
        'email': 'alice@example.com',
        'email_verified': true,
        'role': role,
        'created_at': 1700000000,
        'last_login': null,
      }),
      '/api/v1/modules' => jsonAnswer([
        {'name': 'books', 'enabled': true},
        {'name': 'reports', 'enabled': !reports.off},
      ]),
      // What Settings loads before it shows anything.
      '/api/v1/locales' => jsonAnswer(const <Object?>[]),
      '/api/v1/locales/en/translations' => jsonAnswer(
        const <String, Object?>{},
      ),
      '/api/v1/account/settings' => jsonAnswer({'locale': null}),
      '/api/v1/account/totp' => jsonAnswer({
        'enabled': false,
        'recovery_codes_left': 0,
      }),
      '/api/v1/auth/logout' => http.Response('', 204),
      _ => notFound(),
    },
    change: (request) {
      if (request.url.path != '/api/v1/directories') {
        return null;
      }
      added.add(request.body);
      final folder = {
        'id': 2,
        'path': '/home/Notes',
        'library_id': ReportServer.library,
        'scanned': true,
      };
      directories.add(folder);
      return jsonAnswer(folder, 201);
    },
  );

  /// Lets files and answers come until [done]; the screens' animations finish then.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    await runFilesUntil(tester, done);
    expect(done(), isTrue, reason: 'it never came to that');
    await finishTransition(tester);
  }

  /// Long enough for files and answers to have come if they were to.
  Future<void> pause(WidgetTester tester) async {
    final waited = Stopwatch()..start();
    await runFilesUntil(tester, () => waited.elapsedMilliseconds > 100);
    await finishTransition(tester);
  }

  bool shows(String key) => find.text(english.text(key)).evaluate().isNotEmpty;

  /// Starts the app; [atHome], it reaches the server at its local address.
  Future<void> start(
    WidgetTester tester, {
    bool followModules = false,
    bool atHome = false,
  }) async {
    final store = signedInStore();
    if (atHome) {
      store.connection = store.connection!.withLocal(
        Uri.parse('https://192.168.1.20:8080'),
      );
    }
    await pumpApp(
      tester,
      catalog: english,
      store: store,
      server: server(),
      routes: atHome ? (FakeRoutes()..usesLocal = true) : null,
      followAccount: true,
      followModules: followModules,
      reportsRoot: folder,
    );
    await finishTransition(tester);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await finishTransition(tester);
  }

  Future<void> openReports(WidgetTester tester) async {
    // Without a connection, the kept reports' card is there in place of the library's.
    final card = cardNamed(
      reports.offline ? english.text('reports.title') : 'Notes',
    );
    await tester.ensureVisible(card);
    await tester.tap(card);
    await finishTransition(tester);
  }

  /// Opens the report titled [title] from Home, ready to be written in.
  Future<void> open(WidgetTester tester, String title) async {
    await openReports(tester);
    await until(tester, () => find.text(title).evaluate().isNotEmpty);
    await tester.tap(find.text(title));
    await finishTransition(tester);
    await until(tester, () => find.byType(TextField).evaluate().isNotEmpty);
  }

  /// Leaves every screen over Home, so that nothing of a report outlives the test.
  Future<void> leave(WidgetTester tester) async {
    while (find.byType(BackButton).evaluate().isNotEmpty) {
      await tester.tap(find.byType(BackButton).last);
      await finishTransition(tester);
    }
    await runFilesUntil(tester, () => reports.openStreams == 0);
    await pause(tester);
    await tester.pump(const Duration(minutes: 1));
  }

  /// Ends the app as if quit, once its reports have settled: a write still on its way would bring
  /// a copy back that the next app on the same folder deletes.
  Future<void> quit(WidgetTester tester) async {
    final app = tester.widget<BookserverApp>(find.byType(BookserverApp));
    await tester.pumpWidget(const SizedBox());
    var settled = false;
    unawaited(app.reports!.sendWaiting().whenComplete(() => settled = true));
    await until(tester, () => settled);
    app.reports!.dispose();
  }

  Future<void> chooseInMenu(WidgetTester tester, String key) async {
    await tester.tap(
      find.descendant(
        of: find.byType(ReportScreen),
        matching: find.byTooltip(english.text('player.more')),
      ),
    );
    await finishTransition(tester);
    await tester.tap(find.text(english.text(key)));
    await finishTransition(tester);
  }

  TextEditingController field(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!;

  testWidgets('a new report opens to be written in, and is saved by itself', (
    tester,
  ) async {
    await start(tester);
    await openReports(tester);
    await until(tester, () => shows('reports.empty'));

    await tester.tap(find.byTooltip(english.text('reports.new')));
    await finishTransition(tester);
    await tapText(tester, english.text('reports.kind_markdown'));
    await tester.enterText(find.byType(TextField), 'Trip');
    await tester.pump();
    await tester.tap(find.text(english.text('manage.save')));
    await until(tester, () => shows('reports.hint'));
    expect(find.widgetWithText(AppBar, 'Trip'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'one\ntwo');
    await tester.pump();
    expect(shows('reports.saving'), isTrue);
    await tester.pump(const Duration(seconds: 3));
    await until(tester, () => shows('reports.saved'));
    expect(reports.textOf(1), 'one\ntwo');

    await tester.tap(find.byType(BackButton));
    await finishTransition(tester);
    expect(find.widgetWithText(ListTile, 'Trip'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('what is typed last goes out as the report closes', (
    tester,
  ) async {
    reports.add('Trip', ['one']);
    await start(tester);
    await open(tester, 'Trip');

    await tester.enterText(find.byType(TextField), 'one!');
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await finishTransition(tester);
    await until(tester, () => reports.textOf(1) == 'one!');
    await leave(tester);
  });

  testWidgets("another device's edit comes in, the cursor stays by its word", (
    tester,
  ) async {
    reports.add('Trip', ['one', 'two']);
    await start(tester);
    await open(tester, 'Trip');
    await until(tester, () => reports.openStreams == 1);
    field(tester).selection = const TextSelection(
      baseOffset: 4,
      extentOffset: 7,
    );

    reports.edit(1, [
      {'type': 'insert', 'line': 'x', 'after': null, 'text': 'zero'},
    ]);
    await until(tester, () => field(tester).text == 'zero\none\ntwo');

    expect(field(tester).selection.textInside(field(tester).text), 'two');
    expect(reports.batches, isEmpty);
    await leave(tester);
  });

  testWidgets('an edit waits while an input method composes', (tester) async {
    reports.add('Trip', ['one', 'two']);
    await start(tester);
    await open(tester, 'Trip');
    await until(tester, () => reports.openStreams == 1);

    field(tester).value = const TextEditingValue(
      text: 'oneに\ntwo',
      selection: TextSelection.collapsed(offset: 4),
      composing: TextRange(start: 3, end: 4),
    );
    reports.edit(1, [
      {'type': 'edit', 'line': 'l2', 'text': 'theirs'},
    ]);
    await pause(tester);
    expect(field(tester).text, 'oneに\ntwo');

    field(tester).value = const TextEditingValue(
      text: 'one日\ntwo',
      selection: TextSelection.collapsed(offset: 4),
    );
    await until(tester, () => field(tester).text == 'one日\ntheirs');
    await tester.pump(const Duration(seconds: 3));
    await until(tester, () => reports.textOf(1) == 'one日\ntheirs');
    await leave(tester);
  });

  testWidgets('a pasted Windows text is saved with its lines', (tester) async {
    reports.add('Trip');
    await start(tester);
    await open(tester, 'Trip');

    await tester.enterText(find.byType(TextField), 'one\r\ntwo\rthree');
    await tester.pump(const Duration(seconds: 3));
    await until(tester, () => reports.textOf(1) == 'one\ntwo\nthree');

    expect(field(tester).text, 'one\ntwo\nthree');
    await leave(tester);
  });

  testWidgets(
    'without a connection, a kept report opens from Home and is sent later',
    (tester) async {
      reports.add('Trip', ['one']);
      await start(tester);
      await open(tester, 'Trip');
      await leave(tester);
      await quit(tester);

      reports.offline = true;
      await start(tester);
      expect(shows('connection.unreachable'), isTrue);
      await open(tester, 'Trip');
      await tester.enterText(find.byType(TextField), 'one\noffline');
      await tester.pump(const Duration(seconds: 3));
      await until(tester, () => shows('reports.problem_offline'));

      reports.offline = false;
      await tester.pump(const Duration(seconds: 31));
      await until(tester, () => shows('reports.saved'));
      expect(reports.textOf(1), 'one\noffline');
      await leave(tester);
    },
  );

  testWidgets('a report never opened says why it does not open offline', (
    tester,
  ) async {
    reports.add('Trip', ['one']);
    await start(tester);
    await openReports(tester);
    await until(tester, () => find.text('Trip').evaluate().isNotEmpty);
    reports.offline = true;
    await tester.tap(find.text('Trip'));
    await finishTransition(tester);
    await until(tester, () => shows('connection.unreachable'));

    reports.offline = false;
    await tester.tap(find.text(english.text('browse.reload')));
    await until(tester, () => find.byType(TextField).evaluate().isNotEmpty);
    expect(field(tester).text, 'one');
    await leave(tester);
  });

  testWidgets('renames and deletes a report', (tester) async {
    reports.add('Trip', ['one']);
    await start(tester);
    await open(tester, 'Trip');

    await chooseInMenu(tester, 'reports.rename');
    await tester.enterText(find.byType(TextField).last, 'Journey');
    await tester.pump();
    await tester.tap(find.text(english.text('manage.save')));
    await until(
      tester,
      () =>
          find.widgetWithText(AppBar, 'Journey').evaluate().isNotEmpty &&
          !find
              .byType(AlertDialog)
              .evaluate()
              .any((dialog) => ModalRoute.of(dialog)!.isCurrent),
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(reports.titleOf(1), 'Journey');

    await chooseInMenu(tester, 'reports.delete');
    expect(
      find.text(english.text('reports.delete_question', {'name': 'Journey'})),
      findsOneWidget,
    );
    await tester.tap(find.text(english.text('manage.delete')));
    await until(tester, () => shows('reports.empty'));
    expect(reports.has(1), isFalse);
    await leave(tester);
  });

  testWidgets('folders are browsed, and a new report goes into the open one', (
    tester,
  ) async {
    const library = ReportServer.library;
    reports
      ..withFolder.add(library)
      ..add('Rome', ['one'], library, 'Trips/Italy/Rome.md')
      ..add('Packing', [], library, 'Trips/Packing.md')
      ..add('Attic', [], library, 'attic/Attic.md')
      ..add('Todo', [], library, 'Todo.md');
    await start(tester);
    await openReports(tester);
    await until(tester, () => find.text('Todo').evaluate().isNotEmpty);
    List<String> rows() => [
      for (final tile in tester.widgetList<ListTile>(
        find.ancestor(
          of: find.byWidgetPredicate(
            (widget) =>
                widget is Icon &&
                (widget.icon == Icons.folder ||
                    widget.icon == Icons.description),
          ),
          matching: find.byType(ListTile),
        ),
      ))
        (tile.title! as Text).data!,
    ];
    expect(rows(), ['attic', 'Trips', 'Todo']);

    await tapText(tester, 'Trips');
    await until(tester, () => find.text('Packing').evaluate().isNotEmpty);
    expect(find.widgetWithText(AppBar, 'Trips'), findsOneWidget);
    expect(rows(), ['Italy', 'Packing']);

    await tapText(tester, 'Italy');
    await until(tester, () => find.text('Rome').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip(english.text('reports.new')));
    await finishTransition(tester);
    await tapText(tester, english.text('reports.kind_markdown'));
    await tester.enterText(find.byType(TextField), 'Milan');
    await tester.pump();
    await tester.tap(find.text(english.text('manage.save')));
    await until(tester, () => shows('reports.hint'));
    expect(reports.fileOf(5), 'Trips/Italy/Milan.md');

    await tester.tap(find.byType(BackButton));
    await finishTransition(tester);
    await until(tester, () => find.text('Milan').evaluate().isNotEmpty);
    expect(rows(), ['Milan', 'Rome']);
    await leave(tester);
  });

  testWidgets('without a connection, kept reports lie in their folders', (
    tester,
  ) async {
    reports.add('Rome', ['one'], ReportServer.library, 'Trips/Rome.md');
    await start(tester);
    await openReports(tester);
    await until(tester, () => find.text('Trips').evaluate().isNotEmpty);
    await tapText(tester, 'Trips');
    await until(tester, () => find.text('Rome').evaluate().isNotEmpty);
    await tapText(tester, 'Rome');
    await until(tester, () => find.byType(TextField).evaluate().isNotEmpty);
    await leave(tester);
    await quit(tester);

    reports.offline = true;
    await start(tester);
    await openReports(tester);
    await until(tester, () => find.text('Trips').evaluate().isNotEmpty);
    expect(find.text('Rome'), findsNothing);
    await tapText(tester, 'Trips');
    await until(tester, () => find.text('Rome').evaluate().isNotEmpty);
    await tapText(tester, 'Rome');
    await until(tester, () => find.byType(TextField).evaluate().isNotEmpty);
    expect(field(tester).text, 'one');
    await leave(tester);
  });

  testWidgets('deleting names the file that goes', (tester) async {
    reports.add('Rome', ['one'], ReportServer.library, 'Rome.md');
    await start(tester);
    await open(tester, 'Rome');

    await chooseInMenu(tester, 'reports.delete');
    expect(
      find.text(
        english.text('reports.delete_file_explanation', {'file': 'Rome.md'}),
      ),
      findsOneWidget,
    );
    await tapText(tester, english.text('manage.cancel'));
    expect(reports.has(1), isTrue);
    await leave(tester);
  });

  testWidgets('says while the file lacks what the server has', (tester) async {
    reports.add('Rome', ['one'], ReportServer.library, 'Rome.md');
    await start(tester);
    await open(tester, 'Rome');
    await until(tester, () => reports.openStreams == 1);
    expect(shows('reports.saved'), isTrue);

    reports.failFile(1, failed: true);
    await until(tester, () => shows('reports.file_failed'));
    reports.failFile(1, failed: false);
    await until(tester, () => shows('reports.saved'));
    await leave(tester);
  });

  testWidgets('an admin gives a library without a folder its one', (
    tester,
  ) async {
    role = 'admin';
    directories = [
      {'id': 1, 'path': '/manga', 'library_id': 3, 'scanned': true},
    ];
    reports.add('Old', ['one']);
    await start(tester);
    await openReports(tester);
    await until(tester, () => shows('reports.no_folder'));
    expect(find.text('Old'), findsOneWidget);

    await tapText(tester, english.text('manage.add_folder'));
    expect(shows('manage.scan_for_books'), isFalse);
    expect(shows('manage.own_library'), isFalse);
    expect(shows('manage.type'), isFalse);
    await tester.enterText(find.byType(TextField), '/home/Notes');
    await tapText(tester, english.text('manage.add'));
    await until(tester, () => !shows('manage.folder_path'));
    expect(added, [
      '{"path":"/home/Notes","scanned":true,"create_library":false,"library_id":9}',
    ]);

    await until(tester, () => !shows('reports.no_folder'));
    expect(find.text('Old'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('an empty library without a folder offers it too, but only to '
      'admins', (tester) async {
    role = 'admin';
    await start(tester);
    await openReports(tester);
    await until(tester, () => shows('reports.no_folder'));
    expect(shows('reports.empty'), isTrue);
    await leave(tester);
    await quit(tester);

    role = 'member';
    await start(tester);
    await openReports(tester);
    await until(tester, () => shows('reports.empty'));
    expect(shows('reports.no_folder'), isFalse);
    await leave(tester);
  });

  testWidgets('a report deleted elsewhere can only be read', (tester) async {
    reports.add('Trip', ['one']);
    await start(tester);
    await open(tester, 'Trip');
    await until(tester, () => reports.openStreams == 1);

    reports.delete(1);
    await until(tester, () => shows('reports.problem_deleted'));

    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    expect(field(tester).text, 'one');
    await leave(tester);
  });

  testWidgets('restores a version from the history', (tester) async {
    reports.add('Trip', ['one']);
    reports.edit(1, [
      {'type': 'edit', 'line': 'l1', 'text': 'changed'},
    ]);
    await start(tester);
    await open(tester, 'Trip');

    await chooseInMenu(tester, 'reports.history');
    await until(
      tester,
      () => find.byIcon(Icons.history).evaluate().length == 2,
    );
    await tester.tap(find.byIcon(Icons.history).last);
    await finishTransition(tester);
    await until(tester, () => find.byType(ReportPreview).evaluate().isNotEmpty);
    expect(find.textContaining('one', findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip(english.text('reports.restore')));
    await finishTransition(tester);
    await tester.tap(find.text(english.text('reports.restore')));
    await until(tester, () => find.byType(TextField).evaluate().isNotEmpty);

    expect(field(tester).text, 'one');
    expect(reports.textOf(1), 'one');
    await leave(tester);
  });

  testWidgets('the preview shows the Markdown, and Edit the text again', (
    tester,
  ) async {
    reports.add('Trip', ['# Heading', '', 'Some **bold** text']);
    await start(tester);
    await open(tester, 'Trip');

    await tester.tap(find.byTooltip(english.text('reports.preview')));
    await tester.pump();
    expect(find.text('Heading', findRichText: true), findsOneWidget);
    expect(find.text('Some bold text', findRichText: true), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byTooltip(english.text('reports.edit')));
    await tester.pump();
    expect(field(tester).text, '# Heading\n\nSome **bold** text');
    await leave(tester);
  });

  testWidgets('signing out warns of changes the server lacks', (tester) async {
    reports.add('Trip', ['one']);
    await start(tester);
    await open(tester, 'Trip');
    reports.offline = true;
    await tester.enterText(find.byType(TextField), 'lost');
    await tester.pump(const Duration(seconds: 3));
    await until(tester, () => shows('reports.problem_offline'));
    await leave(tester);

    await chooseInUserMenu(tester, english, 'menu.sign_out');
    await finishTransition(tester);
    expect(
      find.text(english.text('menu.sign_out_reports.one', {'count': 1})),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(english.text('menu.sign_out')),
      ),
    );
    final copies = Directory('${folder.path}/reports/copies');
    await until(tester, () => copies.listSync().isEmpty);
    expect(shows('login.sign_in'), isTrue);
  });

  group('with changes the server lacks,', () {
    /// Starts the app, writes into a report without a connection and leaves it.
    Future<void> startWaiting(
      WidgetTester tester, {
      bool atHome = false,
    }) async {
      reports.add('Trip', ['one']);
      await start(tester, atHome: atHome);
      await open(tester, 'Trip');
      reports.offline = true;
      await tester.enterText(find.byType(TextField), 'waits');
      await tester.pump(const Duration(seconds: 3));
      await until(tester, () => shows('reports.problem_offline'));
      await leave(tester);
    }

    testWidgets('changing the address says so, and sends them first', (
      tester,
    ) async {
      await startWaiting(tester, atHome: true);
      reports
        ..refusal = (503, 'unavailable')
        ..offline = false;
      await chooseInUserMenu(tester, english, 'menu.settings');
      final address = find.ancestor(
        of: find.text(english.text('server.address_label')),
        matching: find.byType(ListTile),
      );
      await pause(tester);
      await tester.scrollUntilVisible(
        address,
        200,
        scrollable: find
            .descendant(
              of: find.byType(SettingsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(address);
      await finishTransition(tester);
      await tester.tap(address);
      await pause(tester);
      expect(
        find.textContaining(
          english.plural('settings.change_public_reports', 1),
        ),
        findsOneWidget,
      );
      await tester.enterText(
        find.byType(TextField).last,
        'https://new.example.ts.net',
      );
      await tester.pump();
      reports.refusal = null;
      await tester.tap(find.text(english.text('settings.change_public')));
      final copies = Directory('${folder.path}/reports/copies');
      await until(
        tester,
        () => shows('login.sign_in') && copies.listSync().isEmpty,
      );
      expect(reports.textOf(1), 'waits');
    });

    testWidgets('changing the server from the login screen asks first', (
      tester,
    ) async {
      await startWaiting(tester);
      await quit(tester);
      // The session ended meanwhile, which leaves what waits on the device.
      await pumpApp(
        tester,
        catalog: english,
        store: MemorySessionStore()
          ..connection = StoredConnection(server: testOrigin),
        server: server(),
        reportsRoot: folder,
      );
      await finishTransition(tester);

      await tester.tap(find.text(english.text('login.change_server')));
      await pause(tester);
      expect(
        find.text(english.plural('login.change_server_reports', 1)),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(english.text('login.change_server')),
        ),
      );
      final copies = Directory('${folder.path}/reports/copies');
      await until(tester, () => copies.listSync().isEmpty);
    });
  });

  group('a Markdown report is downloaded', () {
    late FilePickerPlatform original;
    late _FakeSaver saver;
    setUp(() {
      original = FilePickerPlatform.instance;
      FilePickerPlatform.instance = saver = _FakeSaver();
    });
    tearDown(() => FilePickerPlatform.instance = original);

    testWidgets("with what was just typed, under its file's name", (
      tester,
    ) async {
      reports
        ..add('Rome', ['one'], ReportServer.library, 'Rome.md')
        ..giveAway(1);
      await start(tester);
      await open(tester, 'Rome');
      await tester.enterText(find.byType(TextField), 'one\ntwo');
      await chooseInMenu(tester, 'reports.download');
      await until(tester, () => shows('reports.download_done'));
      final (name, bytes) = saver.saved.single;
      expect(name, 'Rome.md');
      expect(utf8.decode(bytes), 'one\ntwo');
      await leave(tester);
    });

    testWidgets('only once the server has every edit', (tester) async {
      reports.add('Trip', ['one']);
      await start(tester);
      await open(tester, 'Trip');
      reports.offline = true;
      await tester.enterText(find.byType(TextField), 'one!');
      await chooseInMenu(tester, 'reports.download');
      await until(tester, () => shows('reports.download_waiting'));
      expect(saver.asked, 0);

      reports.offline = false;
      await chooseInMenu(tester, 'reports.download');
      await until(tester, () => saver.saved.isNotEmpty);
      final (name, bytes) = saver.saved.single;
      expect(name, 'Trip.md');
      expect(utf8.decode(bytes), 'one!');
      await leave(tester);
    });

    test('without a file under a name every system takes', () {
      String nameOf(String title, [String? file]) => downloadName(
        ReportSummary(
          id: 1,
          libraryId: 1,
          title: title,
          updatedAt: DateTime(2026),
          canManage: true,
          file: file,
        ),
      );
      expect(nameOf('Trip', 'Notes/Trip 2.markdown'), 'Trip 2.markdown');
      expect(nameOf('Größe 1.5'), 'Größe 1.5.md');
      expect(nameOf(r'a/b\c: "d"?'), 'a-b-c- -d--.md');
      expect(nameOf('.hidden'), '-hidden.md');
    });
  });

  testWidgets("another's report has its history, but no Rename and no Delete", (
    tester,
  ) async {
    reports
      ..add('Trip', ['one'])
      ..giveAway(1);
    await start(tester);
    await open(tester, 'Trip');

    await tester.enterText(find.byType(TextField), 'one!');
    await tester.tap(find.byTooltip(english.text('player.more')));
    await finishTransition(tester);
    expect(shows('reports.history'), isTrue);
    expect(shows('reports.rename'), isFalse);
    expect(shows('reports.delete'), isFalse);

    await tester.tapAt(Offset.zero);
    await finishTransition(tester);
    await tester.pump(const Duration(seconds: 3));
    await until(tester, () => reports.textOf(1) == 'one!');
    await leave(tester);
  });

  testWidgets(
    'Home drops the copies of a library taken away, not while reports are off',
    (tester) async {
      reports.add('Trip', ['one']);
      final copies = Directory('${folder.path}/reports/copies');
      await start(tester, followModules: true);
      await open(tester, 'Trip');
      await leave(tester);
      await quit(tester);
      libraries.removeLast();

      reports.off = true;
      await start(tester, followModules: true);
      await pause(tester);
      expect(find.text('Manga'), findsOneWidget);
      expect(copies.listSync(), hasLength(1));
      await quit(tester);

      reports.off = false;
      await start(tester, followModules: true);
      await until(tester, () => copies.listSync().isEmpty);
      expect(cardNamed('Notes'), findsNothing);
    },
  );

  testWidgets('without the app keeping reports, their library is not offered', (
    tester,
  ) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server(),
    );
    await finishTransition(tester);
    expect(cardNamed('Manga'), findsOneWidget);
    expect(cardNamed('Notes'), findsNothing);
  });

  testWidgets('the preview opens web links and loads no picture', (
    tester,
  ) async {
    final opened = <Uri>[];
    await pumpScreen(
      tester,
      catalog: english,
      screen: Scaffold(
        body: ReportPreview(
          text:
              '[site](https://example.com/a)\n\n[file](file:///etc/passwd)\n\n'
              '[script](javascript:alert)\n\n![view](https://example.com/x.png)',
          openLink: (link) async {
            opened.add(link);
            return true;
          },
        ),
      ),
    );
    await tester.pump();

    for (final name in ['site', 'file', 'script']) {
      await tester.tapOnText(find.textRange.ofSubstring(name));
      await tester.pump(const Duration(milliseconds: 500));
    }

    expect(opened, [Uri.parse('https://example.com/a')]);
    expect(find.byType(Image), findsNothing);
    expect(find.text('view', findRichText: true), findsOneWidget);
  });

  group('a Word document', () {
    Map<String, Object?> says(String text) => {
      'type': 'paragraph',
      'heading': null,
      'list': null,
      'style': null,
      'alignment': null,
      'spans': [
        if (text.isNotEmpty)
          {'type': 'text', 'text': text, 'bold': null, 'italic': null},
      ],
    };
    const table = {'type': 'kept', 'kept': 0, 'kind': 'table', 'text': 'cell'};

    WordController editor(WidgetTester tester) =>
        tester.widget<FleatherEditor>(find.byType(FleatherEditor)).controller
            as WordController;

    Future<void> openWord(WidgetTester tester, String title) async {
      await openReports(tester);
      await until(tester, () => find.text(title).evaluate().isNotEmpty);
      await tapText(tester, title);
      await until(
        tester,
        () => find.byType(FleatherEditor).evaluate().isNotEmpty,
      );
    }

    bool canSave(WidgetTester tester) => tester
        .widget<TextButton>(
          find.widgetWithText(TextButton, english.text('reports.save')),
        )
        .enabled;

    Future<void> insert(WidgetTester tester, int at, String text) async {
      editor(tester).replaceText(
        at,
        0,
        text,
        selection: TextSelection.collapsed(offset: at + text.length),
      );
      await tester.pump();
    }

    /// Lets Fleather's undo history and cursor timers run out.
    Future<void> end(WidgetTester tester) async {
      await leave(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('is written in, and only Save changes its file', (
      tester,
    ) async {
      final id = reports.addWord('Letter', [says('Dear Bob'), table]);
      await start(tester);
      await openWord(tester, 'Letter');
      expect(shows('reports.kept_table'), isTrue);
      expect(find.text('cell'), findsOneWidget);
      expect(canSave(tester), isFalse);

      await insert(tester, 8, 'by');
      expect(shows('reports.unsaved'), isTrue);
      expect(reports.saves, isEmpty);

      await tapText(tester, english.text('reports.save'));
      await until(tester, () => shows('reports.saved'));
      expect(reports.saves.single['based_on'], 1);
      expect(reports.blocksOf(id).first, says('Dear Bobby'));
      expect(canSave(tester), isFalse);

      await insert(tester, 0, 'My ');
      await tapText(tester, english.text('reports.save'));
      await until(tester, () => shows('reports.saved'));
      expect(reports.saves.last['based_on'], 2);
      expect(reports.blocksOf(id).first, says('My Dear Bobby'));
      await end(tester);
    });

    testWidgets('is formatted with the toolbar', (tester) async {
      reports.addWord('Letter', [says('one'), says('two')]);
      await start(tester);
      await openWord(tester, 'Letter');

      editor(tester)
          .updateSelection(const TextSelection(baseOffset: 0, extentOffset: 3));
      await tester.pump();
      Future<void> press(String key) async {
        final button = find.byTooltip(english.text(key));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await finishTransition(tester);
      }

      await press('reports.word_bold');
      await press('reports.word_style');
      await tester.tap(
        find.text(english.text('reports.word_heading', {'level': 2})),
        warnIfMissed: false,
      );
      await finishTransition(tester);
      editor(tester).updateSelection(const TextSelection.collapsed(offset: 5));
      await tester.pump();
      await press('reports.word_numbers');
      await press('reports.word_indent');
      await tapText(tester, english.text('reports.save'));
      await until(tester, () => shows('reports.saved'));

      expect(reports.saves.single['blocks'], [
        {
          'type': 'paragraph',
          'heading': 2,
          'list': null,
          'style': 'H2',
          'alignment': null,
          'spans': [
            {'type': 'text', 'text': 'one', 'bold': true, 'italic': null},
          ],
        },
        {
          ...says('two'),
          'list': {'kind': 'number', 'level': 1},
        },
      ]);
      await end(tester);
    });

    testWidgets('gets colours, a font, a size, a style and an alignment', (
      tester,
    ) async {
      reports.addWord('Letter', [says('one')]);
      await start(tester);
      await openWord(tester, 'Letter');
      editor(tester)
          .updateSelection(const TextSelection(baseOffset: 0, extentOffset: 3));
      await tester.pump();

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        // A menu's text is found, its row takes the tap.
        await tester.tap(finder, warnIfMissed: false);
        await finishTransition(tester);
      }

      Future<void> choose(String menu, Finder choice) async {
        await tap(find.byTooltip(english.text(menu)));
        await tap(choice);
      }

      Finder color(String key) => find.byTooltip(english.text(key));
      await choose(
        'reports.word_style',
        find.text(english.text('reports.word_title')),
      );
      expect(find.text('Georgia'), findsOneWidget, reason: "the style's");
      expect(find.text('28'), findsOneWidget);
      await choose('reports.word_font', find.text('Arial'));
      await choose('reports.sheet_size', find.text('12'));
      await choose('reports.sheet_color', color('reports.color_red'));
      await choose('reports.word_highlight', color('reports.color_yellow'));
      await tap(find.byTooltip(english.text('reports.sheet_underline')));
      await tap(find.byTooltip(english.text('reports.sheet_strikethrough')));
      await tap(find.byTooltip(english.text('reports.word_bold')));
      await tap(find.byTooltip(english.text('reports.word_align_justify')));
      await tapText(tester, english.text('reports.save'));
      await until(tester, () => shows('reports.saved'));

      expect(reports.saves.single['looks'], true);
      expect(reports.saves.single['blocks'], [
        {
          'type': 'paragraph',
          'heading': null,
          'list': null,
          'style': 'Title',
          'alignment': 'justify',
          'spans': [
            {
              'type': 'text',
              'text': 'one',
              'bold': false,
              'italic': null,
              'underline': true,
              'strikethrough': true,
              'color': '#ff0000',
              'highlight': '#ffff00',
              'font': 'Arial',
              'half_points': 24,
            },
          ],
        },
      ]);
      await end(tester);
    });

    testWidgets('shows a style of its own by name, and its looks', (
      tester,
    ) async {
      reports.addWord('Letter', [
        {...says('title'), 'style': 'Title'},
        {
          ...says('plain '),
          'style': 'Mine',
          'spans': [
            {'type': 'text', 'text': 'plain '},
            {'type': 'text', 'text': 'big', 'half_points': 96},
          ],
        },
      ]);
      await start(tester);
      await openWord(tester, 'Letter');

      RichText line(String text) => tester.widget(
        find.byWidgetPredicate(
          (widget) => widget is RichText && widget.text.toPlainText() == text,
        ),
      );
      final title = line('title');
      expect(title.textAlign, TextAlign.center);
      expect(title.text.style!.fontFamily, 'Georgia');
      expect(title.text.style!.fontWeight, FontWeight.bold);
      expect(title.text.style!.fontSize, closeTo(28 * 96 / 72, 0.01));
      final height = tester.getSize(find.byWidget(line('plain big'))).height;
      expect(height, greaterThanOrEqualTo(48 * 96 / 72));

      editor(tester).updateSelection(const TextSelection.collapsed(offset: 8));
      await tester.pump();
      expect(find.text('My own'), findsOneWidget);
      await end(tester);
    });

    testWidgets('keeps what is typed while a save removes a table', (
      tester,
    ) async {
      final id = reports.addWord('Letter', [
        table,
        says('text'),
        {...table, 'kept': 1, 'text': 'second'},
      ]);
      await start(tester);
      await openWord(tester, 'Letter');

      final answered = Completer<void>();
      reports.holdsSaves = answered.future;
      editor(tester).replaceText(
        0,
        2,
        '',
        selection: const TextSelection.collapsed(offset: 0),
      );
      await tester.pump();
      await tapText(tester, english.text('reports.save'));
      await until(tester, () => reports.saves.isNotEmpty);
      expect(shows('reports.saving'), isTrue);
      await insert(tester, 0, 'more ');
      answered.complete();
      await until(tester, () => shows('reports.unsaved'));

      await tapText(tester, english.text('reports.save'));
      await until(tester, () => shows('reports.saved'));
      expect(reports.saves.last['blocks'], [
        says('more text'),
        {'type': 'kept', 'kept': 0},
      ]);
      expect(reports.blocksOf(id), hasLength(2));
      await end(tester);
    });

    testWidgets('keeps the text when the file changed, until reloaded', (
      tester,
    ) async {
      final id = reports.addWord('Letter', [says('mine')]);
      await start(tester);
      await openWord(tester, 'Letter');
      reports.rewrite(id, [says('theirs')]);
      await insert(tester, 0, 'still ');
      await tapText(tester, english.text('reports.save'));
      await until(
        tester,
        () => find
            .text(english.text('errors.report_changed'))
            .evaluate()
            .isNotEmpty,
      );
      expect(reports.blocksOf(id), [says('theirs')]);
      expect(editor(tester).document.toPlainText(), 'still mine\n');

      await tapText(tester, english.text('reports.reload'));
      await tapText(tester, english.text('manage.cancel'));
      expect(editor(tester).document.toPlainText(), 'still mine\n');
      await tapText(tester, english.text('reports.reload'));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(english.text('reports.reload')),
        ),
      );
      await until(tester, () => shows('reports.saved'));
      expect(editor(tester).document.toPlainText(), 'theirs\n');
      await end(tester);
    });

    testWidgets('is left with unsaved changes only once confirmed', (
      tester,
    ) async {
      final id = reports.addWord('Letter', [says('text')]);
      await start(tester);
      await openWord(tester, 'Letter');
      await insert(tester, 0, 'new ');

      await tester.tap(find.byType(BackButton));
      await finishTransition(tester);
      expect(shows('reports.leave_question'), isTrue);
      await tapText(tester, english.text('manage.cancel'));
      expect(find.byType(WordScreen), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await finishTransition(tester);
      await tapText(tester, english.text('reports.leave'));
      expect(find.byType(WordScreen), findsNothing);
      expect(reports.blocksOf(id), [says('text')]);
      await end(tester);
    });

    testWidgets('that can only be read says why and has no Save', (
      tester,
    ) async {
      reports.addWord('Contract', [says('text')], readOnly: 'signed');
      await start(tester);
      await openWord(tester, 'Contract');

      expect(shows('reports.read_only_signed'), isTrue);
      expect(shows('reports.save'), isFalse);
      expect(find.byTooltip(english.text('reports.word_bold')), findsNothing);
      expect(
        tester.widget<FleatherEditor>(find.byType(FleatherEditor)).readOnly,
        isTrue,
      );
      await end(tester);
    });

    testWidgets('is made with New, renamed and deleted', (tester) async {
      await start(tester);
      await openReports(tester);
      await until(tester, () => shows('reports.empty'));
      await tester.tap(find.byTooltip(english.text('reports.new')));
      await finishTransition(tester);
      await tapText(tester, english.text('reports.kind_word'));
      await tester.enterText(find.byType(TextField), 'Letter');
      await tester.pump();
      await tapText(tester, english.text('manage.save'));
      await until(
        tester,
        () => find.byType(FleatherEditor).evaluate().isNotEmpty,
      );
      expect(reports.fileOf(1), 'Letter.docx');

      Future<void> choose(String key) async {
        await tester.tap(find.byTooltip(english.text('player.more')).last);
        await finishTransition(tester);
        await tapText(tester, english.text(key));
      }

      await choose('reports.rename');
      await tester.enterText(find.byType(TextField), 'Invoice');
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.save')),
      );
      await until(
        tester,
        () => find.widgetWithText(AppBar, 'Invoice').evaluate().isNotEmpty,
      );
      expect(reports.fileOf(1), 'Invoice.docx');

      // Unsaved changes don't keep a deleted document open.
      await insert(tester, 0, 'text');
      await choose('reports.delete');
      await tapText(tester, english.text('manage.delete'));
      await until(tester, () => !reports.has(1));
      expect(find.byType(WordScreen), findsNothing);
      await end(tester);
    });

    group('is downloaded', () {
      late FilePickerPlatform original;
      late _FakeSaver saver;
      setUp(() {
        original = FilePickerPlatform.instance;
        FilePickerPlatform.instance = saver = _FakeSaver();
      });
      tearDown(() => FilePickerPlatform.instance = original);

      Future<void> openMenu(WidgetTester tester) async {
        await tester.tap(find.byTooltip(english.text('player.more')).last);
        await finishTransition(tester);
      }

      Future<void> download(WidgetTester tester) async {
        await openMenu(tester);
        await tapText(tester, english.text('reports.download'));
      }

      testWidgets('under its own name, by who may not manage it too', (
        tester,
      ) async {
        final id = reports.addWord(
          'Letter',
          [says('text')],
          file: 'Post/Letter.docx',
          readOnly: 'signed',
        );
        reports.giveAway(id);
        await start(tester);
        await openReports(tester);
        await until(tester, () => find.text('Post').evaluate().isNotEmpty);
        await tapText(tester, 'Post');
        await tapText(tester, 'Letter');
        await until(
          tester,
          () => find.byType(FleatherEditor).evaluate().isNotEmpty,
        );

        await openMenu(tester);
        expect(shows('reports.rename'), isFalse);
        expect(shows('reports.delete'), isFalse);
        await tapText(tester, english.text('reports.download'));
        await until(tester, () => shows('reports.download_done'));
        final (name, bytes) = saver.saved.single;
        expect(name, 'Letter.docx');
        expect(bytes, reports.bytesOf(id));
        expect(shows('reports.read_only_signed'), isTrue);
        await end(tester);
      });

      testWidgets('with unsaved changes only after asking', (tester) async {
        final id = reports.addWord('Letter', [says('text')]);
        final before = reports.bytesOf(id);
        await start(tester);
        await openWord(tester, 'Letter');
        await insert(tester, 0, 'new ');

        await download(tester);
        await tapText(tester, english.text('manage.cancel'));
        await pause(tester);
        expect(saver.asked, 0);

        await download(tester);
        await tapText(tester, english.text('reports.download_unsaved'));
        await until(tester, () => saver.saved.isNotEmpty);
        expect(saver.saved.single.$2, before);
        expect(reports.saves, isEmpty);
        expect(shows('reports.unsaved'), isTrue);

        await download(tester);
        await tapText(tester, english.text('reports.download_save'));
        await until(tester, () => saver.saved.length == 2);
        expect(reports.blocksOf(id), [says('new text')]);
        expect(saver.saved.last.$2, reports.bytesOf(id));
        expect(saver.saved.last.$2, isNot(before));
        await end(tester);
      });

      testWidgets('not when the save before it fails', (tester) async {
        final id = reports.addWord('Letter', [says('mine')]);
        await start(tester);
        await openWord(tester, 'Letter');
        reports.rewrite(id, [says('theirs')]);
        await insert(tester, 0, 'still ');
        await download(tester);
        await tapText(tester, english.text('reports.download_save'));
        await until(tester, () => shows('errors.report_changed'));
        await pause(tester);
        expect(saver.asked, 0);

        await tester.tap(find.byType(BackButton));
        await finishTransition(tester);
        await tapText(tester, english.text('reports.leave'));
        await end(tester);
      });

      testWidgets('or it says why not, unless the dialog was closed', (
        tester,
      ) async {
        reports.addWord('Letter', [says('text')]);
        await start(tester);
        await openWord(tester, 'Letter');

        saver.closed = true;
        await download(tester);
        await until(tester, () => saver.asked == 1);
        await pause(tester);
        expect(find.byType(SnackBar), findsNothing);

        saver.failure = const FileSystemException('full');
        await download(tester);
        await until(tester, () => shows('reports.download_not_written'));

        reports.offline = true;
        await download(tester);
        await until(tester, () => shows('connection.unreachable'));
        expect(saver.asked, 2);
        reports.offline = false;
        await end(tester);
      });
    });

    testWidgets('that fails to open can be tried again', (tester) async {
      reports.addWord('Letter', [says('text')]);
      await start(tester);
      await openReports(tester);
      await until(tester, () => find.text('Letter').evaluate().isNotEmpty);
      reports.offline = true;
      await tapText(tester, 'Letter');
      await until(tester, () => shows('browse.reload'));
      reports.offline = false;
      await tapText(tester, english.text('browse.reload'));
      await until(
        tester,
        () => find.byType(FleatherEditor).evaluate().isNotEmpty,
      );
      await end(tester);
    });
  });
}
