import 'package:bookserver/data/media/media_items.dart';

/// A language's name in itself, by its two-letter code or by either three-letter one — Jellyfin
/// and Emby write `ger` or `deu`, Plex `de` — with a region after a hyphen left out: `Deutsch`
/// for each. A code not listed shows as it is, in capitals.
String languageName(String code) {
  final base = code.split('-').first.toLowerCase();
  return _languages[base] ?? code.toUpperCase();
}

/// A file's container as players name it — MKV, MP4 — from the server's name for it, which may
/// list the names its demuxer goes by, such as `mov,mp4,m4a`.
String containerName(String container) {
  final names = container.toLowerCase().split(',');
  if (names.contains('mp4')) {
    return 'MP4';
  }
  return _containers[names.first] ?? names.first.toUpperCase();
}

const _containers = {'matroska': 'MKV', 'mpegts': 'MPEG-TS', 'webm': 'WebM'};

/// A video or audio codec as players name it — HEVC, H.264, E-AC3 — from the server's id for it.
String codecName(String codec) =>
    _codecs[codec.toLowerCase()] ?? codec.toUpperCase();

/// Audio [channels] as players name them: Mono, Stereo, 5.1, 7.1, else the count.
String channelsName(int channels) => switch (channels) {
  1 => 'Mono',
  2 => 'Stereo',
  6 => '5.1',
  8 => '7.1',
  _ => '$channels ch',
};

/// A picture's size by the name its height has, such as 1080p or 4K; null without either side.
String? resolutionName(int? width, int? height) {
  // By the width as well: a wide film in 1080p is 1920 × 800.
  final (w, h) = (width ?? 0, height ?? 0);
  return switch (null) {
    _ when w >= 3200 || h >= 1800 => '4K',
    _ when w >= 2400 || h >= 1300 => '1440p',
    _ when w >= 1800 || h >= 1000 => '1080p',
    _ when w >= 1200 || h >= 700 => '720p',
    _ when h > 0 => '${h}p',
    _ => null,
  };
}

/// [file] in one line, as an item's page shows it: 1080p · HEVC · HDR10 · AC3 5.1 · English,
/// Deutsch; null when the server says nothing of it.
String? fileText(MediaFile file) {
  final audio = [
    if (file.audioCodec case final codec?) codecName(codec),
    if (file.channels case final channels?) channelsName(channels),
  ].join(' ');
  final parts = [
    ?resolutionName(file.width, file.height),
    if (file.videoCodec case final codec?) codecName(codec),
    ?file.hdr,
    if (audio.isNotEmpty) audio,
    if (file.audioLanguages.isNotEmpty)
      file.audioLanguages.map(languageName).toSet().join(', '),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

const _codecs = {
  'h264': 'H.264',
  'avc': 'H.264',
  'hevc': 'HEVC',
  'h265': 'HEVC',
  'av1': 'AV1',
  'vp8': 'VP8',
  'vp9': 'VP9',
  'mpeg2video': 'MPEG-2',
  'mpeg4': 'MPEG-4',
  'vc1': 'VC-1',
  'ac3': 'AC3',
  'eac3': 'E-AC3',
  'dts': 'DTS',
  'dca': 'DTS',
  'truehd': 'TrueHD',
  'aac': 'AAC',
  'mp3': 'MP3',
  'flac': 'FLAC',
  'opus': 'Opus',
  'vorbis': 'Vorbis',
  'pcm_s16le': 'PCM',
  'pcm_s24le': 'PCM',
  'subrip': 'SRT',
  'srt': 'SRT',
  'ass': 'ASS',
  'ssa': 'SSA',
  'webvtt': 'WebVTT',
  'vtt': 'WebVTT',
  'mov_text': 'MOV text',
  'pgssub': 'PGS',
  'hdmv_pgs_subtitle': 'PGS',
  'pgs': 'PGS',
  'dvdsub': 'VobSub',
  'dvd_subtitle': 'VobSub',
  'vobsub': 'VobSub',
};

// Two-letter codes, then the three-letter ones that differ: the bibliographic (ger) and the
// terminological (deu) where those two differ.
const _languages = {
  'ar': 'العربية',
  'bg': 'Български',
  'bn': 'বাংলা',
  'ca': 'Català',
  'cs': 'Čeština',
  'da': 'Dansk',
  'de': 'Deutsch',
  'el': 'Ελληνικά',
  'en': 'English',
  'es': 'Español',
  'et': 'Eesti',
  'eu': 'Euskara',
  'fa': 'فارسی',
  'fi': 'Suomi',
  'fil': 'Filipino',
  'fr': 'Français',
  'gl': 'Galego',
  'he': 'עברית',
  'hi': 'हिन्दी',
  'hr': 'Hrvatski',
  'hu': 'Magyar',
  'id': 'Bahasa Indonesia',
  'is': 'Íslenska',
  'it': 'Italiano',
  'ja': '日本語',
  'ko': '한국어',
  'la': 'Latina',
  'lt': 'Lietuvių',
  'lv': 'Latviešu',
  'ms': 'Bahasa Melayu',
  'nb': 'Norsk bokmål',
  'nl': 'Nederlands',
  'nn': 'Norsk nynorsk',
  'no': 'Norsk',
  'pl': 'Polski',
  'pt': 'Português',
  'ro': 'Română',
  'ru': 'Русский',
  'sk': 'Slovenčina',
  'sl': 'Slovenščina',
  'sr': 'Српски',
  'sv': 'Svenska',
  'ta': 'தமிழ்',
  'te': 'తెలుగు',
  'th': 'ไทย',
  'tl': 'Tagalog',
  'tr': 'Türkçe',
  'uk': 'Українська',
  'vi': 'Tiếng Việt',
  'zh': '中文',
  'ara': 'العربية',
  'baq': 'Euskara',
  'ben': 'বাংলা',
  'bul': 'Български',
  'cat': 'Català',
  'ces': 'Čeština',
  'chi': '中文',
  'cze': 'Čeština',
  'dan': 'Dansk',
  'deu': 'Deutsch',
  'dut': 'Nederlands',
  'ell': 'Ελληνικά',
  'eng': 'English',
  'est': 'Eesti',
  'eus': 'Euskara',
  'fas': 'فارسی',
  'fin': 'Suomi',
  'fra': 'Français',
  'fre': 'Français',
  'ger': 'Deutsch',
  'glg': 'Galego',
  'gre': 'Ελληνικά',
  'heb': 'עברית',
  'hin': 'हिन्दी',
  'hrv': 'Hrvatski',
  'hun': 'Magyar',
  'ice': 'Íslenska',
  'ind': 'Bahasa Indonesia',
  'isl': 'Íslenska',
  'ita': 'Italiano',
  'jpn': '日本語',
  'kor': '한국어',
  'lat': 'Latina',
  'lav': 'Latviešu',
  'lit': 'Lietuvių',
  'may': 'Bahasa Melayu',
  'msa': 'Bahasa Melayu',
  'nld': 'Nederlands',
  'nno': 'Norsk nynorsk',
  'nob': 'Norsk bokmål',
  'nor': 'Norsk',
  'per': 'فارسی',
  'pol': 'Polski',
  'por': 'Português',
  'ron': 'Română',
  'rum': 'Română',
  'rus': 'Русский',
  'slk': 'Slovenčina',
  'slo': 'Slovenčina',
  'slv': 'Slovenščina',
  'spa': 'Español',
  'srp': 'Српски',
  'swe': 'Svenska',
  'tam': 'தமிழ்',
  'tel': 'తెలుగు',
  'tgl': 'Tagalog',
  'tha': 'ไทย',
  'tur': 'Türkçe',
  'ukr': 'Українська',
  'vie': 'Tiếng Việt',
  'zho': '中文',
};
