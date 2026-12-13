/// What the player plays as the file is, so a media server sends it unchanged: the containers, as
/// Jellyfin names them, and the codecs, as FFmpeg does.
class PlayerCapabilities {
  const PlayerCapabilities({
    required this.containers,
    required this.videoCodecs,
    required this.audioCodecs,
    required this.textSubtitles,
  });

  final List<String> containers;
  final List<String> videoCodecs;
  final List<String> audioCodecs;

  /// The subtitle formats media_kit draws itself, all of them text.
  final List<String> textSubtitles;

  /// The subtitle formats the player loads from a file beside the stream.
  List<String> get subtitleFiles =>
      textSubtitles.where((format) => format != 'mov_text').toList();
}

// What media_kit's builds for macOS and iOS, Android and Windows all decode; Linux's libmpv, the
// system's own, decodes more. None decodes VC-1 or TrueHD, and media_kit draws no image subtitles
// such as PGS, so a server converts those.
const playerCapabilities = PlayerCapabilities(
  containers: [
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
  ],
  videoCodecs: [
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
  ],
  audioCodecs: [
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
  ],
  textSubtitles: ['subrip', 'ass', 'ssa', 'webvtt', 'mov_text'],
);

/// [capabilities] as the device profile Jellyfin's `PlaybackInfo` takes: what they list plays as it
/// is up to [maxBitrate] bits a second, the rest comes as an HLS stream; text subtitles stay in the
/// file played, else come as files of their own; any other subtitle Jellyfin burns into the
/// picture.
Map<String, Object?> jellyfinDeviceProfile(
  PlayerCapabilities capabilities, {
  required int maxBitrate,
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
    'SubtitleProfiles': [
      for (final format in capabilities.textSubtitles)
        {'Format': format, 'Method': 'Embed'},
      // Without these, a subtitle file beside the video, or one in an HLS stream, is burned in.
      for (final format in capabilities.subtitleFiles)
        {'Format': format, 'Method': 'External'},
    ],
  };
}
