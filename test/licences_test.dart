import 'dart:io';

import 'package:bookserver/licences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/mirror_noto_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(LicenseRegistry.reset);
  tearDown(LicenseRegistry.reset);

  List<String> wordsOf(String text) => text.trim().split(RegExp(r'\s+'));

  test('the copy the app carries is the SDK\'s Material Icons licence, byte for byte', () {
    expect(
      File('assets/licences/MaterialIcons_LICENSE.txt').readAsBytesSync(),
      File(
        '${Platform.environment['FLUTTER_ROOT']}/$materialFontsInSdk/MaterialIcons_LICENSE.txt',
      ).readAsBytesSync(),
    );
  });

  test("Material Icons' licence is listed once, under its name, with all of its text", () async {
    registerLicences();

    final entries = await LicenseRegistry.licenses.toList();

    expect(entries, hasLength(1));
    expect(entries.single.packages, ['Material Icons']);
    final shown = entries.single.paragraphs.map((p) => p.text).join(' ');
    expect(shown, startsWith('Attribution 4.0 International'));
    expect(
      wordsOf(shown),
      wordsOf(
        File('assets/licences/MaterialIcons_LICENSE.txt').readAsStringSync(),
      ),
    );
  });
}
