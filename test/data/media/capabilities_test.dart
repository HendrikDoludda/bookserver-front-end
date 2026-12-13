import 'dart:convert';

import 'package:bookserver/data/media/capabilities.dart';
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

  test('the profile is JSON as it is', () {
    final profile = jellyfinDeviceProfile(
      playerCapabilities,
      maxBitrate: 120000000,
    );

    expect(jsonDecode(jsonEncode(profile)), profile);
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

  test('the player claims nothing a shipped build lacks: no VC-1, no TrueHD, no image '
      'subtitles', () {
    final names = [
      ...playerCapabilities.videoCodecs,
      ...playerCapabilities.audioCodecs,
      ...playerCapabilities.textSubtitles,
    ];

    expect(
      names,
      isNot(
        anyOf(
          contains('vc1'),
          contains('truehd'),
          contains('mlp'),
          contains('pgssub'),
          contains('dvdsub'),
          contains('dvbsub'),
        ),
      ),
    );
  });

  test('every name stands alone in its list: Jellyfin splits on commas without trimming', () {
    for (final names in [
      playerCapabilities.containers,
      playerCapabilities.videoCodecs,
      playerCapabilities.audioCodecs,
      playerCapabilities.textSubtitles,
    ]) {
      expect(names, everyElement(matches(RegExp(r'^[a-z0-9_]+$'))));
      expect(
        names.toSet().length,
        names.length,
        reason: 'none twice in $names',
      );
    }
  });
}
