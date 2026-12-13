import 'dart:convert';
import 'dart:io';

/// A media server's answer recorded from a test server and scrubbed:
/// `test/fixtures/media/<server>/<name>.json`.
Object? mediaFixture(String server, String name) => jsonDecode(
  File('test/fixtures/media/$server/$name.json').readAsStringSync(),
);

/// [mediaFixture] as a map, for a test that changes it.
Map<String, Object?> mediaFixtureMap(String server, String name) =>
    mediaFixture(server, name)! as Map<String, Object?>;
