import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:bookserver/ui/player/video_surface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' as kit;
import 'package:media_kit_hdr/media_kit_hdr.dart';

import '../../support/fake_hdr.dart';

void main() {
  const apple = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.iOS,
  });
  const others = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.linux,
    TargetPlatform.windows,
  });
  const texture = Key('texture');

  const window = MethodChannel('com.alexmercerind/media_kit_video');

  late List<String> calls;
  late FakeHdrController hdr;

  setUp(() => calls = []);

  VideoSurface surface({
    bool eligible = true,
    HdrAttachResult attaches = HdrAttachResult.attached,
    List<HdrOutputStart> starts = const [HdrOutputStart.started],
  }) {
    final player = kit.Player(platformPlayer: FakePlatformPlayer(calls));
    hdr = FakeHdrController(player, calls)
      ..attaches = attaches
      ..starts = [...starts];
    return VideoSurface(
      player,
      eligibility: () async {
        calls.add('asked');
        return HdrEligibility(eligible: eligible);
      },
      makeHdr: (_) => hdr,
      makeTexture: (_) {
        calls.add('texture');
        return (controls) =>
            KeyedSubtree(key: texture, child: controls(const _NoView()));
      },
    );
  }

  Future<void> show(WidgetTester tester, VideoSurface surface) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(window, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      messenger.setMockMethodCallHandler(window, null);
    });
    await tester.pumpWidget(
      MaterialApp(home: surface.view((view) => _Controls(view))),
    );
    await surface.ready;
    await tester.pump();
  }

  testWidgets(
    'image subtitles are asked for only where libmpv draws the subtitles',
    (tester) async {
      expect(
        capabilitiesFor(defaultTargetPlatform).imageSubtitles.isNotEmpty,
        VideoSurface.hdrBuilds,
      );
    },
    variant: TargetPlatformVariant.all(),
  );

  testWidgets('outside Apple the texture is there at once, and the HDR plugin '
      'is never asked', (tester) async {
    final shown = surface();
    await tester.pumpWidget(
      MaterialApp(home: shown.view((view) => _Controls(view))),
    );

    expect(calls, ['texture']);
    expect(find.byKey(texture), findsOneWidget);
    expect(shown.hdr, isNull);
    expect(await shown.failedToStart(), isFalse);
  }, variant: others);

  testWidgets(
    'on Apple the picture is in the HDR surface, under the controls',
    (tester) async {
      final shown = surface();
      await show(tester, shown);

      expect(calls, ['asked', 'attach']);
      expect(shown.hdr, hdr);
      expect(find.byType(HdrVideo), findsOneWidget);
      expect(find.byType(_Controls), findsOneWidget);
      expect(find.byKey(texture), findsNothing);
    },
    variant: apple,
  );

  testWidgets('a device that can\'t host the HDR surface gets the texture', (
    tester,
  ) async {
    final shown = surface(eligible: false);
    await show(tester, shown);

    expect(calls, ['asked', 'texture']);
    expect(shown.hdr, isNull);
    expect(find.byKey(texture), findsOneWidget);
  }, variant: apple);

  testWidgets('a surface that doesn\'t attach is let go before the texture '
      'takes its place', (tester) async {
    for (final attaches in [
      HdrAttachResult.refused,
      HdrAttachResult.unavailable,
      HdrAttachResult.lost,
    ]) {
      calls.clear();
      final shown = surface(attaches: attaches);
      await show(tester, shown);

      expect(calls, [
        'asked',
        'attach',
        'detach',
        'texture',
      ], reason: '$attaches');
      expect(shown.hdr, isNull);
      expect(find.byKey(texture), findsOneWidget);
      expect(find.byType(HdrVideo), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  }, variant: apple);

  testWidgets('a surface that shows nothing of the stream gives way to the '
      'texture', (tester) async {
    for (final start in [HdrOutputStart.failed, HdrOutputStart.lost]) {
      calls.clear();
      final shown = surface(starts: [start]);
      await show(tester, shown);

      expect(await shown.failedToStart(), isTrue, reason: '$start');
      await shown.useTexture();
      await tester.pump();

      expect(calls, ['asked', 'attach', 'check', 'detach', 'texture']);
      expect(find.byKey(texture), findsOneWidget);
      expect(await shown.failedToStart(), isFalse);
      await tester.pumpWidget(const SizedBox());
    }
  }, variant: apple);

  testWidgets('a surface that is only slow is asked again, and not once it has '
      'started', (tester) async {
    final shown = surface(
      starts: [
        HdrOutputStart.timedOut,
        HdrOutputStart.timedOut,
        HdrOutputStart.started,
      ],
    );
    await show(tester, shown);

    expect(await shown.failedToStart(), isFalse);
    expect(await shown.failedToStart(), isFalse);
    expect(calls.where((call) => call == 'check'), hasLength(3));
    expect(shown.hdr, hdr);
  }, variant: apple);

  testWidgets('a surface that never answers keeps the picture', (tester) async {
    final shown = surface(starts: [HdrOutputStart.timedOut]);
    await show(tester, shown);

    expect(await shown.failedToStart(), isFalse);
    expect(calls.where((call) => call == 'check'), hasLength(5));
    expect(shown.hdr, hdr);
  }, variant: apple);

  testWidgets(
    'full screen leaves the surface and the controls where they are',
    (tester) async {
      final shown = surface();
      await show(tester, shown);
      final video = tester.element(find.byType(HdrVideo));
      final controls = tester.state(find.byType(_Controls));

      await tester.tap(find.text('window'));
      await tester.pump();
      expect(find.text('full screen'), findsOneWidget);
      expect(calls.last, 'Utils.EnterNativeFullscreen');

      await tester.tap(find.text('full screen'));
      await tester.pump();
      expect(find.text('window'), findsOneWidget);
      expect(calls.last, 'Utils.ExitNativeFullscreen');
      expect(tester.element(find.byType(HdrVideo)), same(video));
      expect(tester.state(find.byType(_Controls)), same(controls));
    },
    variant: apple,
  );

  testWidgets(
    'closed in full screen, it leaves full screen and lets the player '
    'go',
    (tester) async {
      final shown = surface();
      await show(tester, shown);
      await tester.tap(find.text('window'));
      await tester.pump();

      await shown.close();
      await tester.pump();

      expect(find.text('window'), findsOneWidget);
      expect(calls.sublist(calls.length - 2), [
        'Utils.ExitNativeFullscreen',
        'detach',
      ]);
    },
    variant: apple,
  );
}

class _Controls extends StatefulWidget {
  const _Controls(this.view);

  final VideoView view;

  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => widget.view.toggleFullscreen(context),
    child: Text(widget.view.isFullscreen(context) ? 'full screen' : 'window'),
  );
}

class _NoView implements VideoView {
  const _NoView();

  @override
  bool isFullscreen(BuildContext context) => false;

  @override
  Future<void> toggleFullscreen(BuildContext context) async {}
}
