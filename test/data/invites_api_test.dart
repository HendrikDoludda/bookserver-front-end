import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/invites_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  InvitesApi apiFor(FakeServer server) =>
      InvitesApi(ApiClient(server.client, origin));

  List<String> sent(FakeServer server) => [
    for (final request in server.requests)
      '${request.method} ${request.url.path}'
          '${request.body.isEmpty ? '' : ' ${request.body}'}',
  ];

  /// An open invite exactly as the server lists one.
  Map<String, Object?> invite({int id = 3}) => {
    'id': id,
    'created_by': 'alice',
    'created_at': 1700000000,
    'expires_at': 1700604800,
  };

  test('invites reads every field of every invite, with the session', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        invite(id: 4),
        {...invite(), 'created_by': 'carol'},
      ]),
    );

    final invites = await apiFor(server).invites('session-1');

    final [newest, older] = invites;
    expect(newest.id, 4);
    expect(newest.createdBy, 'alice');
    expect(newest.createdAt, DateTime.utc(2023, 11, 14, 22, 13, 20));
    expect(newest.expiresAt, DateTime.utc(2023, 11, 21, 22, 13, 20));
    expect(older.id, 3);
    expect(older.createdBy, 'carol');
    expect(sent(server), ['GET /api/v1/invites']);
    expect(server.requests.single.headers['authorization'], 'Bearer session-1');
  });

  test('an answer that is not a list of invites is refused', () async {
    for (final answer in <Object?>[
      {'invites': []},
      [
        {...invite()}..remove('created_by'),
      ],
      [
        {...invite(), 'expires_at': '2023-11-21'},
      ],
      [
        {...invite(), 'id': null},
      ],
      [
        {...invite()}..remove('created_at'),
      ],
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));

      await expectLater(
        apiFor(server).invites('session-1'),
        throwsFormatException,
        reason: jsonEncode(answer),
      );
    }
  });

  test('create sends nothing but the request, and answers the code and when it stops '
      'working', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({
        'id': 5,
        'code': 'ABCDEFGHJKMNPQRS',
        'expires_at': 1700604800,
      }, 201),
    );

    final created = await apiFor(server).create('session-1');

    expect(created.id, 5);
    expect(created.code, 'ABCDEFGHJKMNPQRS');
    expect(created.expiresAt, DateTime.utc(2023, 11, 21, 22, 13, 20));
    expect(sent(server), ['POST /api/v1/invites']);
    expect(server.requests.single.headers['authorization'], 'Bearer session-1');
  });

  test('a new invite without its code or time is refused', () async {
    for (final answer in <Object?>[
      {'id': 5, 'expires_at': 1700604800},
      {'id': 5, 'code': 'ABCDEFGHJKMNPQRS'},
      {'id': 5, 'code': 7, 'expires_at': 1700604800},
      [],
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer, 201));

      await expectLater(
        apiFor(server).create('session-1'),
        throwsFormatException,
        reason: jsonEncode(answer),
      );
    }
  });

  test('withdraw deletes the invite by its id', () async {
    final server = FakeServer((_) async => http.Response('', 204));

    await apiFor(server).withdraw('session-1', 3);

    expect(sent(server), ['DELETE /api/v1/invites/3']);
    expect(server.requests.single.headers['authorization'], 'Bearer session-1');
  });

  test(
    'an invite used or withdrawn meanwhile is refused with its reason',
    () async {
      final server = FakeServer(
        (_) async => jsonAnswer({'error': 'invite_not_found'}, 404),
      );

      await expectLater(
        apiFor(server).withdraw('session-1', 3),
        throwsA(
          isA<ApiException>().having((e) => e.key, 'key', 'invite_not_found'),
        ),
      );
    },
  );

  test('signUpOpen reads the switch', () async {
    for (final open in [true, false]) {
      final server = FakeServer((_) async => jsonAnswer({'open': open}));

      expect(await apiFor(server).signUpOpen('session-1'), open);
      expect(sent(server), ['GET /api/v1/settings/sign_up']);
      expect(
        server.requests.single.headers['authorization'],
        'Bearer session-1',
      );
    }
  });

  test(
    'setSignUpOpen sends the switch alone, and answers it as it is now',
    () async {
      final server = FakeServer(
        (request) async => jsonAnswer(jsonDecode(request.body)),
      );
      final api = apiFor(server);

      expect(await api.setSignUpOpen('session-1', open: true), isTrue);
      expect(await api.setSignUpOpen('session-1', open: false), isFalse);

      expect(sent(server), [
        'PUT /api/v1/settings/sign_up {"open":true}',
        'PUT /api/v1/settings/sign_up {"open":false}',
      ]);
    },
  );

  test('settings of another shape are refused', () async {
    for (final answer in <Object?>[
      {'open': 'yes'},
      {'closed': true},
      [],
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));

      await expectLater(
        apiFor(server).signUpOpen('session-1'),
        throwsFormatException,
        reason: jsonEncode(answer),
      );
    }
  });
}
