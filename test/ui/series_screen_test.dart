import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/download_badge.dart';
import 'package:bookserver/ui/manage/series_form_screen.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/series_screen.dart';
import 'package:bookserver/ui/settings_screen.dart';
import 'package:bookserver/ui/size_text.dart';
import 'package:flutter/foundation.dart';
import 'package:bookserver/ui/filter_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/downloads_server.dart';
import '../support/fake_server.dart';
import '../support/filters.dart';
import '../support/manage_server.dart';
import '../support/memory_preferences_store.dart';
import '../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  // Every test asks the same server for the same covers: none may come from a test before.
  setUp(() => PaintingBinding.instance.imageCache.clear());

  /// Series exactly as `GET /api/v1/libraries/{id}/series` sends them, each with one book unless
  /// [bookCounts] names its number, and none finished unless [finishedCounts] names that.
  http.Response series(
    Map<int, String> names, {
    Map<int, int> bookCounts = const {},
    Map<int, int> finishedCounts = const {},
  }) => jsonAnswer([
    for (final MapEntry(key: id, value: name) in names.entries)
      {
        'id': id,
        'name': name,
        'description': null,
        'cover_image': null,
        'start_release_year': null,
        'end_release_year': null,
        'book_count': bookCounts[id] ?? 1,
        'finished_count': finishedCounts[id] ?? 0,
      },
  ]);

  /// A server with one library, "Manga" (id 3), whose series list is [answer]'s; nothing has a
  /// cover.
  FakeServer mangaServer(Future<http.Response> Function() answer) => bookServer(
    (request) => switch (request.url.path) {
      '/api/v1/libraries' => Future.value(
        jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
      ),
      '/api/v1/libraries/3/series' => answer(),
      _ => Future.value(notFound()),
    },
  );

  /// Starts the app signed in, on the device's [preferences], and taps the library "Manga". The
  /// user counts as no admin, unless [followAccount]: then the app asks [server] for the account.
  Future<void> openManga(
    WidgetTester tester,
    FakeServer server, {
    PreferencesController? preferences,
    bool followAccount = false,
  }) async {
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
      preferences: preferences,
      followAccount: followAccount,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Manga'));
  }

  /// A server like [mangaServer] whose series list is [list], and which answers a path [extra]
  /// answers for; every other path is not found.
  FakeServer mangaServerWith(
    Future<http.Response>? Function(String path) extra,
    http.Response list,
  ) => bookServer(
    (request) =>
        extra(request.url.path) ??
        switch (request.url.path) {
          '/api/v1/libraries' => Future.value(
            jsonAnswer([
              {'id': 3, 'name': 'Manga', 'series_count': 1},
            ]),
          ),
          '/api/v1/libraries/3/series' => Future.value(list),
          _ => Future.value(notFound()),
        },
  );

  VoidCallback? reloadAction(WidgetTester tester) => tester
      .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.refresh))
      .onPressed;

  /// A server with the library "Manga" (id 3): its series list answers [answer] for each query
  /// string, its tags and authors are [tags] and [authors].
  FakeServer filteringServer(
    http.Response Function(Map<String, String> query) answer, {
    Future<http.Response> Function()? tags,
    List<String> authors = const [],
  }) => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/libraries' => jsonAnswer([
        {'id': 3, 'name': 'Manga', 'series_count': 2},
      ]),
      '/api/v1/libraries/3/series' => answer(request.url.queryParameters),
      '/api/v1/libraries/3/tags' =>
        await (tags ?? () async => jsonAnswer([]))(),
      '/api/v1/libraries/3/authors' => jsonAnswer(authors),
      _ => notFound(),
    },
  );

  /// The query strings of the series list's loads [server] got.
  List<Map<String, String>> seriesQueries(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path == '/api/v1/libraries/3/series')
        request.url.queryParameters,
  ];

  String sortBy() => english.text('browse.sort_by');
  String progress() => english.text('browse.progress');
  String tag() => english.text('browse.tag');
  String author() => english.text('browse.author');

  testWidgets("lists the library's series under the library's name", (
    tester,
  ) async {
    final server = mangaServer(() async => series({4: 'alpha', 5: 'beta'}));
    await openManga(tester, server);
    await tester.pumpAndSettle();

    expect(find.widgetWithText(AppBar, 'Manga'), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    expect(requestedPaths(server), [
      '/api/v1/libraries',
      '/api/v1/libraries/3/tags',
      '/api/v1/libraries/3/series',
    ]);
    final request = server.requests.singleWhere(
      (request) => request.url.path == '/api/v1/libraries/3/series',
    );
    expect(request.method, 'GET');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  testWidgets("shows each series' cover", (tester) async {
    final server = mangaServer(() async => series({4: 'alpha', 5: 'beta'}));
    await openManga(tester, server);
    await tester.pumpAndSettle();

    expect(
      requestedCovers(server),
      containsAll(['/api/v1/covers/series/4', '/api/v1/covers/series/5']),
    );
  });

  testWidgets('shows how many books each series holds under its name', (
    tester,
  ) async {
    final server = mangaServer(
      () async => series(
        {4: 'alpha', 5: 'beta', 6: 'gamma'},
        bookCounts: {4: 1, 5: 0, 6: 3},
      ),
    );
    await openManga(tester, server);
    await tester.pumpAndSettle();

    for (final (name, count) in [('alpha', 1), ('beta', 0), ('gamma', 3)]) {
      expect(
        find.descendant(
          of: cardNamed(name),
          matching: find.text(english.plural('browse.book_count', count)),
        ),
        findsOneWidget,
        reason: name,
      );
    }
  });

  testWidgets(
    'starts with how many series it lists and how many books they hold',
    (tester) async {
      await openManga(
        tester,
        mangaServer(
          () async => series(
            {4: 'alpha', 5: 'beta', 6: 'gamma'},
            bookCounts: {4: 1, 5: 0, 6: 3},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final line = find.byType(CountLine);
      expect(
        tester.widget<CountLine>(line).text,
        '${english.plural('browse.series_count', 3)} · '
        '${english.plural('browse.book_count', 4)}',
      );
      expect(
        tester.getBottomLeft(line).dy,
        lessThan(tester.getTopLeft(cardNamed('alpha')).dy),
        reason: 'the line is above the cards',
      );
      expect(
        tester.getTopLeft(find.text(tester.widget<CountLine>(line).text)).dx,
        tester.getTopLeft(cardNamed('alpha')).dx,
        reason: 'the line starts where the first card does',
      );
    },
  );

  testWidgets('one series with one book says so in the singular', (
    tester,
  ) async {
    await openManga(tester, mangaServer(() async => series({4: 'alpha'})));
    await tester.pumpAndSettle();

    expect(
      tester.widget<CountLine>(find.byType(CountLine)).text,
      '${english.plural('browse.series_count', 1)} · '
      '${english.plural('browse.book_count', 1)}',
    );
  });

  testWidgets('with a filter on, the count is what the filter leaves', (
    tester,
  ) async {
    final server = filteringServer(
      (query) => query.containsKey('tag')
          ? series({5: 'beta'}, bookCounts: {5: 2})
          : series({4: 'alpha', 5: 'beta'}, bookCounts: {4: 5, 5: 2}),
      tags: () async => jsonAnswer(['Horror']),
    );
    await openManga(tester, server);
    await tester.pumpAndSettle();
    expect(
      tester.widget<CountLine>(find.byType(CountLine)).text,
      '${english.plural('browse.series_count', 2)} · '
      '${english.plural('browse.book_count', 7)}',
    );

    await chooseFilter(tester, tag(), 'Horror');

    expect(
      tester.widget<CountLine>(find.byType(CountLine)).text,
      '${english.plural('browse.series_count', 1)} · '
      '${english.plural('browse.book_count', 2)}',
    );
  });

  testWidgets('says so when the library has no series', (tester) async {
    await openManga(tester, mangaServer(() async => series({})));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.series_empty')), findsOneWidget);
    expect(
      find.byType(CountLine),
      findsNothing,
      reason: 'the notice says so instead',
    );
  });

  testWidgets('shows progress while the series load', (tester) async {
    final answer = Completer<http.Response>();
    await openManga(tester, mangaServer(() => answer.future));
    await finishTransition(tester);

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(reloadAction(tester), isNull, reason: 'one load at a time');

    answer.complete(series({4: 'alpha'}));
    await tester.pumpAndSettle();

    expect(find.text('alpha'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(reloadAction(tester), isNotNull);
  });

  testWidgets("says why the series didn't load, with Reload under it", (
    tester,
  ) async {
    var calls = 0;
    final server = mangaServer(
      () async => ++calls == 1 ? http.Response('', 503) : series({4: 'alpha'}),
    );
    await openManga(tester, server);
    await tester.pumpAndSettle();

    expect(find.text(english.text('connection.unreachable')), findsOneWidget);

    await tester.tap(
      find.widgetWithText(FilledButton, english.text('browse.reload')),
    );
    await tester.pumpAndSettle();

    expect(find.text('alpha'), findsOneWidget);
    expect(find.text(english.text('connection.unreachable')), findsNothing);
  });

  testWidgets('Reload at the top loads the series again', (tester) async {
    var calls = 0;
    final server = mangaServer(
      () async =>
          ++calls == 1 ? series({4: 'alpha'}) : series({4: 'alpha', 5: 'beta'}),
    );
    await openManga(tester, server);
    await tester.pumpAndSettle();
    expect(find.text('beta'), findsNothing);

    await tester.tap(find.byTooltip(english.text('browse.reload')));
    await tester.pumpAndSettle();

    expect(find.text('beta'), findsOneWidget);
    expect(requestedPaths(server), [
      '/api/v1/libraries',
      '/api/v1/libraries/3/tags',
      '/api/v1/libraries/3/series',
      '/api/v1/libraries/3/tags',
      '/api/v1/libraries/3/series',
    ]);
  });

  testWidgets('the user menu opens Settings and signs out', (tester) async {
    await openManga(tester, mangaServer(() async => series({4: 'alpha'})));
    await tester.pumpAndSettle();

    await chooseInUserMenu(tester, english, 'menu.settings');
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SeriesScreen), findsOneWidget);

    await chooseInUserMenu(tester, english, 'menu.sign_out');
    await tester.pumpAndSettle();
    expect(find.text(english.text('login.username_or_email')), findsOneWidget);
  });

  testWidgets('Back leads to the libraries', (tester) async {
    await openManga(tester, mangaServer(() async => series({4: 'alpha'})));
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(SeriesScreen), findsNothing);
    expect(find.text(english.text('home.title')), findsOneWidget);
  });

  testWidgets("a tap on a series opens its books under the series' name", (
    tester,
  ) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
        '/api/v1/libraries/3/series' => series({4: 'alpha', 5: 'beta'}),
        '/api/v1/series/5' => jsonAnswer({
          'id': 5,
          'name': 'beta',
          'book_count': 0,
        }),
        '/api/v1/series/5/books' => jsonAnswer([]),
        '/api/v1/series/5/checkpoints' => jsonAnswer([]),
        _ => notFound(),
      },
    );
    await openManga(tester, server);
    await tester.pumpAndSettle();

    await tester.tap(cardNamed('beta'));
    await tester.pumpAndSettle();

    expect(find.byType(BooksScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'beta'), findsOneWidget);
    expect(requestedPaths(server).skip(3), [
      '/api/v1/series/5',
      '/api/v1/series/5/books',
      '/api/v1/series/5/checkpoints',
    ]);
  });

  testWidgets(
    'a series shows the share of its books read as a bar, a check once all are',
    (tester) async {
      final server = mangaServer(
        () async => series(
          {4: 'alpha', 5: 'beta', 6: 'gamma', 7: 'empty'},
          bookCounts: {4: 4, 5: 2, 6: 3, 7: 0},
          finishedCounts: {4: 1, 5: 2},
        ),
      );
      await openManga(tester, server);
      await tester.pumpAndSettle();

      Finder onCard(String name, Finder finder) =>
          find.descendant(of: cardNamed(name), matching: finder);
      final bar = find.byType(LinearProgressIndicator);
      final check = find.byIcon(Icons.check);
      expect(
        tester.widget<LinearProgressIndicator>(onCard('alpha', bar)).value,
        0.25,
      );
      expect(onCard('alpha', check), findsNothing);
      expect(onCard('beta', check), findsOneWidget);
      expect(onCard('beta', bar), findsNothing);
      for (final unread in ['gamma', 'empty']) {
        expect(onCard(unread, bar), findsNothing, reason: unread);
        expect(onCard(unread, check), findsNothing, reason: unread);
      }
    },
  );

  testWidgets('the series load again once their books close', (tester) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
        '/api/v1/libraries/3/series' => series({4: 'alpha'}),
        '/api/v1/series/4' => jsonAnswer({
          'id': 4,
          'name': 'alpha',
          'book_count': 0,
        }),
        '/api/v1/series/4/books' => jsonAnswer([]),
        '/api/v1/series/4/checkpoints' => jsonAnswer([]),
        _ => notFound(),
      },
    );
    int seriesLoads() =>
        requestedPaths(server)
            .where((path) => path == '/api/v1/libraries/3/series')
            .length;
    await openManga(tester, server);
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('alpha'));
    await tester.pumpAndSettle();
    expect(seriesLoads(), 1);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(SeriesScreen), findsOneWidget);
    expect(seriesLoads(), 2);
  });

  testWidgets(
    'an order chosen loads the series in it, and the device keeps it',
    (tester) async {
      final store = MemoryPreferencesStore();
      final server = filteringServer((_) => series({4: 'alpha'}));
      await openManga(
        tester,
        server,
        preferences: PreferencesController(store: store),
      );
      await tester.pumpAndSettle();

      await chooseFilter(tester, sortBy(), english.text('browse.sort_added'));

      expect(seriesQueries(server), [
        <String, String>{},
        {'sort': 'added'},
      ]);
      expect(store.preferences?.seriesOrder, SeriesOrder.added);
      expect(
        clearChip(english.text('browse.clear_filters')),
        findsNothing,
        reason: 'an order is no filter',
      );
    },
  );

  testWidgets('a library opens in the order the device keeps', (tester) async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(seriesOrder: SeriesOrder.added),
    );
    await preferences.load();
    final server = filteringServer((_) => series({4: 'alpha'}));
    await openManga(tester, server, preferences: preferences);
    await tester.pumpAndSettle();

    expect(seriesQueries(server), [
      {'sort': 'added'},
    ]);
  });

  testWidgets('a library opens running the way the device keeps', (
    tester,
  ) async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(
          seriesOrder: SeriesOrder.score,
          seriesDirection: SortDirection.ascending,
        ),
    );
    await preferences.load();
    final server = filteringServer((_) => series({4: 'alpha'}));
    await openManga(tester, server, preferences: preferences);
    await tester.pumpAndSettle();

    expect(seriesQueries(server), [
      {'sort': 'score', 'direction': 'asc'},
    ]);
  });

  testWidgets('the bar offers year, volumes and score; a new order starts its own way, and the direction '
      'turns it', (tester) async {
    final store = MemoryPreferencesStore();
    final server = filteringServer((_) => series({4: 'alpha'}));
    await openManga(
      tester,
      server,
      preferences: PreferencesController(store: store),
    );
    await tester.pumpAndSettle();
    final (name, ascending, descending) = (
      english.text('browse.sort_name'),
      english.text('browse.sort_ascending'),
      english.text('browse.sort_descending'),
    );
    bool runsUp() =>
        find
            .descendant(
              of: filterChip(sortBy()),
              matching: find.byIcon(Icons.arrow_upward),
            )
            .evaluate()
            .length ==
        1;

    expect((filterLabel(tester, sortBy()), runsUp()), (name, true));
    await openFilter(tester, sortBy());
    expect(menuChoices(tester), [
      '$name*',
      english.text('browse.sort_added'),
      english.text('browse.sort_year'),
      english.text('browse.volumes'),
      english.text('browse.sort_score'),
      english.text('browse.sort_my_score'),
      english.text('browse.sort_modified'),
      '$ascending*',
      descending,
    ]);
    await tester.tap(menuChoice(english.text('browse.sort_year')));
    await tester.pumpAndSettle();
    expect(
      (filterLabel(tester, sortBy()), runsUp()),
      (english.text('browse.sort_year'), false),
    );
    await chooseFilter(tester, sortBy(), ascending);
    expect(runsUp(), isTrue);
    await chooseFilter(tester, sortBy(), english.text('browse.volumes'));
    await chooseFilter(tester, sortBy(), english.text('browse.sort_score'));
    await chooseFilter(tester, sortBy(), ascending);
    await chooseFilter(tester, sortBy(), english.text('browse.sort_my_score'));
    expect(runsUp(), isFalse);
    await chooseFilter(tester, sortBy(), ascending);
    await chooseFilter(tester, sortBy(), english.text('browse.sort_modified'));
    expect(runsUp(), isFalse);
    await chooseFilter(tester, sortBy(), ascending);
    await chooseFilter(tester, sortBy(), name);
    expect(runsUp(), isTrue);
    await chooseFilter(tester, sortBy(), descending);

    expect(seriesQueries(server), [
      <String, String>{},
      {'sort': 'year'},
      {'sort': 'year', 'direction': 'asc'},
      {'sort': 'books'},
      {'sort': 'score'},
      {'sort': 'score', 'direction': 'asc'},
      {'sort': 'my_score'},
      {'sort': 'my_score', 'direction': 'asc'},
      {'sort': 'modified'},
      {'sort': 'modified', 'direction': 'asc'},
      <String, String>{},
      {'direction': 'desc'},
    ]);
    expect(store.preferences?.seriesOrder, SeriesOrder.name);
    expect(store.preferences?.seriesDirection, SortDirection.descending);
    expect(
      find.descendant(
        of: find.byType(FilterBar),
        matching: find.byType(ActionChip),
      ),
      findsNothing,
      reason: 'an order is no filter to clear',
    );
  });

  testWidgets("a comics library's order by number of books is Issues", (
    tester,
  ) async {
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => jsonAnswer([
          {
            'id': 3,
            'name': 'Comics',
            'series_count': 1,
            'library_type': 'comics',
          },
        ]),
        '/api/v1/libraries/3/series' => series({4: 'alpha'}),
        '/api/v1/libraries/3/tags' ||
        '/api/v1/libraries/3/authors' => jsonAnswer([]),
        _ => notFound(),
      },
    );
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Comics'));
    await tester.pumpAndSettle();

    await openFilter(tester, sortBy());

    expect(menuChoice(english.text('browse.issues')), findsOneWidget);
    expect(menuChoice(english.text('browse.volumes')), findsNothing);
  });

  testWidgets(
    "the bar offers the library's tags and authors, and each choice filters at once",
    (tester) async {
      final server = filteringServer(
        (query) => query.containsKey('tag')
            ? series({5: 'beta'})
            : series({4: 'alpha', 5: 'beta'}),
        tags: () async => jsonAnswer(['Action', 'Horror']),
        authors: ['Junji Ito'],
      );
      await openManga(tester, server);
      await tester.pumpAndSettle();
      expect(filterLabel(tester, tag()), tag());
      expect(filterIsOn(tester, tag()), isFalse);

      await openFilter(tester, tag());
      expect(menuChoices(tester), ['All*', 'Action', 'Horror']);
      await tester.tap(menuChoice('Horror'));
      await tester.pumpAndSettle();
      expect(seriesQueries(server).last, {'tag': 'Horror'});
      expect(find.text('alpha'), findsNothing);
      expect(filterLabel(tester, tag()), 'Horror');
      expect(filterIsOn(tester, tag()), isTrue);

      await chooseFilter(tester, author(), 'Junji Ito');
      await chooseFilter(
        tester,
        progress(),
        english.text('browse.show_unfinished'),
      );
      expect(seriesQueries(server).last, {
        'finished': 'false',
        'tag': 'Horror',
        'author': 'Junji Ito',
      });

      await chooseFilter(tester, tag(), english.text('browse.show_all'));
      expect(seriesQueries(server).last, {
        'finished': 'false',
        'author': 'Junji Ito',
      }, reason: 'All takes one filter off');
      expect(filterLabel(tester, tag()), tag());
    },
  );

  testWidgets(
    'filters that leave no series say so under the bar, and Clear filters shows them all again',
    (tester) async {
      final server = filteringServer(
        (query) => query.isEmpty ? series({4: 'alpha'}) : series({}),
        tags: () async => jsonAnswer(['Horror']),
      );
      await openManga(tester, server);
      await tester.pumpAndSettle();

      await chooseFilter(tester, tag(), 'Horror');

      expect(
        find.text(english.text('browse.series_none_match')),
        findsOneWidget,
      );
      expect(filterLabel(tester, tag()), 'Horror');
      await tester.tap(
        find.widgetWithText(TextButton, english.text('browse.clear_filters')),
      );
      await tester.pumpAndSettle();

      expect(find.text('alpha'), findsOneWidget);
      expect(seriesQueries(server).last, isEmpty);
      expect(filterIsOn(tester, tag()), isFalse);
    },
  );

  testWidgets('the bar takes every filter off at once, and keeps the order', (
    tester,
  ) async {
    final server = filteringServer(
      (_) => series({4: 'alpha'}),
      tags: () async => jsonAnswer(['Horror']),
    );
    await openManga(tester, server);
    await tester.pumpAndSettle();
    final clear = clearChip(english.text('browse.clear_filters'));

    await chooseFilter(tester, sortBy(), english.text('browse.sort_added'));
    expect(clear, findsNothing);
    await chooseFilter(tester, tag(), 'Horror');
    await chooseFilter(
      tester,
      progress(),
      english.text('browse.show_finished'),
    );
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.tap(clear);
    await tester.pumpAndSettle();

    expect(seriesQueries(server).last, {'sort': 'added'});
    expect(clear, findsNothing);
  });

  testWidgets('the filters go with the screen, the order stays', (
    tester,
  ) async {
    final server = filteringServer(
      (_) => series({4: 'alpha'}),
      tags: () async => jsonAnswer(['Horror']),
    );
    await openManga(tester, server);
    await tester.pumpAndSettle();
    await chooseFilter(tester, sortBy(), english.text('browse.sort_added'));
    await chooseFilter(tester, tag(), 'Horror');

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Manga'));
    await tester.pumpAndSettle();

    expect(seriesQueries(server).last, {'sort': 'added'});
    expect(filterIsOn(tester, tag()), isFalse);
  });

  testWidgets(
    "tags that don't load leave their chip out until the next reload, and the series stay",
    (tester) async {
      var tagLoads = 0;
      final server = filteringServer(
        (_) => series({4: 'alpha'}),
        tags: () async =>
            ++tagLoads == 1 ? http.Response('', 503) : jsonAnswer(['Horror']),
        authors: ['Junji Ito'],
      );
      await openManga(tester, server);
      await tester.pumpAndSettle();
      expect(find.text('alpha'), findsOneWidget);
      expect(filterChip(progress()), findsOneWidget);
      expect(filterChip(tag()), findsNothing);
      expect(filterChip(author()), findsNothing);

      await tester.tap(find.widgetWithIcon(IconButton, Icons.refresh));
      await tester.pumpAndSettle();

      expect(filterChip(tag()), findsOneWidget);
      expect(filterChip(author()), findsOneWidget);
    },
  );

  testWidgets('a library without tags or authors offers neither', (
    tester,
  ) async {
    final server = filteringServer((_) => series({4: 'alpha'}));
    await openManga(tester, server);
    await tester.pumpAndSettle();

    expect(filterChip(sortBy()), findsOneWidget);
    expect(filterChip(progress()), findsOneWidget);
    expect(filterChip(tag()), findsNothing);
    expect(filterChip(author()), findsNothing);
  });

  /// Series named [names], in that order, each with the letter the server files it under.
  http.Response letteredSeries(List<String> names) => jsonAnswer([
    for (final (index, name) in names.indexed)
      {
        'id': 10 + index,
        'name': name,
        'description': null,
        'start_release_year': null,
        'end_release_year': null,
        'book_count': 1,
        'finished_count': 0,
        'initial': RegExp('^[A-Z]').hasMatch(name) ? name[0] : '#',
      },
  ]);

  /// Five series for each of the letters A to H, as `A 1` to `H 5`: more than a screen holds.
  final eightLetters = [
    for (final letter in 'ABCDEFGH'.split(''))
      for (var number = 1; number <= 5; number++) '$letter $number',
  ];

  void onPlatform(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  testWidgets(
    "beside the series by name, the A–Z bar jumps to a letter's first series",
    (tester) async {
      await openManga(
        tester,
        filteringServer((_) => letteredSeries(eightLetters)),
      );
      await tester.pumpAndSettle();
      final firstRow = tester.getTopLeft(cardNamed('A 1')).dy;

      await tester.tap(find.text('F'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(cardNamed('F 1')).dy,
        moreOrLessEquals(firstRow),
      );

      await tester.tap(find.text('Z'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(cardNamed('F 1')).dy,
        moreOrLessEquals(firstRow),
        reason: 'Z holds no series',
      );

      await tester.tap(find.text('A'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(cardNamed('A 1')).dy,
        moreOrLessEquals(firstRow),
      );
    },
  );

  testWidgets('no A–Z bar while the series come by recently added', (
    tester,
  ) async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(seriesOrder: SeriesOrder.added),
    );
    await preferences.load();
    await openManga(
      tester,
      filteringServer((_) => letteredSeries(eightLetters)),
      preferences: preferences,
    );
    await tester.pumpAndSettle();

    expect(find.byType(AToZBar), findsNothing);

    await chooseFilter(tester, sortBy(), english.text('browse.sort_name'));

    expect(find.byType(AToZBar), findsOneWidget);
  });

  testWidgets('names Z to A keep the A–Z bar, its letters reversed', (
    tester,
  ) async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(
          seriesDirection: SortDirection.descending,
        ),
    );
    await preferences.load();
    await openManga(
      tester,
      filteringServer((_) => letteredSeries(eightLetters)),
      preferences: preferences,
    );
    await tester.pumpAndSettle();

    expect(tester.widget<AToZBar>(find.byType(AToZBar)).reversed, isTrue);
    expect(
      tester.getTopLeft(find.text('Z')).dy,
      lessThan(tester.getTopLeft(find.text('A')).dy),
    );

    await preferences.setSeriesDirection(SortDirection.ascending);
    await tester.pumpAndSettle();

    expect(tester.widget<AToZBar>(find.byType(AToZBar)).reversed, isFalse);
  });

  testWidgets('no A–Z bar from a server that sends no letters', (tester) async {
    await openManga(tester, filteringServer((_) => series({4: 'alpha'})));
    await tester.pumpAndSettle();

    expect(find.byType(AToZBar), findsNothing);
    expect(find.text('alpha'), findsOneWidget);
  });

  /// Opens "Manga" on [preferences] and answers whether the A–Z bar lies left of the series.
  Future<bool> barOnTheLeft(
    WidgetTester tester, {
    Handedness handedness = Handedness.right,
  }) async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = Preferences(handedness: handedness),
    );
    await preferences.load();
    await openManga(
      tester,
      filteringServer((_) => letteredSeries(['Alpha'])),
      preferences: preferences,
    );
    await tester.pumpAndSettle();
    return tester.getCenter(find.byType(AToZBar)).dx <
        tester.getCenter(find.byType(CoverGrid)).dx;
  }

  testWidgets('on a right-handed phone the A–Z bar sits on the right', (
    tester,
  ) async {
    onPlatform(TargetPlatform.android);

    expect(await barOnTheLeft(tester), isFalse);
  });

  testWidgets('on a left-handed phone the A–Z bar sits on the left', (
    tester,
  ) async {
    onPlatform(TargetPlatform.android);

    expect(await barOnTheLeft(tester, handedness: Handedness.left), isTrue);
  });

  testWidgets('on a desktop the A–Z bar sits on the right, whatever the hand', (
    tester,
  ) async {
    onPlatform(TargetPlatform.macOS);

    expect(await barOnTheLeft(tester, handedness: Handedness.left), isFalse);
  });

  testWidgets(
    "an admin's long press on a series offers Edit, and the series load again once it saved",
    (tester) async {
      final server = ManageServer(
        libraries: [libraryJson(3, 'Manga')],
        series: [
          seriesJson(4, 'alpha', libraryIds: [3]),
        ],
      );
      await openManga(tester, server.fake, followAccount: true);
      await tester.pumpAndSettle();

      await tester.longPress(cardNamed('alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('manage.edit_series')));
      await tester.pumpAndSettle();
      expect(find.byType(SeriesFormScreen), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, english.text('manage.name')),
        'Alpha Omega',
      );
      await tester.tap(
        find.widgetWithText(TextButton, english.text('manage.save')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SeriesFormScreen), findsNothing);
      expect(cardNamed('Alpha Omega'), findsOneWidget);
      expect(server.changes, ['PATCH /api/v1/series/4 {"name":"Alpha Omega"}']);
    },
  );

  testWidgets('a menu closed without a choice loads nothing again', (
    tester,
  ) async {
    final server = ManageServer(
      libraries: [libraryJson(3, 'Manga')],
      series: [
        seriesJson(4, 'alpha', libraryIds: [3]),
      ],
    );
    int seriesLoads() => server.fake.requests
        .where((request) => request.url.path == '/api/v1/libraries/3/series')
        .length;
    await openManga(tester, server.fake, followAccount: true);
    await tester.pumpAndSettle();

    await tester.longPress(cardNamed('alpha'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    expect(find.text(english.text('manage.edit_series')), findsNothing);
    expect(seriesLoads(), 1);
  });

  testWidgets(
    "from a server without plans, a member's long press on a series offers nothing",
    (tester) async {
      await openManga(tester, filteringServer((_) => series({4: 'alpha'})));
      await tester.pumpAndSettle();

      await tester.longPress(cardNamed('alpha'));
      await tester.pumpAndSettle();

      expect(
        find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        findsNothing,
        reason: 'no menu opens',
      );
      expect(find.text(english.text('manage.edit_series')), findsNothing);
      expect(find.text(english.text('browse.plan_add')), findsNothing);
    },
  );

  /// A server with the library "Manga" (id 3) holding "alpha" (4) and "beta" (5), each on the plan
  /// while [planned] holds its id: a change to the plan is stored there, unless [refuse], which
  /// answers every change with a 500. The user is an admin, should the app ask.
  FakeServer planServer(Set<int> planned, {bool refuse = false}) => bookServer(
    (request) async => switch ((request.method, request.url.pathSegments)) {
      ('GET', [_, _, 'account']) => jsonAnswer({
        'id': 1,
        'username': 'alice',
        'email': 'alice@example.com',
        'email_verified': true,
        'role': 'admin',
        'created_at': 1700000000,
        'last_login': null,
      }),
      ('GET', [_, _, 'libraries']) => jsonAnswer([
        {'id': 3, 'name': 'Manga', 'series_count': 2},
      ]),
      ('GET', [_, _, 'libraries', '3', 'series']) => jsonAnswer([
        for (final (id, name) in [(4, 'alpha'), (5, 'beta')])
          {
            'id': id,
            'name': name,
            'book_count': 1,
            'initial': name[0].toUpperCase(),
            'planned': planned.contains(id),
          },
      ]),
      ('PUT' || 'DELETE', [_, _, 'series', _, 'planned']) when refuse =>
        jsonAnswer({'error': 'internal_error'}, 500),
      ('PUT', [_, _, 'series', final id, 'planned']) => () {
        planned.add(int.parse(id));
        return http.Response('', 204);
      }(),
      ('DELETE', [_, _, 'series', final id, 'planned']) => () {
        planned.remove(int.parse(id));
        return http.Response('', 204);
      }(),
      _ => notFound(),
    },
  );

  int seriesLoads(FakeServer server) => server.requests
      .where((request) => request.url.path == '/api/v1/libraries/3/series')
      .length;

  testWidgets(
    "a member's long press puts a series on the plan or takes it off, and the series load again",
    (tester) async {
      final planned = {5};
      final server = planServer(planned);
      await openManga(tester, server);
      await tester.pumpAndSettle();

      await tester.longPress(cardNamed('alpha'));
      await tester.pumpAndSettle();
      expect(find.text(english.text('browse.plan_remove')), findsNothing);
      expect(find.text(english.text('manage.edit_series')), findsNothing);
      await tester.tap(find.text(english.text('browse.plan_add')));
      await tester.pumpAndSettle();

      expect(planned, {4, 5});
      expect(seriesLoads(server), 2);

      await tester.longPress(cardNamed('beta'));
      await tester.pumpAndSettle();
      expect(find.text(english.text('browse.plan_add')), findsNothing);
      await tester.tap(find.text(english.text('browse.plan_remove')));
      await tester.pumpAndSettle();

      expect(planned, {4});
      expect(seriesLoads(server), 3);

      await tester.longPress(cardNamed('alpha'));
      await tester.pumpAndSettle();
      expect(
        find.text(english.text('browse.plan_remove')),
        findsOneWidget,
        reason: 'the list loaded again knows alpha is planned now',
      );
    },
  );

  testWidgets('a change to the plan the server refuses says so', (
    tester,
  ) async {
    final planned = <int>{};
    final server = planServer(planned, refuse: true);
    await openManga(tester, server);
    await tester.pumpAndSettle();

    await tester.longPress(cardNamed('alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('browse.plan_add')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.plan_not_saved')), findsOneWidget);
    expect(planned, isEmpty);
    expect(seriesLoads(server), 1);
  });

  testWidgets("an admin's long press on a series offers the plan and Edit", (
    tester,
  ) async {
    await openManga(tester, planServer({4}), followAccount: true);
    await tester.pumpAndSettle();

    await tester.longPress(cardNamed('alpha'));
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate((widget) => widget is PopupMenuItem),
      findsNWidgets(2),
    );
    expect(find.text(english.text('browse.plan_remove')), findsOneWidget);
    expect(find.text(english.text('manage.edit_series')), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(english.text('browse.plan_remove'))).dy,
      lessThan(
        tester.getTopLeft(find.text(english.text('manage.edit_series'))).dy,
      ),
      reason: 'the plan first, as everyone has it',
    );
  });

  group('downloads', () {
    /// Starts signed in as a member, the downloads kept in [root], and opens Manga.
    Future<DownloadsController> openLibrary(
      WidgetTester tester,
      FakeServer server,
      Directory root,
    ) async {
      final downloads = await pumpAppWithDownloads(
        tester,
        catalog: english,
        server: server,
        root: root,
      );
      await tester.tap(cardNamed('Manga'));
      await tester.pumpAndSettle();
      return downloads;
    }

    /// Opens Berserk's menu and answers its entries.
    Future<List<String>> menu(WidgetTester tester) async {
      await tester.longPress(cardNamed('Berserk'));
      await finishTransition(tester);
      return [
        for (final item in tester.widgetList<PopupMenuItem<Object?>>(
          find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        ))
          (item.child! as Text).data!,
      ];
    }

    Future<void> choose(WidgetTester tester, String key) async {
      await tester.tap(find.text(english.text(key)));
      await finishTransition(tester);
    }

    Finder inQuestion(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );

    Finder badge(Finder finder) => find.descendant(
      of: find.descendant(
        of: cardNamed('Berserk'),
        matching: find.byType(DownloadBadge),
      ),
      matching: finder,
    );

    testWidgets(
      "a series' Download asks with the number and the size of its books not "
      'downloaded yet, then downloads them; once all are, it offers only Delete download',
      (tester) async {
        final root = downloadsFolder();
        final server = downloadsServer(
          books: [
            ...berserkBooks,
            const ServedBook(9, 'Berserk 3', series: 2, volume: 3, size: 2000),
          ],
        );
        final downloads = await openLibrary(tester, server, root);
        await downloadNow(tester, downloads, [berserkBooks.first]);
        await tester.pump();
        expect(badge(find.byIcon(Icons.download_done)), findsOneWidget);

        expect(await menu(tester), [
          english.text('browse.download'),
          english.text('browse.download_delete'),
        ]);
        await choose(tester, 'browse.download');

        expect(
          inQuestion(english.plural('browse.download_series_question', 2)),
          findsOneWidget,
        );
        final size = sizeText(tester.element(find.byType(AlertDialog)), 3024);
        expect(
          inQuestion(
            english.text('browse.download_series_size', {'size': size}),
          ),
          findsOneWidget,
        );
        await tester.tap(inQuestion(english.text('browse.download')));
        await finishTransition(tester);
        await runFilesUntil(tester, () => downloads.count == 3);
        await tester.pump();

        expect(downloads.count, 3);
        expect(
          [
            for (final path in requestedPaths(server))
              if (path.endsWith('/file')) path,
          ],
          [
            '/api/v1/books/7/file',
            '/api/v1/books/8/file',
            '/api/v1/books/9/file',
          ],
          reason: 'in reading order, the one already there not again',
        );
        expect(badge(find.byIcon(Icons.download_done)), findsOneWidget);
        expect(await menu(tester), [english.text('browse.download_delete')]);
      },
    );

    testWidgets(
      "a series' Download takes its audio books, and leaves out the books no reader opens",
      (tester) async {
        final server = downloadsServer(
          books: [
            berserkBooks.first,
            const ServedBook(
              8,
              'Berserk 2',
              series: 2,
              volume: 2,
              format: 'mobi',
            ),
            const ServedBook(
              9,
              'Berserk 3',
              series: 2,
              volume: 3,
              format: 'audio',
            ),
            const ServedBook(
              10,
              'Berserk 4',
              series: 2,
              volume: 4,
              format: 'audio_folder',
            ),
          ],
        );
        final downloads = await openLibrary(tester, server, downloadsFolder());
        await menu(tester);
        await choose(tester, 'browse.download');

        expect(
          inQuestion(english.plural('browse.download_series_question', 3)),
          findsOneWidget,
        );
        await tester.tap(inQuestion(english.text('browse.download')));
        await finishTransition(tester);
        await runFilesUntil(tester, () => downloads.count == 3);

        expect(
          [
            for (final path in requestedPaths(server))
              if (RegExp(r'/(file|tracks/\d+)$').hasMatch(path)) path,
          ],
          [
            '/api/v1/books/7/file',
            '/api/v1/books/9/file',
            '/api/v1/books/10/tracks/1',
            '/api/v1/books/10/tracks/2',
          ],
        );
        expect(downloads.jobOf(8), isNull);
      },
    );

    testWidgets(
      "without every book's size the question leaves the size out, and Cancel "
      'downloads nothing',
      (tester) async {
        final server = downloadsServer(
          books: [
            berserkBooks.first,
            const ServedBook(8, 'Berserk 2', series: 2, volume: 2, size: null),
          ],
        );
        final downloads = await openLibrary(tester, server, downloadsFolder());
        await menu(tester);
        await choose(tester, 'browse.download');

        expect(
          inQuestion(english.plural('browse.download_series_question', 2)),
          findsOneWidget,
        );
        expect(
          inQuestion(english.text('browse.download_series_explanation')),
          findsOneWidget,
        );
        await tester.tap(inQuestion(english.text('manage.cancel')));
        await finishTransition(tester);

        expect(downloads.jobs, isEmpty);
        expect(
          requestedPaths(server)
              .where((path) => path.startsWith('/api/v1/books/')),
          isEmpty,
        );
      },
    );

    testWidgets("a series' badge shows its books on their way; its Delete download asks with "
        'their number and deletes them', (tester) async {
      final root = downloadsFolder();
      final file = Completer<void>();
      final server = downloadsServer(
        answer: (request) async {
          if (request.url.path == '/api/v1/books/8/file') {
            await file.future;
          }
          return null;
        },
      );
      final downloads = await openLibrary(tester, server, root);
      await menu(tester);
      await choose(tester, 'browse.download');
      await tester.tap(inQuestion(english.text('browse.download')));
      await finishTransition(tester);
      await runFilesUntil(
        tester,
        () => requestedPaths(server).contains('/api/v1/books/8/file'),
      );
      await tester.pump();
      expect(badge(find.byType(CircularProgressIndicator)), findsOneWidget);

      file.complete();
      await runFilesUntil(tester, () => downloads.count == 2);
      await tester.pump();
      expect(badge(find.byIcon(Icons.download_done)), findsOneWidget);

      await menu(tester);
      await choose(tester, 'browse.download_delete');
      expect(
        inQuestion(english.plural('browse.download_delete_question', 2)),
        findsOneWidget,
      );
      await tester.tap(inQuestion(english.text('manage.cancel')));
      await finishTransition(tester);
      expect(downloads.count, 2);

      await menu(tester);
      await choose(tester, 'browse.download_delete');
      await tester.tap(inQuestion(english.text('manage.delete')));
      await finishTransition(tester);
      expect(downloads.count, 0);
      expect(badge(find.byType(Icon)), findsNothing);
      await runFilesUntil(tester, () => downloadedBooks(root).isEmpty);
      expect(downloadedBooks(root), isEmpty);
    });

    testWidgets(
      "a series' books that won't load say why, and nothing downloads",
      (tester) async {
        final server = downloadsServer(
          answer: (request) async =>
              request.url.path == '/api/v1/series/2/books'
              ? jsonAnswer({'error': 'internal'}, 500)
              : null,
        );
        final downloads = await openLibrary(tester, server, downloadsFolder());
        await menu(tester);
        await choose(tester, 'browse.download');

        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byType(SnackBar), findsOneWidget);
        expect(downloads.jobs, isEmpty);
      },
    );
  });

  group('Continue', () {
    /// Volume [volume] of Berserk, as `GET /api/v1/series/{id}/current_book` sends it.
    Map<String, Object?> bookJson(
      int id,
      int volume, {
      bool finished = false,
    }) => {
      'id': id,
      'title': 'Berserk',
      'display_title': null,
      'author': 'Unknown Author',
      'format': 'cbz',
      'tags': <String>[],
      'has_description': false,
      'language': null,
      'page_count': null,
      'word_count': null,
      'series': 4,
      'volume_number': volume,
      'chapter_number': null,
      'page_number': null,
      'last_modified': null,
      'file_size': null,
      'progress': {'position': 9, 'total': 10, 'finished': finished},
    };

    /// A server whose library "Manga" holds Berserk (id 4), whose current book [current] answers.
    FakeServer continueServer(Future<http.Response> Function() current) =>
        mangaServerWith(
          (path) => path == '/api/v1/series/4/current_book' ? current() : null,
          series({4: 'Berserk'}),
        );

    int seriesLoads(FakeServer server) =>
        requestedPaths(server)
            .where((path) => path == '/api/v1/libraries/3/series')
            .length;

    testWidgets("a series card's Continue opens the book the user is on, never the series, and the list "
        'loads again once the reader closes', (tester) async {
      final server = continueServer(() async => jsonAnswer(bookJson(8, 2)));
      await openManga(tester, server);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip(english.text('browse.continue_series')));
      await tester.pumpAndSettle();

      expect(find.byType(PageReader), findsOneWidget);
      expect(find.byType(BooksScreen), findsNothing);
      expect(requestedPaths(server), contains('/api/v1/series/4/current_book'));
      expect(seriesLoads(server), 1);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(SeriesScreen), findsOneWidget);
      expect(seriesLoads(server), 2);
    });

    testWidgets('a spinner shows while the book is found; a failure, or a series without books, says so '
        'and opens nothing', (tester) async {
      var answer = Completer<http.Response>();
      await openManga(tester, continueServer(() => answer.future));
      await tester.pumpAndSettle();
      final button = find.byTooltip(english.text('browse.continue_series'));

      await tester.tap(button);
      await tester.pump();
      expect(
        find.descendant(
          of: button,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      answer.complete(notFound());
      await tester.pumpAndSettle();
      expect(find.text(english.text('errors.not_found')), findsOneWidget);
      expect(find.byType(PageReader), findsNothing);
      expect(
        find.descendant(
          of: button,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );

      answer = Completer()..complete(jsonAnswer(null));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text(english.text('browse.continue_none')), findsOneWidget);
      expect(find.byType(PageReader), findsNothing);
    });
  });
}
