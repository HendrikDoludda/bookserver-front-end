import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/audiobook/audiobook_screen.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_audio_engine.dart';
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
  /// answers.
  FakeServer audioServer({http.Response Function()? tracks}) => bookServer(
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
      _ => notFound(),
    },
  );

  /// Opens the book's card from the library, on [engine], with [preferences] as the device's.
  Future<FakeServer> openDune(
    WidgetTester tester,
    FakeAudioEngine engine, {
    FakeServer? server,
    PreferencesController? preferences,
  }) async {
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

      await tester.tap(cardNamed(english.text('browse.volume', {'number': 1})));
      await tester.pumpAndSettle();

      expect(button('player.pause'), findsOneWidget);
      expect(
        engine.calls.where((call) => call.startsWith('open ')),
        hasLength(1),
      );
    },
  );
}
