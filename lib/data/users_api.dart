import 'package:bookserver/data/api_client.dart';

/// An account as an admin manages it.
class ManagedUser {
  const ManagedUser({
    required this.id,
    required this.username,
    required this.email,
    required this.emailVerified,
    required this.isAdmin,
    required this.createdAt,
    required this.lastSignIn,
  });

  final int id;
  final String username;
  final String email;

  /// Whether the address is proved theirs — by the code mailed to it, or an admin's word; until
  /// then they can't sign in.
  final bool emailVerified;

  /// Whether they may manage the server; otherwise they are a member, who reads.
  final bool isAdmin;

  final DateTime createdAt;

  /// Null while they never signed in.
  final DateTime? lastSignIn;
}

/// The accounts on the server, for an admin: who they are, and their role.
class UsersApi {
  UsersApi(this._client);

  final ApiClient _client;

  /// Every account, in the order they were made.
  Future<List<ManagedUser>> users(String sessionToken) async {
    final json = await _client.getJson('/api/v1/users', bearer: sessionToken);
    if (json is! List<Object?>) {
      throw const FormatException('Not a list of users.');
    }
    return [for (final entry in json) _user(entry)];
  }

  /// Makes the account an admin, or a member, and answers it as it is now. Refused with
  /// `last_admin` for the last admin made a member.
  Future<ManagedUser> changeRole(
    String sessionToken,
    int userId, {
    required bool admin,
  }) async => _user(
    await _client.patchJson(
      '/api/v1/users/$userId',
      body: {'role': admin ? 'admin' : 'member'},
      bearer: sessionToken,
    ),
  );

  /// Marks the account's email address as verified, so they can sign in without the code mailed
  /// to them, and answers the account. The server has no way back.
  Future<ManagedUser> markEmailVerified(
    String sessionToken,
    int userId,
  ) async => _user(
    await _client.patchJson(
      '/api/v1/users/$userId',
      body: {'email_verified': true},
      bearer: sessionToken,
    ),
  );

  static ManagedUser _user(Object? json) => switch (json) {
    {
      'id': final int id,
      'username': final String username,
      'email': final String email,
      'email_verified': final bool emailVerified,
      'role': final String role,
      'created_at': final int createdAt,
      'last_login': final int? lastLogin,
    } =>
      ManagedUser(
        id: id,
        username: username,
        email: email,
        emailVerified: emailVerified,
        isAdmin: role == 'admin',
        createdAt: _fromUnixSeconds(createdAt),
        lastSignIn: lastLogin == null ? null : _fromUnixSeconds(lastLogin),
      ),
    _ => throw const FormatException('Not a user.'),
  };
}

DateTime _fromUnixSeconds(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
