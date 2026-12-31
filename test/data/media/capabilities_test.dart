import 'dart:convert';

import 'package:bookserver/data/media/capabilities.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const small = PlayerCapabilities(
    containers: ['mkv', 'mp4'],
    videoCodecs: ['h264', 'hevc'],
    audioCodecs: ['aac', 'ac3'],
    textSubtitles: ['subrip', 'ass', 'mov_text'],
  );

  test("Jellyfin's device profile plays what the capabilities list as it is, streams the rest "
      'over HLS, keeps text subtitles in the stream and takes them as files too — all but '
      "MP4's own, which no file holds", () {
    expect(jellyfinDeviceProfile(small, maxBitrate: 8000000), {
      'MaxStreamingBitrate': 8000000,
      'MaxStaticBitrate': 8000000,
      'DirectPlayProfiles': [
        {
          'Type': 'Video',
          'Container': 'mkv,mp4',
          'VideoCodec': 'h264,hevc',
          'AudioCodec': 'aac,ac3',
        },
      ],
      'TranscodingProfiles': [
        {
          'Type': 'Video',
          'Container': 'ts',
          'Protocol': 'hls',
          'Context': 'Streaming',
          'VideoCodec': 'h264',
          'AudioCodec': 'aac,mp3,ac3,eac3',
        },
      ],
      'SubtitleProfiles': [
        {'Format': 'subrip', 'Method': 'Embed'},
        {'Format': 'ass', 'Method': 'Embed'},
        {'Format': 'mov_text', 'Method': 'Embed'},
        {'Format': 'subrip', 'Method': 'External'},
        {'Format': 'ass', 'Method': 'External'},
      ],
    });
  });

  test('image subtitles play from inside the file only: one in a file of its own is burned in', () {
    const pictures = PlayerCapabilities(
      containers: ['mkv'],
      videoCodecs: ['h264'],
      audioCodecs: ['aac'],
      textSubtitles: ['subrip'],
      imageSubtitles: ['pgssub'],
    );

    expect(jellyfinDeviceProfile(pictures, maxBitrate: 1)['SubtitleProfiles'], [
      {'Format': 'subrip', 'Method': 'Embed'},
      {'Format': 'pgssub', 'Method': 'Embed'},
      {'Format': 'subrip', 'Method': 'External'},
    ]);
  });

  test(
    'a widest picture limits every video codec, and changes nothing else',
    () {
      final limited = jellyfinDeviceProfile(
        small,
        maxBitrate: 8000000,
        maxWidth: 1920,
      );

      expect(limited.remove('CodecProfiles'), [
        {
          'Type': 'Video',
          'Conditions': [
            {
              'Condition': 'LessThanEqual',
              'Property': 'Width',
              'Value': '1920',
              'IsRequired': false,
            },
          ],
        },
      ]);
      expect(limited, jellyfinDeviceProfile(small, maxBitrate: 8000000));
    },
  );

  test('the profile is JSON as it is', () {
    for (final platform in TargetPlatform.values) {
      final profile = jellyfinDeviceProfile(
        capabilitiesFor(platform),
        maxBitrate: 120000000,
      );

      expect(jsonDecode(jsonEncode(profile)), profile);
    }
  });

  test("a bitrate Jellyfin's 32-bit field can't hold, or none, is refused", () {
    for (final bitrate in [0, -1, 0x80000000]) {
      expect(
        () => jellyfinDeviceProfile(small, maxBitrate: bitrate),
        throwsRangeError,
        reason: '$bitrate',
      );
    }
    expect(
      jellyfinDeviceProfile(small, maxBitrate: 0x7fffffff)['MaxStaticBitrate'],
      0x7fffffff,
    );
  });

  test("VC-1, TrueHD and image subtitles play on Apple's devices only, whose build alone has "
      'them all; the rest plays everywhere', () {
    final android = capabilitiesFor(TargetPlatform.android);
    for (final platform in TargetPlatform.values) {
      final here = capabilitiesFor(platform);
      final apple =
          platform == TargetPlatform.macOS || platform == TargetPlatform.iOS;

      expect(here.containers, android.containers);
      expect(here.textSubtitles, android.textSubtitles);
      expect(here.videoCodecs, [
        ...android.videoCodecs,
        if (apple) 'vc1',
      ], reason: '$platform');
      expect(here.audioCodecs, [
        ...android.audioCodecs,
        if (apple) ...['truehd', 'mlp'],
      ], reason: '$platform');
      expect(
        here.imageSubtitles,
        apple ? ['pgssub', 'dvdsub', 'dvbsub'] : isEmpty,
        reason: '$platform',
      );
    }
    expect(
      [
        ...android.videoCodecs,
        ...android.audioCodecs,
        ...android.textSubtitles,
      ],
      isNot(
        anyOf(
          contains('vc1'),
          contains('truehd'),
          contains('mlp'),
          contains('pgssub'),
        ),
      ),
    );
  });

  test('every name stands alone in its list: Jellyfin splits on commas without trimming', () {
    for (final platform in TargetPlatform.values) {
      final here = capabilitiesFor(platform);
      for (final names in [
        here.containers,
        here.videoCodecs,
        here.audioCodecs,
        here.subtitlesInside,
      ]) {
        expect(names, everyElement(matches(RegExp(r'^[a-z0-9_]+$'))));
        expect(
          names.toSet().length,
          names.length,
          reason: 'none twice in $names',
        );
      }
    }
  });
}
