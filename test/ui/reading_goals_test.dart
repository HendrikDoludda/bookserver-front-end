import 'dart:convert';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart' show ProgressBar;
import 'package:bookserver/ui/reading_goals.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// What the server holds, each period's goal: its kind, target and how much of it is done.
  late Map<String, (String, int, int)> goals;
  late List<String> changes;

  setUp(() {
    goals = {'day': ('time', 60, 15), 'month': ('books', 3, 4)};
    changes = [];
  });

  FakeServer serverWith({bool books = true, http.Response? refusal}) =>
      bookServer((request) async {
        final path = request.url.path;
        const goalPath = '/api/v1/account/goals/';
        if (path.startsWith(goalPath)) {
          if (refusal != null) {
            return refusal;
          }
          final period = path.substring(goalPath.length);
          changes.add('${request.method} $period ${request.body}'.trim());
          if (request.method == 'DELETE') {
            goals.remove(period);
          } else if (jsonDecode(request.body) case {
            'kind': final String kind,
            'target': final int target,
          }) {
            goals[period] = (kind, target, 0);
          }
          return http.Response('', 204);
        }
        return switch (path) {
          '/api/v1/libraries' => jsonAnswer(const <Object?>[]),
          '/api/v1/modules' => jsonAnswer([
            {'name': 'books', 'enabled': books},
            {'name': 'music', 'enabled': !books},
          ]),
          '/api/v1/account/goals' => jsonAnswer([
            for (final MapEntry(key: period, value: (kind, target, done))
                in goals.entries)
              {'period': period, 'kind': kind, 'target': target, 'done': done},
          ]),
          '/api/v1/account/statistics' => jsonAnswer({
            'year': DateTime.now().year,
            'first_year': null,
            'books_finished': List.filled(12, 0),
            'series_completed': 0,
            'reading_seconds': List.filled(12, 0),
            'listening_seconds': List.filled(12, 0),
            'current_streak': 0,
            'longest_streak': 0,
          }),
          '/api/v1/music/statistics' => jsonAnswer({
            'year': DateTime.now().year,
            'first_year': null,
            'listening_seconds': List.filled(12, 0),
          }),
          _ => notFound(),
        };
      });

  Future<void> open(
    WidgetTester tester,
    FakeServer server, {
    Size size = const Size(800, 1800),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      followModules: true,
    );
    await tester.pumpAndSettle();
    await chooseInUserMenu(tester, english, 'menu.statistics');
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder text(String key) => find.text(english.text(key));
  Finder field(String key) => find.widgetWithText(TextField, english.text(key));
  Future<void> save(WidgetTester tester) => press(tester, text('manage.save'));

  testWidgets('shows how far each goal is, its bar full at most', (
    tester,
  ) async {
    await open(tester, serverWith());

    expect(find.text('15 min of 1 h 0 min'), findsOneWidget);
    expect(find.text('4 of 3 books'), findsOneWidget);
    expect(text('statistics.goal_none'), findsNWidgets(2));
    expect(
      tester
          .widgetList<ProgressBar>(find.byType(ProgressBar))
          .map((bar) => bar.progress),
      [0.25, 1],
    );
  });

  testWidgets('sets a goal in books, and one in hours and minutes', (
    tester,
  ) async {
    await open(tester, serverWith());

    await press(tester, find.byTooltip('Set a goal: This year'));
    expect(text('statistics.goal_year'), findsOneWidget);
    expect(text('statistics.goal_remove'), findsNothing);
    await tester.enterText(field('statistics.goal_count'), '1');
    await save(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('0 of 1 book'), findsOneWidget);

    await press(tester, find.byTooltip('Set a goal: This week'));
    await press(tester, text('statistics.goal_time'));
    await tester.enterText(field('statistics.goal_hours'), '2');
    await tester.enterText(field('statistics.goal_minutes'), '30');
    await save(tester);
    expect(find.text('0 min of 2 h 30 min'), findsOneWidget);

    expect(changes, [
      'PUT year {"kind":"books","target":1}',
      'PUT week {"kind":"time","target":150}',
    ]);
  });

  testWidgets('changes a goal from what it was, also to the other kind', (
    tester,
  ) async {
    goals['day'] = ('time', 95, 0);
    await open(tester, serverWith());

    await press(tester, find.byTooltip('Change the goal: Today'));
    expect(
      [
        for (final key in ['statistics.goal_hours', 'statistics.goal_minutes'])
          tester.widget<TextField>(field(key)).controller!.text,
      ],
      ['1', '35'],
    );
    await press(tester, text('statistics.goal_books'));
    await tester.enterText(field('statistics.goal_count'), '2');
    await save(tester);

    expect(changes, ['PUT day {"kind":"books","target":2}']);
    expect(find.text('0 of 2 books'), findsOneWidget);
  });

  testWidgets('removes a goal', (tester) async {
    await open(tester, serverWith());

    await press(tester, find.byTooltip('Change the goal: This month'));
    await press(tester, text('statistics.goal_remove'));

    expect(changes, ['DELETE month']);
    expect(find.byTooltip('Set a goal: This month'), findsOneWidget);
  });

  testWidgets('a target out of range is not sent, and the longest one is', (
    tester,
  ) async {
    await open(tester, serverWith());
    await press(tester, find.byTooltip('Change the goal: Today'));

    for (final (hours, minutes) in [('', ''), ('0', '0'), ('24', '1')]) {
      await tester.enterText(field('statistics.goal_hours'), hours);
      await tester.enterText(field('statistics.goal_minutes'), minutes);
      await save(tester);
      expect(
        find.text('Enter a time from 1 minute to 24 hours.'),
        findsOneWidget,
      );
    }
    await press(tester, text('statistics.goal_books'));
    await save(tester);
    expect(
      find.text('Enter a number of books from 1 to 9999.'),
      findsOneWidget,
    );
    expect(changes, isEmpty);

    await press(tester, text('statistics.goal_time'));
    await tester.enterText(field('statistics.goal_minutes'), '0');
    await save(tester);
    expect(changes, ['PUT day {"kind":"time","target":1440}']);
  });

  testWidgets('a refusal says why and keeps what was typed', (tester) async {
    await open(
      tester,
      serverWith(refusal: jsonAnswer({'error': 'invalid_request'}, 400)),
    );
    await press(tester, find.byTooltip('Set a goal: This year'));
    await tester.enterText(field('statistics.goal_count'), '12');
    await save(tester);

    expect(text('errors.invalid_request'), findsOneWidget);
    expect(find.widgetWithText(TextField, '12'), findsOneWidget);
  });

  testWidgets('leaves the goals out while books are off', (tester) async {
    final server = serverWith(books: false);
    await open(tester, server);

    expect(find.byType(ReadingGoals), findsNothing);
    expect(requestedPaths(server), isNot(contains('/api/v1/account/goals')));
  });

  testWidgets('fits a phone in large text, the dialog too', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, serverWith(), size: const Size(320, 1800));
    await press(tester, find.byTooltip('Change the goal: Today'));
    expect(tester.takeException(), isNull);
  });
}
