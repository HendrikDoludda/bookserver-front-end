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
    required this.disabled,
    required this.twoFactor,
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

  /// Whether an admin disabled the account: it is signed out and can't sign in.
  final bool disabled;

  /// Whether they sign in with a code from an authenticator app as well as the password.
  final bool twoFactor;
}

/// A one-time code an admin hands over, which sets a new password through the reset screen as a
/// mailed one does. The server shows it only this once.
class HandedResetCode {
  const HandedResetCode({required this.code, required this.expiresAt});

  final String code;
  final DateTime expiresAt;
}

/// Which libraries a member sees.
class LibraryAccess {
  const LibraryAccess({required this.all, required this.libraryIds});

  /// Whether they see every library, ones added later too.
  final bool all;

  /// The libraries they see while [all] is off; kept while it is on.
  final Set<int> libraryIds;
}

/// The accounts on the server, for an admin: who they are, their role, and the help they need
/// when locked out. Nothing but the list works on the admin's own account: the server refuses
/// that with `own_account`.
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

  /// Disables the account, which signs it out everywhere, or enables it again; answers the account.
  Future<ManagedUser> setDisabled(
    String sessionToken,
    int userId, {
    required bool disabled,
  }) async {
    final path = '/api/v1/users/$userId/disabled';
    return _user(
      disabled
          ? await _client.putJson(path, bearer: sessionToken)
          : await _client.deleteJson(path, bearer: sessionToken),
    );
  }

  /// Deletes the account, with everything the server keeps for it.
  Future<void> delete(String sessionToken, int userId) =>
      _client.deleteJson('/api/v1/users/$userId', bearer: sessionToken);

  /// A new reset code for the account, which replaces one made or mailed before.
  Future<HandedResetCode> resetCode(String sessionToken, int userId) async =>
      switch (await _client.postJson(
        '/api/v1/users/$userId/password_reset_code',
        bearer: sessionToken,
      )) {
        {'code': final String code, 'expires_at': final int expiresAt} =>
          HandedResetCode(code: code, expiresAt: _fromUnixSeconds(expiresAt)),
        _ => throw const FormatException('Not a reset code.'),
      };

  /// Turns the account's two-factor authentication off, which signs it out everywhere, and answers
  /// the account. With email set up, the user gets a mail saying so.
  Future<ManagedUser> turnOffTwoFactor(String sessionToken, int userId) async =>
      _user(
        await _client.deleteJson(
          '/api/v1/users/$userId/two_factor',
          bearer: sessionToken,
        ),
      );

  /// Which libraries the account sees; an admin sees all of them, whatever this says.
  Future<LibraryAccess> libraryAccess(String sessionToken, int userId) async =>
      _access(
        await _client.getJson(
          '/api/v1/users/$userId/library_access',
          bearer: sessionToken,
        ),
      );

  /// Replaces which libraries the account sees, from its next request on, and answers them.
  /// Refused with `invalid_request` when one of them is gone.
  Future<LibraryAccess> setLibraryAccess(
    String sessionToken,
    int userId,
    LibraryAccess access,
  ) async => _access(
    await _client.putJson(
      '/api/v1/users/$userId/library_access',
      body: {'all': access.all, 'library_ids': access.libraryIds.toList()},
      bearer: sessionToken,
    ),
  );

  static LibraryAccess _access(Object? json) {
    if (json
        case {'all': final bool all, 'library_ids': final List<Object?> ids}
        when ids.every((id) => id is int)) {
      return LibraryAccess(all: all, libraryIds: {...ids.cast<int>()});
    }
    throw const FormatException('Not a library access.');
  }

  static ManagedUser _user(Object? json) => switch (json) {
    {
      'id': final int id,
      'username': final String username,
      'email': final String email,
      'email_verified': final bool emailVerified,
      'role': final String role,
      'created_at': final int createdAt,
      'last_login': final int? lastLogin,
      'disabled': final bool disabled,
      'two_factor': final bool twoFactor,
    } =>
      ManagedUser(
        id: id,
        username: username,
        email: email,
        emailVerified: emailVerified,
        isAdmin: role == 'admin',
        createdAt: _fromUnixSeconds(createdAt),
        lastSignIn: lastLogin == null ? null : _fromUnixSeconds(lastLogin),
        disabled: disabled,
        twoFactor: twoFactor,
      ),
    _ => throw const FormatException('Not a user.'),
  };
}

DateTime _fromUnixSeconds(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
