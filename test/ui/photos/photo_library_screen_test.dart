import 'dart:async';

import 'package:bookserver/data/heic_support.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/filter_bar.dart';
import 'package:bookserver/ui/photos/month_scroll_thumb.dart';
import 'package:bookserver/ui/photos/photo_library_screen.dart';
import 'package:bookserver/ui/photos/photo_tile.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/filters.dart';
import '../../support/memory_preferences_store.dart';
import '../../support/photo_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    HeicSupport.forTests = true;
  });
  tearDown(() => HeicSupport.forTests = null);

  Future<void> start(
    WidgetTester tester,
    PhotoServer photos, {
    Size size = const Size(390, 800),
    Catalog? catalog,
    PreferencesController? preferences,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      catalog: catalog ?? english,
      store: signedInStore(),
      server: photos.server,
      preferences: preferences,
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(cardNamed('Trips'), 200);
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Trips'));
    await tester.pumpAndSettle();
  }

  /// Ten years of 100 photos a month, the newest December 2026.
  Map<String, int> tenYears() => {
    for (var month = 0; month < 120; month++)
      '${2026 - month ~/ 12}-${'${12 - month % 12}'.padLeft(2, '0')}': 100,
  };

  Finder handle() => find.descendant(
    of: find.byType(MonthScrollThumb),
    matching: find.byType(GestureDetector),
  );

  ScrollPosition position(WidgetTester tester) => tester
      .widget<CustomScrollView>(
        find.descendant(
          of: find.byType(PhotoLibraryScreen),
          matching: find.byType(CustomScrollView),
        ),
      )
      .controller!
      .position;

  testWidgets(
    'opens from its card on Home: photos under their months, counted',
    (tester) async {
      final photos = PhotoServer({'2026-07': 4, '2024-12': 1});
      await start(tester, photos);

      expect(find.byType(PhotoLibraryScreen), findsOneWidget);
      expect(find.text('5 photos'), findsOneWidget);
      expect(find.byType(PhotoTile), findsNWidgets(5));
      expect(photos.thumbnails, {1, 2, 3, 4, 5});
      final july = tester.getRect(find.text('July 2026'));
      final december = tester.getRect(find.text('December 2024'));
      final tiles = [
        for (var tile = 0; tile < 5; tile++)
          tester.getRect(find.byType(PhotoTile).at(tile)),
      ];
      expect(tiles.first.width, closeTo((390 - 2 * Photos.gap) / 3, 0.01));
      expect(tiles.first.width, closeTo(tiles.first.height, 0.01));
      expect(july.bottom, lessThan(tiles.first.top));
      expect(tiles[2].top, tiles.first.top, reason: 'three to a row');
      expect(tiles[3].top, greaterThan(tiles.first.top));
      expect(december.top, greaterThan(tiles[3].bottom));
      expect(tiles[4].top, greaterThan(december.bottom));
      expect(handle(), findsNothing, reason: 'everything fits');
    },
  );

  testWidgets('its card on Home has an icon and asks for no cover', (
    tester,
  ) async {
    final photos = PhotoServer({'2026-07': 1});
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: photos.server,
    );
    await tester.pumpAndSettle();
    final card = cardNamed('Trips');
    expect(
      find.descendant(of: card, matching: find.byIcon(Icons.photo_library)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.byType(Cover)),
      findsNothing,
    );
    expect(tester.widget<CoverCard>(card).detail, isNull);
    expect(requestedCovers(photos.server), ['/api/v1/covers/library/1']);
  });

  testWidgets('opens from the sidebar in place', (tester) async {
    final photos = PhotoServer({'2026-07': 1});
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: photos.server,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Manga'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Trips'));
    await tester.pumpAndSettle();

    expect(find.byType(PhotoLibraryScreen), findsOneWidget);
    expect(find.text('1 photo'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(cardNamed('Trips'), findsOneWidget);
  });

  testWidgets('names the months in German', (tester) async {
    final german = Catalog.fromJson(
      {
        'photos': {
          'photo_count.one': '{count} Foto',
          'photo_count.other': '{count} Fotos',
        },
      },
      language: 'de',
      fallback: english,
    );
    await start(tester, PhotoServer({'2026-12': 2}), catalog: german);
    expect(find.text('Dezember 2026'), findsOneWidget);
    expect(find.text('2 Fotos'), findsOneWidget);
  });

  testWidgets(
    'without HEIC on the device, asks without them and says how many are '
    'shown',
    (tester) async {
      HeicSupport.forTests = false;
      final photos = PhotoServer({'2026-07': 2}, heicCount: 11);
      await start(tester, photos);

      expect(
        find.text(english.plural('photos.shown_of', 13, {'listed': 2})),
        findsOneWidget,
      );
      expect(find.textContaining('2 of 13 photos shown'), findsOneWidget);
      final lists = photos.server.requests.where(
        (one) =>
            one.url.path.endsWith('/months') || one.url.path.endsWith('/items'),
      );
      expect(lists, hasLength(2));
      for (final request in lists) {
        expect(request.url.queryParameters['heic'], 'false');
      }
    },
  );

  testWidgets('with HEIC, asks for every photo', (tester) async {
    final photos = PhotoServer({'2026-07': 2});
    await start(tester, photos);
    expect(
      photos.server.requests.any(
        (one) => one.url.queryParameters.containsKey('heic'),
      ),
      isFalse,
    );
  });

  testWidgets('says so when none of its photos can be shown', (tester) async {
    HeicSupport.forTests = false;
    await start(tester, PhotoServer({}, heicCount: 13));
    expect(find.textContaining('0 of 13 photos shown'), findsOneWidget);
    expect(find.byType(PhotoTile), findsNothing);
  });

  testWidgets('says when it is empty', (tester) async {
    await start(tester, PhotoServer({}));
    expect(find.text(english.text('photos.empty')), findsOneWidget);
  });

  testWidgets('shows why it did not load, and loads on Reload', (tester) async {
    final photos = PhotoServer({'2026-07': 2});
    photos.answer = (request) async => request.url.path.endsWith('/months')
        ? jsonAnswer({'error': 'internal_error'}, 500)
        : null;
    await start(tester, photos);
    expect(find.byType(PhotoTile), findsNothing);
    final reload = find.widgetWithText(
      FilledButton,
      english.text('browse.reload'),
    );
    expect(reload, findsOneWidget);

    photos.answer = null;
    await tester.tap(reload);
    await tester.pumpAndSettle();
    expect(find.byType(PhotoTile), findsNWidgets(2));
  });

  testWidgets(
    'its timeline filters by year and camera; the months and the photos ask for the same',
    (tester) async {
      final photos = PhotoServer(
        {'2026-07': 2, '2026-06': 3, '2025-12': 4},
        cameras: {
          '2026-07': 'Apple iPhone 15',
          '2026-06': 'Sony A7',
          '2025-12': 'Sony A7',
        },
      );
      await start(tester, photos);
      final (year, camera) = (
        english.text('browse.sort_year'),
        english.text('photos.camera'),
      );
      Map<String, String> asked(String list) => {
        ...photos.server.requests
            .lastWhere((request) => request.url.path.endsWith('/4/$list'))
            .url
            .queryParameters,
      }..removeWhere((name, _) => name == 'limit' || name == 'offset');
      expect(find.text('9 photos'), findsOneWidget);

      await openFilter(tester, year);
      expect(menuChoices(tester), ['All*', '2026', '2025']);
      await tester.tap(menuChoice('2026'));
      await tester.pumpAndSettle();
      expect(find.text('5 photos'), findsOneWidget);
      expect(find.text('December 2025'), findsNothing);

      await chooseFilter(tester, camera, 'Sony A7');
      expect(find.text('3 photos'), findsOneWidget);
      expect(find.text('June 2026'), findsOneWidget);
      expect(find.text('July 2026'), findsNothing);
      expect(asked('months'), {'year': '2026', 'camera': 'Sony A7'});
      expect(asked('items'), {'year': '2026', 'camera': 'Sony A7'});

      final clear = clearChip(english.text('browse.clear_filters'));
      await tester.ensureVisible(clear);
      await tester.pumpAndSettle();
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(find.text('9 photos'), findsOneWidget);
      expect(asked('items'), isEmpty);
    },
  );

  testWidgets(
    'filters that leave no photos say so, with Clear filters; the Albums tab has no bar',
    (tester) async {
      await start(
        tester,
        PhotoServer(
          {'2026-07': 2, '2025-12': 4},
          cameras: {'2026-07': 'Apple iPhone 15', '2025-12': 'Sony A7'},
        ),
      );
      await chooseFilter(tester, english.text('browse.sort_year'), '2026');
      await chooseFilter(tester, english.text('photos.camera'), 'Sony A7');

      expect(find.text(english.text('photos.none_match')), findsOneWidget);
      await tester.tap(
        find.widgetWithText(TextButton, english.text('browse.clear_filters')),
      );
      await tester.pumpAndSettle();
      expect(find.text('6 photos'), findsOneWidget);

      await tester.tap(find.text(english.text('photos.albums')));
      await tester.pumpAndSettle();
      expect(find.byType(FilterBar), findsNothing);
    },
  );

  testWidgets('without its filters the timeline still shows, without a bar', (
    tester,
  ) async {
    await start(
      tester,
      PhotoServer(
        {'2026-07': 2},
        answer: (request) async => request.url.path.endsWith('/filters')
            ? http.Response('', 503)
            : null,
      ),
    );

    expect(find.text('2 photos'), findsOneWidget);
    expect(find.byType(FilterBar), findsNothing);
  });

  testWidgets('Reload shows what a scan added', (tester) async {
    final photos = PhotoServer({'2026-07': 2});
    await start(tester, photos);
    photos.months = {'2026-08': 1, '2026-07': 2};
    await tester.tap(find.byTooltip(english.text('browse.reload')));
    await tester.pumpAndSettle();
    expect(find.text('August 2026'), findsOneWidget);
    expect(find.text('3 photos'), findsOneWidget);
  });

  testWidgets('loads only the pages around the screen', (tester) async {
    final photos = PhotoServer(tenYears());
    await start(tester, photos);
    expect(find.text('12000 photos'), findsOneWidget);
    expect(photos.offsets, [0]);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -8000));
    await tester.pumpAndSettle();
    expect(photos.offsets, [0, 200]);
  });

  testWidgets(
    'dragging the handle to the end names the months on the way and loads '
    'only what it comes to rest at',
    (tester) async {
      final photos = PhotoServer(tenYears());
      await start(tester, photos);
      expect(photos.offsets, [0]);

      final gesture = await tester.startGesture(tester.getCenter(handle()));
      Finder label(String month) => find.descendant(
        of: find.byType(MonthScrollThumb),
        matching: find.text(month),
      );
      for (var step = 0; step < 20; step++) {
        await gesture.moveBy(const Offset(0, 16));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(photos.offsets, [0], reason: 'the handle is still moving');
      expect(
        find.descendant(
          of: find.byType(MonthScrollThumb),
          matching: find.textContaining(RegExp(r'20(19|2[0-6])')),
        ),
        findsOneWidget,
      );
      await gesture.moveBy(const Offset(0, 2000));
      await tester.pump();
      expect(label('January 2017'), findsOneWidget);
      expect(position(tester).pixels, position(tester).maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 200));
      expect(photos.offsets, isNot(contains(6000)));
      expect(photos.offsets.last, 11800);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(label('January 2017'), findsNothing);
      expect(photos.offsets.length, lessThanOrEqualTo(3));
      expect(
        tester.widgetList<PhotoTile>(find.byType(PhotoTile)).last.photo?.key,
        '12000',
      );
    },
  );

  testWidgets('the handle appears once photos fill the screen', (tester) async {
    final photos = PhotoServer({'2026-07': 2});
    await start(tester, photos);
    expect(handle(), findsNothing);
    photos.months = {'2026-07': 200};
    await tester.tap(find.byTooltip(english.text('browse.reload')));
    await tester.pumpAndSettle();
    expect(handle(), findsOneWidget);
  });

  testWidgets('the photo at the top stays when the window widens', (
    tester,
  ) async {
    final photos = PhotoServer(tenYears());
    await start(tester, photos);
    position(tester).jumpTo(100000);
    await tester.pumpAndSettle();
    int topPhoto() => [
      for (final element in find.byType(PhotoTile).hitTestable().evaluate())
        int.parse((element.widget as PhotoTile).photo!.key),
    ].reduce((a, b) => a < b ? a : b);
    final before = topPhoto();
    tester.view.physicalSize = const Size(800, 800);
    await tester.pumpAndSettle();
    expect((topPhoto() - before).abs(), lessThanOrEqualTo(6));
  });

  testWidgets(
    'the handle lies on the side of the holding hand, and at the right on a '
    'desktop',
    (tester) async {
      Future<double> handleAt(TargetPlatform platform, Handedness hand) async {
        debugDefaultTargetPlatformOverride = platform;
        final preferences = PreferencesController(
          store: MemoryPreferencesStore()
            ..preferences = Preferences(handedness: hand),
        );
        await preferences.load();
        await start(tester, PhotoServer(tenYears()), preferences: preferences);
        final center = tester.getCenter(handle()).dx;
        await tester.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
        return center;
      }

      expect(await handleAt(TargetPlatform.iOS, Handedness.left), lessThan(50));
      expect(
        await handleAt(TargetPlatform.iOS, Handedness.right),
        greaterThan(340),
      );
      expect(
        await handleAt(TargetPlatform.macOS, Handedness.left),
        greaterThan(340),
      );
    },
  );

  testWidgets('a screen reader hears the day of a photo and steps by month', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await start(tester, PhotoServer(tenYears()));

    expect(
      find.bySemanticsLabel(
        english.text('photos.photo_from', {'date': 'Dec 5, 2026'}),
      ),
      findsWidgets,
    );
    final slider = find.semantics.byLabel(english.text('photos.scroll_months'));
    expect(slider.evaluate().single.value, 'December 2026');
    tester.semantics.increase(slider);
    await tester.pumpAndSettle();
    expect(slider.evaluate().single.value, 'November 2026');
    tester.semantics.decrease(slider);
    await tester.pumpAndSettle();
    expect(slider.evaluate().single.value, 'December 2026');
    semantics.dispose();
  });

  testWidgets('leaving while it loads does no harm', (tester) async {
    final hold = Completer<http.Response?>();
    final photos = PhotoServer({'2026-07': 2});
    photos.answer = (request) async =>
        request.url.path.endsWith('/items') ? hold.future : null;
    await start(tester, photos);
    expect(
      tester.widget<PhotoTile>(find.byType(PhotoTile).first).photo,
      isNull,
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    hold.complete(null);
    await tester.pumpAndSettle();
    expect(cardNamed('Trips'), findsOneWidget);
  });
}
