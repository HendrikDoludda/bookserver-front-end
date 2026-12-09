import 'package:bookserver/data/api_client.dart';

/// The signed-in user's own account.
class Account {
  const Account({
    required this.id,
    required this.username,
    required this.email,
    required this.isAdmin,
  });

  final int id;
  final String username;
  final String email;

  /// Whether the user may manage the server: its libraries, series and folders.
  final bool isAdmin;
}

/// What asking for a new email address led to.
enum EmailChangeAnswer {
  /// A code went to the new address; [AccountApi.confirmEmailChange] makes it the account's.
  codeSent,

  /// Mail is off on the server, so the address changed at once.
  changed,
}

class AccountApi {
  AccountApi(this._client);

  final ApiClient _client;

  /// The signed-in user's own account, with their role.
  Future<Account> account(String sessionToken) async {
    final json = await _client.getJson('/api/v1/account', bearer: sessionToken);
    if (json case {
      'id': final int id,
      'username': final String username,
      'email': final String email,
      'role': final String role,
    }) {
      return Account(
        id: id,
        username: username,
        email: email,
        isAdmin: role == 'admin',
      );
    }
    throw const FormatException('Not an account.');
  }

  /// Sets a new password once the server re-checks [currentPassword]. The server signs the
  /// user's other devices out; this session stays.
  Future<void> changePassword(
    String sessionToken, {
    required String currentPassword,
    required String newPassword,
    required String newPasswordRepeat,
  }) async {
    await _client.putJson(
      '/api/v1/account/password',
      body: {
        'current_password': currentPassword,
        'new_password': newPassword,
        'new_password_repeat': newPasswordRepeat,
      },
      bearer: sessionToken,
    );
  }

  Future<void> changeUsername(String sessionToken, String newUsername) async {
    await _client.putJson(
      '/api/v1/account/username',
      body: {'new_username': newUsername},
      bearer: sessionToken,
    );
  }

  /// Asks to move the account to [newEmail] once the server re-checks [password]. Asking again
  /// sends a new code, unless one went out less than a minute ago.
  Future<EmailChangeAnswer> changeEmail(
    String sessionToken, {
    required String newEmail,
    required String password,
  }) async {
    final status = await _client.putForStatus(
      '/api/v1/account/email',
      body: {'new_email': newEmail, 'password': password},
      bearer: sessionToken,
    );
    return switch (status) {
      202 => EmailChangeAnswer.codeSent,
      204 => EmailChangeAnswer.changed,
      _ => throw FormatException('HTTP $status to an email change'),
    };
  }

  /// Makes the address the code went to the account's own.
  Future<void> confirmEmailChange(String sessionToken, String code) async {
    await _client.postJson(
      '/api/v1/account/email/confirm',
      body: {'code': code},
      bearer: sessionToken,
    );
  }
}
