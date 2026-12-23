import 'package:bookserver/data/api_client.dart';
import 'package:flutter/foundation.dart' show immutable;

/// A module compiled into the server — `books`, `music`, `video`, `photos`, or one this app doesn't know —
/// and whether an admin has it switched on.
@immutable
class ServerModule {
  const ServerModule({required this.name, required this.enabled});

  final String name;
  final bool enabled;
}

/// The server's modules: which are compiled in and switched on, and switching one.
class ModulesApi {
  ModulesApi(this._client);

  final ApiClient _client;

  /// Every module compiled into the server, in the server's order.
  Future<List<ServerModule>> modules(String sessionToken) async {
    final json = await _client.getJson('/api/v1/modules', bearer: sessionToken);
    if (json is! List<Object?>) {
      throw const FormatException('Not a list of modules.');
    }
    return [for (final entry in json) _module(entry)];
  }

  /// Switches the module [name] on or off, for an admin, and answers it as it is now.
  Future<ServerModule> switchModule(
    String sessionToken,
    String name, {
    required bool enabled,
  }) async => _module(
    await _client.patchJson(
      '/api/v1/modules/${Uri.encodeComponent(name)}',
      body: {'enabled': enabled},
      bearer: sessionToken,
    ),
  );

  static ServerModule _module(Object? json) => switch (json) {
    {'name': final String name, 'enabled': final bool enabled} => ServerModule(
      name: name,
      enabled: enabled,
    ),
    _ => throw const FormatException('Not a module.'),
  };
}
