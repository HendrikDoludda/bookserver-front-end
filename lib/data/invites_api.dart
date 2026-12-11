import 'package:bookserver/data/api_client.dart';

/// An invite nobody signed up with yet, as an admin sees it: never its code.
class OpenInvite {
  const OpenInvite({
    required this.id,
    required this.createdBy,
    required this.createdAt,
    required this.expiresAt,
  });

  final int id;

  /// The username of the admin who made it.
  final String createdBy;

  final DateTime createdAt;
  final DateTime expiresAt;
}

/// An invite just made: its code, which the server shows only this once.
class NewInvite {
  const NewInvite({
    required this.id,
    required this.code,
    required this.expiresAt,
  });

  final int id;
  final String code;
  final DateTime expiresAt;
}

/// Who may create an account on the server, for an admin: the invites, each good for one sign-up
/// within its 7 days, and the switch that lets anyone sign up without one.
class InvitesApi {
  InvitesApi(this._client);

  final ApiClient _client;

  /// The invites nobody signed up with yet and still within their time, newest first.
  Future<List<OpenInvite>> invites(String sessionToken) async {
    final json = await _client.getJson('/api/v1/invites', bearer: sessionToken);
    if (json is! List<Object?>) {
      throw const FormatException('Not a list of invites.');
    }
    return [
      for (final entry in json)
        switch (entry) {
          {
            'id': final int id,
            'created_by': final String createdBy,
            'created_at': final int createdAt,
            'expires_at': final int expiresAt,
          } =>
            OpenInvite(
              id: id,
              createdBy: createdBy,
              createdAt: _fromUnixSeconds(createdAt),
              expiresAt: _fromUnixSeconds(expiresAt),
            ),
          _ => throw const FormatException('Not an invite.'),
        },
    ];
  }

  /// Makes an invite, and answers its code.
  Future<NewInvite> create(String sessionToken) async =>
      switch (await _client.postJson('/api/v1/invites', bearer: sessionToken)) {
        {
          'id': final int id,
          'code': final String code,
          'expires_at': final int expiresAt,
        } =>
          NewInvite(id: id, code: code, expiresAt: _fromUnixSeconds(expiresAt)),
        _ => throw const FormatException('Not a new invite.'),
      };

  /// Withdraws the invite, so its code no longer works. Refused with `invite_not_found` once it
  /// was used or is gone.
  Future<void> withdraw(String sessionToken, int inviteId) =>
      _client.deleteJson('/api/v1/invites/$inviteId', bearer: sessionToken);

  /// Whether anyone may sign up without an invite.
  Future<bool> signUpOpen(String sessionToken) async => _open(
    await _client.getJson('/api/v1/settings/sign_up', bearer: sessionToken),
  );

  /// Lets anyone sign up without an invite, or only someone with one; answers the switch as it is
  /// now.
  Future<bool> setSignUpOpen(String sessionToken, {required bool open}) async =>
      _open(
        await _client.putJson(
          '/api/v1/settings/sign_up',
          body: {'open': open},
          bearer: sessionToken,
        ),
      );

  static bool _open(Object? json) => switch (json) {
    {'open': final bool open} => open,
    _ => throw const FormatException('Not the sign-up settings.'),
  };
}

DateTime _fromUnixSeconds(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
