import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/player/controls.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/account_server.dart';
import '../../support/fake_media_servers.dart';
import '../../support/fake_server.dart';
import '../../support/fake_video_engine.dart';
import '../../support/memory_media_server_store.dart';
import '../../support/memory_preferences_store.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  const movies = MediaLibrary(
    id: 'movies',
    name: 'Movies',
    kind: MediaLibraryKind.movies,
  );
  const length = Duration(hours: 1, minutes: 56);
  // Watched to 1:23:45.
  const arrival = MediaItem(
    id: 'arrival',
    kind: MediaItemKind.movie,
    title: 'Arrival',
    year: 2016,
    length: length,
    position: Duration(seconds: 5025),
  );
  const intro = MediaSegment(
    SegmentKind.intro,
    Duration(seconds: 30),
    Duration(seconds: 90),
  );
  const credits = MediaSegment(
    SegmentKind.credits,
    Duration(seconds: 6800),
    length,
  );

  // Direct, the stream carries two of the audio tracks and one subtitle; a file beside it holds
  // another, and the rest only a conversion carries.
  const surround = PlaybackTrack(
    index: 1,
    title: 'English 5.1',
    language: 'eng',
    place: InStream(1),
  );
  const german = PlaybackTrack(
    index: 2,
    title: 'Deutsch',
    language: 'ger',
    place: InStream(2),
  );
  const commentary = PlaybackTrack(
    index: 3,
    title: 'Commentary',
    language: 'eng',
    place: NewSession(),
  );
  const englishText = PlaybackTrack(
    index: 4,
    title: 'English (SRT)',
    language: 'eng',
    place: InStream(1),
  );
  const germanFile = PlaybackTrack(
    index: 5,
    title: 'Deutsch (file)',
    language: 'ger',
    place: SubtitleFile('/Videos/arrival/5/Stream.srt'),
  );
  const signs = PlaybackTrack(
    index: 6,
    title: 'Signs (PGS)',
    language: 'eng',
    place: NewSession(),
  );

  late FakeMediaServers adapters;
  late List<FakeVideoEngine> engines;
  setUp(() {
    adapters = FakeMediaServers();
    engines = [];
    VideoPlayerScreen.engineForTests = () {
      final engine = FakeVideoEngine();
      engines.add(engine);
      return engine;
    };
    adapters.contentOf('a')
      ..libraries = [movies]
      ..items['movies'] = [arrival]
      ..details['arrival'] = const MediaDetails(
        item: arrival,
        segments: [intro, credits],
      )
      ..audio['arrival'] = [surround, german, commentary]
      ..subtitles['arrival'] = [englishText, germanFile, signs];
  });
  tearDown(() => VideoPlayerScreen.engineForTests = null);

  /// The engine of the player opened last.
  FakeVideoEngine engine() => engines.last;

  /// Starts signed in with the Jellyfin server "Living room" on [preferences], and opens Arrival's
  /// details.
  Future<void> openArrival(
    WidgetTester tester, {
    PreferencesController? preferences,
  }) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = AccountServer();
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: bookServer(
        (request) async =>
            account.answer(request) ??
            switch (request.url.path) {
              '/api/v1/libraries' => jsonAnswer([]),
              _ => notFound(),
            },
      ),
      followAccount: true,
      preferences: preferences,
      mediaStore: MemoryMediaServerStore(
        StoredMediaServers(
          server: testOrigin,
          userId: 1,
          confirmed: true,
          records: [mediaRecord('a', name: 'Living room')],
        ),
      ),
      mediaAdapters: adapters,
    );
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Movies'));
    await tester.pumpAndSettle();
    await tester.tap(cardNamed('Arrival'));
    await tester.pumpAndSettle();
  }

  Finder text(String key, [Map<String, Object> values = const {}]) =>
      find.text(english.text(key, values));

  Finder button(String key) => find.byTooltip(english.text(key));

  /// Plays Arrival with Resume, or with Play from the start.
  Future<void> play(WidgetTester tester, {bool resume = true}) async {
    await tester.tap(
      resume
          ? text('media.resume_from', {'time': '1:23:45'})
          : text('media.play_from_start'),
    );
    await tester.pumpAndSettle();
  }

  /// The stream opened loads and plays.
  Future<void> load(WidgetTester tester) async {
    engine().load(length);
    await tester.pump();
  }

  bool controlsShown(WidgetTester tester) =>
      tester
          .widget<AnimatedOpacity>(
            find
                .descendant(
                  of: find.byType(PlayerControls),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity ==
      1;

  /// Closes the player with its Back, showing the controls first if they hid.
  Future<void> close(WidgetTester tester) async {
    if (!controlsShown(tester)) {
      await tester.tap(find.byType(PlayerControls));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
  }

  /// Picks [title] from the menu [menu] names.
  Future<void> choose(WidgetTester tester, String menu, String title) async {
    await tester.tap(button(menu));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<int>, title));
    await tester.pumpAndSettle();
  }

  /// Whether [title] is ticked in the menu [menu] names; leaves the menu closed.
  Future<bool> ticked(WidgetTester tester, String menu, String title) async {
    await tester.tap(button(menu));
    await tester.pumpAndSettle();
    final item = tester.widget<CheckedPopupMenuItem<int>>(
      find.widgetWithText(CheckedPopupMenuItem<int>, title),
    );
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    return item.checked;
  }

  List<String> playbacksAsked() => [
    for (final call in adapters.calls)
      if (call.startsWith('a playback ')) call,
  ];

  /// What the server heard of the playing: reports, and conversions stopped.
  List<String> reports() => [
    for (final call in adapters.calls)
      if (call.startsWith('a report ') || call.startsWith('a stop ')) call,
  ];

  testWidgets('Resume plays from where the server has the user, in a session the server gives; Play from '
      'the start plays from 0:00 in a new one', (tester) async {
    await openArrival(tester);
    await play(tester);

    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(playbacksAsked(), [
      'a playback arrival bitrate=null audio=null subtitle=null source=null '
          'start=5025',
    ]);
    expect(engine().calls, [
      'open /play/arrival/session-1 at 5025',
      'audio 1',
      'subtitle off',
    ]);
    expect(find.text('Arrival'), findsOneWidget);
    expect(find.text('1:23:45'), findsOneWidget);
    expect(find.text('1:56:00'), findsOneWidget);

    await close(tester);
    await play(tester, resume: false);

    expect(
      playbacksAsked().last,
      'a playback arrival bitrate=null audio=null subtitle=null source=null '
      'start=0',
    );
    expect(engine().calls.first, 'open /play/arrival/session-2 at 0');
    expect(engines.first.calls.last, 'dispose');
  });

  testWidgets(
    "the player's requests go to the server through its adapter, with the session they belong to",
    (tester) async {
      adapters.contentOf('a').files['/play/arrival/session-1'] = 'the stream';
      await openArrival(tester);
      await play(tester);

      final response = await engine().fetch!(
        'GET',
        '/play/arrival/session-1',
        range: 'bytes=0-',
      );

      expect(response.statusCode, 200);
      expect(await response.stream.bytesToString(), 'the stream');
      expect(
        adapters.calls.last,
        'a fetch session-1 GET /play/arrival/session-1 range=bytes=0-',
      );
    },
  );

  testWidgets("the stream's own audio and subtitles, and a subtitle file beside it, switch without a new "
      'session', (tester) async {
    await openArrival(tester);
    await play(tester);
    engine().calls.clear();

    await choose(tester, 'player.audio', 'Deutsch');
    await choose(tester, 'player.subtitles', 'English (SRT)');
    await choose(tester, 'player.subtitles', 'Deutsch (file)');

    expect(engine().calls, [
      'audio 2',
      'subtitle 1',
      'subtitle file /Videos/arrival/5/Stream.srt',
    ]);
    expect(await ticked(tester, 'player.audio', 'Deutsch'), isTrue);
    expect(await ticked(tester, 'player.audio', 'English 5.1'), isFalse);
    expect(await ticked(tester, 'player.subtitles', 'Deutsch (file)'), isTrue);

    await choose(
      tester,
      'player.subtitles',
      english.text('player.subtitles_off'),
    );

    expect(engine().calls.last, 'subtitle off');
    expect(
      await ticked(
        tester,
        'player.subtitles',
        english.text('player.subtitles_off'),
      ),
      isTrue,
    );
    expect(playbacksAsked(), hasLength(1));
  });

  testWidgets(
    'an audio track the stream lacks plays from a new session at the same place, the old one '
    "stopped; going back to one the stream had ends the conversion it took",
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await load(tester);
      engine().at(const Duration(seconds: 5030));
      await tester.pump();
      engine().calls.clear();

      await choose(tester, 'player.audio', 'Commentary');

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=null audio=3 subtitle=null '
        'source=source-arrival start=5030',
      );
      expect(reports(), [
        'a report session-1 started 5025',
        'a report session-1 stopped 5030',
      ]);
      expect(engine().calls, [
        'open /play/arrival/session-2 at 5030',
        'audio 1',
        'subtitle off',
      ]);
      expect(await ticked(tester, 'player.audio', 'Commentary'), isTrue);

      engine().calls.clear();
      await choose(tester, 'player.audio', 'English 5.1');

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=null audio=1 subtitle=null '
        'source=source-arrival start=5030',
      );
      expect(reports().last, 'a stop session-2');
      expect(engine().calls, [
        'open /play/arrival/session-3 at 5030',
        'audio 1',
        'subtitle off',
      ]);
    },
  );

  testWidgets('a subtitle the server draws into the picture comes with a new session, and turning it off '
      'takes another without it', (tester) async {
    await openArrival(tester);
    await play(tester);
    engine().calls.clear();

    await choose(tester, 'player.subtitles', 'Signs (PGS)');

    expect(
      playbacksAsked().last,
      'a playback arrival bitrate=null audio=1 subtitle=6 '
      'source=source-arrival start=5025',
    );
    expect(engine().calls, [
      'open /play/arrival/session-2 at 5025',
      'audio 1',
      'subtitle off',
    ]);
    expect(await ticked(tester, 'player.subtitles', 'Signs (PGS)'), isTrue);

    engine().calls.clear();
    await choose(
      tester,
      'player.subtitles',
      english.text('player.subtitles_off'),
    );

    expect(
      playbacksAsked().last,
      'a playback arrival bitrate=null audio=1 subtitle=null '
      'source=source-arrival start=5025',
    );
    expect(reports(), ['a stop session-2']);
    expect(engine().calls.first, 'open /play/arrival/session-3 at 5025');
  });

  testWidgets(
    'with one audio track and no subtitles, the player offers no choice of either',
    (tester) async {
      adapters.contentOf('a')
        ..audio['arrival'] = [surround]
        ..subtitles['arrival'] = [];
      await openArrival(tester);
      await play(tester);

      expect(button('player.audio'), findsNothing);
      expect(button('player.subtitles'), findsNothing);
      expect(button('player.fullscreen'), findsOneWidget);
    },
  );

  testWidgets(
    'full screen shows the same controls; Back leaves full screen first, then the player',
    (tester) async {
      await openArrival(tester);
      await play(tester);

      await tester.tap(button('player.fullscreen'));
      await tester.pumpAndSettle();

      expect(button('player.exit_fullscreen'), findsOneWidget);
      expect(button('player.audio'), findsOneWidget);
      expect(find.text('Arrival'), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(button('player.fullscreen'), findsOneWidget);
      expect(find.byType(VideoPlayerScreen), findsOneWidget);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(find.byType(VideoPlayerScreen), findsNothing);
      expect(find.byType(MediaItemScreen), findsOneWidget);
    },
  );

  testWidgets('Space pauses and plays, the arrows jump back 10 seconds and ahead 30, F fills the screen and '
      'Escape leaves it', (tester) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);
    engine().calls.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();

    expect(engine().calls, ['pause', 'seek 5015', 'seek 5045', 'play']);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();

    expect(button('player.exit_fullscreen'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(button('player.fullscreen'), findsOneWidget);
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
  });

  testWidgets('the controls hide a while after the video plays untouched; a tap shows them or hides them, '
      'and a pause keeps them', (tester) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);

    expect(controlsShown(tester), isTrue);

    await tester.pump(PlayerControls.hideAfter);
    await tester.pumpAndSettle();

    expect(controlsShown(tester), isFalse);

    await tester.tap(find.byType(PlayerControls));
    await tester.pumpAndSettle();

    expect(controlsShown(tester), isTrue);

    await tester.tapAt(const Offset(600, 400));
    await tester.pumpAndSettle();

    expect(controlsShown(tester), isFalse);

    await tester.tap(find.byType(PlayerControls));
    await tester.pumpAndSettle();
    await tester.tap(button('player.pause'));
    await tester.pump(PlayerControls.hideAfter * 2);
    await tester.pumpAndSettle();

    expect(controlsShown(tester), isTrue);
    expect(button('player.play'), findsOneWidget);
  });

  testWidgets(
    "an item the server won't play in the app says so, and Try again asks for it again",
    (tester) async {
      adapters.contentOf('a').playbackFailure =
          const MediaServerRefusedPlayback('NotAllowed');
      await openArrival(tester);
      await play(tester);

      expect(text('player.refused'), findsOneWidget);
      expect(find.byType(PlayerControls), findsNothing);
      expect(engine().calls, isEmpty);

      adapters.contentOf('a').playbackFailure = null;
      await tester.tap(text('player.retry'));
      await tester.pumpAndSettle();

      expect(text('player.refused'), findsNothing);
      expect(playbacksAsked(), hasLength(2));
      expect(engine().calls.first, 'open /play/arrival/session-1 at 5025');
      expect(find.byType(PlayerControls), findsOneWidget);
    },
  );

  testWidgets(
    "a stream that doesn't load says the video didn't play; Try again asks for a new session",
    (tester) async {
      await openArrival(tester);
      await play(tester);
      engine().fail();
      await tester.pumpAndSettle();

      expect(text('player.failed'), findsOneWidget);
      expect(find.byType(PlayerControls), findsNothing);
      expect(reports(), isEmpty);

      await tester.tap(text('player.retry'));
      await tester.pumpAndSettle();

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=null audio=1 subtitle=null '
        'source=source-arrival start=5025',
      );
      expect(engine().calls.last, 'subtitle off');
      expect(engine().calls, contains('open /play/arrival/session-2 at 5025'));
      expect(find.byType(PlayerControls), findsOneWidget);
    },
  );

  testWidgets('a stream that breaks off before its end is stopped where it broke off, and Try again goes on '
      'from there', (tester) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);
    engine().finish(before: const Duration(minutes: 30));
    await tester.pumpAndSettle();

    expect(text('player.failed'), findsOneWidget);
    expect(reports(), [
      'a report session-1 started 5025',
      'a report session-1 stopped 5160',
    ]);

    await tester.tap(text('player.retry'));
    await tester.pumpAndSettle();

    expect(engine().calls, contains('open /play/arrival/session-2 at 5160'));
  });

  testWidgets("a stream the server stops for the sign-in says it ended the sign-in, without Try again, and "
      'the server is signed out', (tester) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);

    adapters.contentOf('a').failure = const MediaServerSignedOut();
    await expectLater(
      engine().fetch!('GET', '/play/arrival/session-1'),
      throwsA(isA<MediaServerSignedOut>()),
    );
    engine().finish(before: const Duration(minutes: 30));
    await tester.pumpAndSettle();

    expect(text('media.signed_out_by_server'), findsOneWidget);
    expect(text('player.retry'), findsNothing);
    expect(mediaServersOf(tester).recordOf('a')?.signedIn, isFalse);
  });

  testWidgets('the server hears when the video starts, every 10 seconds while it plays, at a pause, and '
      'where it was when the player closes', (tester) async {
    await openArrival(tester);
    await play(tester);

    expect(reports(), isEmpty);

    await load(tester);
    engine().at(const Duration(seconds: 5035));
    await tester.pump(const Duration(seconds: 10));
    engine().at(const Duration(seconds: 5045));
    await tester.pump(const Duration(seconds: 10));
    // The app went to the background, which pauses the video.
    await engine().pause();
    await tester.pump(const Duration(seconds: 10));
    await engine().play();
    await tester.pump();
    await close(tester);

    expect(reports(), [
      'a report session-1 started 5025',
      'a report session-1 progress 5035',
      'a report session-1 progress 5045',
      'a report session-1 paused 5045',
      'a report session-1 progress 5045',
      'a report session-1 stopped 5045',
    ]);
  });

  testWidgets(
    'at the end the server hears the video stopped there, and Play plays it again from the start',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await load(tester);
      engine().finish();
      await tester.pumpAndSettle();

      expect(reports(), [
        'a report session-1 started 5025',
        'a report session-1 stopped 6960',
      ]);
      expect(controlsShown(tester), isTrue);

      await tester.tap(button('player.play'));
      await tester.pumpAndSettle();

      expect(engine().calls, contains('open /play/arrival/session-2 at 0'));
    },
  );

  testWidgets(
    "closing a session the server converts ends the conversion, once the server heard it stopped",
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await choose(tester, 'player.audio', 'Commentary');
      await load(tester);
      await close(tester);

      expect(reports(), [
        'a report session-2 started 5025',
        'a report session-2 stopped 5025',
        'a stop session-2',
      ]);
    },
  );

  testWidgets(
    "a report the server doesn't take is dropped, and the video plays on",
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await load(tester);

      adapters.contentOf('a').failure = const ConnectionException('offline');
      await tester.pump(const Duration(seconds: 10));
      adapters.contentOf('a').failure = null;
      engine().at(const Duration(seconds: 5045));
      await tester.pump(const Duration(seconds: 10));

      expect(reports(), [
        'a report session-1 started 5025',
        'a report session-1 progress 5025',
        'a report session-1 progress 5045',
      ]);
      expect(find.byType(PlayerControls), findsOneWidget);
    },
  );

  testWidgets(
    'a server that ends the session itself stops the video, says so, and hears nothing more of it',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await load(tester);

      adapters.contentOf('a').failure = const MediaServerRefusedPlayback(
        'terminated',
      );
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      expect(engine().calls.last, 'pause');
      expect(text('player.refused'), findsOneWidget);

      adapters.contentOf('a').failure = null;
      await tester.pump(const Duration(seconds: 10));
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(reports(), [
        'a report session-1 started 5025',
        'a report session-1 progress 5025',
      ]);
    },
  );

  testWidgets('Skip intro shows only while the intro runs, also with the controls hidden, and jumps to its '
      'end; Skip credits likewise', (tester) async {
    await openArrival(tester);
    await play(tester, resume: false);
    await load(tester);

    expect(text('player.skip_intro'), findsNothing);

    engine().at(const Duration(seconds: 30));
    await tester.pump(PlayerControls.hideAfter);
    await tester.pumpAndSettle();

    expect(controlsShown(tester), isFalse);
    expect(text('player.skip_intro'), findsOneWidget);

    await tester.tap(text('player.skip_intro'));
    await tester.pump();

    expect(engine().calls.last, 'seek 90');
    expect(text('player.skip_intro'), findsNothing);

    engine().at(const Duration(seconds: 6850));
    await tester.pump();
    await tester.tap(text('player.skip_credits'));
    await tester.pump();

    expect(engine().calls.last, 'seek 6960');
  });

  /// Opens Arrival's player at its intro on [platform] for a [handedness] hand, and answers
  /// whether Skip intro sits on the left half.
  Future<bool> skipOnTheLeft(
    WidgetTester tester,
    TargetPlatform platform,
    Handedness handedness,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = Preferences(handedness: handedness),
    );
    await preferences.load();
    await openArrival(tester, preferences: preferences);
    await play(tester, resume: false);
    await load(tester);
    engine().at(const Duration(seconds: 40));
    await tester.pump();
    return tester.getCenter(text('player.skip_intro')).dx < 600;
  }

  testWidgets('on a left-handed phone Skip sits on the left', (tester) async {
    expect(
      await skipOnTheLeft(tester, TargetPlatform.android, Handedness.left),
      isTrue,
    );
  });

  testWidgets('on a right-handed phone Skip sits on the right', (tester) async {
    expect(
      await skipOnTheLeft(tester, TargetPlatform.iOS, Handedness.right),
      isFalse,
    );
  });

  testWidgets('on a desktop Skip sits on the right, whatever the hand', (
    tester,
  ) async {
    expect(
      await skipOnTheLeft(tester, TargetPlatform.macOS, Handedness.left),
      isFalse,
    );
  });

  String mbps(int megabits) =>
      english.text('player.quality_bitrate', {'mbps': '$megabits'});

  testWidgets(
    'a lower quality picked mid-play plays on from the same place in a session the server '
    'converts, the old one stopped; Original goes back to the file and ends the conversion',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await load(tester);
      engine().at(const Duration(seconds: 5030));
      await tester.pump();
      engine().calls.clear();

      await choose(tester, 'player.quality', mbps(4));

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=4000000 audio=1 subtitle=null '
        'source=source-arrival start=5030',
      );
      expect(reports(), [
        'a report session-1 started 5025',
        'a report session-1 stopped 5030',
      ]);
      expect(
        engine().calls.first,
        'open /play/arrival/session-2?bitrate=4000000 at 5030',
      );
      expect(await ticked(tester, 'player.quality', mbps(4)), isTrue);
      expect(
        await ticked(
          tester,
          'player.quality',
          english.text('player.quality_original'),
        ),
        isFalse,
      );

      engine().calls.clear();
      await choose(
        tester,
        'player.quality',
        english.text('player.quality_original'),
      );

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=null audio=1 subtitle=null '
        'source=source-arrival start=5030',
      );
      expect(reports().last, 'a stop session-2');
      expect(engine().calls.first, 'open /play/arrival/session-3 at 5030');
    },
  );

  testWidgets(
    'the quality picked holds for the next item played; picking the one playing asks for nothing',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await choose(tester, 'player.quality', mbps(8));
      await choose(tester, 'player.quality', mbps(8));

      expect(playbacksAsked(), hasLength(2));

      await close(tester);
      await play(tester, resume: false);

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=8000000 audio=null subtitle=null '
        'source=null start=0',
      );
      expect(await ticked(tester, 'player.quality', mbps(8)), isTrue);
    },
  );

  testWidgets(
    "once the player closes, the item's screen asks the server again where the user is",
    (tester) async {
      await openArrival(tester);
      await play(tester);

      adapters.contentOf('a').details['arrival'] = const MediaDetails(
        item: MediaItem(
          id: 'arrival',
          kind: MediaItemKind.movie,
          title: 'Arrival',
          year: 2016,
          length: length,
          position: Duration(seconds: 5100),
        ),
      );
      await close(tester);

      expect(text('media.resume_from', {'time': '1:25:00'}), findsOneWidget);
    },
  );
}
