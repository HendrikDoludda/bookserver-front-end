import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/month_bars.dart';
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

  final thisYear = DateTime.now().year;

  List<int> only(int month, int value) => [
    for (var one = 1; one <= 12; one++) one == month ? value : 0,
  ];

  /// A server whose user finished 4 books this March and 7 in the March before.
  FakeServer serverWith({
    bool music = true,
    http.Response Function()? statistics,
  }) => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/libraries' => jsonAnswer(const <Object?>[]),
      '/api/v1/modules' => jsonAnswer([
        {'name': 'books', 'enabled': true},
        {'name': 'music', 'enabled': music},
      ]),
      '/api/v1/account/goals' => jsonAnswer([
        {'period': 'day', 'kind': 'time', 'target': 60, 'done': 15},
        {'period': 'month', 'kind': 'books', 'target': 3, 'done': 4},
      ]),
      '/api/v1/account/statistics' =>
        statistics?.call() ??
            jsonAnswer({
              'year': int.parse(request.url.queryParameters['year']!),
              'first_year': thisYear - 1,
              'books_finished': only(
                3,
                request.url.queryParameters['year'] == '$thisYear' ? 4 : 7,
              ),
              'series_completed': 2,
              'reading_seconds': only(3, 5400),
              'listening_seconds': only(5, 600),
              'current_streak': 1,
              'longest_streak': 12,
            }),
      '/api/v1/music/statistics' => jsonAnswer({
        'year': thisYear,
        'first_year': null,
        'listening_seconds': only(1, 1200),
      }),
      _ => notFound(),
    },
  );

  Future<void> open(WidgetTester tester, FakeServer server) async {
    tester.view
      ..physicalSize = const Size(800, 1800)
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

  Finder bars(String key) => find.byWidgetPredicate(
    (widget) => widget is MonthBars && widget.title == english.text(key),
  );
  Finder inBars(String key, String text) =>
      find.descendant(of: bars(key), matching: find.text(text));

  testWidgets(
    'shows the year in books and in music, each month in its tooltip',
    (tester) async {
      await open(tester, serverWith());

      expect(find.text('$thisYear'), findsOneWidget);
      // The year's sum, and the highest month's value over its bar.
      expect(inBars('statistics.books_finished', '4'), findsNWidgets(3));
      expect(inBars('statistics.reading_time', '1 h 30 min'), findsNWidgets(2));
      expect(inBars('statistics.audiobook_time', '10 min'), findsNWidgets(2));
      expect(inBars('statistics.music_time', '20 min'), findsNWidgets(2));
      expect(find.byTooltip('March $thisYear: 4'), findsOneWidget);
      expect(find.byTooltip('April $thisYear: 0'), findsOneWidget);
      expect(find.text('1 day'), findsOneWidget);
      expect(find.text('12 days'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'goes back to the first year anything is kept of, and no further',
    (tester) async {
      await open(tester, serverWith());
      IconButton arrow(String key) => tester.widget(
        find.ancestor(
          of: find.byTooltip(english.text(key)),
          matching: find.byType(IconButton),
        ),
      );
      expect(arrow('statistics.year_after').onPressed, isNull);

      await tester.tap(find.byTooltip(english.text('statistics.year_before')));
      await tester.pumpAndSettle();

      expect(find.text('${thisYear - 1}'), findsOneWidget);
      expect(find.byTooltip('March ${thisYear - 1}: 7'), findsOneWidget);
      expect(arrow('statistics.year_before').onPressed, isNull);
      expect(arrow('statistics.year_after').onPressed, isNotNull);
    },
  );

  testWidgets('leaves music out while its module is off', (tester) async {
    final server = serverWith(music: false);
    await open(tester, server);

    expect(bars('statistics.books_finished'), findsOneWidget);
    expect(bars('statistics.music_time'), findsNothing);
    expect(requestedPaths(server), isNot(contains('/api/v1/music/statistics')));
    expect(find.byType(ReadingGoals), findsOneWidget);
  });

  testWidgets('a year that did not load says why, with a reload', (
    tester,
  ) async {
    await open(
      tester,
      serverWith(
        statistics: () => throw http.ClientException('Connection refused'),
      ),
    );
    expect(find.byType(MonthBars), findsNothing);
    expect(find.text(english.text('statistics.reload')), findsOneWidget);
  });

  testWidgets('fits a phone in large text', (tester) async {
    await open(tester, serverWith());
    tester.view.physicalSize = const Size(320, 1800);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
