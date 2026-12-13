import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/ui/media/media_names.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("a language's name in itself, by its two-letter code or either three-letter one", () {
    expect(languageName('en'), 'English');
    expect(languageName('eng'), 'English');
    expect(languageName('de'), 'Deutsch');
    expect(languageName('ger'), 'Deutsch');
    expect(languageName('deu'), 'Deutsch');
    expect(languageName('FRE'), 'Français');
    expect(languageName('pt-BR'), 'Português');
    expect(
      languageName('xx'),
      'XX',
      reason: 'a code not listed shows as it is',
    );
    expect(languageName('qaa'), 'QAA');
  });

  test("a container as players name it, from the server's name or its demuxer's list", () {
    expect(containerName('mkv'), 'MKV');
    expect(containerName('matroska,webm'), 'MKV');
    expect(containerName('mov,mp4,m4a,3gp,3g2,mj2'), 'MP4');
    expect(containerName('mpegts'), 'MPEG-TS');
    expect(containerName('avi'), 'AVI');
  });

  test('codecs and channels as players name them', () {
    expect(codecName('hevc'), 'HEVC');
    expect(codecName('H264'), 'H.264');
    expect(codecName('eac3'), 'E-AC3');
    expect(codecName('truehd'), 'TrueHD');
    expect(codecName('subrip'), 'SRT');
    expect(codecName('pgssub'), 'PGS');
    expect(codecName('prores'), 'PRORES');
    expect(channelsName(1), 'Mono');
    expect(channelsName(2), 'Stereo');
    expect(channelsName(6), '5.1');
    expect(channelsName(8), '7.1');
    expect(channelsName(3), '3 ch');
  });

  test(
    "a picture's size by the name of its height, counting a wide film's width",
    () {
      expect(resolutionName(3840, 2160), '4K');
      expect(resolutionName(3840, 1600), '4K');
      expect(resolutionName(2560, 1440), '1440p');
      expect(resolutionName(1920, 1080), '1080p');
      expect(resolutionName(1920, 800), '1080p');
      expect(resolutionName(1280, 720), '720p');
      expect(resolutionName(1280, 534), '720p');
      expect(resolutionName(720, 576), '576p');
      expect(resolutionName(640, 480), '480p');
      expect(resolutionName(null, 1080), '1080p');
      expect(resolutionName(null, null), isNull);
      expect(resolutionName(0, 0), isNull);
    },
  );

  test(
    "a file's line: size, codec, HDR, audio and its languages once each",
    () {
      expect(
        fileText(
          const MediaFile(
            container: 'mkv',
            videoCodec: 'hevc',
            width: 1920,
            height: 800,
            hdr: 'HDR10',
            audioCodec: 'ac3',
            channels: 6,
            audioLanguages: ['eng', 'ger', 'deu'],
          ),
        ),
        '1080p · HEVC · HDR10 · AC3 5.1 · English, Deutsch',
      );
      expect(
        fileText(const MediaFile(channels: 2)),
        'Stereo',
        reason: 'what the server leaves out is left out',
      );
      expect(fileText(const MediaFile(container: 'mp4')), isNull);
    },
  );
}
