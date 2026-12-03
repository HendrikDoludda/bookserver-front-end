import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/chapter_list.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  /// The chapters of the book 5 for a server answering them with [answer].
  Future<ChapterList> chaptersFrom(
    Future<http.Response> Function() answer,
  ) async {
    final server = FakeServer(
      (request) => request.url.path == '/api/v1/books/5/chapters'
          ? answer()
          : Future.value(notFound()),
    );
    final session = SessionController(
      store: signedInStore(),
      client: server.client,
      platform: 'macos',
    );
    await session.load();
    final chapters = ChapterList(session: session, bookId: 5);
    addTearDown(chapters.dispose);
    return chapters;
  }

  test('none until they load, then those the server lists', () async {
    final chapters = await chaptersFrom(
      () async => jsonAnswer([
        {'id': 3, 'book_id': 5, 'name': 'Prologue', 'page': 0},
      ]),
    );
    var changes = 0;
    chapters.addListener(() => changes++);
    expect(chapters.value, isEmpty);

    await chapters.load();

    expect(chapters.value, [(id: 3, name: 'Prologue', page: 0)]);
    expect(changes, 1);
  });

  test(
    'a server older than chapters, a refusal or no answer leaves none',
    () async {
      for (final answer in [
        () async => notFound(),
        () async => jsonAnswer({'error': 'internal_error'}, 500),
        () async => jsonAnswer({'not': 'a list'}),
        () => Future<http.Response>.error(http.ClientException('offline')),
      ]) {
        final chapters = await chaptersFrom(answer);

        await chapters.load();

        expect(chapters.value, isEmpty);
      }
    },
  );

  test('chapters that arrive after the reader closed are dropped', () async {
    final answer = Completer<http.Response>();
    final server = FakeServer((_) => answer.future);
    final session = SessionController(
      store: signedInStore(),
      client: server.client,
      platform: 'macos',
    );
    await session.load();
    final chapters = ChapterList(session: session, bookId: 5);
    final loading = chapters.load();

    chapters.dispose();
    answer.complete(
      jsonAnswer([
        {'id': 3, 'book_id': 5, 'name': 'Prologue', 'page': 0},
      ]),
    );

    await expectLater(loading, completes);
  });

  /// Book 5's chapters on a server that answers each write as the real one would — an added
  /// chapter gets the id 9 — or with [refusal]'s key while it names one.
  Future<ChapterList> keptBy(String? Function() refusal) async {
    final server = FakeServer((request) async {
      if (refusal() case final key?) {
        return jsonAnswer({'error': key}, 400);
      }
      final body = request.body.isEmpty
          ? const <String, Object?>{}
          : jsonDecode(request.body) as Map<String, Object?>;
      return switch (request.method) {
        'POST' => jsonAnswer({'id': 9, 'book_id': 5, ...body}, 201),
        'PATCH' => jsonAnswer({
          'id': int.parse(request.url.pathSegments.last),
          'book_id': 5,
          ...body,
        }),
        _ => http.Response('', 204),
      };
    });
    final session = SessionController(
      store: signedInStore(),
      client: server.client,
      platform: 'macos',
    );
    await session.load();
    final chapters = ChapterList(session: session, bookId: 5)
      ..value = const [
        (id: 1, name: 'Prologue', page: 0),
        (id: 2, name: 'Epilogue', page: 20),
      ];
    addTearDown(chapters.dispose);
    return chapters;
  }

  test('an added, changed or removed chapter shows once the server has it, the list in page '
      'order', () async {
    final chapters = await keptBy(() => null);

    await chapters.add(name: 'Middle', page: 10);
    expect(chapters.value, [
      (id: 1, name: 'Prologue', page: 0),
      (id: 9, name: 'Middle', page: 10),
      (id: 2, name: 'Epilogue', page: 20),
    ]);

    await chapters.change(
      (id: 1, name: 'Prologue', page: 0),
      name: 'Coda',
      page: 30,
    );
    expect(chapters.value, [
      (id: 9, name: 'Middle', page: 10),
      (id: 2, name: 'Epilogue', page: 20),
      (id: 1, name: 'Coda', page: 30),
    ]);

    await chapters.remove((id: 2, name: 'Epilogue', page: 20));
    expect(chapters.value, [
      (id: 9, name: 'Middle', page: 10),
      (id: 1, name: 'Coda', page: 30),
    ]);
  });

  test(
    'a refused change throws its key and leaves the list as it was',
    () async {
      final chapters = await keptBy(() => 'invalid_chapter_page');
      final before = chapters.value;

      for (final change in <Future<void> Function()>[
        () => chapters.add(name: 'Past the end', page: 99),
        () => chapters.change(before.first, name: 'Prologue', page: 99),
        () => chapters.remove(before.first),
      ]) {
        await expectLater(
          change(),
          throwsA(
            isA<ApiException>().having(
              (error) => error.key,
              'key',
              'invalid_chapter_page',
            ),
          ),
        );
      }
      expect(chapters.value, before);
    },
  );
}
