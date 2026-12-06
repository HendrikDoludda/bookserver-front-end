import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../tool/mirror_noto_fonts.dart';

const _font = [0x77, 0x4F, 0x46, 0x32, 1, 2, 3, 4];

String _listOf(List<String> paths) => [
  '// DO NOT EDIT! This file is generated.',
  'List<NotoFont> getFallbackFontList() => <NotoFont>[',
  for (final (index, path) in paths.indexed)
    "  NotoFont(\n    'Noto Sans $index',\n    '$path',\n    index: $index,\n  ),",
  '];',
].join('\n');

final _sdkFontList = File(
  '${Platform.environment['FLUTTER_ROOT']}/$fontListInSdk',
);

final _sdkMaterialFonts = Directory(
  '${Platform.environment['FLUTTER_ROOT']}/$materialFontsInSdk',
);

List<String> filesIn(Directory directory) => [
  for (final entity in directory.listSync(recursive: true))
    if (entity is File) entity.path.substring(directory.path.length + 1),
]..sort();

void main() {
  group('fontPathsIn', () {
    test('reads each font path, its name and path on lines of their own', () {
      expect(
        fontPathsIn(
          _listOf([
            'notosansjp/v53/-F6jfjtqLzI2JPCgQBnw7HFyzSD-AsregP8VFBEj75s.0.woff2',
            'notocoloremoji/v39/Yq6P-KqIXTD0t4D9z1ESnKM3.1.woff2',
          ]),
        ),
        [
          'notosansjp/v53/-F6jfjtqLzI2JPCgQBnw7HFyzSD-AsregP8VFBEj75s.0.woff2',
          'notocoloremoji/v39/Yq6P-KqIXTD0t4D9z1ESnKM3.1.woff2',
        ],
      );
    });

    test('a font it cannot read stops the run', () {
      final list = _listOf(['notosans/v1/a.woff2']).replaceFirst(
        '];',
        '  NotoFont("Noto Sans X", "notosans/v1/b.woff2"),\n];',
      );
      expect(
        () => fontPathsIn(list),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Read 1 of the 2 fonts'),
          ),
        ),
      );
    });

    test('a list without fonts stops the run', () {
      expect(() => fontPathsIn(_listOf([])), throwsFormatException);
    });

    test(
      'refuses a path that would leave its folder or is not a WOFF2 font',
      () {
        for (final path in [
          '../notosans/v1/a.woff2',
          'notosans/v1/../../a.woff2',
          '/notosans/v1/a.woff2',
          'https://example.com/notosans/v1/a.woff2',
          'notosans/a.woff2',
          'NotoSans/v1/a.woff2',
          'notosans/v1/a.ttf',
          'notosans/v1/a b.woff2',
        ]) {
          expect(
            () => fontPathsIn(_listOf([path])),
            throwsFormatException,
            reason: path,
          );
        }
      },
    );

    test(
      "reads the Flutter SDK's own list, with Japanese and emoji among it",
      () {
        final paths = fontPathsIn(_sdkFontList.readAsStringSync());
        expect(paths.any((path) => path.startsWith('notosansjp/')), isTrue);
        expect(paths.any((path) => path.startsWith('notocoloremoji/')), isTrue);
        expect(paths.toSet(), hasLength(paths.length));
      },
      skip: _sdkFontList.existsSync()
          ? false
          : 'The SDK has no web engine before the first flutter build web',
    );
  });

  group('mirrorFonts', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('noto_'));
    tearDown(() => folder.deleteSync(recursive: true));

    test(
      'fetches each font from fonts.gstatic.com into its own path',
      () async {
        final asked = <Uri>[];
        final client = MockClient((request) async {
          asked.add(request.url);
          return http.Response.bytes([..._font, asked.length], 200);
        });

        final mirrored = await mirrorFonts(
          [
            'notosansjp/v53/a.0.woff2',
            'notosansjp/v53/a.1.woff2',
            'notosanskr/v36/b.woff2',
          ],
          folder,
          client,
        );

        expect(
          asked.map((url) => '$url'),
          unorderedEquals([
            'https://fonts.gstatic.com/s/notosansjp/v53/a.0.woff2',
            'https://fonts.gstatic.com/s/notosansjp/v53/a.1.woff2',
            'https://fonts.gstatic.com/s/notosanskr/v36/b.woff2',
          ]),
        );
        expect(filesIn(folder), [
          'notosansjp/v53/a.0.woff2',
          'notosansjp/v53/a.1.woff2',
          'notosanskr/v36/b.woff2',
        ]);
        expect(
          File('${folder.path}/notosanskr/v36/b.woff2').readAsBytesSync(),
          hasLength(_font.length + 1),
        );
        expect(mirrored.fetched, 3);
        expect(mirrored.bytes, 3 * (_font.length + 1));
      },
    );

    test('keeps a font already there without asking for it again', () async {
      File('${folder.path}/notosansjp/v53/a.woff2')
        ..createSync(recursive: true)
        ..writeAsBytesSync([..._font, ..._font]);
      final asked = <Uri>[];
      final client = MockClient((request) async {
        asked.add(request.url);
        return http.Response.bytes(_font, 200);
      });

      final mirrored = await mirrorFonts(
        ['notosansjp/v53/a.woff2', 'notosansjp/v53/b.woff2'],
        folder,
        client,
      );

      expect(asked.map((url) => url.path), ['/s/notosansjp/v53/b.woff2']);
      expect(mirrored.fetched, 1);
      expect(mirrored.bytes, 3 * _font.length);
    });

    test(
      'a font the site does not answer stops the run, and nothing half is left',
      () async {
        final asked = <String>[];
        final client = MockClient((request) async {
          asked.add(request.url.path);
          return request.url.path.endsWith('/missing.woff2')
              ? http.Response('Not Found', 404)
              : http.Response.bytes(_font, 200);
        });

        await expectLater(
          mirrorFonts(
            [
              'notosans/v1/never.woff2',
              'notosans/v1/missing.woff2',
              'notosans/v1/first.woff2',
            ],
            folder,
            client,
            parallel: 1,
          ),
          throwsA(
            isA<HttpException>().having(
              (e) => e.message,
              'message',
              '404 for https://fonts.gstatic.com/s/notosans/v1/missing.woff2',
            ),
          ),
        );
        expect(asked, [
          '/s/notosans/v1/first.woff2',
          '/s/notosans/v1/missing.woff2',
        ]);
        expect(filesIn(folder), ['notosans/v1/first.woff2']);
      },
    );

    test('a failure stops the fetches running beside it, too', () async {
      final asked = <String>[];
      final client = MockClient((request) async {
        asked.add(request.url.path);
        return request.url.path.endsWith('/missing.woff2')
            ? http.Response('Not Found', 404)
            : http.Response.bytes(_font, 200);
      });

      await expectLater(
        mirrorFonts(
          [
            'notosans/v1/a.woff2',
            'notosans/v1/b.woff2',
            'notosans/v1/c.woff2',
            'notosans/v1/d.woff2',
            'notosans/v1/missing.woff2',
          ],
          folder,
          client,
          parallel: 2,
        ),
        throwsA(isA<HttpException>()),
      );
      expect(asked, ['/s/notosans/v1/missing.woff2', '/s/notosans/v1/d.woff2']);
    });

    test('an answer that is no WOFF2 font stops the run', () async {
      final client = MockClient(
        (request) async => http.Response('<html>Sign in</html>', 200),
      );

      await expectLater(
        mirrorFonts(['notosans/v1/a.woff2'], folder, client),
        throwsA(isA<HttpException>()),
      );
      expect(filesIn(folder), isEmpty);
    });
  });

  group('writeFontLicences', () {
    late Directory page;
    late Directory sdk;
    late File notoLicence;
    setUp(() {
      page = Directory.systemTemp.createTempSync('page_');
      sdk = Directory.systemTemp.createTempSync('sdk_');
      notoLicence = File('${sdk.path}/noto_fonts_OFL.txt')
        ..writeAsStringSync('SIL Open Font License');
      File('${page.path}/assets/fonts/noto/notosans/v1/a.woff2')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_font);
      for (final MapEntry(key: font, value: licence)
          in bundledFontLicences.entries) {
        File('${page.path}/$font')
          ..createSync(recursive: true)
          ..writeAsStringSync('font');
        File('${sdk.path}/$materialFontsInSdk/$licence')
          ..createSync(recursive: true)
          ..writeAsStringSync('The licence in $licence');
      }
    });
    tearDown(() {
      page.deleteSync(recursive: true);
      sdk.deleteSync(recursive: true);
    });

    const fontsAlone = [
      'assets/fonts/MaterialIcons-Regular.otf',
      'assets/fonts/fallback/Roboto-Regular.ttf',
      'assets/fonts/noto/notosans/v1/a.woff2',
    ];
    String read(String path) => File('${page.path}/$path').readAsStringSync();

    test("puts the OFL beside the Noto fonts and the SDK's licences beside the fonts Flutter bundles", () {
      writeFontLicences(page, sdk.path, notoLicence);

      expect(filesIn(page), [
        'assets/fonts/MaterialIcons-Regular.otf',
        'assets/fonts/MaterialIcons_LICENSE.txt',
        'assets/fonts/fallback/Roboto-Regular.ttf',
        'assets/fonts/fallback/Roboto_LICENSE.txt',
        'assets/fonts/noto/OFL.txt',
        'assets/fonts/noto/notosans/v1/a.woff2',
      ]);
      expect(read('assets/fonts/noto/OFL.txt'), 'SIL Open Font License');
      expect(
        read('assets/fonts/fallback/Roboto_LICENSE.txt'),
        'The licence in Roboto_LICENSE.txt',
      );
      expect(
        read('assets/fonts/MaterialIcons_LICENSE.txt'),
        'The licence in MaterialIcons_LICENSE.txt',
      );
    });

    test('replaces the licences a run before wrote', () {
      File('${page.path}/assets/fonts/noto/OFL.txt').writeAsStringSync('old');
      File('${page.path}/assets/fonts/fallback/Roboto_LICENSE.txt')
          .writeAsStringSync('old');

      writeFontLicences(page, sdk.path, notoLicence);

      expect(read('assets/fonts/noto/OFL.txt'), 'SIL Open Font License');
      expect(
        read('assets/fonts/fallback/Roboto_LICENSE.txt'),
        'The licence in Roboto_LICENSE.txt',
      );
    });

    test('a page without a font Flutter bundles gets no licence at all', () {
      for (final font in bundledFontLicences.keys) {
        final file = File('${page.path}/$font')..deleteSync();

        expect(
          () => writeFontLicences(page, sdk.path, notoLicence),
          throwsA(
            isA<FileSystemException>().having((e) => e.path, 'path', file.path),
          ),
          reason: font,
        );
        expect(filesIn(page), [...fontsAlone]..remove(font), reason: font);

        file.writeAsStringSync('font');
      }
    });

    test('a page without the Noto fonts gets no licence at all', () {
      final notoFonts = Directory('${page.path}/assets/fonts/noto')
        ..deleteSync(recursive: true);

      expect(
        () => writeFontLicences(page, sdk.path, notoLicence),
        throwsA(
          isA<FileSystemException>().having(
            (e) => e.path,
            'path',
            notoFonts.path,
          ),
        ),
      );
      expect(filesIn(page), [
        'assets/fonts/MaterialIcons-Regular.otf',
        'assets/fonts/fallback/Roboto-Regular.ttf',
      ]);
    });

    test("an SDK without a font's licence gets no licence written", () {
      for (final licence in bundledFontLicences.values) {
        final file = File('${sdk.path}/$materialFontsInSdk/$licence')
          ..deleteSync();

        expect(
          () => writeFontLicences(page, sdk.path, notoLicence),
          throwsA(
            isA<FileSystemException>().having((e) => e.path, 'path', file.path),
          ),
          reason: licence,
        );
        expect(filesIn(page), fontsAlone, reason: licence);

        file.writeAsStringSync('The licence in $licence');
      }
    });

    test("without the Noto fonts' licence it writes none", () {
      notoLicence.deleteSync();

      expect(
        () => writeFontLicences(page, sdk.path, notoLicence),
        throwsA(
          isA<FileSystemException>().having(
            (e) => e.path,
            'path',
            notoLicence.path,
          ),
        ),
      );
      expect(filesIn(page), fontsAlone);
    });

    test("the Noto fonts' licence beside the tool is the SIL Open Font License 1.1", () {
      final licence = File('tool/noto_fonts_OFL.txt').readAsStringSync();
      expect(
        licence,
        contains('SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007'),
      );
      expect(licence, endsWith('OTHER DEALINGS IN THE FONT SOFTWARE.\n'));
    });

    test(
      'the Flutter SDK holds the licence of each font it bundles',
      () {
        for (final licence in bundledFontLicences.values) {
          expect(
            File('${_sdkMaterialFonts.path}/$licence').readAsStringSync(),
            contains('License'),
            reason: licence,
          );
        }
      },
      skip: _sdkMaterialFonts.existsSync()
          ? false
          : 'The SDK has not fetched its fonts yet',
    );
  });
}
