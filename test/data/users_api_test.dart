import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/users_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  UsersApi apiFor(FakeServer server) =>
      UsersApi(ApiClient(server.client, origin));

  /// An account exactly as the server sends one.
  Map<String, Object?> user({
    int id = 2,
    String role = 'member',
    bool emailVerified = false,
    int? lastLogin,
  }) => {
    'id': id,
    'username': 'bob',
    'email': 'bob@example.com',
    'email_verified': emailVerified,
    'role': role,
    'created_at': 1700000000,
    'last_login': lastLogin,
  };

  test('users reads every field of every account, with the session', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        user(id: 1, role: 'admin', emailVerified: true, lastLogin: 1800000000),
        user(),
      ]),
    );

    final users = await apiFor(server).users('session-1');

    final [admin, member] = users;
    expect(admin.id, 1);
    expect(admin.username, 'bob');
    expect(admin.email, 'bob@example.com');
    expect(admin.emailVerified, isTrue);
    expect(admin.isAdmin, isTrue);
    expect(admin.createdAt, DateTime.utc(2023, 11, 14, 22, 13, 20));
    expect(admin.lastSignIn, DateTime.utc(2027, 1, 15, 8));
    expect(member.isAdmin, isFalse);
    expect(member.emailVerified, isFalse);
    expect(member.lastSignIn, isNull);
    final request = server.requests.single;
    expect(request.method, 'GET');
    expect(request.url.path, '/api/v1/users');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('an answer that is not a list of accounts is refused', () async {
    for (final answer in <Object?>[
      {'users': []},
      [
        {...user()}..remove('last_login'),
      ],
      [
        {...user(), 'created_at': '2023-11-14'},
      ],
      [
        {...user(), 'role': null},
      ],
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));

      await expectLater(
        apiFor(server).users('session-1'),
        throwsFormatException,
        reason: jsonEncode(answer),
      );
    }
  });

  test(
    'changeRole sends the role alone, and answers the account as it is now',
    () async {
      final server = FakeServer(
        (request) async => jsonAnswer(
          user(role: (jsonDecode(request.body) as Map)['role'] as String),
        ),
      );
      final api = apiFor(server);

      final admin = await api.changeRole('session-1', 2, admin: true);
      final member = await api.changeRole('session-1', 2, admin: false);

      expect(admin.isAdmin, isTrue);
      expect(member.isAdmin, isFalse);
      expect(
        [
          for (final request in server.requests)
            '${request.method} ${request.url.path} ${request.body}',
        ],
        [
          'PATCH /api/v1/users/2 {"role":"admin"}',
          'PATCH /api/v1/users/2 {"role":"member"}',
        ],
      );
      expect(
        server.requests.first.headers['authorization'],
        'Bearer session-1',
      );
    },
  );

  test('markEmailVerified sends that alone, and answers the account', () async {
    final server = FakeServer(
      (_) async => jsonAnswer(user(emailVerified: true)),
    );

    final verified = await apiFor(server).markEmailVerified('session-1', 2);

    expect(verified.emailVerified, isTrue);
    final request = server.requests.single;
    expect(request.method, 'PATCH');
    expect(request.url.path, '/api/v1/users/2');
    expect(request.body, '{"email_verified":true}');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('the last admin made a member is refused with its key', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'last_admin'}, 409),
    );

    await expectLater(
      apiFor(server).changeRole('session-1', 1, admin: false),
      throwsA(
        isA<ApiException>()
            .having((error) => error.status, 'status', 409)
            .having((error) => error.key, 'key', 'last_admin'),
      ),
    );
  });
}
