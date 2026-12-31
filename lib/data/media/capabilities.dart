import 'package:flutter/foundation.dart';

/// What the player plays as the file is, so a media server sends it unchanged: the containers, as
/// Jellyfin names them, and the codecs, as FFmpeg does.
class PlayerCapabilities {
  const PlayerCapabilities({
    required this.containers,
    required this.videoCodecs,
    required this.audioCodecs,
    required this.textSubtitles,
    this.imageSubtitles = const [],
  });

  final List<String> containers;
  final List<String> videoCodecs;
  final List<String> audioCodecs;
  final List<String> textSubtitles;

  /// The subtitle formats that are pictures, which the player shows only from inside the file.
  final List<String> imageSubtitles;

  /// The subtitle formats the player shows from inside the file.
  List<String> get subtitlesInside => [...textSubtitles, ...imageSubtitles];

  /// The subtitle formats the player loads from a file beside the stream.
  List<String> get subtitleFiles =>
      textSubtitles.where((format) => format != 'mov_text').toList();
}

// What media_kit's builds for Android and Windows, and the app's own for macOS and iOS, all decode;
// Linux's libmpv, the system's own, decodes more.
const _containers = [
  'mkv',
  'webm',
  'mp4',
  'm4v',
  'mov',
  '3gp',
  'ts',
  'm2ts',
  'avi',
  'asf',
  'wmv',
  'mpeg',
  'mpg',
  'flv',
  'ogg',
];
const _videoCodecs = [
  'h264',
  'hevc',
  'av1',
  'vp8',
  'vp9',
  'mpeg1video',
  'mpeg2video',
  'mpeg4',
  'msmpeg4v2',
  'msmpeg4v3',
  'h263',
  'theora',
  'wmv1',
  'wmv2',
  'wmv3',
];
const _audioCodecs = [
  'aac',
  'aac_latm',
  'mp3',
  'mp2',
  'ac3',
  'eac3',
  'dts',
  'dca',
  'flac',
  'alac',
  'opus',
  'vorbis',
  'pcm_s16le',
  'pcm_s24le',
  'wmav1',
  'wmav2',
];
const _textSubtitles = ['subrip', 'ass', 'ssa', 'webvtt', 'mov_text'];

/// What the player plays as it is on [platform]; a server converts the rest.
PlayerCapabilities capabilitiesFor(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.macOS || TargetPlatform.iOS => const PlayerCapabilities(
        containers: _containers,
        videoCodecs: [..._videoCodecs, 'vc1'],
        audioCodecs: [..._audioCodecs, 'truehd', 'mlp'],
        textSubtitles: _textSubtitles,
        imageSubtitles: ['pgssub', 'dvdsub', 'dvbsub'],
      ),
      _ => const PlayerCapabilities(
        containers: _containers,
        videoCodecs: _videoCodecs,
        audioCodecs: _audioCodecs,
        textSubtitles: _textSubtitles,
      ),
    };

/// The widest picture, and the most bits a second, of a video converted for a device that decodes
/// the file too slowly: 1080p, which nearly any device decodes in hardware.
const convertedWidth = 1920;
const convertedBitrate = 20000000;

/// [capabilities] as the device profile Jellyfin's `PlaybackInfo` takes: what they list plays as it
/// is up to [maxBitrate] bits a second and [maxWidth] pixels across, the rest comes as an HLS
/// stream; subtitles the player shows stay in the file played, else text comes as files of its own;
/// any other subtitle Jellyfin burns into the picture.
Map<String, Object?> jellyfinDeviceProfile(
  PlayerCapabilities capabilities, {
  required int maxBitrate,
  int? maxWidth,
}) {
  // Jellyfin keeps both bitrates as 32-bit integers.
  RangeError.checkValueInInterval(maxBitrate, 1, 0x7fffffff, 'maxBitrate');
  return {
    'MaxStreamingBitrate': maxBitrate,
    'MaxStaticBitrate': maxBitrate,
    'DirectPlayProfiles': [
      {
        'Type': 'Video',
        'Container': capabilities.containers.join(','),
        'VideoCodec': capabilities.videoCodecs.join(','),
        'AudioCodec': capabilities.audioCodecs.join(','),
      },
    ],
    'TranscodingProfiles': [
      // The audio codecs are those Jellyfin streams in MPEG-TS (`_supportedHlsAudioCodecsTs`).
      {
        'Type': 'Video',
        'Container': 'ts',
        'Protocol': 'hls',
        'Context': 'Streaming',
        'VideoCodec': 'h264',
        'AudioCodec': 'aac,mp3,ac3,eac3',
      },
    ],
    if (maxWidth != null)
      'CodecProfiles': [
        {
          'Type': 'Video',
          'Conditions': [
            {
              'Condition': 'LessThanEqual',
              'Property': 'Width',
              'Value': '$maxWidth',
              'IsRequired': false,
            },
          ],
        },
      ],
    'SubtitleProfiles': [
      for (final format in capabilities.subtitlesInside)
        {'Format': format, 'Method': 'Embed'},
      // Without these, a subtitle file beside the video, or one in an HLS stream, is burned in.
      for (final format in capabilities.subtitleFiles)
        {'Format': format, 'Method': 'External'},
    ],
  };
}
