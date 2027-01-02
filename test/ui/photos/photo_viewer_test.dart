import 'dart:async';

import 'package:bookserver/data/heic_support.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/photos/photo_library_screen.dart';
import 'package:bookserver/ui/photos/photo_tile.dart';
import 'package:bookserver/ui/photos/photo_viewer.dart';
import 'package:bookserver/ui/photos/viewed_photo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../../support/memory_preferences_store.dart';
import '../../support/photo_server.dart';
import '../../support/screens.dart';

/// Keeps what the app asked of the screen: true to stay awake, false to sleep again.
class _FakeWakelock extends WakelockPlusPlatformInterface {
  final asked = <bool>[];
  var fails = false;

  @override
  Future<void> toggle({required bool enable}) async {
    asked.add(enable);
    if (fails) {
      throw PlatformException(code: 'none');
    }
  }
}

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

  Finder tileOf(int id) => find.byWidgetPredicate(
    (widget) => widget is PhotoTile && widget.photo?.key == '$id',
  );

  Finder viewed(int id) => find.byWidgetPredicate(
    (widget) => widget is ViewedPhoto && widget.photo?.key == '$id',
  );

  /// Pumps while real time passes, in which pictures decode.
  Future<void> settle(WidgetTester tester, {int frames = 40}) async {
    for (var frame = 0; frame < frames; frame++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  /// Opens the library "Trips" of [photos], then the photo [id].
  Future<void> open(
    WidgetTester tester,
    PhotoServer photos, {
    int id = 1,
    Catalog? catalog,
    PreferencesController? preferences,
  }) async {
    tester.view.physicalSize = const Size(390, 800);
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
    await tester.tap(tileOf(id));
    await settle(tester);
  }

  /// The photo in the middle of the window.
  int shown(WidgetTester tester) => int.parse(
    tester
        .widgetList<ViewedPhoto>(find.byType(ViewedPhoto).hitTestable())
        .single
        .photo!
        .key,
  );

  Future<void> swipe(WidgetTester tester, {bool back = false}) async {
    await tester.fling(
      find.byType(PageView),
      Offset(back ? 300 : -300, 0),
      1000,
    );
    await settle(tester);
  }

  ScrollPosition timeline(WidgetTester tester) => tester
      .widget<CustomScrollView>(
        find.descendant(
          of: find.byType(PhotoLibraryScreen, skipOffstage: false),
          matching: find.byType(CustomScrollView, skipOffstage: false),
          skipOffstage: false,
        ),
      )
      .controller!
      .position;

  testWidgets(
    'a tap opens the photo; a swipe and the arrow keys go on, not past the ends',
    (tester) async {
      await open(tester, PhotoServer({'2026-07': 2, '2026-06': 1}), id: 2);
      expect(shown(tester), 2);
      expect(find.text('Jul 5, 2026 12:00 PM'), findsOneWidget);
      final scaffold = tester.widget<Scaffold>(
        find.descendant(
          of: find.byType(PhotoViewer),
          matching: find.byType(Scaffold),
        ),
      );
      expect(scaffold.backgroundColor, const Color(0xFF000000));

      await swipe(tester);
      expect(shown(tester), 3);
      expect(find.text('Jun 5, 2026 12:00 PM'), findsOneWidget);
      await swipe(tester);
      expect(shown(tester), 3, reason: 'the last');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(tester);
      expect(shown(tester), 1);
      await swipe(tester, back: true);
      expect(shown(tester), 1, reason: 'the first');
    },
  );

  testWidgets("loads the original on screen first, then its neighbours'", (
    tester,
  ) async {
    final photos = PhotoServer({'2026-07': 9});
    await open(tester, photos, id: 5);
    expect(photos.originals.first, 5);
    expect(photos.originals, unorderedEquals([5, 4, 6]));

    await swipe(tester);
    expect(shown(tester), 6);
    expect(photos.originals, unorderedEquals([5, 4, 6, 7]));
  });

  testWidgets('photos swiped past load no original', (tester) async {
    final photos = PhotoServer({'2026-07': 20});
    await open(tester, photos);
    expect(photos.originals, unorderedEquals([1, 2]));
    for (var turn = 0; turn < 6; turn++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await settle(tester);
    final last = shown(tester);
    expect(last, greaterThan(4));
    expect(
      photos.originals.skip(2),
      unorderedEquals([last - 1, last, last + 1]),
    );
  });

  testWidgets(
    'an original that fails leaves the thumbnail and loads on Try again',
    (tester) async {
      final photos = PhotoServer({'2026-07': 3});
      photos.answer = (request) async =>
          request.url.path.endsWith('/file') ? http.Response('', 500) : null;
      await open(tester, photos);
      expect(find.text(english.text('photos.original_failed')), findsOneWidget);
      expect(photos.originals, [1], reason: 'no neighbour after a failure');
      expect(
        find.descendant(of: viewed(1), matching: find.byType(RawImage)),
        findsWidgets,
      );

      photos.answer = null;
      await tester.tap(find.text(english.text('reader.retry')));
      await settle(tester);
      expect(find.text(english.text('photos.original_failed')), findsNothing);
      expect(photos.originals, [1, 1, 2]);
    },
  );

  testWidgets('a double tap zooms, and the next photo is unzoomed', (
    tester,
  ) async {
    await open(tester, PhotoServer({'2026-07': 3}));
    double scale() => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
        .transformationController!
        .value
        .getMaxScaleOnAxis();
    const middle = Offset(195, 400);
    await tester.tapAt(middle);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(middle);
    await settle(tester);
    expect(scale(), closeTo(PhotoViewer.doubleTapScale, 0.001));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(shown(tester), 2);
    expect(scale(), 1);
  });

  testWidgets('a tap hides the bar and another shows it', (tester) async {
    await open(tester, PhotoServer({'2026-07': 3}));
    final info = find.byTooltip(english.text('photos.details')).hitTestable();
    expect(info, findsOneWidget);
    await tester.tapAt(const Offset(380, 400));
    await settle(tester);
    expect(info, findsNothing);
    expect(shown(tester), 1, reason: 'an edge turns no photo');
    await tester.tapAt(const Offset(195, 400));
    await settle(tester);
    expect(info, findsOneWidget);
  });

  testWidgets('Back leads to the timeline, scrolled to the last photo', (
    tester,
  ) async {
    await open(tester, PhotoServer({'2026-07': 300}), id: 10);
    for (var turn = 0; turn < 40; turn++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    final last = shown(tester);
    expect(last, 50);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoViewer), findsNothing);
    expect(tileOf(last).hitTestable(), findsOneWidget);
    expect(timeline(tester).pixels, greaterThan(0));
  });

  testWidgets('Escape closes it, and a photo in view scrolls nothing', (
    tester,
  ) async {
    await open(tester, PhotoServer({'2026-07': 300}), id: 4);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PhotoViewer), findsNothing);
    expect(timeline(tester).pixels, 0);
  });

  testWidgets('goes on across a page border, the next page asked for in time', (
    tester,
  ) async {
    final photos = PhotoServer({'2026-07': 1500});
    await open(tester, photos);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    timeline(tester).jumpTo(3200);
    await tester.pumpAndSettle();
    expect(photos.offsets, [0]);
    final first = int.parse(
      tester
          .widgetList<PhotoTile>(find.byType(PhotoTile).hitTestable())
          .last
          .photo!
          .key,
    );
    await tester.tap(tileOf(first));
    await settle(tester);
    expect(shown(tester), first);
    for (var id = first; id < 201; id++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(shown(tester), id + 1, reason: 'never a spinner');
    }
    expect(photos.offsets, [0, 200]);
  });

  testWidgets('keeps the photo on screen where a scan moved it in the list', (
    tester,
  ) async {
    final photos = PhotoServer({'2026-07': 100, '2026-06': 400}, firstId: 100);
    await open(tester, photos, id: 105);
    // Three newer photos: the photo's place moves from 5 to 8.
    photos
      ..months = {'2026-07': 103, '2026-06': 400}
      ..firstId = 97;
    tester.widget<PhotoViewer>(find.byType(PhotoViewer)).pages.load().ignore();
    await settle(tester);
    expect(shown(tester), 105);
    await swipe(tester);
    expect(shown(tester), 106);
  });

  testWidgets('a photo deleted meanwhile gives way to the one in its place', (
    tester,
  ) async {
    final photos = PhotoServer({'2026-07': 5});
    await open(tester, photos, id: 5);
    photos.months = {'2026-07': 3};
    final pages = tester.widget<PhotoViewer>(find.byType(PhotoViewer)).pages;
    pages.load().ignore();
    await settle(tester);
    expect(shown(tester), 3);
    expect(find.text('Jul 5, 2026 12:00 PM'), findsOneWidget);

    photos.months = {};
    pages.load().ignore();
    await settle(tester);
    expect(find.byType(PhotoViewer), findsNothing);
    expect(find.text(english.text('photos.empty')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('the slideshow', () {
    late _FakeWakelock wakelock;
    setUp(() {
      final before = wakelockPlusPlatformInstance;
      wakelockPlusPlatformInstance = wakelock = _FakeWakelock();
      addTearDown(() => wakelockPlusPlatformInstance = before);
    });

    final playButton = find.byTooltip('Play slideshow', skipOffstage: false);

    bool paused() => playButton.hitTestable().evaluate().isNotEmpty;

    Future<void> play(WidgetTester tester) async {
      await tester.tap(playButton);
      await tester.pump();
    }

    /// Lets [seconds] pass on the test's clock, then a turn slide in and its picture decode.
    Future<void> pass(WidgetTester tester, int seconds) async {
      await tester.pump(Duration(seconds: seconds));
      await settle(tester, frames: 20);
    }

    testWidgets(
      'shows each photo for 5 seconds, and the first after the last',
      (tester) async {
        await open(tester, PhotoServer({'2026-07': 3}), id: 2);
        await play(tester);
        await tester.pump(const Duration(milliseconds: 300));
        expect(paused(), isFalse, reason: 'the bar hides');
        await tester.pump(const Duration(milliseconds: 4600));
        expect(shown(tester), 2);
        await pass(tester, 1);
        expect(shown(tester), 3);
        await pass(tester, 5);
        expect(shown(tester), 1);
        await pass(tester, 5);
        expect(shown(tester), 2, reason: 'a second round');
        await pass(tester, 5);
        expect(shown(tester), 3);
        expect(paused(), isFalse);
      },
    );

    testWidgets('goes on in a second round of more photos than stay loaded', (
      tester,
    ) async {
      await open(tester, PhotoServer({'2026-07': 6}));
      await play(tester);
      for (final id in [2, 3, 4, 5, 6, 1, 2, 3, 4]) {
        await pass(tester, 5);
        expect(shown(tester), id);
      }
    });

    testWidgets('takes the time picked in its menu, which the device keeps', (
      tester,
    ) async {
      final store = MemoryPreferencesStore();
      await open(
        tester,
        PhotoServer({'2026-07': 3}),
        preferences: PreferencesController(store: store),
      );
      await tester.tap(find.byTooltip(english.text('photos.slideshow_time')));
      await tester.pumpAndSettle();
      final checked = tester
          .widgetList<CheckedPopupMenuItem<int>>(
            find.byType(CheckedPopupMenuItem<int>),
          )
          .where((item) => item.checked);
      expect(checked.single.value, 5);
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<int>, '10 seconds'),
      );
      await tester.pumpAndSettle();
      expect(store.preferences?.slideshowSeconds, 10);

      await play(tester);
      await pass(tester, 8);
      expect(shown(tester), 1);
      await pass(tester, 2);
      expect(shown(tester), 2);
    });

    testWidgets('counts a photo only once its original is in', (tester) async {
      final arrives = Completer<void>();
      final photos = PhotoServer({'2026-07': 3});
      photos.answer = (request) async {
        if (request.url.path.endsWith('/items/2/file')) {
          await arrives.future;
        }
        return null;
      };
      await open(tester, photos);
      await play(tester);
      await pass(tester, 5);
      expect(shown(tester), 2);
      await pass(tester, 20);
      expect(shown(tester), 2, reason: 'still the thumbnail');
      arrives.complete();
      await settle(tester, frames: 20);
      expect(shown(tester), 2);
      await pass(tester, 5);
      expect(shown(tester), 3);
    });

    testWidgets('goes on past a photo whose original fails', (tester) async {
      final photos = PhotoServer({'2026-07': 3});
      photos.answer = (request) async =>
          request.url.path.endsWith('/items/2/file')
          ? http.Response('', 500)
          : null;
      await open(tester, photos);
      await play(tester);
      await pass(tester, 5);
      expect(shown(tester), 2);
      await pass(tester, 5);
      expect(shown(tester), 3);
    });

    for (final (name, act, after)
        in <(String, Future<void> Function(WidgetTester), int)>[
          ('a tap', (tester) => tester.tapAt(const Offset(195, 400)), 1),
          (
            'a swipe',
            (tester) => tester.fling(
              find.byType(PageView),
              const Offset(-300, 0),
              1000,
            ),
            2,
          ),
          (
            'an arrow key',
            (tester) => tester.sendKeyEvent(LogicalKeyboardKey.arrowRight),
            2,
          ),
          (
            'a double tap that zooms',
            (tester) async {
              await tester.tapAt(const Offset(195, 400));
              await tester.pump(const Duration(milliseconds: 60));
              await tester.tapAt(const Offset(195, 400));
            },
            1,
          ),
          (
            'the app leaving the screen',
            (tester) async {
              for (final state in [
                AppLifecycleState.inactive,
                AppLifecycleState.hidden,
                AppLifecycleState.inactive,
                AppLifecycleState.resumed,
              ]) {
                tester.binding.handleAppLifecycleStateChanged(state);
              }
            },
            1,
          ),
        ]) {
      testWidgets('$name pauses it and shows the bar', (tester) async {
        await open(tester, PhotoServer({'2026-07': 5}));
        await play(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(paused(), isFalse);
        expect(wakelock.asked, [true]);
        await act(tester);
        await settle(tester);
        expect(paused(), isTrue);
        expect(wakelock.asked, [true, false]);
        await pass(tester, 20);
        expect(shown(tester), after);
      });
    }

    testWidgets('plays on after a pause', (tester) async {
      await open(tester, PhotoServer({'2026-07': 5}));
      await play(tester);
      await pass(tester, 5);
      await tester.tapAt(const Offset(195, 400));
      await settle(tester);
      await play(tester);
      await pass(tester, 5);
      expect(shown(tester), 3);
    });

    testWidgets('lets the screen sleep again once the viewer closes', (
      tester,
    ) async {
      await open(tester, PhotoServer({'2026-07': 3}));
      await play(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(PhotoViewer), findsNothing);
      expect(wakelock.asked, [true, false]);
    });

    testWidgets('plays where the screen cannot be kept awake', (tester) async {
      wakelock.fails = true;
      await open(tester, PhotoServer({'2026-07': 3}));
      await play(tester);
      await pass(tester, 5);
      expect(shown(tester), 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('keeps playing where a scan moved the photo in the list', (
      tester,
    ) async {
      final photos = PhotoServer({'2026-07': 100}, firstId: 100);
      await open(tester, photos, id: 105);
      await play(tester);
      photos
        ..months = {'2026-07': 103}
        ..firstId = 97;
      tester
          .widget<PhotoViewer>(find.byType(PhotoViewer))
          .pages
          .load()
          .ignore();
      await settle(tester);
      expect(shown(tester), 105);
      expect(paused(), isFalse);
      await pass(tester, 5);
      expect(shown(tester), 106);
    });

    testWidgets('has nothing to play with a single photo', (tester) async {
      await open(tester, PhotoServer({'2026-07': 1}));
      final button = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.play_arrow),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('the details', () {
    Future<void> openDetails(
      WidgetTester tester,
      PhotoServer photos, [
      Catalog? catalog,
    ]) async {
      await open(tester, photos, catalog: catalog);
      await tester.tap(find.byTooltip(english.text('photos.details')));
      await settle(tester);
    }

    testWidgets('name all the server knows', (tester) async {
      await openDetails(tester, PhotoServer({'2026-07': 1}));
      final sheet = find.byType(BottomSheet);
      for (final text in [
        'Jul 5, 2026 12:00 PM',
        'Apple iPhone 15',
        '5712 × 4284 pixels',
        'IMG_1.HEIC',
        'Beach',
        english.text('photos.location_kept'),
      ]) {
        expect(
          find.descendant(of: sheet, matching: find.text(text)),
          findsOneWidget,
          reason: text,
        );
      }
    });

    testWidgets('leave out an unknown camera, and say there is no location', (
      tester,
    ) async {
      await openDetails(tester, PhotoServer({'2026-07': 1}, camera: null));
      expect(find.text(english.text('photos.camera')), findsNothing);
      expect(
        find.text(english.text('photos.location_missing')),
        findsOneWidget,
      );
    });

    testWidgets('show a German date in German', (tester) async {
      final german = Catalog.fromJson(
        {'photos': <String, Object?>{}},
        language: 'de',
        fallback: english,
      );
      await openDetails(tester, PhotoServer({'2026-07': 1}), german);
      expect(find.textContaining('5. Juli 2026'), findsWidgets);
    });

    testWidgets('say why they did not load, and load on Reload', (
      tester,
    ) async {
      final photos = PhotoServer({'2026-07': 1});
      photos.answer = (request) async =>
          request.url.path == '/api/v1/photos/items/1' ? notFound() : null;
      await openDetails(tester, photos);
      expect(find.text('IMG_1.HEIC'), findsNothing);
      photos.answer = null;
      await tester.tap(
        find.widgetWithText(FilledButton, english.text('browse.reload')),
      );
      await settle(tester);
      expect(find.text('IMG_1.HEIC'), findsOneWidget);
    });
  });

  testWidgets(
    'a screen reader hears tiles as buttons and the photo on screen',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final photos = PhotoServer({'2026-07': 1});
      await open(tester, photos);
      final label = english.text('photos.photo_from', {'date': 'Jul 5, 2026'});
      expect(find.bySemanticsLabel(label), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(tileOf(1)),
        isSemantics(
          label: label,
          isButton: true,
          isImage: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    },
  );
}
