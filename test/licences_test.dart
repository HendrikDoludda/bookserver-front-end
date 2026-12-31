import 'dart:convert';
import 'dart:io';

import 'package:bookserver/licences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/mirror_noto_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(LicenseRegistry.reset);
  tearDown(() {
    LicenseRegistry.reset();
    debugDefaultTargetPlatformOverride = null;
  });

  List<String> wordsOf(String text) => text.trim().split(RegExp(r'\s+'));

  String textOf(LicenseEntry entry) =>
      entry.paragraphs.map((paragraph) => paragraph.text).join(' ');

  /// What the app lists on [platform].
  Future<List<LicenseEntry>> listedOn(TargetPlatform platform) {
    LicenseRegistry.reset();
    debugDefaultTargetPlatformOverride = platform;
    registerLicences();
    return LicenseRegistry.licenses.toList();
  }

  /// The entries listed under [name] alone.
  List<LicenseEntry> entriesOf(List<LicenseEntry> entries, String name) => [
    for (final entry in entries)
      if (entry.packages.length == 1 && entry.packages.single == name) entry,
  ];

  Set<String> namesIn(List<LicenseEntry> entries) => {
    for (final entry in entries) ...entry.packages,
  };

  const inEveryLibmpv = {
    'mpv',
    'FFmpeg',
    'libass',
    'FreeType',
    'FriBidi',
    'HarfBuzz',
    'dav1d',
    'Mbed TLS',
    'libxml2',
  };

  test("the copy the app carries is the SDK's Material Icons licence, byte for byte", () {
    expect(
      File('assets/licences/MaterialIcons_LICENSE.txt').readAsBytesSync(),
      File(
        '${Platform.environment['FLUTTER_ROOT']}/$materialFontsInSdk/MaterialIcons_LICENSE.txt',
      ).readAsBytesSync(),
    );
  });

  test("Material Icons' licence is listed once, under its name, with all of its text", () async {
    final entries = await listedOn(TargetPlatform.android);

    final shown = textOf(entriesOf(entries, 'Material Icons').single);
    expect(shown, startsWith('Attribution 4.0 International'));
    expect(
      wordsOf(shown),
      wordsOf(
        File('assets/licences/MaterialIcons_LICENSE.txt').readAsStringSync(),
      ),
    );
  });

  test('each platform lists the libraries its libmpv build holds; Linux, which plays through the '
      "distribution's libmpv, lists none of them", () async {
    expect(namesIn(await listedOn(TargetPlatform.android)), {
      'Material Icons',
      'hls.js',
      ...inEveryLibmpv,
      'zlib',
    });
    for (final apple in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      expect(namesIn(await listedOn(apple)), {
        'Material Icons',
        'hls.js',
        ...inEveryLibmpv,
        'libpng',
        'uchardet',
        'libplacebo',
        'fast_float',
        'glslang',
        'shaderc',
        'SPIRV-Tools',
        'MoltenVK',
        'SPIRV-Cross',
        'cereal',
      });
    }
    expect(namesIn(await listedOn(TargetPlatform.windows)), {
      'Material Icons',
      'hls.js',
      ...inEveryLibmpv,
      'libpng',
      'uchardet',
      'zlib',
      'libjpeg-turbo',
      'zimg',
      'glslang',
      'shaderc',
      'SPIRV-Tools',
      'SPIRV-Cross',
      'oneVPL',
      'Little CMS',
      'MuJS',
      'AMF',
      'nv-codec-headers',
      'ANGLE',
      'SwiftShader',
      'Vulkan Loader',
    });
    expect(namesIn(await listedOn(TargetPlatform.linux)), {
      'Material Icons',
      'hls.js',
    });
  });

  test('mpv is listed with the LGPL 2.1, FFmpeg with the LGPL 3 and the GPL 3 it builds on, and '
      'every library of the build with where its sources are', () async {
    final entries = await listedOn(TargetPlatform.android);

    final mpv = textOf(entriesOf(entries, 'mpv').single);
    expect(mpv, startsWith('GNU LESSER GENERAL PUBLIC LICENSE'));
    expect(mpv, contains('Version 2.1, February 1999'));
    expect(entriesOf(entries, 'FFmpeg').map(textOf), [
      allOf(
        startsWith('GNU LESSER GENERAL PUBLIC LICENSE'),
        contains('Version 3, 29 June 2007'),
      ),
      allOf(
        startsWith('GNU GENERAL PUBLIC LICENSE'),
        contains('Version 3, 29 June 2007'),
      ),
    ]);
    final sources = entries.singleWhere((entry) => entry.packages.length > 1);
    expect(sources.packages.toSet(), {...inEveryLibmpv, 'zlib'});
    expect(
      wordsOf(textOf(sources)),
      wordsOf(File('assets/licences/$libmpvSources').readAsStringSync()),
    );
  });

  test(
    'every file in assets/licences/ is listed, and every file listed is there',
    () {
      final listed = {
        libmpvSources,
        for (final licence in bundledLicences) ...licence.files,
      };
      final there = {
        for (final file in Directory('assets/licences').listSync())
          file.uri.pathSegments.last,
      };

      expect(there, listed);
      for (final file in listed) {
        expect(
          File('assets/licences/$file').readAsStringSync().trim(),
          isNotEmpty,
          reason: file,
        );
      }
    },
  );

  test("the note on the sources names the very builds the packages download, so a new build "
      'gets its notices checked again', () {
    final packages =
        (jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
                as Map<String, Object?>)['packages']!
            as List<Object?>;
    String rootOf(String name) => Directory('.dart_tool').absolute.uri
        .resolve(
          packages.cast<Map<String, Object?>>().singleWhere(
                (package) => package['name'] == name,
              )['rootUri']!
              as String,
        )
        .toFilePath();
    final buildFiles = [
      '${rootOf('media_kit_libs_android_video')}/android/build.gradle',
      '${rootOf('media_kit_hdr_libs_ios')}/ios/Makefile',
      '${rootOf('media_kit_hdr_libs_macos')}/macos/Makefile',
      '${rootOf('media_kit_libs_windows_video')}/windows/CMakeLists.txt',
    ];
    final download = RegExp(
      r'https://github\.com/([\w.-]+/[\w.-]+)/releases/download/([^/\s"]+)/',
    );
    final releases = <String>{};
    for (final path in buildFiles) {
      var text = File(path).readAsStringSync();
      // The Makefiles name the version once and put it into the address.
      for (final variable in RegExp(
        r'^(\w+)=([^\s#]+)',
        multiLine: true,
      ).allMatches(text)) {
        text = text.replaceAll('\${${variable[1]}}', variable[2]!);
      }
      for (final match in download.allMatches(text)) {
        releases.add('https://github.com/${match[1]}/releases/tag/${match[2]}');
      }
    }
    final note = File('assets/licences/$libmpvSources').readAsStringSync();

    expect(releases, hasLength(4));
    for (final release in releases) {
      expect(note, contains(release));
    }
  });
}
