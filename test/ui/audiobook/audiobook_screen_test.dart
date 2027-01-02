import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/audiobook/audiobook_screen.dart';
import 'package:bookserver/ui/audiobook/mini_player.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/home_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_audio_engine.dart';
import '../../support/fake_audiobook.dart';
import '../../support/fake_server.dart';
import '../../support/memory_preferences_store.dart';
import '../../support/screens.dart';

void main() {
  late Catalog english;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    english = await Catalog.loadBuiltInEnglish();
  });

  /// Book 7, "Dune", in three tracks of 1, 2 and 60 s and four chapters, the third unnamed.
  final duneTracks = {
    'tracks': [
      for (final (number, ms) in [(1, 1000), (2, 2000), (3, 60000)])
        {'number': number, 'file_name': '0$number.flac', 'duration_ms': ms},
    ],
    'chapters': [
      {'track': 1, 'start_ms': 0, 'name': 'Opening'},
      {'track': 2, 'start_ms': 0, 'name': 'Arrakis'},
      {'track': 3, 'start_ms': 0, 'name': null},
      {'track': 3, 'start_ms': 1500, 'name': 'Dune'},
    ],
  };

  /// An Audiobooks library holding the series "Dune" with its one book, whose tracks [tracks]
  /// answers; [more] answers the paths it names besides.
  FakeServer audioServer({
    http.Response Function()? tracks,
    Map<String, http.Response Function()> more = const {},
  }) => bookServer(
    (request) async => switch (request.url.path) {
      '/api/v1/libraries' => jsonAnswer([
        {
          'id': 3,
          'name': 'Audio',
          'series_count': 1,
          'library_type': 'audiobooks',
        },
      ]),
      '/api/v1/libraries/3/series' => jsonAnswer([
        {'id': 4, 'name': 'Dune', 'book_count': 1},
      ]),
      '/api/v1/series/4' => jsonAnswer({
        'id': 4,
        'name': 'Dune',
        'book_count': 1,
      }),
      '/api/v1/series/4/books' => jsonAnswer([
        {
          'id': 7,
          'title': 'Dune',
          'format': 'audio_folder',
          'volume_number': 1,
          'chapter_number': null,
          'duration_ms': 63000,
          'narrator': 'Scott Brick',
        },
      ]),
      '/api/v1/series/4/checkpoints' => jsonAnswer([]),
      '/api/v1/books/7/tracks' => tracks?.call() ?? jsonAnswer(duneTracks),
      final path => more[path]?.call() ?? notFound(),
    },
  );

  /// Opens the book's card from the library, on [engine], with [preferences] as the device's.
  Future<FakeServer> openDune(
    WidgetTester tester,
    FakeAudioEngine engine, {
    FakeServer? server,
    PreferencesController? preferences,
  }) async {
    if (tester.view.physicalSize == const Size(2400, 1800)) {
      // In the default window the book's card lies under the lower edge.
      tester.view.physicalSize = const Size(2400, 2250);
      addTearDown(tester.view.reset);
    }
    final served = server ?? audioServer();
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: served,
      audioEngine: engine,
      preferences: preferences,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Audio'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Dune'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed(english.text('browse.volume', {'number': 1})));
    await tester.pumpAndSettle();
    return served;
  }

  Finder button(String key) => find.byTooltip(english.text(key));

  testWidgets("an audio book's card opens it on the player screen: its title, the chapter it is in, one bar "
      'over the whole book, paused at its start', (tester) async {
    final engine = FakeAudioEngine();
    await openDune(tester, engine);

    expect(find.byType(AudiobookScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Dune'), findsOneWidget);
    expect(find.text('Opening'), findsOneWidget);
    expect(find.text('0:00'), findsOneWidget);
    expect(find.text('1:03'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 63000);
    expect(engine.calls, [
      'open /api/v1/books/7/tracks/1,/api/v1/books/7/tracks/2,/api/v1/books/7/tracks/3 '
          'at 0/0',
    ]);
    expect(button('player.play'), findsOneWidget);
  });

  testWidgets(
    'Play plays and becomes Pause; back and forward skip within the book',
    (tester) async {
      final engine = FakeAudioEngine();
      await openDune(tester, engine);
      engine.calls.clear();

      await tester.tap(button('player.play'));
      await tester.pump();
      expect(button('player.pause'), findsOneWidget);

      engine.report(track: 1, position: const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('Arrakis'), findsOneWidget);
      expect(find.text('0:01'), findsOneWidget);

      await tester.tap(button('player.forward_30'));
      await tester.tap(button('player.back_15'));
      await tester.tap(button('player.pause'));
      await tester.pump();

      expect(engine.calls, ['play', 'seek 2/28500', 'seek 2/13500', 'pause']);
      expect(button('player.play'), findsOneWidget);
    },
  );

  testWidgets('the chapter list names each chapter — an unnamed one by its number — with its start, marks '
      'the one playing, and goes to the one chosen', (tester) async {
    final engine = FakeAudioEngine();
    await openDune(tester, engine);
    engine
      ..report(track: 2, position: const Duration(milliseconds: 100))
      ..calls.clear();
    await tester.pump();
    expect(
      find.text(english.text('player.chapter_number', {'number': 3})),
      findsOneWidget,
    );

    await tester.tap(button('player.chapters'));
    await tester.pumpAndSettle();

    final panel = find.byType(AudiobookChapters);
    Finder tile(String name) => find.descendant(
      of: panel,
      matching: find.widgetWithText(ListTile, name),
    );
    for (final (name, start) in [
      ('Opening', '0:00'),
      ('Arrakis', '0:01'),
      (english.text('player.chapter_number', {'number': 3}), '0:03'),
      ('Dune', '0:04'),
    ]) {
      expect(
        find.descendant(of: tile(name), matching: find.text(start)),
        findsOneWidget,
        reason: name,
      );
    }
    expect(
      tester
          .widget<ListTile>(
            tile(english.text('player.chapter_number', {'number': 3})),
          )
          .selected,
      isTrue,
    );
    expect(tester.widget<ListTile>(tile('Arrakis')).selected, isFalse);

    await tester.tap(tile('Arrakis'));
    await tester.pumpAndSettle();

    expect(panel, findsNothing);
    expect(engine.calls, ['seek 1/0']);
  });

  testWidgets(
    'dragging the bar moves the place shown, and letting go goes there',
    (tester) async {
      final engine = FakeAudioEngine();
      await openDune(tester, engine);
      engine.calls.clear();

      final bar = find.byType(Slider);
      final gesture = await tester.startGesture(tester.getCenter(bar));
      await tester.pump();
      expect(engine.calls, isEmpty, reason: 'not while dragging');
      expect(find.text('0:31'), findsOneWidget);
      await gesture.up();
      await tester.pump();

      expect(engine.calls.single, matches(RegExp(r'^seek 2/28\d{3}$')));
    },
  );

  testWidgets('a book without chapters offers no chapter list', (tester) async {
    final engine = FakeAudioEngine();
    await openDune(
      tester,
      engine,
      server: audioServer(
        tracks: () => jsonAnswer({
          'tracks': [
            {'number': 1, 'file_name': '01.flac', 'duration_ms': 1000},
          ],
          'chapters': [],
        }),
      ),
    );

    expect(button('player.chapters'), findsNothing);
  });

  testWidgets(
    'Speed shows the speed kept, which the book plays at; its panel sets the speed of '
    'every audio book, kept on the device, and Normal sets it back',
    (tester) async {
      final engine = FakeAudioEngine();
      final store = MemoryPreferencesStore()
        ..preferences = const Preferences(audiobookSpeed: 130);
      final preferences = PreferencesController(store: store);
      await preferences.load();
      await openDune(tester, engine, preferences: preferences);
      expect(engine.calls.first, 'rate 1.3');
      expect(find.text('1.3×'), findsOneWidget);

      await tester.tap(button('player.speed'));
      await tester.pumpAndSettle();
      final panel = find.byType(AudiobookSpeed);
      final speed = find.descendant(of: panel, matching: find.byType(Slider));
      final slider = tester.widget<Slider>(speed);
      expect(
        (slider.value, slider.min, slider.max, slider.divisions),
        (130, 50, 300, 25),
      );

      slider.onChanged!(150);
      await tester.pump();
      expect(engine.calls.last, 'rate 1.5');
      expect(store.preferences?.audiobookSpeed, 150);
      expect(
        find.descendant(of: panel, matching: find.text('1.5×')),
        findsOneWidget,
      );

      final normal = find.descendant(of: panel, matching: find.text('Normal'));
      await tester.tap(normal);
      await tester.pump();
      expect(engine.calls.last, 'rate 1.0');
      expect(store.preferences?.audiobookSpeed, 100);
      expect(
        tester
            .widget<TextButton>(
              find.ancestor(of: normal, matching: find.byType(TextButton)),
            )
            .onPressed,
        isNull,
        reason: 'nothing to set back at the normal speed',
      );
    },
  );

  testWidgets(
    'the sleep timer offers off, 5 to 120 minutes and the chapter\'s end; a time chosen '
    'shows on its button and counts down while the book plays',
    (tester) async {
      final engine = FakeAudioEngine();
      await openDune(tester, engine);
      expect(find.text('Sleep timer'), findsOneWidget);

      await tester.tap(button('player.sleep_timer'));
      await tester.pumpAndSettle();
      final offered = [
        for (final tile in tester.widgetList<ListTile>(
          find.descendant(
            of: find.byType(AudiobookSleep),
            matching: find.byType(ListTile),
          ),
        ))
          ((tile.title! as Text).data, tile.selected),
      ];
      expect(offered, [
        ('Off', true),
        for (final minutes in [5, 10, 15, 30, 45, 60, 90, 120])
          ('$minutes min', false),
        ('End of chapter', false),
      ]);

      await tester.tap(find.text('30 min'));
      await tester.pumpAndSettle();
      expect(find.byType(AudiobookSleep), findsNothing);
      expect(find.text('30:00'), findsOneWidget);

      await tester.tap(button('player.play'));
      await tester.pump(const Duration(minutes: 1));
      await tester.tap(button('player.pause'));
      await tester.pump();
      expect(find.text('29:00'), findsOneWidget);

      await tester.tap(button('player.sleep_timer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End of chapter'));
      await tester.pumpAndSettle();
      expect(find.text('End of chapter'), findsOneWidget);
      expect(find.byIcon(Icons.bedtime), findsOneWidget);

      await tester.tap(button('player.sleep_timer'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'End of chapter'))
            .selected,
        isTrue,
      );
      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();
      expect(find.text('Sleep timer'), findsOneWidget);
      expect(find.byIcon(Icons.bedtime_outlined), findsOneWidget);
      expect(audiobooksOf(tester).sleepsAtChapterEnd, isFalse);
    },
  );

  testWidgets("a book without chapters offers no chapter's end to sleep at", (
    tester,
  ) async {
    final engine = FakeAudioEngine();
    await openDune(
      tester,
      engine,
      server: audioServer(
        tracks: () =>
            jsonAnswer({'tracks': duneTracks['tracks'], 'chapters': []}),
      ),
    );

    await tester.tap(button('player.sleep_timer'));
    await tester.pumpAndSettle();

    expect(find.text('5 min'), findsOneWidget);
    expect(find.text('End of chapter'), findsNothing);
  });

  testWidgets("a book whose tracks don't load says it didn't play", (
    tester,
  ) async {
    final engine = FakeAudioEngine();
    await openDune(tester, engine, server: audioServer(tracks: notFound));

    expect(find.text(english.text('player.audio_failed')), findsOneWidget);
    expect(button('player.play'), findsNothing);
    expect(engine.calls, isEmpty);
  });

  testWidgets(
    'Back leaves the book playing and loads the books again; the card opens it again as it was',
    (tester) async {
      final engine = FakeAudioEngine();
      final server = await openDune(tester, engine);
      await tester.tap(button('player.play'));
      await tester.pump();
      final booksAsked = server.requests
          .where((request) => request.url.path == '/api/v1/series/4/books')
          .length;

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(BooksScreen), findsOneWidget);
      expect(
        server.requests
            .where((request) => request.url.path == '/api/v1/series/4/books')
            .length,
        booksAsked + 1,
      );
      expect(engine.calls.last, 'play');

      final card = cardNamed(english.text('browse.volume', {'number': 1}));
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();

      expect(button('player.pause'), findsOneWidget);
      expect(
        engine.calls.where((call) => call.startsWith('open ')),
        hasLength(1),
      );
    },
  );

  group('mini player', () {
    Finder inBar(Finder finder) =>
        find.descendant(of: find.byType(MiniPlayer), matching: finder);

    testWidgets('shows nowhere before a book is loaded', (tester) async {
      await pumpApp(
        tester,
        catalog: english,
        store: signedInStore(),
        server: audioServer(),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(MiniPlayer), findsNothing);
    });

    testWidgets("shows under the other screens while a book is loaded — not on the player's own, "
        'which fills the window — with its title and chapter; Play plays, and a tap opens the '
        'player', (tester) async {
      final engine = FakeAudioEngine();
      await openDune(tester, engine);
      expect(
        ModalRoute.of(tester.element(find.byType(AudiobookScreen))),
        isA<FullScreenRoute<void>>(),
      );
      expect(find.byType(MiniPlayer), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inBar(find.text('Dune')), findsOneWidget);
      expect(inBar(find.text('Opening')), findsOneWidget);

      await tester.tap(inBar(button('player.play')));
      await tester.pump();
      expect(engine.calls.last, 'play');
      await tester.tap(inBar(button('player.pause')));
      await tester.pump();
      expect(engine.calls.last, 'pause');
      await tester.tap(inBar(button('player.play')));
      await tester.pump();
      expect(inBar(button('player.pause')), findsOneWidget);

      await tester.tap(inBar(find.text('Dune')));
      await tester.pumpAndSettle();
      expect(find.byType(AudiobookScreen), findsOneWidget);
      expect(find.byType(MiniPlayer), findsNothing);
      expect(button('player.pause'), findsOneWidget);
    });

    testWidgets(
      'Close stops and unloads the book: the bar goes, and its card opens it anew',
      (tester) async {
        final engine = FakeAudioEngine();
        await openDune(tester, engine);
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.tap(inBar(find.byType(CloseButton)));
        await tester.pump();

        expect(engine.calls.last, 'stop');
        expect(audiobooksOf(tester).book, isNull);
        expect(find.byType(MiniPlayer), findsNothing);

        await tester.tap(
          cardNamed(english.text('browse.volume', {'number': 1})),
        );
        await tester.pumpAndSettle();
        expect(
          engine.calls.where((call) => call.startsWith('open ')),
          hasLength(2),
        );
      },
    );

    testWidgets('keeps out of the way of a keyboard, and the screens above it lose the bottom '
        'inset it takes', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.padding = const FakeViewPadding(bottom: 90);
      final inset = 90 / tester.view.devicePixelRatio;
      await openDune(tester, FakeAudioEngine());
      await tester.pageBack();
      await tester.pumpAndSettle();
      final books = find.byType(BooksScreen);

      expect(MediaQuery.paddingOf(tester.element(books)).bottom, 0);
      final window =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
        tester.getBottomLeft(inBar(find.byType(InkWell)).first).dy,
        window - inset,
        reason: 'the bar keeps its own content above the inset',
      );

      tester.view.viewInsets = const FakeViewPadding(bottom: 600);
      await tester.pump();
      expect(find.byType(MiniPlayer), findsNothing);
      expect(MediaQuery.paddingOf(tester.element(books)).bottom, inset);

      tester.view.resetViewInsets();
      await tester.pump();
      expect(find.byType(MiniPlayer), findsOneWidget);
    });

    testWidgets('signing out closes the book', (tester) async {
      final engine = FakeAudioEngine();
      await openDune(tester, engine);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await sessionOf(tester).logOut();
      await tester.pumpAndSettle();

      expect(engine.calls.last, 'stop');
      expect(audiobooksOf(tester).book, isNull);
      expect(find.byType(MiniPlayer), findsNothing);
    });
  });

  group('next book', () {
    /// The server, with Dune Messiah after Dune — the series' last book, of one track.
    FakeServer withMessiah() => audioServer(
      more: {
        '/api/v1/books/7/next': () => jsonAnswer({
          'id': 8,
          'title': 'Dune Messiah',
          'format': 'audio_folder',
          'volume_number': 2,
          'chapter_number': null,
          'duration_ms': 5000,
        }),
        '/api/v1/books/8/next': () => jsonAnswer(null),
        '/api/v1/books/8/tracks': () => jsonAnswer({
          'tracks': [
            {'number': 1, 'file_name': '01.flac', 'duration_ms': 5000},
          ],
          'chapters': [],
        }),
      },
    );

    /// The next-book button's label for volume 2.
    String volumeTwo() => english.text('reader.next_book', {
      'name': english.text('browse.volume', {'number': 2}),
    });

    testWidgets(
      'at the end the next volume is offered; it opens on the same screen and plays',
      (tester) async {
        final engine = FakeAudioEngine();
        final server = await openDune(tester, engine, server: withMessiah());
        expect(
          find.text(volumeTwo()),
          findsNothing,
          reason: 'not before the end',
        );

        engine.report(track: 2, position: const Duration(seconds: 60));
        engine.report(completed: true);
        await tester.pumpAndSettle();
        engine.calls.clear();
        await tester.tap(find.text(volumeTwo()));
        await tester.pumpAndSettle();

        expect(engine.calls, ['open /api/v1/books/8/tracks/1 at 0/0', 'play']);
        expect(find.byType(AudiobookScreen), findsOneWidget);
        expect(find.widgetWithText(AppBar, 'Dune Messiah'), findsOneWidget);
        expect(find.text(volumeTwo()), findsNothing);
        expect(button('player.pause'), findsOneWidget);
        expect(
          requestedPaths(server),
          contains('/api/v1/books/8/next'),
          reason: "the next volume's button asks for the one after it",
        );
      },
    );

    testWidgets(
      "a next book to read says the app can't show it, and the ended one stays",
      (tester) async {
        final engine = FakeAudioEngine();
        await openDune(
          tester,
          engine,
          server: audioServer(
            more: {
              '/api/v1/books/7/next': () => jsonAnswer({
                'id': 8,
                'title': 'Dune Messiah',
                'format': 'epub',
                'volume_number': 2,
                'chapter_number': null,
              }),
            },
          ),
        );
        engine.report(track: 2, position: const Duration(seconds: 60));
        engine.report(completed: true);
        await tester.pumpAndSettle();
        engine.calls.clear();

        await tester.tap(find.text(volumeTwo()));
        await tester.pump();

        expect(find.text(english.text('reader.unsupported')), findsOneWidget);
        expect(engine.calls, isEmpty);
        expect(find.widgetWithText(AppBar, 'Dune Messiah'), findsNothing);
      },
    );

    testWidgets("the series' last book offers none at its end", (tester) async {
      final engine = FakeAudioEngine();
      await openDune(tester, engine, server: withMessiah());
      engine.report(track: 2, position: const Duration(seconds: 60));
      engine.report(completed: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text(volumeTwo()));
      await tester.pumpAndSettle();

      engine.report(position: const Duration(seconds: 5), completed: true);
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsNothing);
    });
  });

  testWidgets("another server's book shows its title and chapter, and at its end its next book, which "
      'plays in its place', (tester) async {
    final engine = FakeAudioEngine();
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: audioServer(),
      audioEngine: engine,
    );
    await tester.pumpAndSettle();
    final player = audiobooksOf(tester);
    final persuasion = FakeAudiobook('jellyfin', 'p1', title: 'Persuasion');
    final emma = FakeAudiobook('jellyfin', 'e1', following: persuasion);
    await player.open(emma);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(MiniPlayer), matching: find.text('Emma')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AudiobookScreen), findsOneWidget);
    expect(find.text('One'), findsOneWidget);
    // What its server sends is no picture here: the placeholder stands in.
    expect(emma.asked, containsAll(['cover', 'next']));
    expect(find.byType(CoverPlaceholder), findsOneWidget);
    expect(tester.takeException(), isNull);

    final next = find.text(
      english.text('reader.next_book', {'name': 'Persuasion'}),
    );
    expect(next, findsNothing);
    engine.report(completed: true);
    await tester.pumpAndSettle();
    await tester.tap(next);
    await tester.pumpAndSettle();

    expect(player.book, persuasion);
    expect(engine.calls.last, 'play');
    // The screen left without a book waits with a bar that never settles.
    await player.close();
    await tester.pump();
  });
}
