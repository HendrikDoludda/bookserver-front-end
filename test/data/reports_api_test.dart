import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/report_text.dart';
import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/sheet_rules.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_server.dart';
import '../support/report_server.dart';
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

  test('a file that comes slowly but steadily outlasts the timeout', () async {
    // Each gap is far below the timeout, all of them together far above it.
    Stream<List<int>> slowly() async* {
      for (var byte = 0; byte < 10; byte++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        yield [byte];
      }
    }

    http.BaseRequest? asked;
    final client = MockClient.streaming((request, _) async {
      asked = request;
      return http.StreamedResponse(slowly(), 200);
    });
    final api = ReportsApi(
      ApiClient(client, testOrigin, timeout: const Duration(milliseconds: 200)),
    );

    expect(await api.file('session-1', 7), [for (var i = 0; i < 10; i++) i]);
    expect(asked!.url.path, '/api/v1/reports/7/file');
    expect(asked!.headers['authorization'], 'Bearer session-1');
  });

  test('a refused file is an error, not its answer', () async {
    await expectLater(
      asked({'error': 'not_found'}, (api) => api.file('s', 7), status: 404),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 404)),
    );
  });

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

  test('a report is Markdown unless the server says otherwise', () {
    ReportKind of(Object? kind) =>
        ReportSummary.fromJson({...entry, 'kind': kind}).kind;

    expect(ReportSummary.fromJson(entry).kind, ReportKind.markdown);
    expect(of('markdown'), ReportKind.markdown);
    expect(of('word'), ReportKind.word);
    expect(of('excel'), ReportKind.excel);
    expect(of('powerpoint'), ReportKind.powerpoint);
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
    const look = {
      'type': 'text',
      'text': 'one',
      'bold': true,
      'italic': null,
      'underline': false,
      'color': '#00ff0a',
      'highlight': 'none',
      'font': 'Arial',
      'half_points': 23,
    };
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
          'style': 'Sub',
          'alignment': 'justify',
          'spans': [
            look,
            {'type': 'kept', 'kept': 0, 'kind': 'link', 'text': 'there'},
          ],
        },
        {'type': 'kept', 'kept': 1, 'kind': 'table', 'text': 'cell'},
      ],
      'styles': [
        {
          'id': 'Sub',
          'name': 'Subtitle',
          'is_default': false,
          'heading': null,
          'list': null,
          'next': 'Normal',
          'alignment': 'center',
          'bold': true,
          'italic': null,
          'color': '#595959',
          'half_points': 28,
        },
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
        style: 'Sub',
        align: WordAlign.justify,
        spans: [
          WordText(
            'one',
            bold: true,
            underline: false,
            color: 0xFF00FF0A,
            highlight: WordLook.plain,
            font: 'Arial',
            halfPoints: 23,
          ),
          WordKept(0),
        ],
      ),
      WordKept(1),
    ]);
    final style = read.styles.of('Sub');
    expect(
      (style.name, style.next, style.align, style.isDefault),
      ('Subtitle', 'Normal', WordAlign.center, false),
    );
    expect(
      style.look,
      const WordLook(bold: true, color: 0xFF595959, halfPoints: 28),
    );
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
          'style': 'Sub',
          'alignment': 'justify',
          'spans': [
            look,
            {'type': 'kept', 'kept': 0},
          ],
        },
        {'type': 'kept', 'kept': 1},
      ],
      'looks': true,
    });
  });

  test('reads and saves a PowerPoint file', () async {
    const presentation = {
      ...entry,
      'kind': 'powerpoint',
      'revision': 4,
      'read_only': 'strict',
      'width': 960,
      'height': 540,
      'backdrops': <Object?>[],
      'slides': <Object?>[],
    };
    final (read, reading) = await asked(
      presentation,
      (api) => api.presentation('session-1', 7),
    );
    expect(reading.url.path, '/api/v1/reports/7/presentation');
    expect((read.revision, read.readOnly), (4, DocumentReadOnly.strict));
    final (_, saving) = await asked(
      presentation,
      (api) => api.savePresentation(
        'session-1',
        7,
        basedOn: 4,
        changes: [
          TextChange((slide: 2, text: 1), [SlideParagraph(1, const [])]),
        ],
      ),
    );
    expect(saving.method, 'PUT');
    expect(
      saving.body,
      '{"based_on":4,"changes":[{"slide":2,"text":1,'
      '"paragraphs":[{"level":1,"spans":[]}]}]}',
    );
    expect(
      ReportsApi.picturePath(7, 12, 4),
      '/api/v1/reports/7/presentation/pictures/12?revision=4',
    );
  });

  test('reads and saves an Excel file', () async {
    const workbook = {
      ...entry,
      'kind': 'excel',
      'revision': 4,
      'read_only': 'signed',
      'sheets': [
        {'sheet': 1, 'name': 'Costs'},
      ],
      'sheet': {
        'sheet': 1,
        'protected': true,
        'frozen_rows': 1,
        'frozen_columns': 0,
        'default_width': 10,
        'columns': [
          {'first': 1, 'last': 2, 'width': 12.5, 'hidden': false},
        ],
        'rows': [
          {'row': 3, 'height': null, 'hidden': true},
        ],
        'merged': ['A1:C1'],
        'tables': ['E1:F9'],
        'default_size': 10.5,
        'locked': [
          {'area': 'B2', 'why': 'pivot'},
        ],
        'looks': [
          {
            'bold': true,
            'italic': false,
            'color': '#ff0000',
            'fill': null,
            'align': 'center',
            'format': 'percent',
            'underline': true,
            'size': 14.5,
            'vertical': 'top',
            'wrap': true,
            'borders': {
              'left': {'width': 'medium', 'color': '#00ff00'},
              'top': {'width': 'thin', 'color': null},
            },
            'number_format': {
              'kind': 'currency',
              'decimals': 3,
              'currency': 'euro',
            },
          },
        ],
        'cells': [
          {
            'cell': 'A1',
            'value': {'type': 'text', 'text': 'Title'},
            'look': 0,
          },
          {
            'cell': 'B2',
            'value': {'type': 'number', 'number': 1},
            'shown': '100%',
            'look': 0,
            'numeric': true,
          },
          {
            'cell': 'C2',
            'value': {'type': 'formula', 'formula': 'B2'},
            'shown': '',
            'look': 0,
            'outdated': true,
          },
        ],
      },
    };
    final (read, reading) = await asked(
      workbook,
      (api) => api.workbook('session-1', 7, sheet: 1, language: 'de'),
    );
    expect(
      '${reading.method} ${reading.url.path}?${reading.url.query}',
      'GET /api/v1/reports/7/workbook?sheet=1&language=de',
    );
    expect((read.revision, read.readOnly), (4, DocumentReadOnly.signed));
    expect(read.sheets, [(number: 1, name: 'Costs')]);
    final sheet = read.sheet;
    expect((sheet.number, sheet.protected, sheet.frozenRows), (1, true, 1));
    expect(sheet.columns, [(first: 1, last: 2, width: 12.5, hidden: false)]);
    expect(sheet.rows, [(row: 3, height: null, hidden: true)]);
    expect(sheet.merged, [Area.parse('A1:C1')]);
    expect(sheet.tables, [Area.parse('E1:F9')]);
    expect(sheet.defaultSize, 10.5);
    expect(sheet.lockAt((row: 2, column: 2)), CellLock.pivot);
    final title = sheet.cellAt((row: 1, column: 1));
    expect((title.shown, title.look.color), ('Title', 0xFFFF0000));
    expect(
      (title.look.bold, title.look.align, title.look.format),
      (true, CellAlign.center, CellFormat.percent),
    );
    expect(
      (title.look.underline, title.look.strikethrough, title.look.size),
      (true, false, 14.5),
    );
    expect((title.look.vertical, title.look.wrap), (CellVertical.top, true));
    expect(title.look.borders, (
      left: (width: LineWidth.medium, color: 0xFF00FF00),
      right: null,
      top: (width: LineWidth.thin, color: null),
      bottom: null,
    ));
    expect(title.look.numberLook, (
      kind: NumberKind.currency,
      decimals: 3,
      currency: Currency.euro,
    ));
    final number = sheet.cellAt((row: 2, column: 2));
    expect((number.value, number.shown), (const NumberCell(1), '100%'));
    expect(sheet.cellAt((row: 2, column: 3)).outdated, isTrue);
    expect(sheet.cellAt((row: 9, column: 9)).value, const EmptyCell());

    final (_, saving) = await asked(
      workbook,
      (api) => api.saveWorkbook(
        'session-1',
        7,
        basedOn: 4,
        changes: WorkbookChanges(
          cells: const [
            CellChange(1, (row: 2, column: 27), value: DateCell('2026-12-24')),
            CellChange(1, (row: 1, column: 1), look: {'bold': false}),
          ],
          sizes: const [
            (sheet: 1, line: SheetLines.rows, first: 2, last: 3, size: 20),
          ],
          merges: [
            (sheet: 1, merge: [Area.parse('A1:B2')], split: const []),
          ],
          rules: [
            (
              sheet: 1,
              rules: [
                (id: 3, changed: null),
                (
                  id: null,
                  changed: RuleContent(
                    areas: [Area.parse('A1:A9')],
                    test: const CompareTest(
                      RuleOperator.between,
                      NumberCell(1),
                      NumberCell(2),
                    ),
                    look: const RuleLook(bold: true, fill: 0xFFFFFF00),
                  ),
                ),
              ],
            ),
          ],
        ),
        sheet: 1,
        language: 'de',
      ),
    );
    expect(
      '${saving.method} ${saving.url.path}',
      'PUT /api/v1/reports/7/workbook',
    );
    expect(jsonDecode(saving.body), {
      'based_on': 4,
      'changes': [
        {
          'sheet': 1,
          'cell': 'AA2',
          'value': {'type': 'date', 'date': '2026-12-24'},
        },
        {'sheet': 1, 'cell': 'A1', 'bold': false},
      ],
      'sizes': [
        {'sheet': 1, 'line': 'rows', 'first': 2, 'last': 3, 'size': 20.0},
      ],
      'merges': [
        {
          'sheet': 1,
          'merge': ['A1:B2'],
          'split': <Object?>[],
        },
      ],
      'rules': [
        {
          'sheet': 1,
          'rules': [
            {'id': 3},
            {
              'content': {
                'areas': ['A1:A9'],
                'test': {
                  'type': 'compare',
                  'operator': 'between',
                  'value': {'type': 'number', 'number': 1.0},
                  'to': {'type': 'number', 'number': 2.0},
                },
                'stop': false,
                'look': {'bold': true, 'fill': '#ffff00'},
              },
            },
          ],
        },
      ],
      'sheet': 1,
      'language': 'de',
    });
  });

  test('results are asked for with the changes of a save', () async {
    final (results, asking) = await asked(
      {
        'sheet': 1,
        'results': [
          {'cell': 'B2', 'shown': '0,5', 'numeric': true, 'outdated': false},
          {'cell': 'C1', 'shown': '', 'numeric': false, 'outdated': true},
        ],
      },
      (api) => api.workbookResults(
        'session-1',
        7,
        basedOn: 4,
        changes: const WorkbookChanges(
          cells: [CellChange(1, (row: 1, column: 1), value: NumberCell(2))],
        ),
        sheet: 1,
        language: 'de',
      ),
    );
    expect(
      '${asking.method} ${asking.url.path}',
      'POST /api/v1/reports/7/workbook/results',
    );
    expect(jsonDecode(asking.body), {
      'based_on': 4,
      'changes': [
        {
          'sheet': 1,
          'cell': 'A1',
          'value': {'type': 'number', 'number': 2.0},
        },
      ],
      'sheet': 1,
      'language': 'de',
    });
    expect(results, {
      (row: 2, column: 2): (shown: '0,5', numeric: true, outdated: false),
      (row: 1, column: 3): (shown: '', numeric: false, outdated: true),
    });
  });

  test('a change of the sheets goes out alone', () async {
    final answer = {
      ...entry,
      'kind': 'excel',
      'revision': 5,
      'sheets': [
        {'sheet': 0, 'name': 'Trips'},
      ],
      'sheets_locked': true,
      'sheet': {...ReportServer.sheet('Trips', const {}), 'sheet': 0},
    };
    for (final (change, json) in [
      (const AddSheet('Trips'), {'type': 'add', 'name': 'Trips'}),
      (
        const RenameSheet(2, 'Trips'),
        {'type': 'rename', 'sheet': 2, 'name': 'Trips'},
      ),
      (const DeleteSheet(2), {'type': 'delete', 'sheet': 2}),
    ]) {
      final (book, asking) = await asked(
        answer,
        (api) => api.changeSheets(
          'session-1',
          7,
          basedOn: 4,
          change: change,
          sheet: 1,
          language: 'de',
        ),
      );
      expect(
        '${asking.method} ${asking.url.path}',
        'PUT /api/v1/reports/7/workbook',
      );
      expect(jsonDecode(asking.body), {
        'based_on': 4,
        'changes': <Object?>[],
        'sheet_change': json,
        'sheet': 1,
        'language': 'de',
      });
      expect(book.sheetsLocked, isTrue);
      expect(book.sheets, [(number: 0, name: 'Trips')]);
    }
  });

  test('a table goes out as a table, with what is new in it unnumbered', () {
    const sent = {
      'type': 'kept',
      'kept': 2,
      'kind': 'table',
      'text': 'x',
      'table': {
        'columns': [100, 200],
        'rows': [
          {
            'row': 0,
            'cells': [
              {
                'cell': 0,
                'columns': 2,
                'rows': 1,
                'fill': '#0000ff',
                'blocks': [
                  {'type': 'kept', 'kept': 0, 'kind': 'table', 'text': 'in'},
                  {'type': 'paragraph', 'spans': <Object?>[]},
                ],
              },
            ],
          },
        ],
      },
    };
    final table = WordBlock.fromJson(sent) as WordTable;
    final [cell] = table.rows.single.cells;
    expect((cell.columns, cell.fill), (2, 0xFF0000FF));
    expect(cell.blocks.first, const WordKept(0));

    final json = WordTable(
      number: newNumber(),
      columns: table.columns,
      rows: [
        WordRow(number: 0, cells: [cell]),
        WordRow(
          number: newNumber(),
          cells: [cell.copyWith(number: newNumber()).withFill(WordLook.plain)],
        ),
      ],
    ).toJson();
    expect((json['type'], json['kept']), ('table', null));
    final [old as Map, added as Map] = (json['table']! as Map)['rows'] as List;
    expect((old['row'], added['row']), (0, null));
    final [one as Map] = old['cells'] as List;
    final [other as Map] = added['cells'] as List;
    expect((one['cell'], one['fill']), (0, '#0000ff'));
    expect((other['cell'], other['fill']), (null, 'none'));
    expect((one['blocks'] as List).first, {'type': 'kept', 'kept': 0});
  });

  test('a document is read-only for whatever reason is given', () {
    expect(DocumentReadOnly.fromJson(null), isNull);
    expect(DocumentReadOnly.fromJson('signed'), DocumentReadOnly.signed);
    expect(DocumentReadOnly.fromJson('strict'), DocumentReadOnly.strict);
    expect(DocumentReadOnly.fromJson('new reason'), DocumentReadOnly.protected);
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
