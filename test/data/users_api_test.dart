import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/users_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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
    bool disabled = false,
    bool twoFactor = false,
  }) => {
    'id': id,
    'username': 'bob',
    'email': 'bob@example.com',
    'email_verified': emailVerified,
    'role': role,
    'created_at': 1700000000,
    'last_login': lastLogin,
    'disabled': disabled,
    'two_factor': twoFactor,
  };

  test('users reads every field of every account, with the session', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        user(
          id: 1,
          role: 'admin',
          emailVerified: true,
          lastLogin: 1800000000,
          twoFactor: true,
        ),
        user(disabled: true),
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
    expect(admin.disabled, isFalse);
    expect(admin.twoFactor, isTrue);
    expect(member.isAdmin, isFalse);
    expect(member.emailVerified, isFalse);
    expect(member.lastSignIn, isNull);
    expect(member.disabled, isTrue);
    expect(member.twoFactor, isFalse);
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
      [
        {...user()}..remove('disabled'),
      ],
      [
        {...user(), 'two_factor': 'on'},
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

  test('setDisabled puts the mark on or takes it off, with no body, and answers the account', () async {
    final server = FakeServer(
      (request) async => jsonAnswer(user(disabled: request.method == 'PUT')),
    );
    final api = apiFor(server);

    final disabled = await api.setDisabled('session-1', 2, disabled: true);
    final enabled = await api.setDisabled('session-1', 2, disabled: false);

    expect(disabled.disabled, isTrue);
    expect(enabled.disabled, isFalse);
    expect(
      [
        for (final request in server.requests)
          '${request.method} ${request.url.path} ${request.body}'
              ' ${request.headers['authorization']}',
      ],
      [
        'PUT /api/v1/users/2/disabled  Bearer session-1',
        'DELETE /api/v1/users/2/disabled  Bearer session-1',
      ],
    );
  });

  test(
    'delete sends the account\'s DELETE and takes the empty answer',
    () async {
      final server = FakeServer((_) async => http.Response('', 204));

      await apiFor(server).delete('session-1', 2);

      final request = server.requests.single;
      expect(request.method, 'DELETE');
      expect(request.url.path, '/api/v1/users/2');
      expect(request.headers['authorization'], 'Bearer session-1');
    },
  );

  test('resetCode answers the code and when it stops working', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'code': 'K7M2QX9P', 'expires_at': 1800000000}),
    );

    final code = await apiFor(server).resetCode('session-1', 2);

    expect(code.code, 'K7M2QX9P');
    expect(code.expiresAt, DateTime.utc(2027, 1, 15, 8));
    final request = server.requests.single;
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/users/2/password_reset_code');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('an answer that is not a reset code is refused', () async {
    for (final answer in <Object?>[
      {'code': 'K7M2QX9P'},
      {'code': 7, 'expires_at': 1800000000},
      ['K7M2QX9P'],
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));

      await expectLater(
        apiFor(server).resetCode('session-1', 2),
        throwsFormatException,
        reason: jsonEncode(answer),
      );
    }
  });

  test('turnOffTwoFactor sends the DELETE and answers the account', () async {
    final server = FakeServer((_) async => jsonAnswer(user()));

    final changed = await apiFor(server).turnOffTwoFactor('session-1', 2);

    expect(changed.twoFactor, isFalse);
    final request = server.requests.single;
    expect(request.method, 'DELETE');
    expect(request.url.path, '/api/v1/users/2/two_factor');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('an action on your own account is refused with its key', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'error': 'own_account'}, 409),
    );
    final api = apiFor(server);

    for (final action in <Future<Object?> Function()>[
      () => api.setDisabled('session-1', 1, disabled: true),
      () => api.delete('session-1', 1),
      () => api.resetCode('session-1', 1),
      () => api.turnOffTwoFactor('session-1', 1),
    ]) {
      await expectLater(
        action(),
        throwsA(
          isA<ApiException>()
              .having((error) => error.status, 'status', 409)
              .having((error) => error.key, 'key', 'own_account'),
        ),
      );
    }
  });

  test('library access is read and replaced, each answer read', () async {
    final server = FakeServer(
      (request) async => jsonAnswer(
        request.method == 'GET'
            ? {'all': true, 'library_ids': <int>[]}
            : {
                'all': false,
                'library_ids': [3, 5],
              },
      ),
    );
    final api = apiFor(server);

    final before = await api.libraryAccess('session-1', 2);
    final after = await api.setLibraryAccess(
      'session-1',
      2,
      const LibraryAccess(all: false, libraryIds: {3, 5}),
    );

    expect(before.all, isTrue);
    expect(before.libraryIds, isEmpty);
    expect(after.all, isFalse);
    expect(after.libraryIds, {3, 5});
    final [get, put] = server.requests;
    expect(get.method, 'GET');
    expect(put.method, 'PUT');
    for (final request in [get, put]) {
      expect(request.url.path, '/api/v1/users/2/library_access');
      expect(request.headers['authorization'], 'Bearer session-1');
    }
    expect(jsonDecode(put.body), {
      'all': false,
      'library_ids': [3, 5],
    });
  });

  test('an answer that is not a library access is refused', () async {
    for (final answer in <Object?>[
      <Object?>[],
      {'all': true},
      {'all': 1, 'library_ids': <int>[]},
      {
        'all': false,
        'library_ids': ['3'],
      },
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));

      await expectLater(
        apiFor(server).libraryAccess('session-1', 2),
        throwsFormatException,
      );
    }
  });
}
