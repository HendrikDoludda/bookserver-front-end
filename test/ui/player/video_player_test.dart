import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_server_store.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/player/chapters.dart';
import 'package:bookserver/ui/player/controls.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:bookserver/ui/player/seek_bar.dart';
import 'package:bookserver/ui/player/slow_notice.dart';
import 'package:bookserver/ui/player/slow_playback.dart';
import 'package:bookserver/ui/player/tracks_panel.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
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
    codec: 'ac3',
    channels: 6,
    isDefault: true,
  );
  const german = PlaybackTrack(
    index: 2,
    title: 'Deutsch',
    language: 'ger',
    place: InStream(2),
    codec: 'ac3',
    channels: 6,
  );
  const commentary = PlaybackTrack(
    index: 3,
    title: 'Commentary',
    language: 'eng',
    name: 'Commentary',
    place: NewSession(),
    codec: 'aac',
    channels: 2,
  );
  const englishText = PlaybackTrack(
    index: 4,
    title: 'English (SRT)',
    language: 'eng',
    place: InStream(1),
    codec: 'subrip',
    hearingImpaired: true,
  );
  const germanFile = PlaybackTrack(
    index: 5,
    title: 'Deutsch (file)',
    language: 'ger',
    place: SubtitleFile('/Videos/arrival/5/Stream.srt'),
    codec: 'subrip',
    isExternal: true,
  );
  const signs = PlaybackTrack(
    index: 6,
    title: 'Signs (PGS)',
    language: 'eng',
    name: 'Signs',
    place: NewSession(),
    codec: 'pgssub',
    forced: true,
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

  String mbps(int megabits) =>
      english.text('player.quality_bitrate', {'mbps': '$megabits'});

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

  /// The Audio & subtitles panel's row named [name], with [details] under it.
  Finder row(String name, [String? details]) => find.byWidgetPredicate(
    (widget) =>
        widget is ListTile &&
        widget.title is Text &&
        (widget.title! as Text).data == name &&
        (widget.subtitle as Text?)?.data == details,
  );

  // Each track's row in the panel, by its language and its details.
  final surroundRow = row('English', 'AC3 5.1 · Default');
  final germanRow = row('Deutsch', 'AC3 5.1');
  final commentaryRow = row('English', 'Commentary · AAC Stereo');
  final englishTextRow = row('English', 'SRT · SDH');
  final germanFileRow = row('Deutsch', 'SRT · External');
  final signsRow = row('English', 'Signs · PGS · Forced');
  final subtitlesOffRow = row('Off');

  Future<void> openPanel(WidgetTester tester) async {
    await tester.tap(button('player.audio_subtitles'));
    await tester.pumpAndSettle();
  }

  /// Closes the panel by a tap beside it.
  Future<void> closePanel(WidgetTester tester) async {
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
  }

  /// Picks the row [row] finds in the Audio & subtitles panel, then closes it.
  Future<void> pick(WidgetTester tester, Finder row) async {
    await openPanel(tester);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await closePanel(tester);
  }

  /// Whether the row [row] finds is ticked in the panel; leaves the panel closed.
  Future<bool> picked(WidgetTester tester, Finder row) async {
    await openPanel(tester);
    final selected = tester.widget<ListTile>(row).selected;
    await closePanel(tester);
    return selected;
  }

  /// Opens the list [submenu] names in the ⋮ menu.
  Future<void> openSubmenu(WidgetTester tester, String submenu) async {
    await tester.tap(button('player.more'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SubmenuButton, english.text(submenu)));
    await tester.pumpAndSettle();
  }

  /// The ⋮ menu's choice [title] names.
  Finder menuChoice(String title) => find
      .ancestor(
        of: find.text(title),
        matching: find.byWidgetPredicate((widget) => widget is RadioMenuButton),
      )
      .first;

  /// Picks [title] from the list [submenu] names in the ⋮ menu.
  Future<void> choose(WidgetTester tester, String submenu, String title) async {
    await openSubmenu(tester, submenu);
    await tester.tap(menuChoice(title));
    await tester.pumpAndSettle();
  }

  /// Whether [title] is chosen in the list [submenu] names; leaves the menu closed.
  Future<bool> ticked(WidgetTester tester, String submenu, String title) async {
    await openSubmenu(tester, submenu);
    final choice = tester.widget(menuChoice(title)) as RadioMenuButton;
    await tester.tap(button('player.more'));
    await tester.pumpAndSettle();
    return choice.value == choice.groupValue;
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
    expect(
      ModalRoute.of(tester.element(find.byType(VideoPlayerScreen))),
      isA<FullScreenRoute<Object?>>(),
    );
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

    await pick(tester, germanRow);
    await pick(tester, englishTextRow);
    await pick(tester, germanFileRow);

    expect(engine().calls, [
      'audio 2',
      'subtitle 1',
      'subtitle file /Videos/arrival/5/Stream.srt',
    ]);
    expect(await picked(tester, germanRow), isTrue);
    expect(await picked(tester, surroundRow), isFalse);
    expect(await picked(tester, germanFileRow), isTrue);

    await pick(tester, subtitlesOffRow);

    expect(engine().calls.last, 'subtitle off');
    expect(await picked(tester, subtitlesOffRow), isTrue);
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

      await pick(tester, commentaryRow);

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
      expect(await picked(tester, commentaryRow), isTrue);

      engine().calls.clear();
      await pick(tester, surroundRow);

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

    await pick(tester, signsRow);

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
    expect(await picked(tester, signsRow), isTrue);

    engine().calls.clear();
    await pick(tester, subtitlesOffRow);

    expect(
      playbacksAsked().last,
      'a playback arrival bitrate=null audio=1 subtitle=null '
      'source=source-arrival start=5025',
    );
    expect(reports(), ['a stop session-2']);
    expect(engine().calls.first, 'open /play/arrival/session-3 at 5025');
  });

  testWidgets('with one audio track and no subtitles, the panel lists that track and its offset, and no '
      'subtitles', (tester) async {
    adapters.contentOf('a')
      ..audio['arrival'] = [surround]
      ..subtitles['arrival'] = [];
    await openArrival(tester);
    await play(tester);
    await openPanel(tester);

    expect(surroundRow, findsOneWidget);
    expect(
      row(english.text('player.audio_offset'), 'No offset'),
      findsOneWidget,
    );
    expect(text('player.subtitles'), findsNothing);
    expect(subtitlesOffRow, findsNothing);
  });

  /// The panel's offset row [label] names, whatever it shows.
  Finder offsetRow(String label) => find.byWidgetPredicate(
    (widget) =>
        widget is ListTile &&
        widget.title is Text &&
        (widget.title! as Text).data == english.text(label),
  );

  /// The button [tooltip] names in the offset row [label] names.
  Finder offsetButton(String label, String tooltip) => find.descendant(
    of: offsetRow(label),
    matching: find.byTooltip(english.text(tooltip)),
  );

  /// What the offset row [label] names shows under it.
  String? offsetShown(WidgetTester tester, String label) =>
      (tester.widget<ListTile>(offsetRow(label)).subtitle as Text?)?.data;

  bool enabled(WidgetTester tester, Finder button) =>
      tester
          .widget<IconButton>(
            find.ancestor(of: button, matching: find.byType(IconButton)).first,
          )
          .onPressed !=
      null;

  testWidgets('the audio offset moves the sound a tenth of a second at a time, up to 10 seconds '
      'either way, and Reset sets it back', (tester) async {
    await openArrival(tester);
    await play(tester);
    engine().calls.clear();
    await openPanel(tester);
    final later = offsetButton('player.audio_offset', 'player.later');
    final earlier = offsetButton('player.audio_offset', 'player.earlier');
    final reset = offsetButton('player.audio_offset', 'player.offset_reset');

    expect(offsetShown(tester, 'player.audio_offset'), 'No offset');
    expect(enabled(tester, reset), isFalse);

    for (var i = 0; i < 3; i++) {
      await tester.tap(later);
      await tester.pump();
    }

    expect(engine().calls, [
      'audio delay 100',
      'audio delay 200',
      'audio delay 300',
    ]);
    expect(offsetShown(tester, 'player.audio_offset'), '0.3 s later');

    for (var i = 0; i < 5; i++) {
      await tester.tap(earlier);
      await tester.pump();
    }

    expect(engine().calls.last, 'audio delay -200');
    expect(offsetShown(tester, 'player.audio_offset'), '0.2 s earlier');

    await tester.tap(reset);
    await tester.pump();

    expect(engine().calls.last, 'audio delay 0');
    expect(offsetShown(tester, 'player.audio_offset'), 'No offset');
    expect(enabled(tester, reset), isFalse);

    for (var i = 0; i < 100; i++) {
      await tester.tap(later);
      await tester.pump();
    }

    expect(engine().calls.last, 'audio delay 10000');
    expect(offsetShown(tester, 'player.audio_offset'), '10 s later');
    expect(enabled(tester, later), isFalse);
    expect(enabled(tester, earlier), isTrue);
  });

  testWidgets(
    'the subtitle offset shows while a subtitle the player draws shows, and not for none '
    'or one the server draws into the picture; the offsets hold in a new session',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await openPanel(tester);

      expect(offsetRow('player.subtitle_offset'), findsNothing);

      await tester.tap(englishTextRow);
      await tester.pumpAndSettle();

      expect(offsetRow('player.subtitle_offset'), findsOneWidget);

      // A file beside the video stays one in the conversion Commentary takes.
      await tester.tap(germanFileRow);
      await tester.pumpAndSettle();

      await tester.tap(
        offsetButton('player.subtitle_offset', 'player.earlier'),
      );
      await tester.pump();
      await tester.tap(offsetButton('player.audio_offset', 'player.later'));
      await tester.pump();

      expect(engine().calls.reversed.take(2), [
        'audio delay 100',
        'subtitle delay -100',
      ]);

      await tester.tap(commentaryRow);
      await tester.pumpAndSettle();

      expect(playbacksAsked(), hasLength(2));
      expect(offsetShown(tester, 'player.audio_offset'), '0.1 s later');
      expect(offsetShown(tester, 'player.subtitle_offset'), '0.1 s earlier');
      expect(engine().calls.where((call) => call.contains('delay')), [
        'subtitle delay -100',
        'audio delay 100',
      ]);

      await tester.tap(signsRow);
      await tester.pumpAndSettle();

      expect(offsetRow('player.subtitle_offset'), findsNothing);
    },
  );

  testWidgets(
    'the panel opens below the video on an upright phone and stays open after a choice',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await openPanel(tester);

      expect(find.byType(BottomSheet), findsOneWidget);

      await tester.tap(germanRow);
      await tester.pumpAndSettle();

      expect(germanRow, findsOneWidget);
      expect(tester.widget<ListTile>(germanRow).selected, isTrue);
    },
  );

  for (final (platform, size, where) in [
    (TargetPlatform.android, const Size(1600, 1200), 'a phone held sideways'),
    (TargetPlatform.macOS, const Size(1200, 1600), 'a desktop'),
  ]) {
    testWidgets('on $where the panel opens at the side of the video', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await openArrival(tester);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await play(tester);
      await openPanel(tester);

      expect(find.byType(BottomSheet), findsNothing);
      final panel = tester.getRect(find.byType(TracksPanel));
      expect(panel.right, size.width);
      expect(panel.width, lessThan(size.width / 2));

      await closePanel(tester);

      expect(find.byType(TracksPanel), findsNothing);
    });
  }

  const chapters = [
    MediaChapter(
      start: Duration.zero,
      title: 'Opening',
      image: '/chapters/arrival/0',
    ),
    MediaChapter(start: Duration(minutes: 29)),
    MediaChapter(
      start: Duration(minutes: 87),
      title: 'Heptapods',
      image: '/chapters/arrival/2',
    ),
  ];

  /// Arrival with [chapters], the pictures there are on the server.
  void withChapters(List<MediaChapter> chapters) {
    adapters.contentOf('a')
      ..details['arrival'] = MediaDetails(
        item: arrival,
        segments: const [intro, credits],
        chapters: chapters,
      )
      ..images.addAll([for (final chapter in chapters) ?chapter.image]);
  }

  testWidgets(
    'Chapters lists each chapter with its picture, its name or its number, and where it '
    'starts, the one playing marked; choosing one goes there and closes the list',
    (tester) async {
      withChapters(chapters);
      await openArrival(tester);
      await play(tester);
      await load(tester);
      engine().calls.clear();

      await tester.tap(button('player.chapters'));
      await tester.pumpAndSettle();

      expect(row('Opening', '0:00'), findsOneWidget);
      expect(row('Chapter 2', '29:00'), findsOneWidget);
      expect(row('Heptapods', '1:27:00'), findsOneWidget);
      expect(
        tester.widget<ListTile>(row('Heptapods', '1:27:00')).selected,
        isFalse,
      );
      expect(
        tester.widget<ListTile>(row('Chapter 2', '29:00')).selected,
        isTrue,
      );
      expect(
        find.descendant(
          of: row('Chapter 2', '29:00'),
          matching: find.byIcon(Icons.movie),
        ),
        findsOneWidget,
      );
      expect(adapters.calls, contains('a image /chapters/arrival/2'));

      await tester.tap(row('Heptapods', '1:27:00'));
      await tester.pumpAndSettle();

      expect(engine().calls, ['seek 5220']);
      expect(find.byType(ChaptersPanel), findsNothing);
    },
  );

  testWidgets('without pictures the chapters list only names and times', (
    tester,
  ) async {
    withChapters(const [
      MediaChapter(start: Duration.zero, title: 'Opening'),
      MediaChapter(start: Duration(minutes: 29), title: 'Louise'),
    ]);
    await openArrival(tester);
    await play(tester);
    await tester.tap(button('player.chapters'));
    await tester.pumpAndSettle();

    expect(tester.widget<ListTile>(row('Louise', '29:00')).leading, isNull);
  });

  testWidgets(
    'the seek bar is notched where each chapter after the first starts',
    (tester) async {
      withChapters(chapters);
      await openArrival(tester);
      await play(tester);
      await load(tester);

      final shape = tester
          .widget<SliderTheme>(
            find
                .ancestor(
                  of: find.byWidgetPredicate(
                    (widget) => widget is Slider && widget.max > 1,
                  ),
                  matching: find.byType(SliderTheme),
                )
                .first,
          )
          .data
          .trackShape;

      expect(shape, isA<ChapterTrackShape>());
      expect((shape! as ChapterTrackShape).marks, [29 / 116, 87 / 116]);
    },
  );

  testWidgets('an item with one chapter or none has no Chapters button', (
    tester,
  ) async {
    withChapters(const [
      MediaChapter(start: Duration.zero, title: 'Whole film'),
    ]);
    await openArrival(tester);
    await play(tester);

    expect(button('player.chapters'), findsNothing);
    expect(button('player.audio_subtitles'), findsOneWidget);
  });

  /// Where on the seek bar [along] of the way, from 0 to 1, is: its track starts in from each end
  /// by half the width of Material's slider overlay.
  Offset onBar(WidgetTester tester, double along) {
    final bar = tester.getRect(find.byType(SeekBar));
    return Offset(bar.left + 24 + along * (bar.width - 48), bar.center.dy);
  }

  /// The time the seek bar's bubble shows, if it shows.
  Finder bubbleTime(String time) =>
      find.descendant(of: find.byType(SeekBar), matching: find.text(time));

  /// A mouse over the player, pointing at its top left.
  Future<TestGesture> mouse(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(600, 300));
    addTearDown(mouse.removePointer);
    return mouse;
  }

  List<String> previewCalls() => [
    for (final call in engine().calls)
      if (call.startsWith('preview')) call,
  ];

  // Arrival runs 1:56:00: half way is 58:00, three quarters 1:27:00.
  testWidgets('pointing at the seek bar shows the time there at once, and the picture there once '
      'the pointer rests; pointing away hides it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await openArrival(tester);
    await play(tester);
    final pointer = await mouse(tester);

    await pointer.moveTo(onBar(tester, 0.5));
    await tester.pump();

    expect(bubbleTime('58:00'), findsOneWidget);
    expect(previewCalls(), isEmpty);

    await tester.pump(SeekBar.rest - const Duration(milliseconds: 1));

    expect(previewCalls(), isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();

    expect(previewCalls(), [
      'preview open /play/arrival/session-1',
      'preview show 3480',
    ]);
    expect(find.byType(FakePreviewPicture), findsOneWidget);

    await pointer.moveTo(onBar(tester, 0.75));
    await tester.pump();

    expect(bubbleTime('1:27:00'), findsOneWidget);

    await pointer.moveTo(const Offset(600, 300));
    await tester.pump(SeekBar.rest);

    expect(bubbleTime('1:27:00'), findsNothing);
    expect(find.byType(FakePreviewPicture), findsNothing);
    expect(previewCalls(), hasLength(2));
  });

  testWidgets('while the preview still goes to one place, it goes next only to the latest the '
      'pointer rested on', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await openArrival(tester);
    await play(tester);
    final pointer = await mouse(tester);
    engine().holdPreviews = true;

    for (final along in [0.25, 0.5, 0.75]) {
      await pointer.moveTo(onBar(tester, along));
      await tester.pump(SeekBar.rest);
    }
    engine().showPreviews();
    await tester.pump();

    expect(previewCalls(), [
      'preview open /play/arrival/session-1',
      'preview show 1740',
      'preview show 5220',
    ]);
  });

  testWidgets('a stream the server converts shows only the time; a new session closes the preview, '
      'and so does closing the player', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await openArrival(tester);
    await play(tester);
    final pointer = await mouse(tester);
    await pointer.moveTo(onBar(tester, 0.5));
    await tester.pump(SeekBar.rest);
    await tester.pump();
    await pointer.moveTo(const Offset(600, 300));
    await tester.pump();

    await choose(tester, 'player.quality', mbps(4));

    expect(previewCalls(), [
      'preview open /play/arrival/session-1',
      'preview show 3480',
      'preview dispose',
    ]);

    await pointer.moveTo(onBar(tester, 0.5));
    await tester.pump(SeekBar.rest);
    await tester.pump();

    expect(bubbleTime('58:00'), findsOneWidget);
    expect(find.byType(FakePreviewPicture), findsNothing);
    expect(previewCalls(), hasLength(3));

    await choose(
      tester,
      'player.quality',
      english.text('player.quality_original'),
    );
    await pointer.moveTo(onBar(tester, 0.25));
    await tester.pump(SeekBar.rest);
    await tester.pump();
    await pointer.moveTo(const Offset(600, 300));
    await tester.pump();
    await close(tester);

    expect(engine().calls.reversed.take(2), ['dispose', 'preview dispose']);
  });

  testWidgets(
    'on a phone, dragging the seek bar shows the time where it is dragged, and the '
    'picture there once the finger rests; letting go goes there',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      engine().calls.clear();

      final finger = await tester.startGesture(onBar(tester, 0.5));
      await finger.moveTo(onBar(tester, 0.75));
      await tester.pump();

      expect(bubbleTime('1:27:00'), findsOneWidget);

      await tester.pump(SeekBar.rest);
      await tester.pump();

      expect(previewCalls(), [
        'preview open /play/arrival/session-1',
        'preview show 5220',
      ]);
      expect(find.byType(FakePreviewPicture), findsOneWidget);

      await finger.up();
      await tester.pump();

      expect(bubbleTime('1:27:00'), findsNothing);
      expect(engine().calls.last, 'seek 5220');
    },
  );

  testWidgets(
    'Speed plays faster or slower, holds in a new session, and Normal goes back',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      engine().calls.clear();

      expect(await ticked(tester, 'player.speed', 'Normal'), isTrue);

      await choose(tester, 'player.speed', '1.5×');

      expect(engine().calls, ['rate 1.5']);
      expect(await ticked(tester, 'player.speed', '1.5×'), isTrue);

      await choose(tester, 'player.quality', mbps(4));

      expect(playbacksAsked(), hasLength(2));
      expect(engine().calls.where((call) => call.startsWith('rate')), [
        'rate 1.5',
      ]);
      expect(await ticked(tester, 'player.speed', '1.5×'), isTrue);

      await choose(tester, 'player.speed', 'Normal');

      expect(engine().calls.last, 'rate 1.0');
    },
  );

  /// The Info panel's line [label] names, whatever it says.
  Finder infoRow(String label) => find.byWidgetPredicate(
    (widget) =>
        widget is ListTile &&
        widget.subtitle is Text &&
        (widget.subtitle! as Text).data == english.text(label),
  );

  String? infoShown(WidgetTester tester, String label) =>
      (tester.widget<ListTile>(infoRow(label)).title as Text?)?.data;

  Future<void> openInfo(WidgetTester tester) async {
    await tester.tap(button('player.more'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(MenuItemButton, english.text('player.info')),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Info tells a file played as it is, the file as the server describes it, and what '
      'the device decodes at what speed', (tester) async {
    adapters.contentOf('a').details['arrival'] = const MediaDetails(
      item: arrival,
      file: MediaFile(
        container: 'mkv',
        videoCodec: 'hevc',
        width: 1920,
        height: 800,
        hdr: 'HDR10',
        bitrate: 12436000,
        audioCodec: 'eac3',
        channels: 6,
      ),
    );
    await openArrival(tester);
    await play(tester);
    await load(tester);
    engine().decoding = const DecodeInfo(
      width: 1920,
      height: 800,
      codec: 'hevc',
      hardware: 'videotoolbox',
      display: DisplayOutput.hdr,
    );

    await openInfo(tester);

    expect(text('player.info_direct'), findsOneWidget);
    expect(text('player.info_converted'), findsNothing);
    expect(infoShown(tester, 'player.info_format'), 'MKV');
    expect(infoShown(tester, 'player.info_video'), '1080p · HEVC · HDR10');
    expect(infoShown(tester, 'player.audio'), 'E-AC3 5.1');
    expect(infoShown(tester, 'player.info_bitrate'), '12.4 Mbit/s');
    expect(infoShown(tester, 'player.info_picture'), '1920 × 800 · HEVC');
    expect(
      infoShown(tester, 'player.info_decoding'),
      'Hardware (videotoolbox)',
    );
    expect(infoShown(tester, 'player.info_display'), 'HDR');
    expect(infoShown(tester, 'player.speed'), 'Normal');
  });

  testWidgets('Info tells a conversion and each reason for it, decoding in software, and leaves '
      'out what neither the server nor the device says', (tester) async {
    await openArrival(tester);
    await play(tester);
    await choose(tester, 'player.quality', mbps(4));
    await pick(tester, commentaryRow);
    engine().decoding = const DecodeInfo(width: 1280, height: 720);

    await openInfo(tester);

    expect(text('player.info_converted'), findsOneWidget);
    expect(text('player.reason_quality'), findsOneWidget);
    expect(text('player.reason_audio'), findsOneWidget);
    expect(text('player.reason_subtitle'), findsNothing);
    expect(text('player.info_file'), findsNothing);
    expect(infoShown(tester, 'player.info_picture'), '1280 × 720');
    expect(infoShown(tester, 'player.info_decoding'), 'Software');

    await closePanel(tester);
    engine().decoding = null;
    await openInfo(tester);

    expect(infoRow('player.info_picture'), findsNothing);
    expect(infoRow('player.info_decoding'), findsNothing);
    expect(infoRow('player.info_display'), findsNothing);
  });

  testWidgets('Info tells an HDR video shown in SDR from one that is SDR', (
    tester,
  ) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);
    engine().decoding = const DecodeInfo(display: DisplayOutput.converted);

    await openInfo(tester);

    expect(infoShown(tester, 'player.info_display'), 'SDR, converted from HDR');

    await closePanel(tester);
    engine().decoding = const DecodeInfo(display: DisplayOutput.sdr);
    await openInfo(tester);

    expect(infoShown(tester, 'player.info_display'), 'SDR');
  });

  testWidgets(
    'full screen shows the same controls; Back leaves full screen first, then the player',
    (tester) async {
      await openArrival(tester);
      await play(tester);

      await tester.tap(button('player.fullscreen'));
      await tester.pumpAndSettle();

      expect(button('player.exit_fullscreen'), findsOneWidget);
      expect(button('player.audio_subtitles'), findsOneWidget);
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

  /// A device whose kept sound level is [volume], on [platform] (a phone unless told).
  Future<PreferencesController> keptVolume(
    double volume, {
    TargetPlatform? platform,
  }) async {
    if (platform != null) {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    }
    final preferences = PreferencesController(
      store: MemoryPreferencesStore()
        ..preferences = Preferences(videoVolume: volume),
    );
    await preferences.load();
    return preferences;
  }

  /// The sound slider beside Mute or Unmute.
  Finder volumeSlider() => find.descendant(
    of: find
        .ancestor(
          of: find.byWidgetPredicate(
            (widget) =>
                widget is Tooltip &&
                (widget.message == english.text('player.mute') ||
                    widget.message == english.text('player.unmute')),
          ),
          matching: find.byType(Row),
        )
        .first,
    matching: find.byType(Slider),
  );

  double volumeShown(WidgetTester tester) =>
      tester.widget<Slider>(volumeSlider()).value;

  testWidgets('a video starts at the level the device keeps, and at full sound without telling the '
      'engine', (tester) async {
    await openArrival(tester, preferences: await keptVolume(0.4));
    await play(tester);

    expect(engine().calls.take(2), [
      'volume 0.4',
      'open /play/arrival/session-1 at 5025',
    ]);

    await close(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'on a desktop Mute and the slider sit beside the bar: Mute silences and keeps the '
    'level, the slider unmutes and is kept on the device, the mute is not',
    (tester) async {
      final preferences = await keptVolume(0.4, platform: TargetPlatform.macOS);
      await openArrival(tester, preferences: preferences);
      await play(tester);
      await load(tester);
      engine().calls.clear();

      expect(volumeShown(tester), 0.4);
      expect(find.semantics.byValue('40%'), findsOneWidget);
      expect(button('player.volume'), findsNothing);

      await tester.tap(button('player.mute'));
      await tester.pump();

      expect(engine().calls, ['volume 0.0']);
      expect(volumeShown(tester), 0);
      expect(button('player.unmute'), findsOneWidget);
      expect(preferences.preferences.videoVolume, 0.4);

      await tester.tap(button('player.unmute'));
      await tester.pump();

      expect(engine().calls.last, 'volume 0.4');
      expect(volumeShown(tester), 0.4);

      await tester.tap(button('player.mute'));
      await tester.drag(volumeSlider(), const Offset(40, 0));
      await tester.pump();

      final dragged = volumeShown(tester);
      expect(dragged, greaterThan(0.4));
      expect(button('player.mute'), findsOneWidget);
      expect(engine().calls.last, 'volume $dragged');
      expect(preferences.preferences.videoVolume, dragged);
    },
  );

  testWidgets('↑ and ↓ change the sound by 5 percent within 0 to 100 and keep it; M mutes and '
      'unmutes', (tester) async {
    final preferences = await keptVolume(0.9, platform: TargetPlatform.windows);
    await openArrival(tester, preferences: preferences);
    await play(tester);
    await load(tester);
    engine().calls.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();

    expect(engine().calls, ['volume 0.95', 'volume 1.0', 'volume 1.0']);
    expect(preferences.preferences.videoVolume, 1);

    engine().calls.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();

    expect(engine().calls, ['volume 0.95', 'volume 0.0']);
    expect(button('player.unmute'), findsOneWidget);
    expect(preferences.preferences.videoVolume, 0.95);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();

    expect(engine().calls.last, 'volume 0.95');

    for (var i = 0; i < 25; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pump();

    expect(engine().calls.last, 'volume 0.0');
    expect(preferences.preferences.videoVolume, 0);
    expect(button('player.unmute'), findsOneWidget);
  });

  testWidgets(
    'on a phone Volume opens Mute and the slider; unmuting a level of 0 sets it to half',
    (tester) async {
      final preferences = await keptVolume(0, platform: TargetPlatform.android);
      await openArrival(tester, preferences: preferences);
      await play(tester);
      await load(tester);

      expect(button('player.mute'), findsNothing);
      expect(button('player.unmute'), findsNothing);

      await tester.tap(button('player.volume'));
      await tester.pumpAndSettle();
      engine().calls.clear();

      expect(volumeShown(tester), 0);

      await tester.tap(button('player.unmute'));
      await tester.pump();

      expect(engine().calls, ['volume 0.5']);
      expect(volumeShown(tester), 0.5);
      expect(button('player.mute'), findsOneWidget);
      expect(preferences.preferences.videoVolume, 0);
    },
  );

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
    'a mouse pointer over the video hides with the controls and comes back when it moves',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await load(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(600, 400));
      await tester.pump();

      // A test's mouse is device 1, whatever its pointer.
      MouseCursor pointer() =>
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1)!;

      expect(pointer(), isNot(SystemMouseCursors.none));

      await tester.pump(PlayerControls.hideAfter);
      await tester.pumpAndSettle();

      expect(controlsShown(tester), isFalse);
      expect(pointer(), SystemMouseCursors.none);

      await mouse.moveTo(const Offset(610, 405));
      await tester.pumpAndSettle();

      expect(controlsShown(tester), isTrue);
      expect(pointer(), isNot(SystemMouseCursors.none));

      await tester.tap(button('player.pause'));
      await tester.pump(PlayerControls.hideAfter * 2);
      await tester.pumpAndSettle();

      expect(
        pointer(),
        isNot(SystemMouseCursors.none),
        reason: 'paused, the controls and the pointer stay',
      );
    },
  );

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
      final video = tester.element(find.byType(FakeVideo));
      engine().fail();
      await tester.pumpAndSettle();

      expect(text('player.failed'), findsOneWidget);
      expect(find.byType(PlayerControls), findsNothing);
      expect(tester.element(find.byType(FakeVideo)), same(video));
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
      expect(tester.element(find.byType(FakeVideo)), same(video));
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

  testWidgets('at the end the server hears the video stopped there, and Play plays it again from the start; '
      'a movie has no next episode to count down to', (tester) async {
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
    expect(text('player.next_episode'), findsNothing);
    expect(
      adapters.calls.where((call) => call.contains('all episodes')),
      isEmpty,
    );

    await tester.tap(button('player.play'));
    await tester.pumpAndSettle();

    expect(engine().calls, contains('open /play/arrival/session-2 at 0'));
  });

  testWidgets(
    "closing a session the server converts ends the conversion, once the server heard it stopped",
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await pick(tester, commentaryRow);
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

  /// Plays for [seconds], one after the other, in which the device drops [dropped] frames each,
  /// of 24.
  Future<void> watch(
    WidgetTester tester,
    int seconds, {
    int dropped = 12,
  }) async {
    engine()
      ..frameCount ??= const FrameCount(dropped: 0, perSecond: 24)
      ..droppedEachAsk = dropped;
    for (var second = 0; second < seconds; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  // The first count only says where the frames dropped start.
  const slowSeconds = SlowPlayback.seconds + 1;

  /// Plays Arrival at 5030 seconds on a device too slow for it, until the offer shows.
  Future<void> playTooSlow(WidgetTester tester) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);
    engine().at(const Duration(seconds: 5030));
    await watch(tester, slowSeconds);
    expect(text('player.slow'), findsOneWidget);
  }

  testWidgets('a device too slow for the video for five seconds is offered a conversion, also '
      'with the controls hidden; one that keeps up is not', (tester) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);

    await watch(tester, 20, dropped: 2);
    expect(controlsShown(tester), isFalse);
    expect(text('player.slow'), findsNothing);

    await watch(tester, SlowPlayback.seconds - 1);
    expect(text('player.slow'), findsNothing);

    await watch(tester, 1);
    expect(controlsShown(tester), isFalse);
    expect(text('player.slow'), findsOneWidget);
    expect(playbacksAsked(), hasLength(1));
  });

  testWidgets(
    'Play converted goes on at the same place with the same tracks in a session the '
    'server converts, Info says why, and Original in the menu goes back',
    (tester) async {
      await openArrival(tester);
      await play(tester);
      await load(tester);
      await pick(tester, germanRow);
      await pick(tester, englishTextRow);
      engine().at(const Duration(seconds: 5030));
      await watch(tester, slowSeconds);
      engine().calls.clear();

      await tester.tap(text('player.slow_convert'));
      await tester.pumpAndSettle();

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=null audio=2 subtitle=4 '
        'source=source-arrival start=5030 convert',
      );
      expect(engine().calls.first, 'open /play/arrival/session-2 at 5030');
      expect(text('player.slow'), findsNothing);

      await load(tester);
      await watch(tester, slowSeconds * 2);
      expect(text('player.slow'), findsNothing);

      await tester.tap(find.byType(PlayerControls));
      await tester.pumpAndSettle();
      await openInfo(tester);
      expect(text('player.info_converted'), findsOneWidget);
      expect(text('player.reason_slow'), findsOneWidget);
      await closePanel(tester);

      final original = english.text('player.quality_original');
      expect(await ticked(tester, 'player.quality', original), isFalse);
      await choose(tester, 'player.quality', original);

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=null audio=2 subtitle=4 '
        'source=source-arrival start=5030',
      );
      expect(await ticked(tester, 'player.quality', original), isTrue);
    },
  );

  testWidgets(
    'another track keeps the conversion; a player opened anew plays the file as it is',
    (tester) async {
      await playTooSlow(tester);
      await tester.tap(text('player.slow_convert'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PlayerControls));
      await tester.pumpAndSettle();
      await pick(tester, commentaryRow);

      expect(playbacksAsked().last, contains('audio=3'));
      expect(playbacksAsked().last, endsWith(' convert'));

      await close(tester);
      await play(tester);

      expect(playbacksAsked().last, isNot(contains('convert')));
    },
  );

  testWidgets('Keep as it is plays on without a new session and is not asked again, also after a '
      'new session', (tester) async {
    await playTooSlow(tester);
    engine().calls.clear();

    await tester.tap(text('player.slow_keep'));
    await tester.pump();

    expect(text('player.slow'), findsNothing);
    await watch(tester, slowSeconds * 2);
    expect(text('player.slow'), findsNothing);
    expect(engine().calls, isEmpty);
    expect(playbacksAsked(), hasLength(1));

    await tester.tap(find.byType(PlayerControls));
    await tester.pumpAndSettle();
    await choose(tester, 'player.quality', mbps(8));
    await load(tester);
    await watch(tester, slowSeconds * 2);

    expect(playbacksAsked(), hasLength(2));
    expect(text('player.slow'), findsNothing);
  });

  group('a server that says for each film whether it converts it', () {
    PlaybackVersion version(int? bitrate) => PlaybackVersion(
      id: 'only',
      file: MediaFile(bitrate: bitrate),
    );

    Future<List<String>> qualities(WidgetTester tester) async {
      await openSubmenu(tester, 'player.quality');
      return [
        for (final choice in tester.widgetList<RadioMenuButton<int>>(
          find.byType(RadioMenuButton<int>),
        ))
          (choice.child! as Text).data!,
      ];
    }

    testWidgets('offers only qualities below the file’s own', (tester) async {
      adapters.contentOf('a')
        ..convertsItem = true
        ..versions['arrival'] = [version(7900000)];
      await openArrival(tester);
      await play(tester);

      expect(await qualities(tester), [
        english.text('player.quality_original'),
        mbps(4),
        mbps(2),
        mbps(1),
      ]);
    });

    testWidgets('offers every quality of a file whose bitrate nobody knows', (
      tester,
    ) async {
      adapters.contentOf('a')
        ..convertsItem = true
        ..versions['arrival'] = [version(null)];
      await openArrival(tester);
      await play(tester);

      expect(await qualities(tester), hasLength(7));
    });

    testWidgets('a cap above the film’s own bitrate leaves it at Original', (
      tester,
    ) async {
      adapters.contentOf('a')
        ..convertsItem = true
        ..versions['arrival'] = [version(7900000)];
      await openArrival(tester);
      mediaServersOf(tester).maxBitrate = 20000000;
      await play(tester);

      expect(
        await ticked(
          tester,
          'player.quality',
          english.text('player.quality_original'),
        ),
        isTrue,
      );
    });

    testWidgets('offers no quality for a film it does not convert, and says so '
        'when the device is too slow', (tester) async {
      adapters.contentOf('a').convertsItem = false;
      await openArrival(tester);
      await play(tester);
      await load(tester);

      await tester.tap(button('player.more'));
      await tester.pumpAndSettle();
      expect(text('player.quality'), findsNothing);
      await tester.tap(button('player.more'));
      await tester.pumpAndSettle();

      await watch(tester, slowSeconds);
      expect(text('player.slow_convert'), findsNothing);
      expect(text('player.slow_refused'), findsOneWidget);
    });
  });

  group('a converted stream', () {
    const stream = '/play/arrival/session-1';
    String fetching(String path) => 'fetch session-1 GET $path range=null';

    Future<void> playConverted(WidgetTester tester) async {
      await openArrival(tester);
      mediaServersOf(tester).maxBitrate = 4000000;
      await play(tester);
      await load(tester);
      engine().calls.clear();
    }

    testWidgets('that breaks off stops the player with the server’s reason, and Try again goes on from '
        'there', (tester) async {
      await playConverted(tester);
      engine().at(const Duration(seconds: 5100));
      await tester.pump();
      const part = '/play/arrival/parts/9.m4s';
      adapters.contentOf('a').failures[fetching(part)] = const ApiException(
        409,
        'too_many_conversions',
      );

      await expectLater(
        engine().fetch!('GET', part),
        throwsA(isA<ApiException>()),
      );
      await tester.pumpAndSettle();

      expect(text('errors.too_many_conversions'), findsOneWidget);
      expect(engine().calls, contains('pause'));
      expect(reports().last, 'a stop session-1');

      await tester.tap(text('player.retry'));
      await tester.pumpAndSettle();
      expect(playbacksAsked().last, contains('bitrate=4000000'));
      expect(playbacksAsked().last, contains('start=5100'));
      expect(text('errors.too_many_conversions'), findsNothing);
    });

    testWidgets('that is gone from the server is a video that did not play', (
      tester,
    ) async {
      await playConverted(tester);
      adapters.contentOf('a').failures[fetching(stream)] = const ApiException(
        404,
        'not_found',
      );

      await expectLater(
        engine().fetch!('GET', stream),
        throwsA(isA<ApiException>()),
      );
      await tester.pumpAndSettle();

      expect(text('player.failed'), findsOneWidget);
    });

    testWidgets('plays on without a subtitle file that does not come, and when the player itself dropped '
        'the request', (tester) async {
      await playConverted(tester);
      const refused = ApiException(502, 'conversion_failed');
      const file = '/Videos/arrival/5/Stream.srt';
      adapters.contentOf('a').failures
        ..[fetching(file)] = refused
        ..[fetching(stream)] = refused;

      await expectLater(
        engine().fetch!('GET', file),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        engine().fetch!('GET', stream, abort: Future.value()),
        throwsA(isA<ApiException>()),
      );
      await tester.pumpAndSettle();

      expect(text('errors.conversion_failed'), findsNothing);
      expect(engine().calls, isNot(contains('pause')));
    });
  });

  testWidgets('a server that never converts is not offered for it: the player says so at once, '
      'until OK, and not again', (tester) async {
    adapters.contentOf('a').converts = false;
    await openArrival(tester);
    await play(tester);
    await load(tester);

    await watch(tester, slowSeconds);
    expect(text('player.slow'), findsNothing);
    expect(text('player.slow_convert'), findsNothing);
    expect(text('player.slow_refused'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await watch(tester, slowSeconds * 2);
    expect(text('player.slow_refused'), findsNothing);
    expect(playbacksAsked(), hasLength(1));
  });

  testWidgets("a server that doesn't convert plays the file on from the same place, which the "
      'player says until OK, and is not asked again', (tester) async {
    adapters.contentOf('a').refusesConversion = true;
    await playTooSlow(tester);

    await tester.tap(text('player.slow_convert'));
    await tester.pumpAndSettle();

    expect(playbacksAsked().sublist(1), [
      'a playback arrival bitrate=null audio=1 subtitle=null '
          'source=source-arrival start=5030 convert',
      'a playback arrival bitrate=null audio=1 subtitle=null '
          'source=source-arrival start=5030',
    ]);
    expect(engine().calls, contains('open /play/arrival/session-2 at 5030'));
    expect(text('player.refused'), findsNothing);
    expect(text('player.slow_refused'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(text('player.slow_refused'), findsNothing);

    await load(tester);
    await watch(tester, slowSeconds * 2);
    expect(text('player.slow'), findsNothing);
  });

  testWidgets(
    'Try again after a conversion that broke off plays the file as it is',
    (tester) async {
      await playTooSlow(tester);
      await tester.tap(text('player.slow_convert'));
      await tester.pumpAndSettle();
      engine().fail();
      await tester.pumpAndSettle();

      await tester.tap(text('player.retry'));
      await tester.pumpAndSettle();

      expect(
        playbacksAsked().last,
        'a playback arrival bitrate=null audio=1 subtitle=null '
        'source=source-arrival start=5030',
      );
      expect(engine().calls, contains('open /play/arrival/session-3 at 5030'));
    },
  );

  testWidgets('frames dropped while paused, waiting for data, sped up or out of sight offer '
      'nothing', (tester) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);

    await engine().pause();
    await watch(tester, slowSeconds * 2);
    expect(text('player.slow'), findsNothing);
    await engine().play();

    engine().buffer(waiting: true);
    await watch(tester, slowSeconds * 2);
    expect(text('player.slow'), findsNothing);
    engine().buffer(waiting: false);

    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await watch(tester, slowSeconds * 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(text('player.slow'), findsNothing);

    if (!controlsShown(tester)) {
      await tester.tap(find.byType(PlayerControls));
      await tester.pumpAndSettle();
    }
    await choose(tester, 'player.speed', '1.5×');
    await watch(tester, slowSeconds * 2);
    expect(text('player.slow'), findsNothing);

    await tester.tap(find.byType(PlayerControls));
    await tester.pumpAndSettle();
    await choose(tester, 'player.speed', '0.5×');
    await watch(tester, slowSeconds);
    expect(text('player.slow'), findsOneWidget);
  });

  testWidgets('a jump starts the count over', (tester) async {
    await openArrival(tester);
    await play(tester);
    await load(tester);
    await watch(tester, SlowPlayback.seconds);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await watch(tester, SlowPlayback.seconds);
    expect(text('player.slow'), findsNothing);

    await watch(tester, 1);
    expect(text('player.slow'), findsOneWidget);
  });

  testWidgets('on a phone held sideways the offer covers neither the bar, the play button nor '
      'Skip', (tester) async {
    await openArrival(tester);
    tester.view.physicalSize = const Size(667, 375);
    await tester.pumpAndSettle();
    await tester.ensureVisible(text('media.play_from_start'));
    await tester.pumpAndSettle();
    await play(tester, resume: false);
    await load(tester);
    engine().at(const Duration(seconds: 40));
    await watch(tester, slowSeconds);
    if (!controlsShown(tester)) {
      await tester.tapAt(const Offset(20, 200));
      await tester.pumpAndSettle();
    }

    final card = tester.getRect(
      find.descendant(
        of: find.byType(SlowNoticeCard),
        matching: find.byType(Card),
      ),
    );
    for (final other in [
      find.byTooltip('Back'),
      button('player.more'),
      button('player.pause'),
      text('player.skip_intro'),
    ]) {
      expect(card.overlaps(tester.getRect(other)), isFalse, reason: '$other');
    }
  });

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
