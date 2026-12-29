import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/scan_screen.dart';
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

  /// Starts the app signed in as an admin and opens Manage → Scans. Pumps by time: a running
  /// scan's progress bar never settles.
  Future<void> openScans(WidgetTester tester, ManageServer server) async {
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
    await tester.tap(find.text(english.text('manage.scans')));
    await finishTransition(tester);
  }

  /// Lets the next ask for the status go out and its answer show.
  Future<void> nextPoll(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
  }

  int statusAsks(ManageServer server) =>
      requestedPaths(server.fake)
          .where((path) => path == '/api/v1/scan/status')
          .length;

  int folderAsks(ManageServer server) =>
      requestedPaths(server.fake)
          .where((path) => path == '/api/v1/directories')
          .length;

  /// Waits for the next ask for the status, then answers how long after it the following one goes
  /// out, to 100 ms; ten seconds without one fail the test.
  Future<Duration> gapBetweenAsks(
    WidgetTester tester,
    ManageServer server,
  ) async {
    const step = Duration(milliseconds: 100);
    Future<Duration> untilAsked() async {
      final asked = statusAsks(server);
      var waited = Duration.zero;
      while (statusAsks(server) == asked) {
        if (waited >= const Duration(seconds: 10)) {
          fail('The status was not asked for within 10 seconds.');
        }
        await tester.pump(step);
        waited += step;
      }
      return waited;
    }

    await untilAsked();
    return untilAsked();
  }

  /// The card titled by [titleKey].
  Finder card(String titleKey) => find.ancestor(
    of: find.text(english.text(titleKey)),
    matching: find.byType(Card),
  );

  Finder inCard(String titleKey, String text) =>
      find.descendant(of: card(titleKey), matching: find.text(text));

  /// The number under the label [labelKey] in the card titled [titleKey].
  String countIn(WidgetTester tester, String titleKey, String labelKey) {
    final label = find
        .descendant(
          of: card(titleKey),
          matching: find.text(english.text(labelKey)),
        )
        .first;
    final count = find.ancestor(of: label, matching: find.byType(Column)).first;
    final [_, number] = [
      for (final text in tester.widgetList<Text>(
        find.descendant(of: count, matching: find.byType(Text)),
      ))
        text.data,
    ];
    return number!;
  }

  /// The texts of the card titled [titleKey], top to bottom.
  List<String?> textsIn(WidgetTester tester, String titleKey) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(of: card(titleKey), matching: find.byType(Text)),
    ))
      text.data,
  ];

  FilledButton scanAll(WidgetTester tester) => tester.widget<FilledButton>(
    find.ancestor(
      of: find.text(english.text('manage.scan_all')),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    ),
  );

  testWidgets(
    'with no scan running or waiting, the last scan shows how it ended, and nothing is asked again',
    (tester) async {
      final server = ManageServer(
        scanStatus: scanStatusJson(
          last: finishedScanJson(
            finished: DateTime(2026, 12, 6, 14, 5),
            added: 3,
            updated: 1,
            unchanged: 120,
            moved: 2,
            removed: 4,
          ),
        ),
      );
      await openScans(tester, server);

      expect(find.text(english.text('manage.scan_idle')), findsOneWidget);
      expect(card('manage.scan_running'), findsNothing);
      expect(card('manage.scan_waiting'), findsNothing);
      expect(
        inCard('manage.scan_last', english.text('manage.scan_completed')),
        findsOneWidget,
      );
      expect(
        inCard(
          'manage.scan_last',
          english.text('manage.scan_finished_at', {
            'time': 'Dec 6, 2026 2:05 PM',
          }),
        ),
        findsOneWidget,
      );
      expect(
        [
          for (final label in [
            'manage.scan_added',
            'manage.scan_updated',
            'manage.scan_unchanged',
            'manage.scan_moved',
            'manage.scan_removed',
            'manage.scan_problems',
          ])
            countIn(tester, 'manage.scan_last', label),
        ],
        ['3', '1', '120', '2', '4', '0'],
      );
      expect(
        inCard('manage.scan_last', english.text('manage.scan_scope_all')),
        findsOneWidget,
      );
      expect(
        inCard('manage.scan_last', english.text('manage.scan_trigger_request')),
        findsOneWidget,
      );
      expect(
        inCard(
          'manage.scan_last',
          english.text('manage.scan_took', {'time': '5:00'}),
        ),
        findsOneWidget,
      );
      expect(
        inCard('manage.scan_last', english.text('manage.scan_steps')),
        findsNothing,
        reason: 'no measures, as from a scan that stopped early',
      );
      expect(scanAll(tester).enabled, isTrue);
      // The folders head problems, and there are none.
      expect(folderAsks(server), 0);

      final asked = statusAsks(server);
      await tester.pump(const Duration(seconds: 10));
      expect(statusAsks(server), asked);
    },
  );

  testWidgets(
    'the last scan shows how long it took, the time of each step, what it hashed and its slowest books',
    (tester) async {
      final server = ManageServer(
        scanStatus: scanStatusJson(
          last: finishedScanJson(
            started: DateTime(2026, 12, 6, 14),
            finished: DateTime(2026, 12, 6, 15, 1, 7),
            added: 900,
            measures: scanMeasuresJson(
              walkMs: 1200,
              hashMs: 845000,
              detailsMs: 120440,
              storeMs: 9000,
              threads: 4,
              bytesHashed: 312000000000,
              slowest: [
                slowBookJson(
                  'Manga/Berserk Deluxe v01.cbz',
                  size: 2400000000,
                  ms: 41000,
                ),
                slowBookJson(
                  'Pluto v01',
                  directoryId: 2,
                  format: 'image_comic',
                  ms: 960,
                ),
              ],
            ),
          ),
        ),
      );
      await openScans(tester, server);

      expect(
        inCard(
          'manage.scan_last',
          english.text('manage.scan_took', {'time': '1:01:07'}),
        ),
        findsOneWidget,
      );
      expect(
        [
          for (final label in [
            'manage.scan_step_walk',
            'manage.scan_step_hash',
            'manage.scan_step_details',
            'manage.scan_step_store',
          ])
            countIn(tester, 'manage.scan_last', label),
        ],
        ['1.2 s', '845 s', '120.4 s', '9 s'],
      );
      expect(
        inCard(
          'manage.scan_last',
          english.text('manage.scan_threads', {'count': '4'}),
        ),
        findsOneWidget,
      );
      expect(
        inCard(
          'manage.scan_last',
          english.text('manage.scan_bytes_hashed', {'size': '312 GB'}),
        ),
        findsOneWidget,
      );
      final texts = textsIn(tester, 'manage.scan_last');
      expect(
        texts.sublist(texts.indexOf(english.text('manage.scan_slowest'))),
        [
          english.text('manage.scan_slowest'),
          'Manga/Berserk Deluxe v01.cbz',
          'CBZ · 2.4 GB · 41 s',
          'Pluto v01',
          'Image folder · 1 s',
        ],
        reason: 'slowest first, each with what the server knows of it',
      );
    },
  );

  testWidgets('a scan read by one thread says nothing of threads', (
    tester,
  ) async {
    await openScans(
      tester,
      ManageServer(
        scanStatus: scanStatusJson(
          last: finishedScanJson(measures: scanMeasuresJson(walkMs: 1200)),
        ),
      ),
    );

    expect(
      inCard('manage.scan_last', english.text('manage.scan_steps')),
      findsOneWidget,
    );
    expect(find.textContaining('threads'), findsNothing);
  });

  testWidgets('a server that never scanned says only that nothing runs', (
    tester,
  ) async {
    await openScans(tester, ManageServer());

    expect(find.text(english.text('manage.scan_idle')), findsOneWidget);
    expect(find.byType(Card), findsNothing);
  });

  testWidgets('a running scan shows its phase, start, folders and triggers, is asked for every 2 seconds, '
      'and the asking stops once it ended', (tester) async {
    final server = ManageServer(
      scanStatus: scanStatusJson(
        current: runningScanJson(
          scope: foldersScope(['/books/manga', '/books/comics/Saga']),
          triggers: ['directory_added', 'watcher'],
          started: DateTime(2026, 12, 6, 14),
          elapsedSeconds: 3723,
        ),
      ),
    );
    await openScans(tester, server);

    expect(
      inCard('manage.scan_running', english.text('manage.scan_phase_walking')),
      findsOneWidget,
    );
    expect(
      inCard(
        'manage.scan_running',
        english.text('manage.scan_started_at', {'time': 'Dec 6, 2026 2:00 PM'}),
      ),
      findsOneWidget,
    );
    expect(
      inCard(
        'manage.scan_running',
        english.text('manage.scan_elapsed', {'time': '1:02:03'}),
      ),
      findsOneWidget,
    );
    expect(
      textsIn(
        tester,
        'manage.scan_running',
      ).where((text) => text?.startsWith('Now reading') ?? false),
      isEmpty,
      reason: 'no book while it looks for books',
    );
    expect(inCard('manage.scan_running', '/books/manga'), findsOneWidget);
    expect(inCard('manage.scan_running', '/books/comics/Saga'), findsOneWidget);
    expect(
      inCard(
        'manage.scan_running',
        english.text('manage.scan_trigger_directory_added'),
      ),
      findsOneWidget,
    );
    expect(
      inCard(
        'manage.scan_running',
        english.text('manage.scan_trigger_watcher'),
      ),
      findsOneWidget,
    );
    expect(find.text(english.text('manage.scan_idle')), findsNothing);
    expect(scanAll(tester).enabled, isFalse);

    server.scanStatus = scanStatusJson(
      current: runningScanJson(
        phase: 'reading',
        found: 20,
        added: 2,
        unchanged: 3,
        failed: 1,
        book: 'Manga/Berserk v01.cbz',
        elapsedSeconds: 754,
      ),
    );
    expect(await gapBetweenAsks(tester, server), const Duration(seconds: 2));
    expect(
      inCard(
        'manage.scan_running',
        english.text('manage.scan_book', {'book': 'Manga/Berserk v01.cbz'}),
      ),
      findsOneWidget,
    );
    expect(
      inCard(
        'manage.scan_running',
        english.text('manage.scan_elapsed', {'time': '12:34'}),
      ),
      findsOneWidget,
    );
    expect(
      inCard(
        'manage.scan_running',
        english.text('manage.scan_phase_reading', {'done': '6', 'found': '20'}),
      ),
      findsOneWidget,
    );
    expect(countIn(tester, 'manage.scan_running', 'manage.scan_found'), '20');
    expect(countIn(tester, 'manage.scan_running', 'manage.scan_problems'), '1');

    server.scanStatus = scanStatusJson(last: finishedScanJson(added: 2));
    await nextPoll(tester);
    expect(card('manage.scan_running'), findsNothing);
    expect(find.text(english.text('manage.scan_idle')), findsOneWidget);
    expect(countIn(tester, 'manage.scan_last', 'manage.scan_added'), '2');
    expect(scanAll(tester).enabled, isTrue);

    final ended = statusAsks(server);
    await tester.pump(const Duration(seconds: 10));
    expect(statusAsks(server), ended);
  });

  testWidgets('a waiting scan shows its folders and triggers, and waits for the running one only while one '
      'runs', (tester) async {
    final server = ManageServer(
      scanStatus: scanStatusJson(
        current: runningScanJson(),
        pending: pendingScanJson(triggers: ['request', 'watcher']),
      ),
    );
    await openScans(tester, server);

    expect(
      inCard('manage.scan_waiting', english.text('manage.scan_waiting_help')),
      findsOneWidget,
    );
    expect(
      inCard('manage.scan_waiting', english.text('manage.scan_scope_all')),
      findsOneWidget,
    );
    expect(
      inCard(
        'manage.scan_waiting',
        english.text('manage.scan_trigger_request'),
      ),
      findsOneWidget,
    );
    expect(
      inCard(
        'manage.scan_waiting',
        english.text('manage.scan_trigger_watcher'),
      ),
      findsOneWidget,
    );
    expect(scanAll(tester).enabled, isFalse);

    server.scanStatus = scanStatusJson(
      pending: pendingScanJson(scope: foldersScope(['/books/manga'])),
    );
    await nextPoll(tester);
    expect(card('manage.scan_waiting'), findsOneWidget);
    expect(find.text(english.text('manage.scan_waiting_help')), findsNothing);
    expect(inCard('manage.scan_waiting', '/books/manga'), findsOneWidget);
    expect(find.text(english.text('manage.scan_idle')), findsNothing);
    expect(scanAll(tester).enabled, isFalse);

    // Still waiting, so still asked for.
    final asked = statusAsks(server);
    await nextPoll(tester);
    expect(statusAsks(server), asked + 1);
    server.scanStatus = scanStatusJson();
    await nextPoll(tester);
  });

  testWidgets('a scan that stopped early lists its problems under their folders, and says how many more '
      'it had', (tester) async {
    final server = ManageServer(
      directories: [
        directoryJson(2, '/books/manga'),
        directoryJson(3, '/books/comics'),
      ],
      scanStatus: scanStatusJson(
        last: finishedScanJson(
          outcome: 'failed',
          failureCount: 250,
          failures: [
            scanFailureJson(2, 'Berserk', 'folder_unreadable'),
            scanFailureJson(2, 'Berserk/v01.cbz', 'file_unreadable'),
            scanFailureJson(3, '', 'directory_missing'),
            scanFailureJson(3, 'Saga/01.cbz', 'exploded'),
            scanFailureJson(9, 'Old/a.cbz', 'store_failed'),
          ],
        ),
      ),
    );
    await openScans(tester, server);

    final texts = textsIn(tester, 'manage.scan_last');
    final problems = texts.lastIndexOf(english.text('manage.scan_problems'));
    expect(texts.first, english.text('manage.scan_last'));
    expect(texts[1], english.text('manage.scan_failed'));
    expect(texts.sublist(problems), [
      english.text('manage.scan_problems'),
      '/books/manga',
      'Berserk',
      english.text('scan_problems.folder_unreadable'),
      'Berserk/v01.cbz',
      english.text('scan_problems.file_unreadable'),
      '/books/comics',
      english.text('scan_problems.directory_missing'),
      'Saga/01.cbz',
      // A problem this app has no text for.
      english.text('connection.unexpected_answer'),
      // A folder removed since the scan has no path to head its problems.
      'Old/a.cbz',
      english.text('scan_problems.store_failed'),
      english.text('manage.scan_problems_shown', {
        'shown': '5',
        'total': '250',
      }),
    ]);
    expect(countIn(tester, 'manage.scan_last', 'manage.scan_problems'), '250');
    expect(folderAsks(server), 1);
  });

  testWidgets(
    'the folders load once for each scan with problems, not with every ask',
    (tester) async {
      final server = ManageServer(
        directories: [directoryJson(2, '/books/manga')],
        scanStatus: scanStatusJson(
          current: runningScanJson(),
          last: finishedScanJson(
            failures: [scanFailureJson(2, 'a.cbz', 'file_unreadable')],
          ),
        ),
      );
      await openScans(tester, server);
      expect(folderAsks(server), 1);

      await nextPoll(tester);
      await nextPoll(tester);
      expect(folderAsks(server), 1);

      server.directories.add(directoryJson(4, '/books/new'));
      server.scanStatus = scanStatusJson(
        last: finishedScanJson(
          finished: DateTime(2026, 12, 6, 15),
          failures: [scanFailureJson(4, 'b.cbz', 'file_unreadable')],
        ),
      );
      await nextPoll(tester);
      expect(folderAsks(server), 2);
      expect(inCard('manage.scan_last', '/books/new'), findsOneWidget);
    },
  );

  testWidgets(
    'Scan all shows the scan waiting at once, turns itself off, and the asking starts',
    (tester) async {
      final server = ManageServer();
      await openScans(tester, server);
      final asked = statusAsks(server);

      await tester.tap(find.text(english.text('manage.scan_all')));
      await tester.pump();

      expect(server.changes, ['POST /api/v1/scan']);
      expect(card('manage.scan_waiting'), findsOneWidget);
      expect(find.text(english.text('manage.scan_idle')), findsNothing);
      expect(scanAll(tester).enabled, isFalse);
      expect(statusAsks(server), asked);

      server.scanStatus = scanStatusJson(current: runningScanJson());
      await nextPoll(tester);
      expect(statusAsks(server), asked + 1);
      expect(card('manage.scan_running'), findsOneWidget);
      server.scanStatus = scanStatusJson();
      await nextPoll(tester);
    },
  );

  testWidgets(
    'Scan all refused while another scan started says why, and shows that scan',
    (tester) async {
      final server = ManageServer();
      await openScans(tester, server);
      // Another admin, or the watcher, started one since the screen asked.
      server.scanStatus = scanStatusJson(current: runningScanJson());

      await tester.tap(find.text(english.text('manage.scan_all')));
      await tester.pump();
      await tester.pump();

      expect(
        find.text(english.text('errors.scan_in_progress')),
        findsOneWidget,
      );
      expect(card('manage.scan_running'), findsOneWidget);
      server.scanStatus = scanStatusJson();
      await nextPoll(tester);
    },
  );

  testWidgets('leaving the screen stops the asking', (tester) async {
    final server = ManageServer(
      scanStatus: scanStatusJson(current: runningScanJson()),
    );
    await openScans(tester, server);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    final asked = statusAsks(server);
    await tester.pump(const Duration(seconds: 10));

    expect(find.byType(ScanScreen), findsNothing);
    expect(statusAsks(server), asked);
  });

  testWidgets(
    'an ask that fails keeps the status on screen and says why; Reload asks again',
    (tester) async {
      final server = ManageServer(
        scanStatus: scanStatusJson(current: runningScanJson()),
      );
      await openScans(tester, server);

      server.refuse = (request) => request.url.path == '/api/v1/scan/status'
          ? jsonAnswer({'error': 'internal_error'}, 500)
          : null;
      await nextPoll(tester);

      expect(find.text(english.text('errors.internal_error')), findsOneWidget);
      expect(card('manage.scan_running'), findsOneWidget);
      final asked = statusAsks(server);
      await tester.pump(const Duration(seconds: 10));
      expect(statusAsks(server), asked);

      server
        ..refuse = null
        ..scanStatus = scanStatusJson();
      await tester.tap(find.byTooltip(english.text('manage.reload')));
      await tester.pump();
      await tester.pump();

      expect(statusAsks(server), asked + 1);
      expect(find.text(english.text('errors.internal_error')), findsNothing);
      expect(find.text(english.text('manage.scan_idle')), findsOneWidget);
    },
  );

  testWidgets('a first ask that fails says why, with Reload under it', (
    tester,
  ) async {
    final server = ManageServer()
      ..refuse = (request) => request.url.path == '/api/v1/scan/status'
          ? jsonAnswer({'error': 'internal_error'}, 500)
          : null;
    await openScans(tester, server);

    expect(find.text(english.text('errors.internal_error')), findsOneWidget);
    expect(find.text(english.text('manage.scan_all')), findsNothing);

    server.refuse = null;
    await tester.tap(
      find.widgetWithText(FilledButton, english.text('manage.reload')),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text(english.text('manage.scan_idle')), findsOneWidget);
  });

  testWidgets(
    'a status asked for before Scan all answered never hides the scan it started',
    (tester) async {
      final server = ManageServer();
      await openScans(tester, server);
      final asking = Completer<void>();
      server.hold = (request) =>
          request.url.path == '/api/v1/scan/status' ? asking.future : null;

      await tester.tap(find.byTooltip(english.text('manage.reload')));
      await tester.pump();
      await tester.tap(find.text(english.text('manage.scan_all')));
      await tester.pump();
      await tester.pump();
      expect(card('manage.scan_waiting'), findsOneWidget);

      // The status the Reload gets was read before the scan was asked for.
      server
        ..hold = null
        ..scanStatus = scanStatusJson();
      asking.complete();
      await tester.pump();
      await tester.pump();

      expect(card('manage.scan_waiting'), findsOneWidget);
      expect(find.text(english.text('manage.scan_idle')), findsNothing);
      // Nothing is loading any more.
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await nextPoll(tester);
    },
  );
}
