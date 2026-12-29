import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:bookserver/data/annotation_list.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  /// An annotation exactly as the server sends one.
  Map<String, Object?> annotationJson(
    int id, {
    int page = 0,
    Object? rects = const [
      [0, 0.25, 1, 0.5],
    ],
    String? comment,
  }) => {
    'id': id,
    'book_id': 5,
    'page': page,
    'rects': rects,
    'comment': comment,
    'created_at': 1700000000,
    'updated_at': 1700000000,
  };

  Future<(AnnotationList, FakeServer)> listFrom(
    Future<http.Response> Function(http.Request request) answer,
  ) async {
    final server = FakeServer(answer);
    final session = SessionController(
      store: signedInStore(),
      client: server.client,
      platform: 'macos',
    );
    await session.load();
    return (AnnotationList(session: session, bookId: 5), server);
  }

  test(
    'loads what the user marked, whole numbers and fractions alike',
    () async {
      final (list, server) = await listFrom(
        (_) async => jsonAnswer([
          annotationJson(3, comment: 'Why?'),
          annotationJson(4, page: 2),
        ]),
      );
      addTearDown(list.dispose);

      expect(await list.load(), isTrue);

      expect(server.requests.single.url.path, '/api/v1/books/5/annotations');
      expect(
        server.requests.single.headers['authorization'],
        'Bearer session-1',
      );
      expect(list.value.map((annotation) => annotation.id), [3, 4]);
      expect(list.value.first.rects, [const Rect.fromLTRB(0, 0.25, 1, 0.5)]);
      expect(list.value.first.comment, 'Why?');
      expect(list.value.last.page, 2);
      expect(list.value.last.comment, isNull);
    },
  );

  test('says when they could not be loaded, and shows none', () async {
    for (final answer in <Future<http.Response> Function()>[
      () async => notFound(),
      () async => jsonAnswer({'not': 'a list'}),
      () async => jsonAnswer([
        annotationJson(
          3,
          rects: [
            [0, 0, 1],
          ],
        ),
      ]),
      () async => jsonAnswer([annotationJson(3)..remove('page')]),
      () => Future.error(http.ClientException('offline')),
    ]) {
      final (list, _) = await listFrom((_) => answer());
      addTearDown(list.dispose);

      expect(await list.load(), isFalse);
      expect(list.value, isEmpty);
    }
  });

  test('adds, comments and removes once the server has it', () async {
    final (list, server) = await listFrom((request) async {
      final body = request.body.isEmpty
          ? null
          : jsonDecode(request.body) as Map<String, Object?>;
      return switch (request.method) {
        'POST' => jsonAnswer(
          annotationJson(
            9,
            page: body!['page']! as int,
            rects: body['rects'],
            comment: body['comment'] as String?,
          ),
          201,
        ),
        'PATCH' => jsonAnswer(
          annotationJson(9, comment: body!['comment'] as String?),
        ),
        _ => http.Response('', 204),
      };
    });
    addTearDown(list.dispose);

    await list.add(page: 1, rects: [const Rect.fromLTRB(0.1, 0.2, 0.3, 0.4)]);
    expect(jsonDecode(server.requests.last.body), {
      'page': 1,
      'rects': [
        [0.1, 0.2, 0.3, 0.4],
      ],
    });
    final added = list.value.single;
    expect(added.page, 1);

    await list.setComment(added, 'Look');
    expect(server.requests.last.url.path, '/api/v1/annotations/9');
    expect(list.value.single.comment, 'Look');
    await list.setComment(added, null);
    expect(jsonDecode(server.requests.last.body), {
      'comment': null,
    }, reason: 'named, or the server would refuse it');
    expect(list.value.single.comment, isNull);

    await list.remove(added);
    expect(server.requests.last.method, 'DELETE');
    expect(list.value, isEmpty);
  });

  test('a refused change throws and leaves the list as it was', () async {
    final (list, _) = await listFrom(
      (request) async => request.method == 'GET'
          ? jsonAnswer([annotationJson(3)])
          : jsonAnswer({'error': 'annotation_too_long'}, 400),
    );
    addTearDown(list.dispose);
    await list.load();
    final before = list.value;

    final refused = throwsA(
      isA<ApiException>().having((e) => e.key, 'key', 'annotation_too_long'),
    );
    await expectLater(list.add(page: 0, rects: const []), refused);
    await expectLater(list.setComment(before.single, 'x'), refused);
    await expectLater(list.remove(before.single), refused);
    expect(list.value, same(before));
  });

  test('one added while they load stays, and shows once', () async {
    for (final alsoLoaded in [false, true]) {
      final loading = Completer<http.Response>();
      final (list, _) = await listFrom(
        (request) => request.method == 'GET'
            ? loading.future
            : Future.value(jsonAnswer(annotationJson(9), 201)),
      );
      addTearDown(list.dispose);
      final loaded = list.load();
      await list.add(page: 0, rects: const [Rect.fromLTRB(0, 0, 1, 1)]);

      loading.complete(
        jsonAnswer([annotationJson(3), if (alsoLoaded) annotationJson(9)]),
      );
      await loaded;

      expect(list.value.map((annotation) => annotation.id), [3, 9]);
    }
  });

  test('an answer after the reader closed is dropped', () async {
    final answer = Completer<http.Response>();
    final (list, _) = await listFrom((_) => answer.future);
    final loading = list.load();

    list.dispose();
    answer.complete(jsonAnswer([annotationJson(3)]));

    await expectLater(loading, completes);
  });
}
