import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/scores.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/download_badge.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/ui/settings_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/downloads_server.dart';
import '../support/fake_server.dart';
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

  /// A book exactly as `GET /api/v1/series/{id}/books` sends one, with the user's [progress] in
  /// it.
  Map<String, Object?> bookJson(
    int id, {
    String title = 'Alpha',
    String? displayTitle,
    int? volume,
    num? chapter,
    String format = 'cbz',
    bool hasDescription = false,
    Map<String, Object?> progress = const {
      'position': null,
      'total': null,
      'finished': false,
    },
  }) => {
    'id': id,
    'title': title,
    'display_title': displayTitle,
    'author': 'Unknown Author',
    'format': format,
    'tags': <String>[],
    'has_description': hasDescription,
    'language': null,
    'page_count': null,
    'word_count': null,
    'series': 4,
    'volume_number': volume,
    'chapter_number': chapter,
    'page_number': null,
    'last_modified': 1767225600,
    'file_size': 1024,
    'progress': progress,
  };

  /// A server with the library "Manga" (id 3), its one series "alpha" (id 4), and that series'
  /// books from [answer]; a book marked read or unread goes to [mark], and book 7's own answer
  /// comes from [details]. Nothing has a cover.
  FakeServer alphaServer(
    Future<http.Response> Function() answer, {
    Future<http.Response> Function(http.Request request)? mark,
    Future<http.Response> Function()? details,
  }) => bookServer(
    (request) => switch (request.url.path) {
      '/api/v1/libraries' => Future.value(
        jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
      ),
      '/api/v1/libraries/3/series' => Future.value(
        jsonAnswer([
          {'id': 4, 'name': 'alpha', 'book_count': 1},
        ]),
      ),
      '/api/v1/series/4' => Future.value(
        jsonAnswer({'id': 4, 'name': 'alpha', 'book_count': 1}),
      ),
      '/api/v1/series/4/books' => answer(),
      '/api/v1/series/4/checkpoints' => Future.value(jsonAnswer([])),
      '/api/v1/books/7' when details != null => details(),
      final path when mark != null && path.endsWith('/progress') => mark(
        request,
      ),
      _ => Future.value(notFound()),
    },
  );

  String volume(int number) =>
      english.text('browse.volume', {'number': number});

  /// The books list's loads [server] got.
  int bookLoads(FakeServer server) => server.requests
      .where((request) => request.url.path == '/api/v1/series/4/books')
      .length;

  Finder onCard(String name, Finder finder) =>
      find.descendant(of: cardNamed(name), matching: finder);

  /// Starts the app signed in, on the device's [preferences], opens the library "Manga" and taps
  /// its series "alpha"; the app asks whether the user is an admin when it [followAccount]s.
  Future<void> openAlpha(
    WidgetTester tester,
    FakeServer server, {
    Catalog? catalog,
    PreferencesController? preferences,
    bool followAccount = false,
  }) async {
    await pumpApp(
      tester,
      catalog: catalog ?? english,
      store: signedInStore(),
      server: server,
      preferences: preferences,
      followAccount: followAccount,
    );
    await tester.pumpAndSettle();
    // In a small window the shortcuts push the library below the fold.
    await tester.ensureVisible(cardNamed('Manga'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Manga'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('alpha'));
  }

  VoidCallback? reloadAction(WidgetTester tester) => tester
      .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.refresh))
      .onPressed;

  testWidgets('a decimal chapter is named as the language writes numbers', (
    tester,
  ) async {
    final german = Catalog.fromJson(
      {
        'browse': {'chapter': 'Kapitel {number}'},
      },
      language: 'de',
      fallback: english,
    );
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, chapter: 1.5)]),
    );

    await openAlpha(tester, server, catalog: german);
    await tester.pumpAndSettle();

    expect(find.text('Kapitel 1,5'), findsOneWidget);
  });

  testWidgets(
    'names each book by its volume and chapter, in the order the server sends',
    (tester) async {
      final server = alphaServer(
        () async => jsonAnswer([
          bookJson(7, volume: 1),
          bookJson(8, volume: 2, chapter: 13),
          bookJson(9, chapter: 12),
          bookJson(10, title: 'Extras'),
        ]),
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      final names = [
        english.text('browse.volume', {'number': 1}),
        english.text('browse.volume_chapter', {'volume': 2, 'chapter': 13}),
        english.text('browse.chapter', {'number': 12}),
        'Extras',
      ];
      final places = [
        for (final name in names) tester.getTopLeft(find.text(name)),
      ];
      for (final (index, place) in places.indexed.skip(1)) {
        final before = places[index - 1];
        expect(
          place.dy > before.dy ||
              (place.dy == before.dy && place.dx > before.dx),
          isTrue,
          reason: '"${names[index]}" comes after "${names[index - 1]}"',
        );
      }
      expect(find.widgetWithText(AppBar, 'alpha'), findsOneWidget);
      final request = server.requests.singleWhere(
        (request) => request.url.path == '/api/v1/series/4/books',
      );
      expect(request.method, 'GET');
      expect(request.headers['authorization'], 'Bearer session-1');
    },
  );

  testWidgets("shows each book's cover", (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1), bookJson(8, volume: 2)]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    expect(
      requestedCovers(server),
      containsAll(['/api/v1/covers/book/7', '/api/v1/covers/book/8']),
    );
  });

  testWidgets("a book's card has nothing under its name", (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1)]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    Finder onBooksScreen(Type type) => find.descendant(
      of: find.byType(BooksScreen),
      matching: find.byType(type),
    );
    expect(tester.widget<CoverCard>(onBooksScreen(CoverCard)).detail, isNull);
    expect(
      tester.widget<CoverGrid>(onBooksScreen(CoverGrid)).withDetail,
      isFalse,
      reason: 'no room kept for a line that never shows',
    );
  });

  testWidgets('says so when the series has no books', (tester) async {
    await openAlpha(tester, alphaServer(() async => jsonAnswer([])));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.books_empty')), findsOneWidget);
  });

  testWidgets('shows progress while the books load', (tester) async {
    final answer = Completer<http.Response>();
    await openAlpha(tester, alphaServer(() => answer.future));
    await finishTransition(tester);

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(reloadAction(tester), isNull, reason: 'one load at a time');

    answer.complete(jsonAnswer([bookJson(7, volume: 1)]));
    await tester.pumpAndSettle();

    expect(
      find.text(english.text('browse.volume', {'number': 1})),
      findsOneWidget,
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(reloadAction(tester), isNotNull);
  });

  testWidgets(
    'shows the reason the server gives for refusing, with Reload under it',
    (tester) async {
      var calls = 0;
      final server = alphaServer(
        () async => ++calls == 1
            ? jsonAnswer({'error': 'internal_error'}, 500)
            : jsonAnswer([bookJson(7, volume: 1)]),
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      expect(find.text(english.text('errors.internal_error')), findsOneWidget);

      await tester.tap(
        find.widgetWithText(FilledButton, english.text('browse.reload')),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('browse.volume', {'number': 1})),
        findsOneWidget,
      );
      expect(find.text(english.text('errors.internal_error')), findsNothing);
    },
  );

  testWidgets('Reload at the top loads the books again', (tester) async {
    var calls = 0;
    final server = alphaServer(
      () async => jsonAnswer([
        bookJson(7, volume: 1),
        if (++calls > 1) bookJson(8, volume: 2),
      ]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();
    final volume2 = find.text(english.text('browse.volume', {'number': 2}));
    expect(volume2, findsNothing);

    await tester.tap(find.byTooltip(english.text('browse.reload')));
    await tester.pumpAndSettle();

    expect(volume2, findsOneWidget);
  });

  testWidgets('the user menu opens Settings and signs out', (tester) async {
    await openAlpha(tester, alphaServer(() async => jsonAnswer([])));
    await tester.pumpAndSettle();

    await chooseInUserMenu(tester, english, 'menu.settings');
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(BooksScreen), findsOneWidget);

    await chooseInUserMenu(tester, english, 'menu.sign_out');
    await tester.pumpAndSettle();
    expect(find.text(english.text('login.username_or_email')), findsOneWidget);
  });

  testWidgets('a tap on a book opens it in the reader for its format', (
    tester,
  ) async {
    await openAlpha(
      tester,
      alphaServer(
        () async => jsonAnswer([
          bookJson(7, volume: 1),
          bookJson(8, volume: 2, format: 'mobi'),
        ]),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(cardNamed(english.text('browse.volume', {'number': 2})));
    await tester.pumpAndSettle();
    expect(find.text(english.text('reader.unsupported')), findsOneWidget);
    expect(find.byType(BooksScreen), findsOneWidget, reason: 'nothing opened');

    // The series' header puts the cards at the window's lower edge, under the notice.
    final first = cardNamed(english.text('browse.volume', {'number': 1}));
    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(find.byType(PageReader), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Alpha'), findsOneWidget);
  });

  testWidgets('a started book shows a bar, a finished one a check', (
    tester,
  ) async {
    await openAlpha(
      tester,
      alphaServer(
        () async => jsonAnswer([
          bookJson(
            7,
            volume: 1,
            progress: {'position': 3, 'total': 10, 'finished': false},
          ),
          bookJson(
            8,
            volume: 2,
            progress: {'position': 9, 'total': 10, 'finished': true},
          ),
          bookJson(9, volume: 3),
        ]),
      ),
    );
    await tester.pumpAndSettle();

    final bar = find.byType(LinearProgressIndicator);
    final check = find.byIcon(Icons.check);
    expect(
      tester.widget<LinearProgressIndicator>(onCard(volume(1), bar)).value,
      0.4,
      reason: 'page 4 of 10 on screen',
    );
    expect(onCard(volume(1), check), findsNothing);
    expect(onCard(volume(2), check), findsOneWidget);
    expect(onCard(volume(2), bar), findsNothing);
    expect(onCard(volume(3), bar), findsNothing);
    expect(onCard(volume(3), check), findsNothing);
  });

  testWidgets(
    'a long press marks a book read, and the list shows it, kept on screen',
    (tester) async {
      var finished = false;
      final marked = Completer<http.Response>();
      final marks = <http.Request>[];
      final server = alphaServer(
        () async => jsonAnswer([
          bookJson(
            7,
            volume: 1,
            progress: {'position': 3, 'total': 10, 'finished': finished},
          ),
        ]),
        mark: (request) {
          marks.add(request);
          return marked.future;
        },
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      await tester.longPress(cardNamed(volume(1)));
      await tester.pumpAndSettle();
      expect(find.text(english.text('browse.mark_unread')), findsNothing);
      await tester.tap(find.text(english.text('browse.mark_read')));
      await tester.pumpAndSettle();

      final request = marks.single;
      expect(request.method, 'PATCH');
      expect(request.url.path, '/api/v1/books/7/progress');
      expect(jsonDecode(request.body), {'finished': true});
      finished = true;
      marked.complete(
        jsonAnswer({'position': 3, 'total': 10, 'finished': true}),
      );
      await tester.pump();
      expect(cardNamed(volume(1)), findsOneWidget, reason: 'while it reloads');
      await tester.pumpAndSettle();

      expect(bookLoads(server), 2);
      expect(onCard(volume(1), find.byIcon(Icons.check)), findsOneWidget);
    },
  );

  /// Book 7's own answer: a CBZ described by [description], with [overrides].
  http.Response detailsOf(
    String? description, [
    Map<String, Object?> overrides = const {},
  ]) => jsonAnswer({
    ...bookJson(7, title: 'Berserk', volume: 3, hasDescription: true),
    'description': description,
    'reading_mode': 'rtl',
    'file_name': 'Berserk v03.cbz',
    'file_size': 45230000,
    'page_count': 212,
    ...overrides,
  });

  String sizeOf(String key, String size) =>
      english.text('browse.$key', {'size': size});

  testWidgets('every book offers Info, whose sheet shows its title, volume, file and length, then its '
      'description', (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([
        bookJson(
          7,
          title: 'Berserk',
          displayTitle: 'The Black Swordsman',
          volume: 3,
          hasDescription: true,
        ),
      ]),
      details: () async => detailsOf('Guts returns to the Band.'),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.longPress(cardNamed(volume(3)));
    await tester.pumpAndSettle();
    expect(find.text(english.text('browse.mark_read')), findsOneWidget);
    await tester.tap(find.text(english.text('browse.info')));
    await tester.pumpAndSettle();

    final sheet = find.byType(BottomSheet);
    for (final text in [
      'The Black Swordsman',
      volume(3),
      english.text('browse.info_file'),
      'Berserk v03.cbz',
      english.text('browse.info_format'),
      english.text('browse.format_cbz'),
      english.text('browse.info_size'),
      sizeOf('size_mb', '45'),
      english.text('browse.info_length'),
      english.plural('browse.page_count', 212),
      'Guts returns to the Band.',
    ]) {
      expect(
        find.descendant(of: sheet, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    expect(
      tester.getTopLeft(find.text('Berserk v03.cbz')).dy,
      lessThan(tester.getTopLeft(find.text('Guts returns to the Band.')).dy),
      reason: 'the file above the description',
    );
    expect(
      server.requests.where((request) => request.url.path == '/api/v1/books/7'),
      hasLength(1),
      reason: 'the list carries neither file nor description: the sheet asks the book',
    );
  });

  /// Opens Info on book 7 — listed with [listed] besides — whose own answer is [answer], and
  /// answers the sheet.
  Future<Finder> infoOf(
    WidgetTester tester,
    http.Response answer, {
    Map<String, Object?> listed = const {},
  }) async {
    final server = alphaServer(
      () async => jsonAnswer([
        {...bookJson(7, title: 'Berserk', volume: 3), ...listed},
      ]),
      details: () async => answer,
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();
    await tester.longPress(cardNamed(volume(3)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('browse.info')));
    await tester.pumpAndSettle();
    return find.byType(BottomSheet);
  }

  testWidgets('an Info sheet whose book fails to load says why', (
    tester,
  ) async {
    final sheet = await infoOf(
      tester,
      jsonAnswer({'error': 'internal_error'}, 500),
    );

    expect(
      find.descendant(
        of: sheet,
        matching: find.text(english.text('errors.internal_error')),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'the Info sheet of a book without a description shows its file alone',
    (tester) async {
      final sheet = await infoOf(tester, detailsOf(null));

      expect(
        find.descendant(of: sheet, matching: find.text('Berserk v03.cbz')),
        findsOneWidget,
      );
      expect(
        tester
            .widgetList<Text>(
              find.descendant(of: sheet, matching: find.byType(Text)),
            )
            .last
            .data,
        english.plural('browse.page_count', 212),
        reason: 'nothing under its length stands in for a description',
      );
    },
  );

  testWidgets("a flowing EPUB's Info shows its words, a small file one decimal, and a length not counted "
      'yet none', (tester) async {
    final epub = await infoOf(
      tester,
      detailsOf(null, {
        'format': 'epub',
        'file_name': 'The Bell Jar.epub',
        'file_size': 412000,
        'page_count': null,
        'word_count': 69859,
      }),
    );

    for (final text in [
      english.text('browse.format_epub'),
      sizeOf('size_kb', '412'),
      english.plural('browse.word_count', 69859),
    ]) {
      expect(
        find.descendant(of: epub, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
  });

  /// Dune read aloud, as the list and its own answer give it: [listed] and [own] besides.
  Future<Finder> audioInfo(
    WidgetTester tester, {
    Map<String, Object?> listed = const {},
    Map<String, Object?> own = const {},
  }) => infoOf(
    tester,
    detailsOf(null, {
      'format': 'audio_folder',
      'file_name': 'Dune',
      'page_count': null,
      ...own,
    }),
    listed: {'format': 'audio_folder', ...listed},
  );

  testWidgets("an audio book's Info shows its length to the minute, and who reads it under its "
      'name', (tester) async {
    final sheet = await audioInfo(
      tester,
      listed: {'narrator': 'Scott Brick, Simon Vance', 'duration_ms': 75921000},
      own: {'duration_ms': 75921000},
    );

    final readBy = english.text('browse.narrator', {
      'names': 'Scott Brick, Simon Vance',
    });
    for (final text in [
      readBy,
      english.text('browse.info_length'),
      english.text('media.length_hours', {'hours': 21, 'minutes': 5}),
    ]) {
      expect(
        find.descendant(of: sheet, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    double topOf(String text) => tester
        .getTopLeft(find.descendant(of: sheet, matching: find.text(text)))
        .dy;
    expect(
      topOf(readBy),
      greaterThan(topOf(volume(3))),
      reason: 'under its name',
    );
    expect(topOf(readBy), lessThan(topOf('Dune')), reason: 'above its file');
  });

  testWidgets('an audio book under an hour shows its minutes', (tester) async {
    final short = await audioInfo(tester, own: {'duration_ms': 2_730_000});
    expect(
      find.descendant(
        of: short,
        matching: find.text(
          english.text('media.length_minutes', {'minutes': 46}),
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    "an audio book whose length and narrators aren't known shows neither",
    (tester) async {
      final sheet = await audioInfo(tester);

      expect(
        find.descendant(
          of: sheet,
          matching: find.text(english.text('browse.info_length')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.textContaining(
            english.text('browse.narrator', {'names': ''}).trim(),
          ),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    "a PDF not counted yet shows no length, and a size below ten one decimal",
    (tester) async {
      final pdf = await infoOf(
        tester,
        detailsOf(null, {
          'format': 'pdf',
          'file_name': 'Article.pdf',
          'file_size': 4250000,
          'page_count': null,
        }),
      );

      expect(
        find.descendant(of: pdf, matching: find.text(sizeOf('size_mb', '4.3'))),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: pdf,
          matching: find.text(english.text('browse.info_length')),
        ),
        findsNothing,
      );
    },
  );

  testWidgets('a numbered book shows its display title under its volume, and one without a number as its '
      'name', (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([
        bookJson(
          7,
          title: 'Harry Potter',
          displayTitle: "Harry Potter and the Philosopher's Stone",
          volume: 1,
        ),
        bookJson(8, title: 'Harry Potter', volume: 2),
        bookJson(
          9,
          title: 'Harry Potter extras',
          displayTitle: 'The Tales of Beedle the Bard',
        ),
      ]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    expect(
      onCard(volume(1), find.text("Harry Potter and the Philosopher's Stone")),
      findsOneWidget,
    );
    expect(
      find.descendant(of: cardNamed(volume(2)), matching: find.byType(Text)),
      findsOneWidget,
      reason: 'a book without one has no line under its volume',
    );
    expect(cardNamed('The Tales of Beedle the Bard'), findsOneWidget);
    expect(find.text('Harry Potter extras'), findsNothing);
    expect(tester.widget<CoverGrid>(find.byType(CoverGrid)).withDetail, isTrue);
  });

  testWidgets(
    "a series' books without display titles have no line under them",
    (tester) async {
      final server = alphaServer(
        () async =>
            jsonAnswer([bookJson(7, volume: 1), bookJson(8, volume: 2)]),
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      expect(
        tester.widget<CoverGrid>(find.byType(CoverGrid)).withDetail,
        isFalse,
      );
    },
  );

  testWidgets("a member's long press on a book offers no Edit", (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1)]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.longPress(cardNamed(volume(1)));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.info')), findsOneWidget);
    expect(find.text(english.text('manage.edit_book')), findsNothing);
  });

  testWidgets('a finished book offers to mark it unread', (tester) async {
    final marks = <Object?>[];
    final server = alphaServer(
      () async => jsonAnswer([
        bookJson(
          7,
          volume: 1,
          progress: {'position': 9, 'total': 10, 'finished': true},
        ),
      ]),
      mark: (request) async {
        marks.add(jsonDecode(request.body));
        return jsonAnswer({'position': 9, 'total': 10, 'finished': false});
      },
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.tap(cardNamed(volume(1)), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text(english.text('browse.mark_read')), findsNothing);
    await tester.tap(find.text(english.text('browse.mark_unread')));
    await tester.pumpAndSettle();

    expect(marks, [
      {'finished': false},
    ]);
  });

  testWidgets('a mark the server refuses says so, and loads nothing again', (
    tester,
  ) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1)]),
      mark: (_) async => jsonAnswer({'error': 'internal_error'}, 500),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.longPress(cardNamed(volume(1)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(english.text('browse.mark_read')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.mark_not_saved')), findsOneWidget);
    expect(bookLoads(server), 1);
  });

  testWidgets('the books load again when the reader closes', (tester) async {
    final server = alphaServer(
      () async => jsonAnswer([bookJson(7, volume: 1)]),
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.tap(cardNamed(volume(1)));
    await tester.pumpAndSettle();
    expect(find.byType(PageReader), findsOneWidget);
    expect(bookLoads(server), 1);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(BooksScreen), findsOneWidget);
    expect(bookLoads(server), 2);
  });

  /// A server like [alphaServer] whose series "alpha" has, in its own answer, [description], the
  /// years [start] to [end], [score], [authors] and [tags]; it holds [books], or those [booksFor]
  /// gives for the query a books list asks with. Its library is of [libraryType], when given.
  FakeServer describedServer({
    String? description,
    int? start,
    int? end,
    int? score,
    String? metadataProvider,
    String? libraryType,
    List<String> authors = const [],
    List<String> tags = const [],
    List<Map<String, Object?>> books = const [],
    List<Map<String, Object?>> Function(Map<String, String> query)? booksFor,
  }) => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/libraries' => jsonAnswer([
        {
          'id': 3,
          'name': 'Manga',
          'series_count': 1,
          'library_type': ?libraryType,
        },
      ]),
      '/api/v1/libraries/3/series' => jsonAnswer([
        {'id': 4, 'name': 'alpha', 'book_count': books.length},
      ]),
      '/api/v1/series/4' => jsonAnswer({
        'id': 4,
        'name': 'alpha',
        'description': description,
        'start_release_year': start,
        'end_release_year': end,
        'book_count': books.length,
        'finished_count': 0,
        'score': score,
        'metadata_provider': metadataProvider,
        'authors': authors,
        'tags': tags,
      }),
      '/api/v1/series/4/books' => jsonAnswer(
        booksFor?.call(request.url.queryParameters) ?? books,
      ),
      '/api/v1/series/4/checkpoints' => jsonAnswer([]),
      _ => notFound(),
    },
  );

  Map<String, Object?> writtenBy(
    int id,
    String author, [
    List<String> tags = const [],
  ]) => {...bookJson(id, volume: id), 'author': author, 'tags': tags};

  testWidgets(
    "above its books, a series shows its years, score, authors, description and tags from its own answer",
    (tester) async {
      final server = describedServer(
        description: 'His name is Guts, the Black Swordsman.',
        start: 1989,
        end: 2021,
        score: 93,
        authors: ['Kentarou Miura', 'Studio Gaga'],
        tags: ['Action', 'Seinen', 'Drama'],
        books: [
          writtenBy(1, 'Someone Else', ['Horror']),
          writtenBy(2, 'Kentarou Miura'),
        ],
      );

      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      final description = find.text('His name is Guts, the Black Swordsman.');
      expect(
        find.text(
          english.text('browse.years', {'start': '1989', 'end': '2021'}),
        ),
        findsOneWidget,
      );
      expect(
        find.text(english.text('browse.score', {'score': '93'})),
        findsOneWidget,
      );
      expect(find.text('Kentarou Miura, Studio Gaga'), findsOneWidget);
      expect(
        find.textContaining('Someone Else'),
        findsNothing,
        reason: "its own answer's authors, not its books'",
      );
      expect(description, findsOneWidget);
      expect(
        find.text(english.text('browse.more')),
        findsNothing,
        reason: 'a short description shows whole',
      );
      expect([
        for (final chip in tester.widgetList<Chip>(find.byType(Chip)))
          chip.label,
      ], isA<List<Widget>>().having((labels) => labels.length, 'length', 3));
      for (final tag in ['Action', 'Seinen', 'Drama']) {
        expect(find.widgetWithText(Chip, tag), findsOneWidget, reason: tag);
      }
      expect(
        tester.getBottomLeft(description).dy,
        lessThan(tester.getTopLeft(cardNamed(volume(1))).dy),
        reason: 'above the books',
      );
    },
  );

  testWidgets(
    'a long description shows its first lines until More, and Less cuts it again',
    (tester) async {
      final long = List.filled(
        40,
        'His name is Guts, the Black Swordsman, and he hunts demons.',
      ).join(' ');
      final server = describedServer(
        description: long,
        books: [writtenBy(1, 'Kentarou Miura')],
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();
      int? linesShown() => tester.widget<Text>(find.text(long)).maxLines;

      expect(linesShown(), 4);
      await tester.tap(find.text(english.text('browse.more')));
      await tester.pumpAndSettle();
      expect(linesShown(), isNull);
      // Below the whole text, which runs past the test's window.
      await tester.ensureVisible(find.text(english.text('browse.less')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('browse.less')));
      await tester.pumpAndSettle();
      expect(linesShown(), 4);
    },
  );

  testWidgets(
    'a series its own answer knows nothing about shows no details, whatever its books name',
    (tester) async {
      final server = describedServer(
        books: [
          writtenBy(1, 'Kentarou Miura', ['Action']),
        ],
      );

      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      expect(find.byType(SeriesDetails), findsNothing);
      expect(cardNamed(volume(1)), findsOneWidget);
    },
  );

  testWidgets('a series credits the online source its details came from', (
    tester,
  ) async {
    await openAlpha(
      tester,
      describedServer(
        description: 'His name is Guts.',
        metadataProvider: 'mangaupdates',
        books: [writtenBy(1, 'Miura Kentaro')],
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text(
        english.text('browse.details_from', {'provider': 'MangaUpdates'}),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a series known only by its score shows that above its books', (
    tester,
  ) async {
    final server = describedServer(
      score: 0,
      books: [writtenBy(1, 'Unknown Author')],
    );

    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    expect(find.byType(SeriesDetails), findsOneWidget);
    expect(
      find.text(english.text('browse.score', {'score': '0'})),
      findsOneWidget,
      reason: 'a score of 0 is a score',
    );
  });

  /// The query strings of the books list's loads [server] got.
  List<Map<String, String>> bookQueries(FakeServer server) => [
    for (final request in server.requests)
      if (request.url.path == '/api/v1/series/4/books')
        request.url.queryParameters,
  ];

  /// Opens the sort and filter sheet and taps its chip [label].
  Future<void> chooseInSheet(WidgetTester tester, String label) async {
    if (find.byType(BottomSheet).evaluate().isEmpty) {
      await tester.tap(find.byTooltip(english.text('browse.sort_and_filter')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(ChoiceChip, label));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'the books come in the order chosen, which the device keeps, and through the filter chosen',
    (tester) async {
      final store = MemoryPreferencesStore();
      final server = alphaServer(
        () async => jsonAnswer([bookJson(1, volume: 1)]),
      );
      await openAlpha(
        tester,
        server,
        preferences: PreferencesController(store: store),
      );
      await tester.pumpAndSettle();

      await chooseInSheet(tester, english.text('browse.sort_title'));
      await chooseInSheet(tester, english.text('browse.show_unfinished'));

      expect(bookQueries(server), [
        <String, String>{},
        {'sort': 'title'},
        {'sort': 'title', 'finished': 'false'},
      ]);
      expect(store.preferences?.bookOrder, BookOrder.title);
    },
  );

  testWidgets('a series opens in the order the device keeps', (tester) async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(bookOrder: BookOrder.added),
    );
    await preferences.load();
    final server = alphaServer(() async => jsonAnswer([bookJson(1)]));

    await openAlpha(tester, server, preferences: preferences);
    await tester.pumpAndSettle();

    expect(bookQueries(server), [
      {'sort': 'added'},
    ]);
  });

  testWidgets('a series opens running the way the device keeps', (
    tester,
  ) async {
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = const Preferences(
          bookOrder: BookOrder.added,
          bookDirection: SortDirection.ascending,
        ),
    );
    await preferences.load();
    final server = alphaServer(() async => jsonAnswer([bookJson(1)]));

    await openAlpha(tester, server, preferences: preferences);
    await tester.pumpAndSettle();

    expect(bookQueries(server), [
      {'sort': 'added', 'direction': 'asc'},
    ]);
  });

  testWidgets(
    'the toggle turns the order, which the device keeps; a new order starts its own way',
    (tester) async {
      final store = MemoryPreferencesStore();
      final server = alphaServer(
        () async => jsonAnswer([bookJson(1, volume: 1)]),
      );
      await openAlpha(
        tester,
        server,
        preferences: PreferencesController(store: store),
      );
      await tester.pumpAndSettle();
      Set<SortDirection> shown() => tester
          .widget<SegmentedButton<SortDirection>>(
            find.byType(SegmentedButton<SortDirection>),
          )
          .selected;
      Future<void> turn(String key) async {
        await tester.tap(find.text(english.text(key)));
        await tester.pumpAndSettle();
      }

      await chooseInSheet(tester, english.text('browse.sort_reading_order'));
      expect(shown(), {SortDirection.ascending});
      await turn('browse.sort_descending');
      await chooseInSheet(tester, english.text('browse.sort_added'));
      expect(shown(), {SortDirection.descending});
      await turn('browse.sort_ascending');
      await chooseInSheet(tester, english.text('browse.sort_modified'));
      expect(shown(), {SortDirection.descending});
      await turn('browse.sort_ascending');

      expect(bookQueries(server), [
        <String, String>{},
        {'direction': 'desc'},
        {'sort': 'added'},
        {'sort': 'added', 'direction': 'asc'},
        {'sort': 'modified'},
        {'sort': 'modified', 'direction': 'asc'},
      ]);
      expect(store.preferences?.bookOrder, BookOrder.modified);
      expect(store.preferences?.bookDirection, SortDirection.ascending);
    },
  );

  testWidgets(
    'a filter that leaves no books says so, and Clear filters shows them all again',
    (tester) async {
      final server = bookServer(
        (request) async => switch (request.url.path) {
          '/api/v1/libraries' => jsonAnswer([
            {'id': 3, 'name': 'Manga', 'series_count': 1},
          ]),
          '/api/v1/libraries/3/series' => jsonAnswer([
            {'id': 4, 'name': 'alpha', 'book_count': 1},
          ]),
          '/api/v1/series/4' => jsonAnswer({
            'id': 4,
            'name': 'alpha',
            'book_count': 1,
          }),
          '/api/v1/series/4/books' =>
            request.url.queryParameters.containsKey('finished')
                ? jsonAnswer([])
                : jsonAnswer([bookJson(1, volume: 1)]),
          '/api/v1/series/4/checkpoints' => jsonAnswer([]),
          _ => notFound(),
        },
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      await chooseInSheet(tester, english.text('browse.show_finished'));
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('browse.books_none_match')),
        findsOneWidget,
      );
      await tester.tap(
        find.widgetWithText(TextButton, english.text('browse.clear_filters')),
      );
      await tester.pumpAndSettle();

      expect(cardNamed(volume(1)), findsOneWidget);
      expect(bookQueries(server).last, isEmpty);
    },
  );

  testWidgets('the header stays whole while a filter leaves only some books', (
    tester,
  ) async {
    final server = describedServer(
      authors: ['Kentarou Miura'],
      tags: ['Action', 'Drama'],
      booksFor: (query) => [
        if (!query.containsKey('finished'))
          writtenBy(1, 'Kentarou Miura', ['Action']),
        writtenBy(2, 'Kentarou Miura', ['Drama']),
      ],
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await chooseInSheet(tester, english.text('browse.show_unfinished'));
    await tester.tapAt(const Offset(400, 20));
    await tester.pumpAndSettle();

    expect(cardNamed(volume(1)), findsNothing);
    expect(cardNamed(volume(2)), findsOneWidget);
    for (final tag in ['Action', 'Drama']) {
      expect(find.widgetWithText(Chip, tag), findsOneWidget, reason: tag);
    }
  });

  Finder inHeader(Finder finder) =>
      find.descendant(of: find.byType(SeriesHeader), matching: finder);

  testWidgets(
    'a series without details shows its cover and name above its books',
    (tester) async {
      final server = describedServer(books: [writtenBy(1, 'Kentarou Miura')]);
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      expect(inHeader(find.byType(Cover)), findsOneWidget);
      expect(requestedCovers(server), contains('/api/v1/covers/series/4'));
      expect(find.byType(SeriesDetails), findsNothing);
      final name = inHeader(find.text('alpha'));
      expect(name, findsOneWidget);
      expect(
        tester.getBottomLeft(name).dy,
        lessThan(tester.getTopLeft(cardNamed(volume(1))).dy),
        reason: 'above the books',
      );
    },
  );

  testWidgets('in a wide window the cover sits beside the name and details', (
    tester,
  ) async {
    await openAlpha(
      tester,
      describedServer(score: 90, books: [writtenBy(1, 'Kentarou Miura')]),
    );
    await tester.pumpAndSettle();

    final cover = tester.getRect(inHeader(find.byType(Cover)));
    final name = tester.getRect(inHeader(find.text('alpha')));
    final score = tester.getRect(
      find.text(english.text('browse.score', {'score': '90'})),
    );
    expect(cover.right, lessThan(name.left));
    expect(name.top, cover.top, reason: 'side by side from the top');
    expect(score.left, name.left, reason: 'the details under the name');
  });

  testWidgets('in a window narrower than 600 the cover sits above them', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openAlpha(
      tester,
      describedServer(score: 90, books: [writtenBy(1, 'Kentarou Miura')]),
    );
    await tester.pumpAndSettle();

    final cover = tester.getRect(inHeader(find.byType(Cover)));
    final name = tester.getRect(inHeader(find.text('alpha')));
    expect(cover.bottom, lessThan(name.top));
    expect(name.left, cover.left);
  });

  test('comics and magazines head their books "Issues", every other type '
      '"Volumes"', () {
    expect(
      {for (final type in LibraryType.values) type: booksHeadingKey(type)},
      {
        LibraryType.books: 'browse.volumes',
        LibraryType.audiobooks: 'browse.volumes',
        LibraryType.comics: 'browse.issues',
        LibraryType.manga: 'browse.volumes',
        LibraryType.magazines: 'browse.issues',
        LibraryType.documents: 'browse.volumes',
        LibraryType.others: 'browse.volumes',
        LibraryType.music: 'browse.volumes',
        LibraryType.photos: 'browse.volumes',
        LibraryType.reports: 'browse.volumes',
        LibraryType.movies: 'browse.volumes',
        LibraryType.shows: 'browse.volumes',
      },
    );
  });

  testWidgets(
    'a series opened from a comics library heads its books "Issues", over a divider',
    (tester) async {
      await openAlpha(
        tester,
        describedServer(
          libraryType: 'comics',
          books: [writtenBy(1, 'Mike Mignola')],
        ),
      );
      await tester.pumpAndSettle();

      final heading = inHeader(find.text(english.text('browse.issues')));
      expect(heading, findsOneWidget);
      expect(find.text(english.text('browse.volumes')), findsNothing);
      final divider = inHeader(find.byType(Divider));
      expect(divider, findsOneWidget);
      expect(
        tester.getBottomLeft(heading).dy,
        lessThanOrEqualTo(tester.getTopLeft(divider).dy),
      );
    },
  );

  testWidgets('one opened from a manga library heads them "Volumes"', (
    tester,
  ) async {
    await openAlpha(
      tester,
      describedServer(
        libraryType: 'manga',
        books: [writtenBy(1, 'Kentarou Miura')],
      ),
    );
    await tester.pumpAndSettle();

    expect(inHeader(find.text(english.text('browse.volumes'))), findsOneWidget);
    expect(find.text(english.text('browse.issues')), findsNothing);
  });

  testWidgets(
    'a filter that leaves no books keeps the header above its notice, Clear filters under it',
    (tester) async {
      final server = describedServer(
        description: 'His name is Guts.',
        booksFor: (query) => [
          if (!query.containsKey('finished')) writtenBy(1, 'Kentarou Miura'),
        ],
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      await chooseInSheet(tester, english.text('browse.show_finished'));
      await tester.tapAt(const Offset(400, 20));
      await tester.pumpAndSettle();

      final notice = find.text(english.text('browse.books_none_match'));
      final description = find.text('His name is Guts.');
      expect(notice, findsOneWidget);
      expect(description, findsOneWidget);
      expect(inHeader(find.text('alpha')), findsOneWidget);
      expect(
        tester.getBottomLeft(description).dy,
        lessThan(tester.getTopLeft(notice).dy),
      );
      expect(
        find.widgetWithText(TextButton, english.text('browse.clear_filters')),
        findsOneWidget,
      );
    },
  );

  testWidgets('a series without books shows its header above the notice', (
    tester,
  ) async {
    await openAlpha(tester, describedServer(score: 90));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.books_empty')), findsOneWidget);
    expect(inHeader(find.text('alpha')), findsOneWidget);
    expect(
      inHeader(find.text(english.text('browse.score', {'score': '90'}))),
      findsOneWidget,
    );
  });

  testWidgets("a series that doesn't load says why, with Reload under it", (
    tester,
  ) async {
    var seriesLoads = 0;
    final server = bookServer(
      (request) async => switch (request.url.path) {
        '/api/v1/libraries' => jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
        '/api/v1/libraries/3/series' => jsonAnswer([
          {'id': 4, 'name': 'alpha', 'book_count': 1},
        ]),
        '/api/v1/series/4' =>
          ++seriesLoads == 1
              ? http.Response('', 503)
              : jsonAnswer({'id': 4, 'name': 'alpha', 'book_count': 1}),
        '/api/v1/series/4/books' => jsonAnswer([bookJson(1, volume: 1)]),
        '/api/v1/series/4/checkpoints' => jsonAnswer([]),
        _ => notFound(),
      },
    );
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    expect(find.text(english.text('connection.unreachable')), findsOneWidget);
    expect(cardNamed(volume(1)), findsNothing);

    await tester.tap(
      find.widgetWithText(FilledButton, english.text('browse.reload')),
    );
    await tester.pumpAndSettle();

    expect(cardNamed(volume(1)), findsOneWidget);
    expect(find.text(english.text('connection.unreachable')), findsNothing);
  });

  /// A server with the library "Manga" (id 3) and its series "alpha" (id 4), which has no books and
  /// is on the plan while [plan] says so; a change to the plan is stored there, unless [refuse],
  /// which answers every change with a 500. Alpha's own answer waits for [details] when given.
  FakeServer planServer(
    _Plan plan, {
    bool refuse = false,
    Completer<void>? details,
  }) => bookServer(
    (request) async => switch ((request.method, request.url.path)) {
      ('GET', '/api/v1/libraries') => jsonAnswer([
        {'id': 3, 'name': 'Manga', 'series_count': 1},
      ]),
      ('GET', '/api/v1/libraries/3/series') => jsonAnswer([
        {'id': 4, 'name': 'alpha', 'book_count': 0},
      ]),
      ('GET', '/api/v1/series/4') =>
        await (details?.future ?? Future.value()).then(
          (_) => jsonAnswer({
            'id': 4,
            'name': 'alpha',
            'book_count': 0,
            'planned': ?plan.planned,
          }),
        ),
      ('GET', '/api/v1/series/4/books') => jsonAnswer([]),
      ('GET', '/api/v1/series/4/checkpoints') => jsonAnswer([]),
      ('PUT' || 'DELETE', '/api/v1/series/4/planned') when refuse => jsonAnswer(
        {'error': 'internal_error'},
        500,
      ),
      ('PUT' || 'DELETE', '/api/v1/series/4/planned') => () {
        plan.planned = request.method == 'PUT';
        return http.Response('', 204);
      }(),
      _ => notFound(),
    },
  );

  /// The bookmark in the top bar, found by the tooltip its catalog [key] gives it.
  IconButton bookmark(WidgetTester tester, String key) =>
      tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip(english.text(key)),
          matching: find.byType(IconButton),
        ),
      );

  List<String> changes(FakeServer server) => [
    for (final request in server.requests)
      if (request.method != 'GET') '${request.method} ${request.url.path}',
  ];

  testWidgets(
    'the bookmark puts the series on the plan and takes it off, each once the server has it',
    (tester) async {
      final plan = _Plan(false);
      final server = planServer(plan);
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      final add = bookmark(tester, 'browse.plan_add');
      expect(add.isSelected, isFalse);
      expect(add.onPressed, isNotNull);

      await tester.tap(find.byTooltip(english.text('browse.plan_add')));
      await tester.pumpAndSettle();
      final remove = bookmark(tester, 'browse.plan_remove');
      expect(remove.isSelected, isTrue);
      expect(find.byIcon(Icons.bookmark), findsOneWidget);
      expect(plan.planned, isTrue);

      await tester.tap(find.byTooltip(english.text('browse.plan_remove')));
      await tester.pumpAndSettle();
      expect(bookmark(tester, 'browse.plan_add').isSelected, isFalse);
      expect(plan.planned, isFalse);
      expect(changes(server), [
        'PUT /api/v1/series/4/planned',
        'DELETE /api/v1/series/4/planned',
      ]);
      expect(
        server.requests.where((r) => r.url.path == '/api/v1/series/4/books'),
        hasLength(1),
        reason: 'the books stay as they are',
      );
    },
  );

  testWidgets('a planned series shows its bookmark filled', (tester) async {
    await openAlpha(tester, planServer(_Plan(true)));
    await tester.pumpAndSettle();

    expect(bookmark(tester, 'browse.plan_remove').isSelected, isTrue);
    expect(find.byTooltip(english.text('browse.plan_add')), findsNothing);
  });

  testWidgets('a change the server refuses says so, and the bookmark stays', (
    tester,
  ) async {
    final server = planServer(_Plan(false), refuse: true);
    await openAlpha(tester, server);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(english.text('browse.plan_add')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('browse.plan_not_saved')), findsOneWidget);
    final add = bookmark(tester, 'browse.plan_add');
    expect(add.isSelected, isFalse);
    expect(add.onPressed, isNotNull, reason: 'ready to try again');
    expect(changes(server), ['PUT /api/v1/series/4/planned']);
  });

  testWidgets(
    "the bookmark waits for the series' own answer, and a server without plans shows none",
    (tester) async {
      final details = Completer<void>();
      await openAlpha(tester, planServer(_Plan(null), details: details));
      await finishTransition(tester);

      expect(
        bookmark(tester, 'browse.plan_add').onPressed,
        isNull,
        reason: 'disabled while the answer is on its way',
      );

      details.complete();
      await tester.pumpAndSettle();

      expect(find.byTooltip(english.text('browse.plan_add')), findsNothing);
      expect(find.byTooltip(english.text('browse.plan_remove')), findsNothing);
      expect(find.byIcon(Icons.bookmark_border), findsNothing);
    },
  );

  group('scores', () {
    /// A server with the library "Manga" (id 3) and its series "alpha" (id 4), which has no books,
    /// a score of 87 from its online source, and the users' scores [scores] holds. A change to the
    /// signed-in user's is stored there and answered with the scores then, once [change] completes
    /// when given — unless [refuse], which answers every change with a 500. Alpha's own answer
    /// waits for [details] when given.
    FakeServer scoreServer(
      _Scores scores, {
      bool refuse = false,
      Completer<void>? details,
      Completer<void>? change,
    }) => bookServer(
      (request) async => switch ((request.method, request.url.path)) {
        ('GET', '/api/v1/libraries') => jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
        ('GET', '/api/v1/libraries/3/series') => jsonAnswer([
          {'id': 4, 'name': 'alpha', 'book_count': 0},
        ]),
        ('GET', '/api/v1/series/4') =>
          await (details?.future ?? Future.value()).then(
            (_) => jsonAnswer({
              'id': 4,
              'name': 'alpha',
              'book_count': 0,
              'score': 87,
              ...scores.json,
            }),
          ),
        ('GET', '/api/v1/series/4/books') => jsonAnswer([]),
        ('GET', '/api/v1/series/4/checkpoints') => jsonAnswer([]),
        ('PUT' || 'DELETE', '/api/v1/series/4/my_score') when refuse =>
          jsonAnswer({'error': 'internal_error'}, 500),
        ('PUT' || 'DELETE', '/api/v1/series/4/my_score') =>
          await (change?.future ?? Future.value()).then((_) {
            scores.mine = switch (request.method) {
              'PUT' => (jsonDecode(request.body) as Map)['score'] as int,
              _ => null,
            };
            return jsonAnswer(scores.json);
          }),
        _ => notFound(),
      },
    );

    /// The button with the user's score, or with Give a score, found by its [text].
    OutlinedButton scoreButton(WidgetTester tester, String text) =>
        tester.widget<OutlinedButton>(
          find.ancestor(
            of: find.text(text),
            matching: find.byWidgetPredicate(
              (widget) => widget is OutlinedButton,
            ),
          ),
        );

    String mine(int score) =>
        english.text('browse.my_score', {'score': '$score'});

    String average(String average, int count) =>
        '${english.text('browse.average_score', {'average': average})} · '
        '${english.plural('browse.score_count', count)}';

    Finder chip(int score) => find.widgetWithText(ChoiceChip, '$score');

    testWidgets('an unscored series offers a score; the one picked shows once the server has it, with the '
        "users' average apart from the online source's score", (tester) async {
      final scores = _Scores(others: [7]);
      final change = Completer<void>();
      final server = scoreServer(scores, change: change);
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      final add = english.text('browse.my_score_add');
      expect(scoreButton(tester, add).onPressed, isNotNull);
      expect(find.text(average('7', 1)), findsOneWidget);
      expect(
        find.text(english.text('browse.score', {'score': '87'})),
        findsOneWidget,
      );

      await tester.tap(find.text(add));
      await tester.pumpAndSettle();
      expect(find.text(english.text('browse.my_score_choose')), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNWidgets(10));
      expect([
        for (final one in tester.widgetList<ChoiceChip>(
          find.byType(ChoiceChip),
        ))
          one.selected,
      ], everyElement(isFalse));
      expect(
        find.text(english.text('browse.my_score_remove')),
        findsNothing,
        reason: 'nothing to remove yet',
      );

      await tester.tap(chip(8));
      await tester.pumpAndSettle();
      expect(
        scoreButton(tester, add).onPressed,
        isNull,
        reason: 'waits for the server',
      );

      change.complete();
      await tester.pumpAndSettle();
      expect(scoreButton(tester, mine(8)).onPressed, isNotNull);
      expect(find.text(average('7.5', 2)), findsOneWidget);
      expect(scores.mine, 8);
      expect(changes(server), ['PUT /api/v1/series/4/my_score']);
      expect(
        server.requests.where((r) => r.url.path == '/api/v1/series/4/books'),
        hasLength(1),
        reason: 'the books stay as they are',
      );
    });

    testWidgets('a scored series shows its score chosen; Remove takes it off, while Cancel and the same '
        'score change nothing', (tester) async {
      final scores = _Scores(mine: 7, others: [8]);
      final server = scoreServer(scores);
      await openAlpha(tester, server);
      await tester.pumpAndSettle();
      expect(find.text(average('7.5', 2)), findsOneWidget);

      await tester.tap(find.text(mine(7)));
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip(7)).selected, isTrue);
      expect(tester.widget<ChoiceChip>(chip(8)).selected, isFalse);
      await tester.tap(find.text(english.text('manage.cancel')));
      await tester.pumpAndSettle();

      await tester.tap(find.text(mine(7)));
      await tester.pumpAndSettle();
      await tester.tap(chip(7));
      await tester.pumpAndSettle();
      expect(changes(server), isEmpty);

      await tester.tap(find.text(mine(7)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('browse.my_score_remove')));
      await tester.pumpAndSettle();

      expect(
        scoreButton(tester, english.text('browse.my_score_add')).onPressed,
        isNotNull,
      );
      expect(find.text(average('8', 1)), findsOneWidget);
      expect(scores.mine, isNull);
      expect(changes(server), ['DELETE /api/v1/series/4/my_score']);
    });

    testWidgets('once the last score goes, no average shows', (tester) async {
      final server = scoreServer(_Scores(mine: 4));
      await openAlpha(tester, server);
      await tester.pumpAndSettle();
      expect(find.text(average('4', 1)), findsOneWidget);

      await tester.tap(find.text(mine(4)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(english.text('browse.my_score_remove')));
      await tester.pumpAndSettle();

      expect(
        [
          for (final text in tester.widgetList<Text>(
            find.descendant(
              of: find.byType(ScoresLine),
              matching: find.byType(Text),
            ),
          ))
            text.data,
        ],
        [english.text('browse.my_score_add')],
      );
    });

    testWidgets('a change the server refuses says so, and the score stays', (
      tester,
    ) async {
      final server = scoreServer(_Scores(mine: 7), refuse: true);
      await openAlpha(tester, server);
      await tester.pumpAndSettle();

      await tester.tap(find.text(mine(7)));
      await tester.pumpAndSettle();
      await tester.tap(chip(9));
      await tester.pumpAndSettle();

      expect(
        find.text(english.text('browse.my_score_not_saved')),
        findsOneWidget,
      );
      expect(
        scoreButton(tester, mine(7)).onPressed,
        isNotNull,
        reason: 'ready to try again',
      );
      expect(changes(server), ['PUT /api/v1/series/4/my_score']);
    });

    testWidgets("the scores wait for the series' own answer", (tester) async {
      final details = Completer<void>();
      await openAlpha(tester, scoreServer(_Scores(mine: 7), details: details));
      await finishTransition(tester);

      expect(find.byType(ScoresLine), findsNothing);

      details.complete();
      await tester.pumpAndSettle();
      expect(find.text(mine(7)), findsOneWidget);
    });

    testWidgets(
      "the users' average is written as the language writes numbers",
      (tester) async {
        final german = Catalog.fromJson(
          {
            'browse': {
              'average_score': 'Schnitt aller Benutzer {average}/10',
              'score_count.one': '{count} Wertung',
              'score_count.other': '{count} Wertungen',
            },
          },
          language: 'de',
          fallback: english,
        );
        await openAlpha(
          tester,
          scoreServer(_Scores(mine: 7, others: [8])),
          catalog: german,
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Schnitt aller Benutzer 7,5/10 · 2 Wertungen'),
          findsOneWidget,
        );
      },
    );
  });

  group('downloads', () {
    /// Starts signed in as a member, the downloads kept in [root], and opens Berserk from Manga.
    Future<DownloadsController> openBerserk(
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
      await tester.tap(cardNamed('Berserk'));
      await tester.pumpAndSettle();
      return downloads;
    }

    /// Opens the menu of the card [name] and answers its entries.
    Future<List<String>> menuOf(WidgetTester tester, String name) async {
      await tester.longPress(cardNamed(name));
      await finishTransition(tester);
      return [
        for (final item in tester.widgetList<PopupMenuItem<Object?>>(
          find.byWidgetPredicate((widget) => widget is PopupMenuItem),
        ))
          (item.child! as Text).data!,
      ];
    }

    /// Chooses [key] in the open menu.
    Future<void> choose(WidgetTester tester, String key) async {
      await tester.tap(find.text(english.text(key)));
      await finishTransition(tester);
    }

    Finder badgeOn(String name, Finder finder) => find.descendant(
      of: find.descendant(
        of: cardNamed(name),
        matching: find.byType(DownloadBadge),
      ),
      matching: finder,
    );

    /// What a screen reader says of the card [name] before its name: its badge.
    String badgeLabel(WidgetTester tester, String name) =>
        tester.getSemantics(cardNamed(name)).label.split('\n').first;

    testWidgets("a book's menu downloads it: its badge shows it on its way, then downloaded, and "
        'its menu then deletes it', (tester) async {
      final root = downloadsFolder();
      final file = Completer<void>();
      final server = downloadsServer(
        answer: (request) async {
          if (request.url.path == '/api/v1/books/7/file') {
            await file.future;
          }
          return null;
        },
      );
      final downloads = await openBerserk(tester, server, root);
      expect(badgeOn(volume(1), find.byType(Icon)), findsNothing);

      expect(await menuOf(tester, volume(1)), [
        english.text('browse.info'),
        english.text('browse.mark_read'),
        english.text('browse.download'),
      ]);
      await choose(tester, 'browse.download');
      await runFilesUntil(
        tester,
        () => requestedPaths(server).contains('/api/v1/books/7/file'),
      );
      await tester.pump();
      expect(
        badgeOn(volume(1), find.byType(CircularProgressIndicator)),
        findsOneWidget,
      );
      expect(
        await menuOf(tester, volume(1)),
        contains(english.text('browse.download_cancel')),
      );
      await tester.tapAt(Offset.zero);
      await finishTransition(tester);

      file.complete();
      await runFilesUntil(tester, () => downloads.stored(7) != null);
      await tester.pump();
      expect(
        badgeOn(volume(1), find.byIcon(Icons.download_done)),
        findsOneWidget,
      );
      expect(downloadedBooks(root), hasLength(1));

      final entries = await menuOf(tester, volume(1));
      expect(entries, contains(english.text('browse.download_delete')));
      expect(entries, isNot(contains(english.text('browse.download'))));
      await choose(tester, 'browse.download_delete');
      expect(badgeOn(volume(1), find.byType(Icon)), findsNothing);
      await runFilesUntil(tester, () => downloadedBooks(root).isEmpty);
      expect(downloadedBooks(root), isEmpty);
    });

    testWidgets('the badges say what they show', (tester) async {
      final semantics = tester.ensureSemantics();
      final root = downloadsFolder();
      final file = Completer<void>();
      final server = downloadsServer(
        books: [
          ...berserkBooks,
          const ServedBook(13, 'Berserk 3', series: 2, volume: 3),
          const ServedBook(14, 'Berserk 4', series: 2, volume: 4),
        ],
        answer: (request) async => switch (request.url.path) {
          '/api/v1/books/8/file' => await file.future.then((_) => null),
          '/api/v1/books/13/file' => notFound(),
          _ => null,
        },
      );
      final downloads = await openBerserk(tester, server, root);
      await downloadNow(tester, downloads, [berserkBooks.first]);
      downloads.download([
        for (final id in [13, 8, 14])
          bookFrom({...berserkBooks.last.listed, 'id': id}),
      ]);
      await runFilesUntil(
        tester,
        () => requestedPaths(server).contains('/api/v1/books/8/file'),
      );
      await tester.pump();

      expect(badgeLabel(tester, volume(1)), english.text('browse.downloaded'));
      expect(
        badgeLabel(tester, volume(2)),
        english.text('browse.downloading', {'percent': '0'}),
      );
      expect(
        badgeLabel(tester, volume(3)),
        english.text('browse.download_failed'),
      );
      expect(
        badgeOn(volume(3), find.byIcon(Icons.priority_high)),
        findsOneWidget,
      );
      expect(
        badgeLabel(tester, volume(4)),
        english.text('browse.download_waiting'),
      );
      expect(badgeOn(volume(4), find.byIcon(Icons.schedule)), findsOneWidget);

      file.complete();
      await runFilesUntil(tester, () => downloads.jobs.length == 1);
      semantics.dispose();
    });

    testWidgets('a download on its way or waiting can be cancelled from the menu, which leaves '
        'nothing', (tester) async {
      final root = downloadsFolder();
      final file = Completer<void>();
      final server = downloadsServer(
        answer: (request) async {
          if (request.url.path == '/api/v1/books/7/file') {
            await file.future;
          }
          return null;
        },
      );
      final downloads = await openBerserk(tester, server, root);
      for (final number in [1, 2]) {
        await menuOf(tester, volume(number));
        await choose(tester, 'browse.download');
      }
      await runFilesUntil(
        tester,
        () => requestedPaths(server).contains('/api/v1/books/7/file'),
      );
      await tester.pump();
      expect(badgeOn(volume(2), find.byIcon(Icons.schedule)), findsOneWidget);

      for (final number in [2, 1]) {
        await menuOf(tester, volume(number));
        await choose(tester, 'browse.download_cancel');
      }

      expect(downloads.jobs, isEmpty);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      file.complete();
      final staging = Directory(
        '${root.path}/downloads/${Uri.encodeComponent(testAddress)}/3/staging',
      );
      await runFilesUntil(
        tester,
        () => !staging.existsSync() || staging.listSync().isEmpty,
      );
      expect(downloadedBooks(root), isEmpty);
      expect(staging.existsSync() ? staging.listSync() : [], isEmpty);
      expect(
        requestedPaths(server),
        isNot(contains('/api/v1/books/8/file')),
        reason: 'the waiting one never started',
      );
    });

    testWidgets('a download that failed offers Download, which tries again, and Cancel download, '
        'which takes it and its badge away', (tester) async {
      final root = downloadsFolder();
      var missing = true;
      final server = downloadsServer(
        answer: (request) async =>
            request.url.path == '/api/v1/books/7/file' && missing
            ? notFound()
            : null,
      );
      final downloads = await openBerserk(tester, server, root);
      Future<void> failed() async {
        await runFilesUntil(
          tester,
          () => downloads.jobOf(7)?.phase == DownloadPhase.failed,
        );
        await tester.pump();
      }

      await menuOf(tester, volume(1));
      await choose(tester, 'browse.download');
      await failed();
      expect(await menuOf(tester, volume(1)), [
        english.text('browse.info'),
        english.text('browse.mark_read'),
        english.text('browse.download'),
        english.text('browse.download_cancel'),
      ]);
      await choose(tester, 'browse.download');
      await runFilesUntil(
        tester,
        () =>
            requestedPaths(server)
                .where((path) => path == '/api/v1/books/7/file')
                .length ==
            2,
      );
      await failed();

      await menuOf(tester, volume(1));
      await choose(tester, 'browse.download_cancel');
      expect(downloads.jobOf(7), isNull);
      expect(badgeOn(volume(1), find.byType(Icon)), findsNothing);

      missing = false;
      await menuOf(tester, volume(1));
      await choose(tester, 'browse.download');
      await runFilesUntil(tester, () => downloads.stored(7) != null);
      await tester.pump();

      expect(
        badgeOn(volume(1), find.byIcon(Icons.download_done)),
        findsOneWidget,
      );
    });

    testWidgets("no download before the account's downloads are known", (
      tester,
    ) async {
      await pumpApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: downloadsServer(),
        downloadsRoot: downloadsFolder(),
      );
      await tester.pumpAndSettle();
      await tester.tap(cardNamed('Manga'));
      await tester.pumpAndSettle();
      await tester.tap(cardNamed('Berserk'));
      await tester.pumpAndSettle();

      expect(
        await menuOf(tester, volume(1)),
        isNot(contains(english.text('browse.download'))),
        reason: 'the account never answered',
      );
    });

    testWidgets(
      'no download of a book no reader opens; an audio book offers one',
      (tester) async {
        await openBerserk(
          tester,
          downloadsServer(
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
          ),
          downloadsFolder(),
        );

        for (final (number, offered) in [(2, false), (3, true), (4, true)]) {
          expect(
            (await menuOf(
              tester,
              volume(number),
            )).contains(english.text('browse.download')),
            offered,
            reason: 'volume $number',
          );
          await tester.tapAt(Offset.zero);
          await finishTransition(tester);
        }
        expect(
          await menuOf(tester, volume(1)),
          contains(english.text('browse.download')),
        );
      },
    );
  });

  group('checkpoints', () {
    /// A checkpoint exactly as `GET /api/v1/series/{id}/checkpoints` sends one, named "Arc [id]".
    Map<String, Object?> checkpointJson(
      int id, {
      required int book,
      required int position,
      int? total,
      String? description,
      int? parent,
    }) => {
      'id': id,
      'book_id': book,
      'position': position,
      'total': total,
      'name': 'Arc $id',
      'description': description,
      'parent_id': parent,
    };

    /// Alpha's volume 1, book 7, a CBZ of three pages the user left on its first, and volume 2,
    /// book 8, a flowing EPUB.
    final volumes = [
      bookJson(7, volume: 1),
      bookJson(8, volume: 2, format: 'epub'),
    ];

    /// A server whose series alpha holds [books] — and through a read filter, [filtered] — with
    /// the checkpoints [checkpoints] gives at each load; the account is an [admin]'s. It takes a
    /// new checkpoint, a change and a removal, unless [refusal] answers it first.
    FakeServer timelineServer(
      List<Map<String, Object?>> Function() checkpoints, {
      List<Map<String, Object?>>? books,
      List<Map<String, Object?>> filtered = const [],
      bool admin = false,
      http.Response? Function(http.Request request)? refusal,
    }) => bookServer(
      (request) async => switch (request.url.path) {
        _ when request.method != 'GET' && refusal?.call(request) != null =>
          refusal!(request)!,
        final path
            when request.method == 'POST' && path.endsWith('/checkpoints') =>
          jsonAnswer({
            'id': 50,
            'book_id': int.parse(request.url.pathSegments[3]),
            'total': null,
            'description': null,
            'parent_id': null,
            ...jsonDecode(request.body) as Map<String, Object?>,
          }, 201),
        final path
            when request.method == 'PATCH' &&
                path.startsWith('/api/v1/checkpoints/') =>
          jsonAnswer({
            'id': int.parse(request.url.pathSegments.last),
            'book_id': 7,
            'position': 0,
            'total': null,
            ...jsonDecode(request.body) as Map<String, Object?>,
          }),
        final path
            when request.method == 'DELETE' &&
                path.startsWith('/api/v1/checkpoints/') =>
          http.Response('', 204),
        '/api/v1/account' => jsonAnswer({
          'id': 1,
          'username': 'alice',
          'email': 'alice@example.com',
          'email_verified': true,
          'role': admin ? 'admin' : 'member',
          'created_at': 1700000000,
          'last_login': null,
        }),
        '/api/v1/libraries' => jsonAnswer([
          {'id': 3, 'name': 'Manga', 'series_count': 1},
        ]),
        '/api/v1/libraries/3/series' => jsonAnswer([
          {'id': 4, 'name': 'alpha', 'book_count': 2},
        ]),
        '/api/v1/series/4' => jsonAnswer({
          'id': 4,
          'name': 'alpha',
          'book_count': 2,
        }),
        '/api/v1/series/4/books' => jsonAnswer(
          request.url.queryParameters.containsKey('finished')
              ? filtered
              : books ?? volumes,
        ),
        '/api/v1/series/4/checkpoints' => jsonAnswer(checkpoints()),
        '/api/v1/books/7' => jsonAnswer({
          'id': 7,
          'title': 'Alpha',
          'format': 'cbz',
          'series': 4,
          'reading_mode': 'ltr',
          'progress': {'position': 0, 'total': 3, 'finished': false},
        }),
        '/api/v1/books/7/pages' => jsonAnswer([
          for (var number = 1; number <= 3; number++)
            {'number': number, 'width': 1200, 'height': 1800},
        ]),
        _ => notFound(),
      },
    );

    /// A window tall enough for the header and every checkpoint under it.
    void tallWindow(WidgetTester tester) {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Finder tab(String key) => find.widgetWithText(Tab, english.text(key));

    Future<void> showCheckpoints(WidgetTester tester) async {
      await tester.tap(tab('browse.checkpoints'));
      await tester.pumpAndSettle();
    }

    Future<void> reload(WidgetTester tester) async {
      await tester.tap(find.widgetWithIcon(IconButton, Icons.refresh));
      await tester.pumpAndSettle();
    }

    Finder onTile(String name, Finder finder) => find.descendant(
      of: find.widgetWithText(ListTile, name),
      matching: finder,
    );

    String place(int volumeNumber, int page) => english.text(
      'browse.checkpoint_place',
      {'volume': volume(volumeNumber), 'page': page},
    );

    testWidgets("a member gets the tabs once the series has a checkpoint, and loses them once it has none, "
        "back on the books", (tester) async {
      tallWindow(tester);
      var checkpoints = <Map<String, Object?>>[];
      await openAlpha(tester, timelineServer(() => checkpoints));
      await tester.pumpAndSettle();

      expect(find.byType(TabBar), findsNothing);
      expect(
        inHeader(find.text(english.text('browse.volumes'))),
        findsOneWidget,
      );
      expect(inHeader(find.byType(Divider)), findsOneWidget);

      checkpoints = [checkpointJson(1, book: 7, position: 0)];
      await reload(tester);
      expect(inHeader(find.byType(TabBar)), findsOneWidget);
      expect(tab('browse.volumes'), findsOneWidget);
      expect(inHeader(find.byType(Divider)), findsNothing);
      await showCheckpoints(tester);
      expect(find.text('Arc 1'), findsOneWidget);
      expect(cardNamed(volume(1)), findsNothing);

      checkpoints = [];
      await reload(tester);
      expect(find.byType(TabBar), findsNothing);
      expect(cardNamed(volume(1)), findsOneWidget);

      checkpoints = [checkpointJson(1, book: 7, position: 0)];
      await reload(tester);
      expect(
        cardNamed(volume(1)),
        findsOneWidget,
        reason: 'tabs shown again start on the books',
      );
    });

    testWidgets('the Checkpoints tab lists them in story order, each sub-arc indented beneath its arc, with '
        "its volume, page — none for a flowing EPUB's — and description; the books' tab shows them "
        'again', (tester) async {
      tallWindow(tester);
      // As the server lists them: by volume, then by place.
      final listed = [
        checkpointJson(1, book: 7, position: 1, description: 'It begins.'),
        checkpointJson(3, book: 7, position: 2, parent: 2),
        checkpointJson(2, book: 8, position: 40, total: 900),
        checkpointJson(4, book: 8, position: 600, total: 900, parent: 1),
      ];
      await openAlpha(tester, timelineServer(() => listed));
      await tester.pumpAndSettle();

      await showCheckpoints(tester);

      final tops = [
        for (final name in ['Arc 1', 'Arc 4', 'Arc 2', 'Arc 3'])
          tester.getTopLeft(find.text(name)).dy,
      ];
      expect(tops, [...tops]..sort(), reason: 'in story order');
      final arc = find.byIcon(Icons.flag_outlined);
      final sub = find.byIcon(Icons.subdirectory_arrow_right);
      expect(arc, findsNWidgets(2));
      expect(sub, findsNWidgets(2));
      double startOf(String name, Finder icon) =>
          tester.getTopLeft(onTile(name, icon)).dx;
      expect(startOf('Arc 4', sub), greaterThan(startOf('Arc 1', arc)));
      expect(startOf('Arc 3', sub), startOf('Arc 4', sub));
      expect(startOf('Arc 2', arc), startOf('Arc 1', arc));

      expect(onTile('Arc 1', find.text(place(1, 2))), findsOneWidget);
      expect(onTile('Arc 1', find.text('It begins.')), findsOneWidget);
      expect(onTile('Arc 3', find.text(place(1, 3))), findsOneWidget);
      expect(onTile('Arc 2', find.text(volume(2))), findsOneWidget);
      expect(onTile('Arc 4', find.text(volume(2))), findsOneWidget);
      expect(cardNamed(volume(1)), findsNothing);

      await tester.tap(tab('browse.volumes'));
      await tester.pumpAndSettle();
      expect(cardNamed(volume(1)), findsOneWidget);
      expect(cardNamed(volume(2)), findsOneWidget);
      expect(find.text('Arc 1'), findsNothing);
    });

    testWidgets(
      'an admin gets the tabs also without checkpoints, and the tab says there are none',
      (tester) async {
        await openAlpha(
          tester,
          timelineServer(() => [], admin: true),
          followAccount: true,
        );
        await tester.pumpAndSettle();

        expect(inHeader(find.byType(TabBar)), findsOneWidget);
        await showCheckpoints(tester);
        expect(
          find.text(english.text('browse.checkpoints_none')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "a tap on a checkpoint opens its volume at its page, and the books load again once it closes",
      (tester) async {
        tallWindow(tester);
        final server = timelineServer(
          () => [checkpointJson(1, book: 7, position: 2)],
        );
        await openAlpha(tester, server);
        await tester.pumpAndSettle();
        await showCheckpoints(tester);
        final loads = bookLoads(server);

        await tester.tap(find.text('Arc 1'));
        await tester.pumpAndSettle();

        expect(find.byType(PageReader), findsOneWidget);
        expect(
          tester.widget<PageTurner>(find.byType(PageTurner)).initialIndex,
          2,
        );

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(bookLoads(server), loads + 1);
        expect(find.text('Arc 1'), findsOneWidget, reason: 'still on the tab');
      },
    );

    testWidgets("a filter that leaves out a checkpoint's volume leaves it in the tab, every book asked for "
        'once more for it', (tester) async {
      tallWindow(tester);
      final server = timelineServer(
        () => [
          checkpointJson(1, book: 7, position: 0),
          checkpointJson(2, book: 8, position: 4, total: 90),
        ],
        filtered: [bookJson(8, volume: 2, format: 'epub')],
      );
      await openAlpha(tester, server);
      await tester.pumpAndSettle();
      expect(bookQueries(server), [isEmpty], reason: 'unfiltered: one list');

      await chooseInSheet(tester, english.text('browse.show_finished'));
      await tester.tapAt(const Offset(500, 20));
      await tester.pumpAndSettle();
      expect(bookQueries(server).skip(1), [
        {'finished': 'true'},
        isEmpty,
      ]);
      expect(cardNamed(volume(1)), findsNothing);

      await showCheckpoints(tester);
      expect(onTile('Arc 1', find.text(place(1, 1))), findsOneWidget);
      expect(onTile('Arc 2', find.text(volume(2))), findsOneWidget);
    });

    testWidgets("with a filter that leaves no books, the books' tab says so and the Checkpoints tab still "
        'lists them', (tester) async {
      tallWindow(tester);
      await openAlpha(
        tester,
        timelineServer(() => [checkpointJson(1, book: 7, position: 0)]),
      );
      await tester.pumpAndSettle();

      await chooseInSheet(tester, english.text('browse.show_finished'));
      await tester.tapAt(const Offset(500, 20));
      await tester.pumpAndSettle();
      final notice = find.text(english.text('browse.books_none_match'));
      expect(notice, findsOneWidget);
      expect(inHeader(find.byType(TabBar)), findsOneWidget);

      await showCheckpoints(tester);
      expect(notice, findsNothing);
      expect(find.text('Arc 1'), findsOneWidget);

      await tester.tap(tab('browse.volumes'));
      await tester.pumpAndSettle();
      expect(notice, findsOneWidget);
    });

    testWidgets(
      'a filter asks for no more books while the series has no checkpoints',
      (tester) async {
        final server = timelineServer(
          () => [],
          filtered: [bookJson(8, volume: 2)],
        );
        await openAlpha(tester, server);
        await tester.pumpAndSettle();

        await chooseInSheet(tester, english.text('browse.show_finished'));
        await tester.tapAt(const Offset(400, 20));
        await tester.pumpAndSettle();

        expect(bookQueries(server), [
          isEmpty,
          {'finished': 'true'},
        ]);
      },
    );

    /// The changes to checkpoints [server] got, in order: method, path, and the body if any.
    List<Object?> checkpointChanges(FakeServer server) => [
      for (final request in server.requests)
        if (request.method != 'GET' && request.url.path.contains('checkpoints'))
          [
            request.method,
            request.url.path,
            if (request.body.isNotEmpty) jsonDecode(request.body),
          ],
    ];

    int checkpointLoads(FakeServer server) => server.requests
        .where((request) => request.url.path == '/api/v1/series/4/checkpoints')
        .length;

    /// Opens alpha signed in as an admin, its [books] holding [checkpoints], on the Checkpoints
    /// tab; [refusal] answers changes first, as [timelineServer]'s does.
    Future<FakeServer> openAsAdmin(
      WidgetTester tester,
      List<Map<String, Object?>> checkpoints, {
      List<Map<String, Object?>>? books,
      http.Response? Function(http.Request request)? refusal,
    }) async {
      tallWindow(tester);
      final server = timelineServer(
        () => checkpoints,
        books: books,
        admin: true,
        refusal: refusal,
      );
      await openAlpha(tester, server, followAccount: true);
      await tester.pumpAndSettle();
      await showCheckpoints(tester);
      return server;
    }

    Finder field(String key) =>
        find.widgetWithText(TextField, english.text(key));

    Finder dialogText(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );

    Future<void> choose(WidgetTester tester, String key, String item) async {
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.ancestor(
            of: find.text(english.text(key)),
            matching: find.byWidgetPredicate(
              (widget) => widget is DropdownButtonFormField,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.save')),
      );
      await tester.pumpAndSettle();
    }

    /// Alpha's volume 1, three pages; volume 2, a flowing EPUB; and volume 3, a fixed-layout EPUB
    /// of 20 pages.
    final paged = [
      {...bookJson(7, volume: 1), 'page_count': 3},
      bookJson(8, volume: 2, format: 'epub'),
      {...bookJson(9, volume: 3, format: 'epub'), 'page_count': 20},
    ];

    testWidgets('an admin adds a checkpoint in the tab — in a volume with pages, at a page, under an arc — and '
        'the tab loads them again', (tester) async {
      final server = await openAsAdmin(tester, [
        checkpointJson(1, book: 7, position: 0),
      ], books: paged);
      final loads = checkpointLoads(server);

      await tester.tap(
        find.widgetWithText(TextButton, english.text('browse.checkpoint_add')),
      );
      await tester.pumpAndSettle();
      expect(dialogText(english.text('browse.checkpoint_add')), findsOneWidget);
      expect(dialogText(volume(1)), findsOneWidget, reason: 'the first');
      expect(field('browse.checkpoint_page'), findsOneWidget);
      await tester.tap(dialogText(volume(1)));
      await tester.pumpAndSettle();
      expect(find.text(volume(2)), findsNothing, reason: 'a flowing EPUB');
      await tester.tap(find.text(volume(3)).last);
      await tester.pumpAndSettle();
      await tester.enterText(field('browse.checkpoint_page'), '5');
      await tester.enterText(field('browse.checkpoint_name'), '  The Eclipse ');
      await tester.enterText(
        field('browse.checkpoint_description'),
        ' It ends. ',
      );
      await choose(tester, 'browse.checkpoint_arc', 'Arc 1');
      await save(tester);

      expect(checkpointChanges(server), [
        [
          'POST',
          '/api/v1/books/9/checkpoints',
          {
            'name': 'The Eclipse',
            'description': 'It ends.',
            'position': 4,
            'parent_id': 1,
          },
        ],
      ]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(checkpointLoads(server), loads + 1);
    });

    testWidgets(
      "the dialog says what it can't save under its field, and sends nothing",
      (tester) async {
        final server = await openAsAdmin(tester, [], books: paged);
        await tester.tap(
          find.widgetWithText(
            TextButton,
            english.text('browse.checkpoint_add'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(field('browse.checkpoint_page'), '0');
        await tester.enterText(field('browse.checkpoint_name'), '   ');
        await tester.enterText(
          field('browse.checkpoint_description'),
          'x' * 301,
        );
        await save(tester);
        expect(
          dialogText(english.text('errors.invalid_checkpoint_position')),
          findsOneWidget,
        );
        expect(dialogText(english.text('errors.invalid_name')), findsOneWidget);
        expect(
          dialogText(english.text('errors.invalid_checkpoint_description')),
          findsOneWidget,
        );

        await tester.enterText(field('browse.checkpoint_page'), '4');
        await tester.enterText(field('browse.checkpoint_name'), 'x' * 201);
        await tester.enterText(field('browse.checkpoint_description'), '');
        await save(tester);
        expect(
          dialogText(english.text('errors.invalid_checkpoint_position')),
          findsOneWidget,
          reason: 'volume 1 has three pages',
        );
        expect(dialogText(english.text('errors.invalid_name')), findsOneWidget);
        expect(checkpointChanges(server), isEmpty);
      },
    );

    testWidgets(
      'a refusal says why and keeps the dialog open with what was typed',
      (tester) async {
        await openAsAdmin(
          tester,
          [],
          books: paged,
          refusal: (_) =>
              jsonAnswer({'error': 'invalid_checkpoint_parent'}, 400),
        );
        await tester.tap(
          find.widgetWithText(
            TextButton,
            english.text('browse.checkpoint_add'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(field('browse.checkpoint_name'), 'The Eclipse');
        await save(tester);

        expect(
          dialogText(english.text('errors.invalid_checkpoint_parent')),
          findsOneWidget,
        );
        expect(dialogText('The Eclipse'), findsOneWidget);
      },
    );

    testWidgets(
      'without a volume with pages, Add says to add one while reading a flowing EPUB',
      (tester) async {
        await openAsAdmin(
          tester,
          [],
          books: [bookJson(8, volume: 2, format: 'epub')],
        );

        await tester.tap(
          find.widgetWithText(
            TextButton,
            english.text('browse.checkpoint_add'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.text(english.text('browse.checkpoint_add_in_reader')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Edit changes a checkpoint's name, description, arc and — in a volume with pages — page; an "
      'arc with sub-arcs stays one, and one in a flowing EPUB keeps its place',
      (tester) async {
        final server = await openAsAdmin(tester, [
          checkpointJson(1, book: 7, position: 0),
          checkpointJson(2, book: 7, position: 2, description: 'It begins.'),
          checkpointJson(3, book: 8, position: 40, total: 900, parent: 1),
        ], books: paged);
        Future<void> edit(String name) async {
          await tester.tap(
            onTile(
              name,
              find.byTooltip(english.text('browse.checkpoint_edit')),
            ),
          );
          await tester.pumpAndSettle();
        }

        DropdownButtonFormField<int?> arcChoice() =>
            tester.widget<DropdownButtonFormField<int?>>(
              find.byType(DropdownButtonFormField<int?>),
            );

        /// The arcs the open arc choice offers, each once.
        Set<int?> arcsOffered() => {
          for (final item in tester.widgetList<DropdownMenuItem<int?>>(
            find.byType(DropdownMenuItem<int?>),
          ))
            item.value,
        };

        await edit('Arc 1');
        expect(arcChoice().onChanged, isNull);
        expect(
          dialogText(english.text('browse.checkpoint_arc_kept')),
          findsOneWidget,
        );
        await tester.tap(
          find.widgetWithText(TextButton, english.text('manage.cancel')),
        );
        await tester.pumpAndSettle();

        await edit('Arc 2');
        expect(
          tester
              .widget<TextField>(field('browse.checkpoint_page'))
              .controller!
              .text,
          '3',
        );
        expect(dialogText('It begins.'), findsOneWidget);
        expect(arcChoice().onChanged, isNotNull);
        await tester.enterText(field('browse.checkpoint_page'), '2');
        await tester.enterText(field('browse.checkpoint_name'), 'Golden Age');
        await tester.enterText(field('browse.checkpoint_description'), '');
        await tester.tap(find.byType(DropdownButtonFormField<int?>));
        await tester.pumpAndSettle();
        expect(arcsOffered(), {null, 1}, reason: 'no sub-arc, and not itself');
        await tester.tap(find.text('Arc 1').last);
        await tester.pumpAndSettle();
        await save(tester);

        await edit('Arc 3');
        expect(field('browse.checkpoint_page'), findsNothing);
        await tester.enterText(
          field('browse.checkpoint_description'),
          'It ends.',
        );
        await choose(
          tester,
          'browse.checkpoint_arc',
          english.text('browse.checkpoint_arc_none'),
        );
        await save(tester);

        expect(checkpointChanges(server), [
          [
            'PATCH',
            '/api/v1/checkpoints/2',
            {
              'name': 'Golden Age',
              'description': null,
              'parent_id': 1,
              'position': 1,
            },
          ],
          [
            'PATCH',
            '/api/v1/checkpoints/3',
            {'name': 'Arc 3', 'description': 'It ends.', 'parent_id': null},
          ],
        ]);
      },
    );

    testWidgets('removing an arc asks first, naming the sub-arcs that go with it; a sub-arc goes at once, and '
        'the tab loads them again', (tester) async {
      final server = await openAsAdmin(tester, [
        checkpointJson(1, book: 7, position: 0),
        checkpointJson(2, book: 7, position: 1),
        checkpointJson(3, book: 7, position: 2, parent: 1),
        checkpointJson(4, book: 8, position: 4, total: 90, parent: 1),
      ]);
      Future<void> remove(String name) async {
        await tester.tap(
          onTile(name, find.byTooltip(english.text('manage.remove'))),
        );
        await tester.pumpAndSettle();
      }

      final question = english.text('browse.checkpoint_remove_question', {
        'name': 'Arc 1',
      });
      final subArcs = english.text('browse.checkpoint_remove_sub_arcs', {
        'names': 'Arc 3, Arc 4',
      });
      await remove('Arc 1');
      expect(dialogText(question), findsOneWidget);
      expect(dialogText(subArcs), findsOneWidget);
      await tester.tap(
        find.widgetWithText(TextButton, english.text('manage.cancel')),
      );
      await tester.pumpAndSettle();
      expect(checkpointChanges(server), isEmpty);

      final loads = checkpointLoads(server);
      await remove('Arc 1');
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('manage.remove')),
      );
      await tester.pumpAndSettle();
      expect(checkpointChanges(server), [
        ['DELETE', '/api/v1/checkpoints/1'],
      ]);
      expect(checkpointLoads(server), loads + 1);

      await remove('Arc 3');
      expect(find.byType(AlertDialog), findsNothing);
      expect(checkpointChanges(server).last, [
        'DELETE',
        '/api/v1/checkpoints/3',
      ]);

      await remove('Arc 2');
      expect(
        dialogText(
          english.text('browse.checkpoint_remove_question', {'name': 'Arc 2'}),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Arc 3, Arc 4'), findsNothing);
    });

    testWidgets('a removal the server refuses says why', (tester) async {
      await openAsAdmin(tester, [
        checkpointJson(1, book: 7, position: 0),
        checkpointJson(2, book: 7, position: 1, parent: 1),
      ], refusal: (_) => jsonAnswer({'error': 'internal_error'}, 500));

      await tester.tap(
        onTile('Arc 2', find.byTooltip(english.text('manage.remove'))),
      );
      await tester.pumpAndSettle();

      expect(find.text(english.text('errors.internal_error')), findsOneWidget);
      expect(find.text('Arc 2'), findsOneWidget);
    });

    testWidgets('a member gets no Add, Edit or Remove', (tester) async {
      tallWindow(tester);
      await openAlpha(
        tester,
        timelineServer(() => [checkpointJson(1, book: 7, position: 0)]),
        followAccount: true,
      );
      await tester.pumpAndSettle();
      await showCheckpoints(tester);

      expect(find.text('Arc 1'), findsOneWidget);
      expect(find.text(english.text('browse.checkpoint_add')), findsNothing);
      expect(
        find.byTooltip(english.text('browse.checkpoint_edit')),
        findsNothing,
      );
      expect(find.byTooltip(english.text('manage.remove')), findsNothing);
    });

    testWidgets(
      "an admin's filter asks for every book once more, to add a checkpoint to any of them",
      (tester) async {
        final server = timelineServer(
          () => [],
          admin: true,
          filtered: [bookJson(8, volume: 2)],
        );
        await openAlpha(tester, server, followAccount: true);
        await tester.pumpAndSettle();

        await chooseInSheet(tester, english.text('browse.show_finished'));
        await tester.tapAt(const Offset(400, 20));
        await tester.pumpAndSettle();

        expect(bookQueries(server), [
          isEmpty,
          {'finished': 'true'},
          isEmpty,
        ]);
      },
    );
  });
}

/// The users' scores for a series, as the fake server holds them: the signed-in user's, and the
/// other users'.
class _Scores {
  _Scores({this.mine, this.others = const []});

  int? mine;
  final List<int> others;

  /// The scores as the server answers them, the average to one decimal.
  Map<String, Object?> get json {
    final all = [?mine, ...others];
    return {
      'my_score': mine,
      'average_score': all.isEmpty
          ? null
          : (all.reduce((a, b) => a + b) * 10 / all.length).round() / 10,
      'score_count': all.length,
    };
  }
}

/// Whether the series is on the plan, as the fake server holds it; null for a server without plans.
class _Plan {
  _Plan(this.planned);

  bool? planned;
}
