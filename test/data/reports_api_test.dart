import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/report_text.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/screens.dart';

void main() {
  /// Runs [call] against a server answering [body] with [status]; also the request it got.
  Future<(T, http.Request)> asked<T>(
    Object? body,
    Future<T> Function(ReportsApi api) call, {
    int status = 200,
  }) async {
    final server = FakeServer((_) async => jsonAnswer(body, status));
    final answer = await call(ReportsApi(ApiClient(server.client, testOrigin)));
    return (answer, server.requests.single);
  }

  const entry = {
    'id': 7,
    'library_id': 9,
    'title': 'Trip',
    'created_at': 1800000000,
    'updated_at': 1800000060,
    'can_manage': false,
  };
  const whole = {
    ...entry,
    'revision': 3,
    'lines': [
      {'id': 'a', 'text': 'one'},
    ],
  };

  test('lists the reports', () async {
    final (reports, request) = await asked([
      entry,
    ], (api) => api.reports('session-1', 9));

    expect((reports.single.id, reports.single.title), (7, 'Trip'));
    expect(
      reports.single.updatedAt,
      DateTime.fromMillisecondsSinceEpoch(1800000060000),
    );
    expect(reports.single.libraryId, 9);
    expect(reports.single.canManage, isFalse);
    expect(
      '${request.method} ${request.url.path}',
      'GET /api/v1/reports/libraries/9/items',
    );
    expect(request.headers['authorization'], 'Bearer session-1');
  });

  test('a report is Markdown unless the server says Word', () {
    ReportKind of(Object? kind) =>
        ReportSummary.fromJson({...entry, 'kind': kind}).kind;

    expect(ReportSummary.fromJson(entry).kind, ReportKind.markdown);
    expect(of('markdown'), ReportKind.markdown);
    expect(of('word'), ReportKind.word);
  });

  test('asks for a Word document only when told to', () async {
    final (_, word) = await asked(
      whole,
      (api) => api.create('session-1', 9, 'Trip', kind: ReportKind.word),
      status: 201,
    );
    expect(word.body, '{"title":"Trip","kind":"word"}');
  });

  test('reads and saves a Word document', () async {
    const document = {
      ...entry,
      'kind': 'word',
      'revision': 4,
      'read_only': null,
      'blocks': [
        {
          'type': 'paragraph',
          'heading': null,
          'list': {'kind': 'number', 'level': 2},
          'spans': [
            {'type': 'text', 'text': 'one', 'bold': true, 'italic': false},
            {'type': 'kept', 'kept': 0, 'kind': 'link', 'text': 'there'},
          ],
        },
        {'type': 'kept', 'kept': 1, 'kind': 'table', 'text': 'cell'},
      ],
    };
    final (read, reading) = await asked(
      document,
      (api) => api.document('session-1', 7),
    );
    expect(
      '${reading.method} ${reading.url.path}',
      'GET /api/v1/reports/7/document',
    );
    expect((read.revision, read.readOnly), (4, null));
    expect(read.summary.kind, ReportKind.word);
    expect(read.blocks, const [
      WordParagraph(
        list: (numbered: true, level: 2),
        spans: [WordText('one', bold: true), WordKept(0)],
      ),
      WordKept(1),
    ]);
    final table = read.blocks.last as WordKept;
    expect((table.kind, table.text), ('table', 'cell'));

    final (_, saving) = await asked(
      document,
      (api) =>
          api.saveDocument('session-1', 7, basedOn: 4, blocks: read.blocks),
    );
    expect(
      '${saving.method} ${saving.url.path}',
      'PUT /api/v1/reports/7/document',
    );
    expect(jsonDecode(saving.body), {
      'based_on': 4,
      'blocks': [
        {
          'type': 'paragraph',
          'heading': null,
          'list': {'kind': 'number', 'level': 2},
          'spans': [
            {'type': 'text', 'text': 'one', 'bold': true, 'italic': false},
            {'type': 'kept', 'kept': 0},
          ],
        },
        {'type': 'kept', 'kept': 1},
      ],
    });
  });

  test('a document is read-only for whatever reason is given', () {
    expect(WordReadOnly.fromJson(null), isNull);
    expect(WordReadOnly.fromJson('signed'), WordReadOnly.signed);
    expect(WordReadOnly.fromJson('strict'), WordReadOnly.strict);
    expect(WordReadOnly.fromJson('new reason'), WordReadOnly.protected);
  });

  test('creates, reads, renames and deletes one', () async {
    final (created, creation) = await asked(
      whole,
      (api) => api.create('session-1', 9, 'Trip'),
      status: 201,
    );
    expect(created.revision, 3);
    expect(created.lines, const [ReportLine('a', 'one')]);
    expect(
      '${creation.method} ${creation.url.path}',
      'POST /api/v1/reports/libraries/9/items',
    );
    expect(creation.body, '{"title":"Trip"}');

    final (read, reading) = await asked(
      whole,
      (api) => api.report('session-1', 7),
    );
    expect(read.summary.title, 'Trip');
    expect(reading.url.path, '/api/v1/reports/7');

    final (renamed, renaming) = await asked({
      ...entry,
      'title': 'Way',
    }, (api) => api.rename('session-1', 7, 'Way'));
    expect(renamed.title, 'Way');
    expect(
      '${renaming.method} ${renaming.url.path} ${renaming.body}',
      'PATCH /api/v1/reports/7 {"title":"Way"}',
    );

    final (_, deletion) = await asked(
      null,
      (api) => api.delete('session-1', 7),
    );
    expect(
      '${deletion.method} ${deletion.url.path}',
      'DELETE /api/v1/reports/7',
    );
  });

  test('sends edits with the revision they were made on', () async {
    final (changes, request) = await asked(
      {
        'revision': 5,
        'ops': [
          {
            'revision': 5,
            'op': {'type': 'insert', 'line': 'x', 'after': null, 'text': 'y'},
          },
        ],
      },
      (api) => api.send(
        'session-1',
        7,
        basedOn: 4,
        edits: const [
          SentEdit('op-1', EditLine('a', 'two')),
          SentEdit('op-2', DeleteLine('b')),
        ],
      ),
    );

    expect(changes.revision, 5);
    expect(changes.edits, const [
      (revision: 5, edit: InsertLine('x', after: null, text: 'y')),
    ]);
    expect(request.url.path, '/api/v1/reports/7/ops');
    expect(
      request.body,
      '{"based_on":4,"ops":['
      '{"id":"op-1","op":{"type":"edit","line":"a","text":"two"}},'
      '{"id":"op-2","op":{"type":"delete","line":"b"}}]}',
    );
  });

  test('reads versions, one of them, and restores it', () async {
    final (versions, listing) = await asked([
      {'revision': 3, 'created_at': 1800000060},
    ], (api) => api.versions('session-1', 7));
    expect(versions.single.revision, 3);
    expect(listing.url.path, '/api/v1/reports/7/versions');

    final (lines, reading) = await asked({
      'revision': 3,
      'lines': whole['lines'],
    }, (api) => api.version('session-1', 7, 3));
    expect(lines, const [ReportLine('a', 'one')]);
    expect(reading.url.path, '/api/v1/reports/7/versions/3');

    final (restored, restoring) = await asked(
      whole,
      (api) => api.restore('session-1', 7, 3),
    );
    expect(restored.revision, 3);
    expect(
      '${restoring.url.path} ${restoring.body}',
      '/api/v1/reports/7/restorations {"revision":3}',
    );
  });

  test("reads a report's file, and none from an answer without it", () async {
    Future<ReportSummary> read(Map<String, Object?> more) async {
      final (reports, _) = await asked([
        {...entry, ...more},
      ], (api) => api.reports('session-1', 9));
      return reports.single;
    }

    final deep = await read({'file': 'Trips/Italy/Rome.md'});
    expect(
      (deep.file, deep.folder, deep.fileFailed),
      ('Trips/Italy/Rome.md', 'Trips/Italy', false),
    );
    final top = await read({'file': 'Rome.md', 'file_failed': true});
    expect((top.folder, top.fileFailed), ('', true));
    final none = await read(const {});
    expect((none.file, none.folder, none.fileFailed), (null, '', false));
  });

  test('creates one in a folder of the library', () async {
    final (_, creation) = await asked(
      whole,
      (api) => api.create('session-1', 9, 'Rome', folder: 'Trips/Italy'),
      status: 201,
    );
    expect(creation.body, '{"title":"Rome","folder":"Trips/Italy"}');
  });

  test('refuses answers that are something else', () {
    for (final body in <Object?>[
      null,
      const <Object?>[1],
      const {'id': 7},
    ]) {
      expect(
        asked(body, (api) => api.reports('session-1', 9)),
        throwsFormatException,
      );
      expect(
        asked(body, (api) => api.report('session-1', 7)),
        throwsFormatException,
      );
      expect(
        asked(body, (api) => api.versions('session-1', 7)),
        throwsFormatException,
      );
    }
  });
}
