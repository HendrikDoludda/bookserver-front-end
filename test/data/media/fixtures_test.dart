import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The fixtures are media servers' answers, and the repository is public: whatever a server's answer
// says about its network or its sign-in has to be scrubbed before it lands here.
void main() {
  final fixtures = Directory('test/fixtures/media')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.json'))
      .toList();

  test('there are fixtures to check', () {
    expect(fixtures, isNotEmpty);
  });

  final ip = RegExp(r'(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])');
  final keyInAddress = RegExp(
    r'(api_?key|x-plex-token)=(?!token-\d+\b)',
    caseSensitive: false,
  );
  const signInKeys = {
    'accesstoken',
    'authtoken',
    'token',
    'x-plex-token',
    'apikey',
    'api_key',
  };

  for (final file in fixtures) {
    test('${file.path} holds no address, plex.direct name or sign-in', () {
      void check(Object? value, String key) {
        switch (value) {
          case Map<String, Object?>():
            for (final MapEntry(key: name, value: child) in value.entries) {
              check(child, name);
            }
          case List<Object?>():
            for (final item in value) {
              check(item, key);
            }
          case String():
            final where = '$key: $value';
            if (!key.endsWith('Version')) {
              expect(ip.hasMatch(value), isFalse, reason: where);
            }
            expect(value.contains('plex.direct'), isFalse, reason: where);
            expect(keyInAddress.hasMatch(value), isFalse, reason: where);
            if (signInKeys.contains(key.toLowerCase())) {
              expect(value, matches(RegExp(r'^token-\d+$')), reason: where);
            }
        }
      }

      check(jsonDecode(file.readAsStringSync()), '');
    });
  }
}
