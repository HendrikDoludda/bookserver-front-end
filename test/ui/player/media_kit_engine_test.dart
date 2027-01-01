import 'dart:async';

import 'package:bookserver/data/media/loopback_proxy.dart';
import 'package:bookserver/ui/player/media_kit_engine.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:bookserver/ui/player/video_surface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart' as kit;
import 'package:media_kit_hdr/media_kit_hdr.dart';

import '../../support/fake_hdr.dart';

void main() {
  const length = Duration(minutes: 90);

  late List<String> calls;
  late FakePlatformPlayer platform;
  late FakeHdrController hdr;
  late MediaKitEngine engine;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    calls = [];
    platform = FakePlatformPlayer(calls);
    final player = kit.Player(platformPlayer: platform);
    hdr = FakeHdrController(player, calls);
    engine = MediaKitEngine.on(
      player,
      VideoSurface(
        player,
        eligibility: () async => const HdrEligibility(eligible: true),
        makeHdr: (_) => hdr,
        makeTexture: (_) {
          calls.add('texture');
          return (controls) => const SizedBox();
        },
      ),
    );
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<http.StreamedResponse> fetch(
    String method,
    String path, {
    String? range,
    Future<void>? abort,
  }) async => http.StreamedResponse(const Stream.empty(), 200);
  final PlayerFetch fetches = fetch;

  // Lets the calls already on their way through, none of which waits for a clock.
  Future<void> settle() => pumpEventQueue();

  test(
    'a minute is read ahead, in less memory on a phone than on a computer',
    () {
      Map<String, String> settingsOn(TargetPlatform platform) {
        debugDefaultTargetPlatformOverride = platform;
        return MediaKitEngine.bufferSettings();
      }

      for (final platform in TargetPlatform.values) {
        final phone =
            platform == TargetPlatform.iOS ||
            platform == TargetPlatform.android;
        expect(settingsOn(platform), {
          'cache-secs': '60',
          'demuxer-max-bytes': phone ? '67108864' : '157286400',
        }, reason: '$platform');
      }
    },
  );

  test('a stream opens only once the surface is attached', () async {
    await engine.open('/film', fetches, start: const Duration(seconds: 90));

    expect(calls, ['attach', 'open at 90']);
    await engine.dispose();
  });

  test('a stream the surface shows is opened once', () async {
    await engine.open('/film', fetches);
    platform.load(length);
    await settle();

    expect(calls, ['attach', 'open at 0', 'check']);
    expect(engine.status.value.length, length);
    await engine.dispose();
  });

  test(
    'a stream the surface doesn\'t show opens again in the texture, where it '
    'was and with its tracks',
    () async {
      hdr
        ..starts = [HdrOutputStart.failed]
        ..checking = Completer();
      await engine.open('/film', fetches, start: const Duration(seconds: 90));
      platform.load(length);
      await engine.audio(2);
      await engine.subtitle(3);
      platform.at(const Duration(seconds: 95));
      await settle();
      final first = platform.url;
      calls.clear();

      hdr.checking!.complete();
      await settle();
      expect(calls, ['detach', 'texture', 'open at 95']);
      expect(platform.url, first);

      platform.load(length);
      await settle();
      expect(calls, [
        'detach',
        'texture',
        'open at 95',
        'audio 2',
        'subtitle 3',
      ]);
      await engine.dispose();
    },
  );

  test(
    'a stream without sound, which ends as the surface lets go, plays on and '
    'is never said to have finished',
    () async {
      hdr
        ..starts = [HdrOutputStart.failed]
        ..onDetach = () {
          platform.end();
          return settle();
        };
      final finished = <bool>[];
      engine.status.addListener(
        () => finished.add(engine.status.value.completed),
      );
      await engine.open('/film', fetches, start: const Duration(seconds: 90));
      platform.load(length);
      await settle();
      await settle();

      expect(calls.last, 'open at 90');
      expect(finished, everyElement(isFalse));
      await engine.dispose();
    },
  );

  test('paused, it stays paused when it opens again', () async {
    hdr
      ..starts = [HdrOutputStart.failed]
      ..checking = Completer();
    await engine.open('/film', fetches);
    platform.load(length);
    await settle();
    await engine.pause();
    await settle();

    hdr.checking!.complete();
    await settle();

    expect(calls.last, 'open at 0 paused');
    await engine.dispose();
  });

  test('a stream another took the place of is not opened again', () async {
    hdr
      ..starts = [HdrOutputStart.failed]
      ..checking = Completer();
    await engine.open('/film', fetches);
    platform.load(length);
    await settle();
    await engine.open('/other', fetches, start: const Duration(seconds: 5));
    final other = platform.url;

    hdr.checking!.complete();
    await settle();

    expect(calls.where((call) => call.startsWith('open')), [
      'open at 0',
      'open at 5',
    ]);
    expect(platform.url, other);
    await engine.dispose();
  });

  test('the offsets and what decodes go through the surface, never through '
      'media_kit on the main thread', () async {
    await engine.open('/film', fetches);
    platform
      ..load(length)
      ..showsVideo(width: 3840, height: 2160);
    await settle();
    hdr.properties.addAll({
      'current-tracks/video/codec': 'hevc',
      'hwdec-current': 'videotoolbox',
    });
    calls.clear();

    await engine.setAudioDelay(const Duration(milliseconds: 300));
    await engine.setSubtitleDelay(const Duration(milliseconds: -1500));
    final info = (await engine.info())!;

    expect(calls, ['set audio-delay 0.300', 'set sub-delay -1.500']);
    expect((info.width, info.height), (3840, 2160));
    expect((info.codec, info.hardware), ('hevc', 'videotoolbox'));

    hdr.properties['hwdec-current'] = 'no';
    expect((await engine.info())!.hardware, isNull);
    await engine.dispose();
  });

  test('the frames dropped and the frame rate come through the surface; without a count there is '
      'nothing to say, and nothing is asked once disposed', () async {
    await engine.open('/film', fetches);
    expect(await engine.frames(), isNull);

    hdr.properties['frame-drop-count'] = '12';
    var frames = (await engine.frames())!;
    expect((frames.dropped, frames.perSecond), (12, null));

    hdr.properties['estimated-vf-fps'] = '23.976024';
    frames = (await engine.frames())!;
    expect((frames.dropped, frames.perSecond), (12, 23.976024));

    await engine.dispose();
    expect(await engine.frames(), isNull);
  });

  group('how the picture gets to the display:', () {
    Future<DisplayOutput?> shown({
      required String? source,
      String? target,
      double? headroom = 16,
    }) async {
      await engine.open('/film', fetches);
      platform
        ..load(length)
        ..showsVideo(width: 3840, height: 2160, gamma: source);
      await settle();
      hdr.headroom = headroom;
      if (target != null) {
        hdr.properties['video-target-params/gamma'] = target;
      }
      final display = (await engine.info())!.display;
      await engine.dispose();
      return display;
    }

    for (final source in ['pq', 'hlg']) {
      test('$source as HDR on a display that shows it', () async {
        expect(await shown(source: source, target: 'pq'), DisplayOutput.hdr);
      });
    }

    test('converted on a display no brighter than SDR, though libmpv puts out '
        'HDR', () async {
      expect(
        await shown(source: 'pq', target: 'pq', headroom: 1),
        DisplayOutput.converted,
      );
    });

    test('converted when libmpv puts out SDR', () async {
      expect(
        await shown(source: 'pq', target: 'bt.1886'),
        DisplayOutput.converted,
      );
    });

    test('converted in the texture', () async {
      hdr.starts = [HdrOutputStart.failed];

      expect(await shown(source: 'hlg', target: 'pq'), DisplayOutput.converted);
    });

    test('an SDR video as SDR, on an HDR display too', () async {
      expect(
        await shown(source: 'bt.1886', target: 'bt.1886'),
        DisplayOutput.sdr,
      );
    });

    test('unknown before the first picture', () async {
      expect(await shown(source: null, target: 'pq'), isNull);
    });

    test('unknown where the system says nothing about the display', () async {
      expect(await shown(source: 'pq', target: 'pq', headroom: null), isNull);
    });
  });

  test(
    'the surface lets the player go before the player is disposed',
    () async {
      await engine.open('/film', fetches);
      calls.clear();

      await engine.dispose();

      expect(calls, ['detach', 'player disposed']);
    },
  );
}
