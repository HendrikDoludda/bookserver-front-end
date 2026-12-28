import 'dart:io';

import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/report_server.dart';
import '../support/screens.dart';

void main() {
  late Directory folder;
  late ReportServer reports;

  /// The account the server names; null while it can't be reached.
  int? user;

  /// What the server answers every authorized call once it has ended the session.
  var ended = false;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('reports');
    reports = ReportServer();
    user = 1;
    ended = false;
  });
  tearDown(() => folder.deleteSync(recursive: true));

  FakeServer serverOf() => FakeServer((request) async {
    final path = request.url.path;
    if (path == '/api/v1/server') {
      return serverInfoAnswer();
    }
    if (reports.offline) {
      throw http.ClientException('Connection refused');
    }
    if (path == '/api/v1/auth/logout') {
      return http.Response('', 204);
    }
    if (ended) {
      return jsonAnswer({'error': 'unauthorized'}, 401);
    }
    if (path == '/api/v1/auth/login') {
      return jsonAnswer({
        'status': 'ok',
        ...tokensJson(session: 'session-2', refresh: 'refresh-2'),
      });
    }
    if (path == '/api/v1/account') {
      return user == null
          ? throw http.ClientException('Connection refused')
          : jsonAnswer({
              'id': user,
              'username': 'alice',
              'email': 'alice@example.com',
              'role': 'member',
            });
    }
    return await reports.answer(request) ?? notFound();
  }, streamed: reports.streamed);

  Future<(ReportsController, SessionController)> start() async {
    final session = await signedInSession(serverOf());
    final account = AccountController(session: session)..load();
    final controller = ReportsController(
      session: session,
      account: account,
      root: () async => folder,
    );
    await controller.load();
    addTearDown(controller.dispose);
    await pumpEventQueue();
    return (controller, session);
  }

  /// The copies on the device.
  List<File> copies() {
    final kept = Directory('${folder.path}/reports/copies');
    return kept.existsSync()
        ? kept.listSync().whereType<File>().toList()
        : const [];
  }

  /// Writes [text] into the report [id] and leaves it.
  Future<void> write(ReportsController controller, int id, String text) async {
    final report = await controller.open(id);
    report.write(text);
    await controller.close(report);
  }

  test('a new report is on the server and opens empty', () async {
    final (controller, _) = await start();

    final created = await controller.create(ReportServer.library, 'Trip');
    await write(controller, created.id, 'one\ntwo');

    expect(reports.textOf(created.id), 'one\ntwo');
    expect(
      (await controller.reports(ReportServer.library)).single.title,
      'Trip',
    );
    expect(controller.waitingCount, 0);
    expect(reports.openStreams, 0);
  });

  test('a new Word document is not kept on the device', () async {
    final (controller, _) = await start();

    final created = await controller.create(
      ReportServer.library,
      'Letter',
      kind: ReportKind.word,
    );
    expect(created.kind, ReportKind.word);
    expect(copies(), isEmpty);

    final document = await controller.document(created.id);
    final saved = await controller.saveDocument(
      created.id,
      basedOn: document.revision,
      blocks: const [
        WordParagraph(spans: [WordText('one')]),
      ],
    );
    expect(saved.revision, document.revision + 1);
    expect(saved.blocks, const [
      WordParagraph(spans: [WordText('one')]),
    ]);
    expect(copies(), isEmpty);
  });

  test('a new Excel file is not kept on the device', () async {
    final (controller, _) = await start();

    final created = await controller.create(
      ReportServer.library,
      'Costs',
      kind: ReportKind.excel,
    );
    expect(created.kind, ReportKind.excel);
    final book = await controller.workbook(created.id, language: 'en');
    final saved = await controller.saveWorkbook(
      created.id,
      basedOn: book.revision,
      changes: const WorkbookChanges(
        cells: [CellChange(0, (row: 1, column: 1), value: TextCell('one'))],
      ),
      sheet: 0,
      language: 'en',
    );
    expect(saved.revision, book.revision + 1);
    expect(
      saved.sheet.cellAt((row: 1, column: 1)).value,
      const TextCell('one'),
    );
    expect(copies(), isEmpty);
  });

  test(
    'a report opened before opens, and is edited, without the server',
    () async {
      final id = reports.add('Trip', ['one']);
      reports.add('Never opened');
      final (first, _) = await start();
      await first.close(await first.open(id));

      reports.offline = true;
      final (controller, _) = await start();
      expect(
        (await controller.reports(ReportServer.library)).single.title,
        'Trip',
      );
      await write(controller, id, 'one\noffline');
      expect(controller.waitingCount, 1);
      await expectLater(
        controller.open(2),
        throwsA(isA<ConnectionException>()),
      );

      // Killed and started once more, now with the server back.
      reports.offline = false;
      final (last, _) = await start();
      await last.sendWaiting();

      expect(reports.textOf(id), 'one\noffline');
      expect(last.waitingCount, 0);
    },
  );

  test('without the server and without copies, the list says why', () async {
    final (controller, _) = await start();
    reports.offline = true;

    await expectLater(
      controller.reports(ReportServer.library),
      throwsA(isA<ConnectionException>()),
    );
  });

  test('renames and deletes, on the device too', () async {
    final id = reports.add('Trip', ['one']);
    final (controller, _) = await start();
    await controller.close(await controller.open(id));

    await controller.rename(id, 'Journey');
    expect(reports.titleOf(id), 'Journey');
    reports.offline = true;
    expect(
      (await controller.reports(ReportServer.library)).single.title,
      'Journey',
    );
    reports.offline = false;

    await controller.delete(id);
    expect(reports.has(id), isFalse);
    expect(copies(), isEmpty);
    // Gone already counts as deleted.
    await controller.delete(id);
  });

  test('the list tells the copies where their files are now', () async {
    final moved = reports.add('Moved', ['one'], ReportServer.library, 'M.md');
    final waits = reports.add('Waits', ['two'], ReportServer.library, 'W.md');
    final (first, _) = await start();
    for (final id in [moved, waits]) {
      await first.close(await first.open(id));
    }
    reports
      ..move(moved, 'Trips/M.md')
      ..offline = true;
    await write(first, waits, 'two\nunsent');
    reports.offline = false;

    await first.reports(ReportServer.library);
    await first.sendWaiting();
    expect(reports.textOf(waits), 'two\nunsent');

    reports.offline = true;
    final (controller, _) = await start();
    final kept = await controller.reports(ReportServer.library);
    expect(
      {for (final one in kept) one.title: one.folder},
      {'Moved': 'Trips', 'Waits': ''},
    );
    final opened = await controller.open(moved);
    expect(opened.text, 'one');
    await controller.close(opened);
  });

  test('a copy from before reports had files still opens', () async {
    final id = reports.add('Trip', ['one'], ReportServer.library, 'Trip.md');
    final (first, _) = await start();
    await first.close(await first.open(id));
    final copy = copies().single;
    copy.writeAsStringSync(
      copy.readAsStringSync().replaceFirst(
        '"file":"Trip.md","file_failed":false,',
        '',
      ),
    );
    reports.offline = true;

    final (controller, _) = await start();

    expect(controller.kept.single.file, isNull);
    final report = await controller.open(id);
    expect(report.text, 'one');
    await controller.close(report);
  });

  test('a copy goes once the list no longer has its report', () async {
    final id = reports.add('Trip', ['one']);
    final (controller, _) = await start();
    await controller.close(await controller.open(id));
    expect(copies(), hasLength(1));

    reports.delete(id);
    expect(await controller.reports(ReportServer.library), isEmpty);

    expect(copies(), isEmpty);
  });

  test("one library's list leaves another's copies alone", () async {
    final here = reports.add('Here', ['one']);
    final there = reports.add('There', ['two'], 10);
    final (controller, _) = await start();
    await controller.close(await controller.open(here));
    await controller.close(await controller.open(there));

    expect((await controller.reports(10)).single.title, 'There');
    expect(copies(), hasLength(2));

    reports.offline = true;
    expect((await controller.reports(ReportServer.library)).single.id, here);
    expect((await controller.reports(10)).single.id, there);
    expect([for (final one in controller.kept) one.id], [there, here]);
  });

  test(
    'the copies of a library no longer seen go, unsent edits stay',
    () async {
      final read = reports.add('Read', ['one']);
      final written = reports.add('Written', ['two']);
      final other = reports.add('Other', ['three'], 10);
      final (controller, _) = await start();
      for (final id in [read, written, other]) {
        await controller.close(await controller.open(id));
      }
      reports.hidden.add(ReportServer.library);
      await write(controller, written, 'two\nunsent');

      await controller.keepOnly({10});

      expect({for (final one in controller.kept) one.id}, {written, other});
      expect(copies(), hasLength(2));
      expect(controller.waitingCount, 1);

      reports.hidden.clear();
      await controller.sendWaiting();
      expect(reports.textOf(written), 'two\nunsent');
    },
  );

  test('a copy from before reports had libraries is dropped', () async {
    final id = reports.add('Trip', ['one']);
    final (first, _) = await start();
    await first.close(await first.open(id));
    final copy = copies().single;
    copy.writeAsStringSync(
      copy.readAsStringSync().replaceFirst('"library_id":9,', ''),
    );

    final (controller, _) = await start();

    expect(controller.kept, isEmpty);
    expect(copies(), isEmpty);
  });

  test('switched off, reports keep their copies', () async {
    final id = reports.add('Trip', ['one']);
    final (controller, _) = await start();
    await controller.close(await controller.open(id));
    reports.off = true;

    await expectLater(
      controller.reports(ReportServer.library),
      throwsA(isA<ApiException>()),
    );
    await write(controller, id, 'one!');
    expect(controller.waitingCount, 1);

    reports.off = false;
    await controller.sendWaiting();
    expect(reports.textOf(id), 'one!');
  });

  test("the user's sign-out sends what waits and deletes every copy", () async {
    final id = reports.add('Trip', ['one']);
    final (controller, session) = await start();
    final report = await controller.open(id);
    report.write('one!');

    await controller.signOutWith(session.logOut);
    await controller.close(report);
    await pumpEventQueue();

    expect(session.stage, isA<LoggedOut>());
    expect(reports.textOf(id), 'one!');
    expect(copies(), isEmpty);
  });

  test('signing out without the server deletes what waits as well', () async {
    final id = reports.add('Trip', ['one']);
    final (controller, session) = await start();
    await controller.close(await controller.open(id));
    reports.offline = true;
    await write(controller, id, 'lost');
    expect(controller.waitingCount, 1);
    expect(controller.waitingOn(testOrigin), 1);

    await controller.signOutWith(session.logOut);

    expect(copies(), isEmpty);
    expect(controller.waitingOn(testOrigin), 0);
  });

  test('a session the server ended leaves only unsent edits, for the same '
      'account', () async {
    final id = reports.add('Trip', ['one']);
    final other = reports.add('Read only', ['two']);
    final (controller, session) = await start();
    await controller.close(await controller.open(other));
    final report = await controller.open(id);
    reports.offline = true;
    report.write('one\nunsent');
    await report.send();
    reports.offline = false;
    ended = true;
    await expectLater(
      controller.reports(ReportServer.library),
      throwsA(isA<SessionEndedException>()),
    );
    await controller.close(report);
    await pumpEventQueue();
    expect(copies(), hasLength(1));
    expect(controller.waitingCount, 0);

    // Someone else signs in on the device: the first user's text stays out of their account.
    ended = false;
    user = 2;
    reports.requests.clear();
    await session.logIn('bob', 'password');
    await pumpEventQueue();
    await controller.sendWaiting();
    expect(controller.waitingCount, 0);
    expect(reports.requests, isEmpty);
    expect(reports.textOf(id), 'one');

    await session.logOut();
    user = 1;
    await session.logIn('alice', 'password');
    await pumpEventQueue();
    await controller.sendWaiting();
    expect(reports.textOf(id), 'one\nunsent');
  });

  test("a report left open never writes into another account's", () async {
    final id = reports.add('Trip', ['one']);
    final (controller, session) = await start();
    final report = await controller.open(id);
    await session.logOut();
    user = 2;
    await session.logIn('bob', 'password');
    await pumpEventQueue();

    report.write('from alice');
    await report.send();

    expect(reports.batches, isEmpty);
    expect(controller.waitingCount, 0);
    await controller.close(report);
  });

  test('forgetting a server deletes its copies', () async {
    final id = reports.add('Trip', ['one']);
    final (controller, _) = await start();
    await controller.close(await controller.open(id));

    await controller.deleteServer(Uri.parse('https://elsewhere.example.com'));
    expect(copies(), hasLength(1));
    await controller.deleteServer(testOrigin);
    expect(copies(), isEmpty);
  });

  test(
    'opened while its last edits are on their way, it is the same report',
    () async {
      final id = reports.add('Trip', ['one']);
      final (controller, _) = await start();
      final report = await controller.open(id);
      report.write('one!');

      final closing = controller.close(report);
      final again = await controller.open(id);
      await closing;

      expect(again, same(report));
      expect(again.shown, isTrue);
      await controller.close(again);
      expect(reports.openStreams, 0);
    },
  );

  test('a copy that no longer reads is dropped, the others stay', () async {
    final id = reports.add('Trip', ['one']);
    final (first, _) = await start();
    await first.close(await first.open(id));
    File('${folder.path}/reports/copies/broken.json').writeAsStringSync('{');
    // What a write the app was killed in leaves.
    File('${folder.path}/reports/copies/cut.json.tmp').writeAsStringSync('{');

    reports.offline = true;
    final (controller, _) = await start();

    expect((await controller.reports(ReportServer.library)).single.id, id);
    expect(copies(), hasLength(1));
  });

  test('says when the account is unknown and the server away', () async {
    user = null;
    final (controller, _) = await start();
    await expectLater(controller.open(1), throwsA(isA<ConnectionException>()));
  });
}
