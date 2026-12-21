import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/modules_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_server.dart';

void main() {
  final origin = Uri.parse('https://books.example.ts.net');
  ModulesApi apiFor(FakeServer server) =>
      ModulesApi(ApiClient(server.client, origin));

  test('lists the modules in the server\'s order, with the session', () async {
    final server = FakeServer(
      (_) async => jsonAnswer([
        {'name': 'books', 'enabled': true},
        {'name': 'music', 'enabled': false},
        {'name': 'radio', 'enabled': true},
      ]),
    );

    final modules = await apiFor(server).modules('session-1');

    expect(
      [for (final module in modules) (module.name, module.enabled)],
      [('books', true), ('music', false), ('radio', true)],
    );
    final request = server.requests.single;
    expect(request.method, 'GET');
    expect(request.url.path, '/api/v1/modules');
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('refuses an answer of another shape', () async {
    for (final answer in <Object?>[
      {'name': 'books', 'enabled': true},
      [
        {'name': 'books'},
      ],
      [
        {'name': 'books', 'enabled': 1},
      ],
    ]) {
      final server = FakeServer((_) async => jsonAnswer(answer));
      await expectLater(
        apiFor(server).modules('session-1'),
        throwsFormatException,
        reason: '$answer',
      );
    }
  });

  test('switches a module with a PATCH, and answers it as it is now', () async {
    final server = FakeServer(
      (_) async => jsonAnswer({'name': 'video', 'enabled': false}),
    );

    final module = await apiFor(server)
        .switchModule('session-1', 'video', enabled: false);

    expect((module.name, module.enabled), ('video', false));
    final request = server.requests.single;
    expect(request.method, 'PATCH');
    expect(request.url.path, '/api/v1/modules/video');
    expect(request.headers['authorization'], 'Bearer session-1');
    expect(jsonDecode(request.body), {'enabled': false});
  });
}
