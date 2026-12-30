import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Every quoted file of an import, export or part, a conditional import's other files included.
final _directive = RegExp(
  r'^\s*(?:import|export|part)\s+([^;]+);',
  multiLine: true,
);
final _quoted = RegExp(r'''['"]([^'"]+)['"]''');

const _ownPackage = 'package:bookserver/';

const _keptOut = [
  'lib/ui/readers/',
  'lib/ui/player/',
  'package:pdfrx/',
  'package:media_kit/',
  'package:media_kit_video/',
  'package:media_kit_hdr/',
  'package:archive/',
  'package:flutter_widget_from_html_core/',
  'dart:isolate',
  'dart:ffi',
];

/// Each file and library reached from [start], mapped to the file that imports it.
Map<String, String> _reachedFrom(String start) {
  final importedBy = <String, String>{start: ''};
  final waiting = [start];
  while (waiting.isNotEmpty) {
    final file = waiting.removeLast();
    final source = File(file).readAsStringSync();
    for (final directive in _directive.allMatches(source)) {
      for (final quoted in _quoted.allMatches(directive[1]!)) {
        final uri = quoted[1]!;
        final String target;
        if (uri.startsWith(_ownPackage)) {
          target = 'lib/${uri.substring(_ownPackage.length)}';
        } else if (uri.startsWith('package:') || uri.startsWith('dart:')) {
          target = uri;
        } else {
          target = Uri.file(file).resolve(uri).toFilePath();
        }
        if (importedBy.containsKey(target)) {
          continue;
        }
        importedBy[target] = file;
        if (target.startsWith('lib/')) {
          waiting.add(target);
        }
      }
    }
  }
  return importedBy;
}

/// What [reached] holds that the page keeps out, each with the chain that brings it in.
List<String> _keptOutIn(Map<String, String> reached) => [
  for (final target in reached.keys)
    if (_keptOut.any(target.startsWith))
      [for (var file = target; file.isNotEmpty; file = reached[file]!) file]
          .join(' ← '),
];

void main() {
  test(
    'the web page reaches no reader nor the player, nor what only they need',
    () {
      final reached = _reachedFrom('lib/admin_main.dart');

      expect(_keptOutIn(reached), isEmpty);
      expect(
        reached.keys,
        containsAll([
          'lib/ui/login_screen.dart',
          'lib/ui/manage/manage_screen.dart',
          'lib/ui/settings_screen.dart',
        ]),
        reason: 'the page reaches none of its own screens: is the scan broken?',
      );
    },
  );

  test('the scan sees the readers and the player the app reaches', () {
    expect(
      _keptOutIn(_reachedFrom('lib/app.dart')),
      containsAll([
        startsWith('lib/ui/readers/'),
        startsWith('package:pdfrx/'),
        startsWith('dart:isolate'),
        startsWith('lib/ui/player/'),
        startsWith('package:media_kit/'),
        startsWith('package:media_kit_video/'),
        startsWith('package:media_kit_hdr/'),
      ]),
    );
  });
}
