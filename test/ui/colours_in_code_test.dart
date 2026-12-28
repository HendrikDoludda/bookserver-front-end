import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A colour written out: a `Color`, or one of Flutter's named ones.
final _colour = RegExp(r'\bColor(\.from\w+)?\(|\b(Cupertino)?Colors\.');

/// The lines outside `theme.dart` that write a colour, by file: colours that aren't the app's, so
/// no theme may change them.
const _notTheApps = {
  // Black on white, the contrast any camera reads.
  'lib/ui/qr_code.dart': [
    'Paint()..color = const Color(0xFFFFFFFF),',
    '..color = const Color(0xFF000000)',
  ],
  // A fixed-layout page is printed on white, as its book was made.
  'lib/ui/readers/fixed_layout_page.dart': [
    'const _paper = Color(0xFFFFFFFF);',
  ],
  // A video plays on black, the bars beside a picture of another shape included.
  'lib/ui/player/video_player_screen.dart': ['backgroundColor: Colors.black,'],
  // The shade that keeps the controls readable over any picture.
  'lib/ui/player/controls.dart': ['Color(0x99000000),', 'Color(0x00000000),'],
  // A workbook's own colours, and what can be read on them.
  'lib/ui/reports/sheet_grid.dart': [
    'const _black = Color(0xFF000000);',
    'const _white = Color(0xFFFFFFFF);',
    'Color? colorInFile(int? argb) => argb == null ? null : Color(argb);',
  ],
  // The colours offered for Office files, the same in every theme.
  'lib/ui/reports/office_colors.dart': ['color: Color(argb),'],
  // A presentation's own colours, and a grey for what stands on its slides in their place.
  'lib/ui/reports/slide_view.dart': [
    'const _grey = Color(0xFF808080);',
    'Color _inFile(int argb) => Color(argb);',
  ],
  // An EPUB's own colours, read from its stylesheets.
  'lib/data/epub_layout.dart': [
    'this.color = const Color(0xFF000000),',
    'return const Color(0x00000000);',
    'return Color(0xFF000000 | rgb);',
    '? Color((number & 0xFF) << 24 | number >> 8)',
    ': Color(0xFF000000 | number);',
    ': Color.fromARGB((alpha * 255).round(), red, green, blue);',
  ],
};

void main() {
  test("no file in lib/ but theme.dart writes a colour, but colours that aren't the app's", () {
    final written = <String>[];
    final sources = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    for (final file in sources) {
      final path = file.path.replaceAll(r'\', '/');
      if (path == 'lib/ui/theme.dart') {
        continue;
      }
      for (final (index, line) in file.readAsLinesSync().indexed) {
        final code = line.trim();
        if (_colour.hasMatch(code) &&
            !(_notTheApps[path]?.contains(code) ?? false)) {
          written.add('$path:${index + 1}: $code');
        }
      }
    }

    expect(written, isEmpty, reason: 'read colours from the theme instead');
  });

  test('each line let through still writes its colour', () {
    for (final MapEntry(key: path, value: lines) in _notTheApps.entries) {
      final code = File(path).readAsLinesSync().map((line) => line.trim());
      for (final line in lines) {
        expect(code, contains(line), reason: 'a line gone from $path');
        expect(_colour.hasMatch(line), isTrue, reason: line);
      }
    }
  });

  test('every way of writing a colour is caught, and reading one is not', () {
    for (final code in [
      'Color(0xFF000000)',
      'const Color(0)',
      'Color.fromARGB(255, 0, 0, 0)',
      'Color.fromRGBO(0, 0, 0, 1)',
      'Colors.black',
      'CupertinoColors.white',
    ]) {
      expect(_colour.hasMatch(code), isTrue, reason: code);
    }
    for (final code in [
      'final Color? color;',
      'Color get highlight => primaryContainer;',
      'colors.highlight',
      'ColorScheme.fromSeed(',
      'return _cssColor(text);',
      'Color.lerp(a, b, t)',
    ]) {
      expect(_colour.hasMatch(code), isFalse, reason: code);
    }
  });
}
