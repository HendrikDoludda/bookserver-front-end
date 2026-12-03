import 'dart:async';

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
}
