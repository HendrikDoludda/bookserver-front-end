import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'images.dart';
import 'slides.dart' as slides;

class _Line {
  _Line(this.id, this.text, this.revision);

  final String id;
  String text;
  int revision;
  var deleted = false;
}

class _Report {
  _Report(this.id, this.libraryId, this.title, this.updatedAt, this.file);

  final int id;
  final int libraryId;
  var canManage = true;
  String title;
  int updatedAt;
  String? file;
  var fileFailed = false;

  Map<String, Object?> get state => {
    'title': title,
    'file': file,
    'file_failed': fileFailed,
  };

  /// Deleted lines included.
  final lines = <_Line>[];

  /// A Word document's blocks; null for any other report.
  List<Object?>? blocks;

  /// An Excel file's sheets, as [ReportServer.sheet] makes them; null for any other report.
  List<Map<String, Object?>>? sheets;
  var sheetsLocked = false;

  /// A PowerPoint file's slides, as `slides.dart` makes them; null for any other report.
  List<Map<String, Object?>>? slides;

  String get kind => slides != null
      ? 'powerpoint'
      : blocks != null
      ? 'word'
      : sheets != null
      ? 'excel'
      : 'markdown';
  var contents = 1;
  String? readOnly;
  final log = <Map<String, Object?>>[];
  final opIds = <String, int>{};
  final streams = <StreamController<List<int>>>[];

  int get revision => log.length;

  List<Map<String, Object?>> get shown => [
    for (final line in lines)
      if (!line.deleted) {'id': line.id, 'text': line.text},
  ];

  Map<String, Object?> get entry => {
    'id': id,
    'library_id': libraryId,
    ...state,
    'kind': kind,
    'created_at': 1800000000,
    'updated_at': updatedAt,
    'can_manage': canManage,
  };

  /// The styles of every Word document here.
  static const _styles = [
    {'id': 'Normal', 'name': 'Normal', 'is_default': true, 'half_points': 22},
    {
      'id': 'Title',
      'name': 'Title',
      'next': 'Normal',
      'alignment': 'center',
      'bold': true,
      'font': 'Georgia',
      'half_points': 56,
    },
    {'id': 'H2', 'name': 'heading 2', 'heading': 2, 'next': 'Normal'},
    {'id': 'Mine', 'name': 'My own', 'color': '#000000', 'half_points': 22},
  ];

  Map<String, Object?> get document => {
    ...entry,
    'revision': contents,
    'read_only': readOnly,
    'blocks': blocks,
    'styles': _styles,
  };

  Map<String, Object?> workbook(int sheet) => {
    ...entry,
    'revision': contents,
    'read_only': readOnly,
    'sheets': [
      for (final (number, sheet) in sheets!.indexed)
        {'sheet': number, 'name': sheet['name']},
    ],
    'sheets_locked': sheetsLocked,
    'sheet': {...sheets![sheet], 'sheet': sheet},
  };

  Map<String, Object?> get presentation => {
    ...entry,
    'revision': contents,
    'read_only': readOnly,
    'width': 960.0,
    'height': 540.0,
    'backdrops': [<Object?>[]],
    'slides': slides,
  };

  Map<String, Object?> get whole => {
    ...entry,
    'revision': revision,
    'lines': shown,
  };
}

/// Stands in for the book server's reports: what comes of two devices' edits is decided as the
/// server does, and each change goes down every event stream open.
class ReportServer {
  final _reports = <int, _Report>{};

  /// Every report request, as `<method> <path>`.
  final requests = <String>[];

  /// Every batch's edits, in the order sent.
  final batches = <List<Object?>>[];

  /// While true, nothing answers and the streams break.
  bool get offline => _offline;
  var _offline = false;
  set offline(bool offline) {
    _offline = offline;
    if (offline) {
      for (final report in _reports.values) {
        for (final stream in [...report.streams]) {
          if (!stream.isClosed) {
            stream.addError(http.ClientException('Connection reset by peer'));
          }
        }
        report.streams.clear();
      }
    }
  }

  /// How many of the next batches are taken without their answer arriving.
  var losesAnswers = 0;

  /// What the next batches answer in place of being taken, as a status and the server's error.
  (int, String)? refusal;

  /// Whether reports are switched off.
  var off = false;

  /// The revision the log starts after: what is older is gone.
  var logStart = 0;

  var _clock = 1800000000;

  /// The library [add] fills unless told otherwise.
  static const library = 9;

  /// The libraries the user no longer sees.
  final hidden = <int>{};

  /// Another's report from now on, which the user only writes in.
  void giveAway(int id) => _reports[id]!.canManage = false;

  int add(
    String title, [
    List<String> lines = const [],
    int libraryId = library,
    String? file,
  ]) {
    final id = _reports.length + 1;
    final report = _reports[id] = _Report(id, libraryId, title, _clock++, file);
    if (lines.isNotEmpty) {
      edit(id, [
        for (final (i, text) in lines.indexed)
          {
            'type': 'insert',
            'line': 'l${i + 1}',
            'after': i == 0 ? null : 'l$i',
            'text': text,
          },
      ]);
    }
    return report.id;
  }

  /// A Word document of [blocks], as the server sends them.
  int addWord(
    String title,
    List<Object?> blocks, {
    int libraryId = library,
    String? file,
    String? readOnly,
  }) {
    final id = add(title, const [], libraryId, file ?? '$title.docx');
    _reports[id]!
      ..blocks = blocks
      ..readOnly = readOnly;
    return id;
  }

  /// An Excel file of [sheets], each made by [sheet].
  int addExcel(
    String title,
    List<Map<String, Object?>> sheets, {
    int libraryId = library,
    String? file,
    String? readOnly,
  }) {
    final id = add(title, const [], libraryId, file ?? '$title.xlsx');
    _reports[id]!
      ..sheets = sheets
      ..readOnly = readOnly;
    return id;
  }

  /// A sheet of [cells] by their address, each a text, a number or the server's own answer for it;
  /// [more] says what else it has.
  static Map<String, Object?> sheet(
    String name,
    Map<String, Object> cells, [
    Map<String, Object?> more = const {},
  ]) => {
    'name': name,
    'protected': false,
    'frozen_rows': 0,
    'frozen_columns': 0,
    'default_width': null,
    'columns': <Object?>[],
    'rows': <Object?>[],
    'merged': <Object?>[],
    'locked': <Object?>[],
    'looks': [
      {'bold': false, 'italic': false, 'format': 'number'},
    ],
    'cells': [
      for (final MapEntry(key: address, :value) in cells.entries)
        {
          'cell': address,
          'look': 0,
          ...switch (value) {
            final num number => {
              'value': {'type': 'number', 'number': number},
              'shown': '$number',
              'numeric': true,
            },
            final Map<String, Object?> cell => cell,
            _ => {
              'value': {'type': 'text', 'text': value},
            },
          },
        },
    ],
    ...more,
  };

  /// What the cell [address] of an Excel file's sheet holds; null for an empty one.
  Object? valueOf(int id, String address, {int sheet = 0}) => _cellsOf(
    _reports[id]!,
    sheet,
  ).where((cell) => cell['cell'] == address).firstOrNull?['value'];

  static List<Map<String, Object?>> _cellsOf(_Report report, int sheet) =>
      (report.sheets![sheet]['cells']! as List).cast<Map<String, Object?>>();

  /// Protects which sheets the Excel file [id] has, and their names.
  void lockSheets(int id) => _reports[id]!.sheetsLocked = true;

  /// Another program's save of the Excel file [id].
  void rewriteSheets(int id, List<Map<String, Object?>> sheets) => _reports[id]!
    ..sheets = sheets
    ..contents += 1;

  /// Puts the changes in and drops every formula's result, where the server drops only what
  /// depends on them.
  Future<http.Response> _saveCells(
    _Report report,
    Map<String, Object?> body,
  ) async {
    saves.add(body);
    await holdsSaves;
    if (refusal case (final status, final error)) {
      return jsonAnswer({'error': error}, status);
    }
    if (body['based_on'] != report.contents) {
      return jsonAnswer({'error': 'report_changed'}, 409);
    }
    if (body['sheet_change'] case final Map<String, Object?> change) {
      return _changeSheets(report, change, body['sheet']! as int);
    }
    for (final change
        in (body['changes']! as List).cast<Map<String, Object?>>()) {
      final sheet = report.sheets![change['sheet']! as int];
      final cells = _cellsOf(report, change['sheet']! as int);
      final looks = sheet['looks']! as List<Object?>;
      final at = cells.indexWhere((cell) => cell['cell'] == change['cell']);
      final old = at < 0
          ? <String, Object?>{
              'cell': change['cell'],
              'value': {'type': 'empty'},
              'look': 0,
            }
          : cells[at];
      final value = change['value'] as Map<String, Object?>?;
      final oldLook = looks[old['look']! as int]! as Map<String, Object?>;
      Object? painted(String part) => switch (change[part]) {
        null => oldLook[part],
        'none' || 'auto' => null,
        final chosen => chosen,
      };
      final look = {
        ...oldLook,
        for (final part in const [
          'bold',
          'italic',
          'underline',
          'strikethrough',
          'size',
          'vertical',
          'wrap',
          'number_format',
        ])
          part: ?change[part],
        for (final part in const ['color', 'fill', 'align'])
          part: painted(part),
        'borders': {
          ...?oldLook['borders'] as Map<String, Object?>?,
          for (final MapEntry(key: side, value: width)
              in (change['borders'] as Map<String, Object?>? ?? const {})
                  .entries)
            side: width == 'none' ? null : {'width': width, 'color': null},
        },
      };
      final cell = {
        ...old,
        'value': ?value,
        if (value?['type'] == 'number') 'shown': '${value!['number']}',
        if (value?['type'] == 'text') 'shown': value!['text'],
        'look': looks.length,
      };
      sheet['looks'] = [...looks, look];
      sheet['cells'] = [...cells.where((cell) => cell != old), cell];
    }
    for (final size
        in (body['sizes'] as List? ?? const []).cast<Map<String, Object?>>()) {
      final sheet = report.sheets![size['sheet']! as int];
      final (first, last) = (size['first']! as int, size['last']! as int);
      if (size['line'] == 'columns') {
        sheet['columns'] = [
          ...sheet['columns']! as List,
          {
            'first': first,
            'last': last,
            'width': size['size'],
            'hidden': false,
          },
        ];
      } else {
        sheet['rows'] = [
          ...sheet['rows']! as List,
          for (var row = first; row <= last; row++)
            {'row': row, 'height': size['size'], 'hidden': false},
        ];
      }
    }
    for (final merge
        in (body['merges'] as List? ?? const []).cast<Map<String, Object?>>()) {
      final sheet = report.sheets![merge['sheet']! as int];
      final split = merge['split']! as List;
      sheet['merged'] = [
        for (final area in sheet['merged']! as List)
          if (!split.contains(area)) area,
        ...merge['merge']! as List,
      ];
    }
    for (final change
        in (body['rules'] as List? ?? const []).cast<Map<String, Object?>>()) {
      final sheet = report.sheets![change['sheet']! as int];
      final old = {
        for (final rule
            in (sheet['rules'] as List? ?? const [])
                .cast<Map<String, Object?>>())
          rule['id']: rule,
      };
      final sent = (change['rules']! as List).cast<Map<String, Object?>>();
      final rules = [
        // Numbered anew, as the server does.
        for (final (at, rule) in sent.indexed)
          {
            ...?old[rule['id']],
            ...?rule['content'] as Map<String, Object?>?,
            'id': sent.length - 1 - at,
          },
      ];
      sheet['rules'] = rules;
      // Of the kinds of rules, only "greater" is worked out here.
      sheet['cells'] = [
        for (final cell
            in (sheet['cells']! as List).cast<Map<String, Object?>>())
          {
            ...cell,
            'rules': [
              for (final rule in rules)
                if ((rule, cell['value'])
                    case (
                      {
                        'test': {
                          'operator': 'greater',
                          'value': {'number': final num than},
                        },
                      },
                      {'number': final num number},
                    )
                    when number > than)
                  rule['id'],
            ],
          },
      ];
    }
    for (final sheet in report.sheets!) {
      sheet['cells'] = [
        for (final cell
            in (sheet['cells']! as List).cast<Map<String, Object?>>())
          (cell['value']! as Map)['type'] == 'formula'
              ? {...cell, 'shown': '', 'outdated': true}
              : cell,
      ];
    }
    report.contents += 1;
    return jsonAnswer(report.workbook(body['sheet']! as int));
  }

  /// What a sheet's formulas come to with the changes of a request; null for a server that works
  /// out nothing. A null text is a result left to Excel.
  Map<String, String?> Function(Map<String, Object?> body)? results;

  /// Every request for results, as sent.
  final asked = <Map<String, Object?>>[];

  /// What results wait for before they are answered.
  Future<void>? holdsResults;

  Future<http.Response> _results(Map<String, Object?> body) async {
    asked.add(body);
    final cells = results!(body);
    await holdsResults;
    return jsonAnswer({
      'sheet': body['sheet'],
      'results': [
        for (final MapEntry(key: cell, value: shown) in cells.entries)
          {
            'cell': cell,
            'shown': shown ?? '',
            'numeric': shown != null,
            'outdated': shown == null,
          },
      ],
    });
  }

  static http.Response _changeSheets(
    _Report report,
    Map<String, Object?> change,
    int shown,
  ) {
    final sheets = report.sheets!;
    var next = shown;
    switch (change) {
      case {'type': 'add', 'name': final String name}:
        sheets.add(sheet(name, const {}));
        next = sheets.length - 1;
      case {
        'type': 'rename',
        'sheet': final int number,
        'name': final String name,
      }:
        sheets[number] = {...sheets[number], 'name': name};
      case {'type': 'delete', 'sheet': final int number}:
        sheets.removeAt(number);
        if (number < shown || shown == sheets.length) {
          next = shown - 1;
        }
      default:
        return jsonAnswer({'error': 'invalid_request'}, 400);
    }
    report.contents += 1;
    return jsonAnswer(report.workbook(next));
  }

  /// A new PowerPoint file, answering its id.
  int addPowerPoint(
    String title,
    List<Map<String, Object?>> slides, {
    String? readOnly,
  }) {
    final id = add(title, const [], library, '$title.pptx');
    _reports[id]!
      ..slides = slides
      ..readOnly = readOnly;
    return id;
  }

  /// Another program's save of the PowerPoint file [id].
  void redraw(int id, List<Map<String, Object?>> slides) => _reports[id]!
    ..slides = slides
    ..contents += 1;

  Future<http.Response> _saveTexts(
    _Report report,
    Map<String, Object?> body,
  ) async {
    saves.add(body);
    await holdsSaves;
    if (body['based_on'] != report.contents) {
      return jsonAnswer({'error': 'report_changed'}, 409);
    }
    for (final change
        in (body['changes']! as List).cast<Map<String, Object?>>()) {
      final slide = report.slides![change['slide']! as int];
      slides.rewriteText(
        slides.textsOf(slide)[change['text']]!,
        change['paragraphs']! as List<Object?>,
      );
    }
    report.contents += 1;
    return jsonAnswer(report.presentation);
  }

  /// Every save of a Word, Excel or PowerPoint file, as sent.
  final saves = <Map<String, Object?>>[];

  /// What saves wait for before they are answered.
  Future<void>? holdsSaves;

  List<Object?> blocksOf(int id) => _reports[id]!.blocks!;

  /// What a download of the file [id] answers: it tells which save it holds.
  List<int> bytesOf(int id) =>
      utf8.encode('file $id, contents ${_reports[id]!.contents}');

  /// Another program's save of the Word document [id].
  void rewrite(int id, List<Object?> blocks) => _reports[id]!
    ..blocks = blocks
    ..contents += 1;

  Future<http.Response> _save(_Report report, Map<String, Object?> body) async {
    saves.add(body);
    await holdsSaves;
    if (body['based_on'] != report.contents) {
      return jsonAnswer({'error': 'report_changed'}, 409);
    }
    rewrite(report.id, _countedAnew(body['blocks']! as List<Object?>));
    return jsonAnswer(report.document);
  }

  /// [blocks] with their kept elements numbered from 0, as the server reads the file it wrote.
  static List<Object?> _countedAnew(List<Object?> blocks) {
    var next = 0;
    Object? count(Object? sent) {
      final part = sent! as Map<String, Object?>;
      return switch (part) {
        {'type': 'kept'} => {
          ...part,
          'kept': next++,
          'kind': 'table',
          'text': 'kept',
        },
        {'type': 'table', 'table': final Map<String, Object?> table} => {
          'type': 'kept',
          'kept': next++,
          'kind': 'table',
          'text': '',
          'table': _cellsCountedAnew(table),
        },
        {'spans': final List<Object?> spans} => {
          ...part,
          'spans': [for (final span in spans) count(span)],
        },
        _ => part,
      };
    }

    return [for (final block in blocks) count(block)];
  }

  static Map<String, Object?> _cellsCountedAnew(Map<String, Object?> table) {
    var next = 0;
    return {
      ...table,
      'rows': [
        for (final (number, row) in (table['rows']! as List<Object?>).indexed)
          {
            'row': number,
            'cells': [
              for (final cell in (row! as Map)['cells'] as List<Object?>)
                {...cell! as Map<String, Object?>, 'cell': next++},
            ],
          },
      ],
    };
  }

  /// Another device's [ops], made on the report as it is.
  void edit(int id, List<Map<String, Object?>> ops) {
    final report = _reports[id]!;
    _apply(report, report.revision, [
      for (final op in ops) {'id': 'other-${_clock++}', 'op': op},
    ]);
  }

  static const _endings = {'markdown': 'md', 'word': 'docx', 'excel': 'xlsx'};

  /// Its file is renamed with it, as the server does.
  void retitle(int id, String title) {
    final report = _reports[id]!..title = title;
    if (report.file case final file?) {
      report.file = file.replaceFirst(
        RegExp(r'[^/]*$'),
        '$title.${_endings[report.kind]}',
      );
    }
    _send(report, 'title', report.state);
  }

  /// The report's file is at [file] from now on.
  void move(int id, String file) {
    final report = _reports[id]!..file = file;
    _send(report, 'title', report.state);
  }

  void failFile(int id, {required bool failed}) {
    final report = _reports[id]!..fileFailed = failed;
    _send(report, 'title', report.state);
  }

  /// The libraries with a folder, where a new report gets a file.
  final withFolder = <int>{};

  String? fileOf(int id) => _reports[id]!.file;

  void delete(int id) {
    final report = _reports.remove(id)!;
    _send(report, 'deleted', <String, Object?>{});
    for (final stream in report.streams) {
      unawaited(stream.close());
    }
  }

  /// Forgets the deleted lines, as the server does once its history no longer has them.
  void forgetDeleted(int id) =>
      _reports[id]!.lines.removeWhere((line) => line.deleted);

  String titleOf(int id) => _reports[id]!.title;

  String textOf(int id) =>
      [for (final line in _reports[id]!.shown) line['text']].join('\n');

  bool has(int id) => _reports.containsKey(id);

  /// The event streams the app still listens to.
  int get openStreams => [
    for (final report in _reports.values)
      ...report.streams.where((stream) => stream.hasListener),
  ].length;

  /// Its answer to [request], or null for a request that isn't for a report.
  Future<http.Response>? answer(http.Request request) {
    final path = request.url.path;
    if (!path.startsWith('/api/v1/reports')) {
      return null;
    }
    requests.add('${request.method} $path');
    if (_offline) {
      return Future.error(http.ClientException('Connection refused'));
    }
    if (off) {
      return Future.value(_notFound);
    }
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as Map<String, Object?>;
    final segments = request.url.pathSegments.skip(3).toList();
    if (segments case ['libraries', final of, 'items']) {
      final libraryId = int.parse(of);
      if (hidden.contains(libraryId)) {
        return Future.value(_notFound);
      }
      if (request.method == 'POST' && body['kind'] == 'word') {
        final id = addWord(
          body['title']! as String,
          [
            {'type': 'paragraph', 'spans': <Object?>[]},
          ],
          libraryId: libraryId,
          file: [?body['folder'], '${body['title']}.docx'].join('/'),
        );
        return Future.value(jsonAnswer(_reports[id]!.whole, 201));
      }
      if (request.method == 'POST' && body['kind'] == 'excel') {
        final id = addExcel(
          body['title']! as String,
          [sheet('Sheet1', const {})],
          libraryId: libraryId,
          file: [?body['folder'], '${body['title']}.xlsx'].join('/'),
        );
        return Future.value(jsonAnswer(_reports[id]!.whole, 201));
      }
      return Future.value(switch (request.method) {
        'POST' => jsonAnswer(
          _reports[add(
                body['title']! as String,
                const [],
                libraryId,
                withFolder.contains(libraryId)
                    ? [?body['folder'], '${body['title']}.md'].join('/')
                    : null,
              )]!
              .whole,
          201,
        ),
        _ => jsonAnswer([
          for (final report
              in _reports.values.toList()
                ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)))
            if (report.libraryId == libraryId) report.entry,
        ]),
      });
    }
    final report = _reports[int.tryParse(segments.first)];
    if (report == null || hidden.contains(report.libraryId)) {
      return Future.value(_notFound);
    }
    switch ((request.method, segments.skip(1).toList())) {
      case ('GET', []):
        return Future.value(jsonAnswer(report.whole));
      case ('GET', ['document']):
        return Future.value(jsonAnswer(report.document));
      case ('PUT', ['document']):
        return _save(report, body);
      case ('GET', ['workbook']) when report.sheets != null:
        final sheet = int.parse(request.url.queryParameters['sheet'] ?? '0');
        return Future.value(
          sheet < report.sheets!.length
              ? jsonAnswer(report.workbook(sheet))
              : _notFound,
        );
      case ('POST', ['workbook', 'results']) when results != null:
        return _results(body);
      case ('PUT', ['workbook']) when report.sheets != null:
        return _saveCells(report, body);
      case ('GET', ['presentation']) when report.slides != null:
        return Future.value(jsonAnswer(report.presentation));
      case ('PUT', ['presentation']) when report.slides != null:
        return _saveTexts(report, body);
      case ('GET', ['file']):
        return Future.value(
          http.Response.bytes(
            report.kind == 'markdown'
                ? utf8.encode(textOf(report.id))
                : bytesOf(report.id),
            200,
          ),
        );
      case ('GET', ['presentation', 'pictures', _]):
        return Future.value(http.Response.bytes(onePixelPng, 200));
      case ('PATCH', []):
        retitle(report.id, body['title']! as String);
        return Future.value(jsonAnswer(report.entry));
      case ('DELETE', []):
        delete(report.id);
        return Future.value(http.Response('', 204));
      case ('POST', ['ops']):
        return _batch(report, body);
      case ('GET', ['versions']):
        return Future.value(
          jsonAnswer([
            for (var at = report.revision; at > logStart; at--)
              {'revision': at, 'created_at': 1800000000 + at * 3600},
          ]),
        );
      case ('GET', ['versions', final at]):
        return Future.value(
          jsonAnswer({
            'revision': int.parse(at),
            'lines': _linesAt(report, int.parse(at)),
          }),
        );
      case ('POST', ['restorations']):
        _restore(report, body['revision']! as int);
        return Future.value(jsonAnswer(report.whole));
      default:
        return Future.value(_notFound);
    }
  }

  /// A report's event stream for [request], or null for any other request.
  Future<http.StreamedResponse>? streamed(http.Request request) {
    final segments = request.url.pathSegments;
    if (segments.length != 5 ||
        segments[2] != 'reports' ||
        segments[4] != 'events') {
      return null;
    }
    requests.add('${request.method} ${request.url.path}');
    if (_offline) {
      return Future.error(http.ClientException('Connection refused'));
    }
    final asked = off ? null : _reports[int.parse(segments[3])];
    final report = hidden.contains(asked?.libraryId) ? null : asked;
    final after = int.parse(request.url.queryParameters['after']!);
    if (report == null || after > report.revision) {
      return Future.value(
        http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'error': report == null ? 'not_found' : 'invalid_request',
              }),
            ),
          ),
          report == null ? 404 : 400,
          headers: {'content-type': 'application/json'},
        ),
      );
    }
    final body = StreamController<List<int>>();
    report.streams.add(body);
    body.add(_event('title', report.state));
    if (report.revision > after) {
      body.add(_event('ops', _news(report, after)));
    }
    return Future.value(
      http.StreamedResponse(
        body.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      ),
    );
  }

  Future<http.Response> _batch(_Report report, Map<String, Object?> body) {
    batches.add([
      for (final op in body['ops']! as List) (op as Map<String, Object?>)['op'],
    ]);
    if (refusal case (final status, final error)) {
      return Future.value(jsonAnswer({'error': error}, status));
    }
    final basedOn = body['based_on']! as int;
    if (basedOn > report.revision) {
      return Future.value(_invalid);
    }
    final before = [
      for (final line in report.lines)
        (line, line.text, line.revision, line.deleted),
    ];
    final (entries, revision) = ([...report.log], report.revision);
    if (!_apply(report, basedOn, body['ops']! as List<Object?>)) {
      // All of a batch or nothing.
      report.lines
        ..clear()
        ..addAll([
          for (final (line, text, revision, deleted) in before)
            line
              ..text = text
              ..revision = revision
              ..deleted = deleted,
        ]);
      report.log
        ..clear()
        ..addAll(entries);
      report.opIds.removeWhere((_, at) => at > revision);
      return Future.value(_invalid);
    }
    if (losesAnswers > 0) {
      losesAnswers--;
      return Future.error(http.ClientException('Connection reset by peer'));
    }
    return Future.value(jsonAnswer(_news(report, basedOn)));
  }

  /// As `lines.rs` does; false when an edit names an unknown line.
  bool _apply(_Report report, int basedOn, List<Object?> ops) {
    final before = report.revision;
    final own = <int>{};
    final lines = report.lines;
    int find(Object? id) => lines.indexWhere((line) => line.id == id);
    String? shownFrom(int index) {
      for (var at = index; at >= 0; at--) {
        if (!lines[at].deleted) {
          return lines[at].id;
        }
      }
      return null;
    }

    for (final sent in ops.cast<Map<String, Object?>>()) {
      final opId = sent['id']! as String;
      if (report.opIds[opId] case final known?) {
        own.add(known);
        continue;
      }
      final op = sent['op']! as Map<String, Object?>;
      final revision = report.revision + 1;
      final index = find(op['line']);
      Map<String, Object?> insert(String id, int after, String text) {
        lines.insert(after + 1, _Line(id, text, revision));
        return {
          'type': 'insert',
          'line': id,
          'after': shownFrom(after),
          'text': text,
        };
      }

      final Map<String, Object?> cameOfIt;
      if (op['type'] == 'insert') {
        final after = op['after'] == null ? -1 : find(op['after']);
        if (index >= 0 || (op['after'] != null && after < 0)) {
          return false;
        }
        cameOfIt = insert(op['line']! as String, after, op['text']! as String);
      } else {
        if (index < 0) {
          return false;
        }
        final line = lines[index];
        final clashes = line.revision > basedOn && !own.contains(line.revision);
        if (op['type'] == 'delete') {
          if (line.deleted || clashes) {
            continue;
          }
          line
            ..deleted = true
            ..revision = revision;
          cameOfIt = op;
        } else {
          final text = op['text']! as String;
          if (line.deleted) {
            line
              ..deleted = false
              ..text = text
              ..revision = revision;
            cameOfIt = {
              'type': 'insert',
              'line': line.id,
              'after': shownFrom(index - 1),
              'text': text,
            };
          } else if (clashes && line.text != text) {
            cameOfIt = insert('split-$revision', index, text);
          } else {
            line
              ..text = text
              ..revision = revision;
            cameOfIt = op;
          }
        }
      }
      report.log.add(cameOfIt);
      report.opIds[opId] = revision;
      own.add(revision);
    }
    if (report.revision > before) {
      report.updatedAt = _clock++;
      _send(report, 'ops', _news(report, before));
    }
    return true;
  }

  Map<String, Object?> _news(_Report report, int after) => {
    'revision': report.revision,
    'ops': [
      if (after >= logStart)
        for (var at = after; at < report.revision; at++)
          {'revision': at + 1, 'op': report.log[at]},
    ],
  };

  List<Map<String, Object?>> _linesAt(_Report report, int revision) {
    final lines = <Map<String, Object?>>[];
    int find(Object? id) => lines.indexWhere((line) => line['id'] == id);
    for (final op in report.log.take(revision)) {
      switch (op['type']) {
        case 'insert':
          lines.insert(find(op['after']) + 1, {
            'id': op['line'],
            'text': op['text'],
          });
        case 'edit':
          lines[find(op['line'])]['text'] = op['text'];
        case 'delete':
          lines.removeAt(find(op['line']));
      }
    }
    return lines;
  }

  void _restore(_Report report, int revision) {
    final target = {
      for (final line in _linesAt(report, revision))
        line['id']: line['text']! as String,
    };
    edit(report.id, [
      for (final line in report.lines)
        if (target[line.id] case final text?)
          if (line.deleted || line.text != text)
            {'type': 'edit', 'line': line.id, 'text': text}
          else
            ...const []
        else if (!line.deleted)
          {'type': 'delete', 'line': line.id},
    ]);
  }

  void _send(_Report report, String name, Object? data) {
    for (final stream in report.streams) {
      if (!stream.isClosed) {
        stream.add(_event(name, data));
      }
    }
  }

  static List<int> _event(String name, Object? data) =>
      utf8.encode('event: $name\ndata: ${jsonEncode(data)}\n\n');

  static final _notFound = jsonAnswer({'error': 'not_found'}, 404);
  static final _invalid = jsonAnswer({'error': 'invalid_request'}, 400);
}

/// A book server with [reports]; [others] answers the paths of everything else, and nothing does
/// while the reports are offline. [change] answers first what isn't a GET, when it gives an answer.
FakeServer bookServerWith(
  ReportServer reports,
  http.Response Function(String path) others, {
  http.Response? Function(http.Request request)? change,
}) => FakeServer((request) async {
  if (reports.offline) {
    throw http.ClientException('Connection refused');
  }
  if (request.url.path == '/api/v1/server') {
    return serverInfoAnswer();
  }
  return await reports.answer(request) ??
      (request.method == 'GET' ? null : change?.call(request)) ??
      others(request.url.path);
}, streamed: reports.streamed);
