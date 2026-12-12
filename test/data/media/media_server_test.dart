import 'package:bookserver/data/media/media_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final plex = MediaServerRecord(
    id: 'a1',
    kind: MediaServerKind.plex,
    name: 'Attic',
    serverId: 'machine-1',
    addresses: [
      Uri.parse('https://10-0-0-5.example.plex.direct:32400'),
      Uri.parse('https://relay.example.net:8443'),
    ],
    deviceId: 'device-1',
    token: 'server-token',
    accountToken: 'account-token',
  );

  Map<String, Object?> json([Map<String, Object?> changes = const {}]) => {
    ...plex.toJson(),
    ...changes,
  };

  test('keeps every field from one read to the next', () {
    final read = MediaServerRecord.fromJson(plex.toJson());

    expect(read.toJson(), plex.toJson());
    expect(read.kind, MediaServerKind.plex);
    expect(read.addresses, plex.addresses);
  });

  test('a record signed out keeps everything but its tokens', () {
    final read = MediaServerRecord.fromJson(
      json({'token': null, 'account_token': null}),
    );

    expect((read.token, read.accountToken, read.name), (null, null, 'Attic'));
  });

  test('a record of a shape the app never writes is refused', () {
    for (final (what, changed) in [
      ('no id', json({'id': ''})),
      ('an unknown kind', json({'kind': 'kodi'})),
      ('no address', json({'addresses': <String>[]})),
      (
        'an address that is no URL',
        json({
          'addresses': <Object?>[3],
        }),
      ),
      (
        'an address with a path',
        json({
          'addresses': ['https://a.example/jf'],
        }),
      ),
      (
        'an address with a query',
        json({
          'addresses': ['https://a.example?x=1'],
        }),
      ),
      (
        'an address with a user',
        json({
          'addresses': ['https://u@a.example'],
        }),
      ),
      (
        'an address of another scheme',
        json({
          'addresses': ['ftp://a.example'],
        }),
      ),
      ('a token that is no string', json({'token': 4})),
      ('a field left out', {...json()}..remove('device_id')),
      ('no map at all', <Object?>['a1']),
    ]) {
      expect(
        () => MediaServerRecord.fromJson(changed),
        throwsFormatException,
        reason: what,
      );
    }
  });

  test('its text, as a log would print it, holds no token', () {
    expect(
      '$plex',
      isNot(anyOf(contains('server-token'), contains('account-token'))),
    );
  });
}
