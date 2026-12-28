import 'dart:async';
import 'dart:io';

import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/word_table.dart';
import 'package:bookserver/ui/reports/word_table_panel.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/report_server.dart';
import '../../support/screens.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async => english = await Catalog.loadBuiltInEnglish());

  late Directory folder;
  late ReportServer reports;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('word_table_screen');
    reports = ReportServer();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Map<String, Object?> says(String text) => {
    'type': 'paragraph',
    'spans': [
      if (text.isNotEmpty) {'type': 'text', 'text': text},
    ],
  };

  /// A table of [rows], a row's cells by their texts.
  Map<String, Object?> table(List<List<String>> rows, {int number = 0}) {
    var cells = 0;
    return {
      'type': 'kept',
      'kept': number,
      'kind': 'table',
      'text': 'all of it',
      'table': {
        'columns': [for (final _ in rows.first) 2000],
        'rows': [
          for (final (row, texts) in rows.indexed)
            {
              'row': row,
              'cells': [
                for (final text in texts)
                  {
                    'cell': cells++,
                    'columns': 1,
                    'rows': 1,
                    'fill': null,
                    'blocks': [says(text)],
                  },
              ],
            },
        ],
      },
    };
  }

  final square = table([
    ['a1', 'b1'],
    ['a2', 'b2'],
  ]);

  Future<void> until(WidgetTester tester, bool Function() done) async {
    await runFilesUntil(tester, done);
    expect(done(), isTrue, reason: 'it never came to that');
    await finishTransition(tester);
  }

  String said(String key) => english.text('reports.$key');
  bool shows(String key) => find.text(said(key)).evaluate().isNotEmpty;

  Future<int> open(
    WidgetTester tester,
    List<Object?> blocks, {
    Size size = const Size(1200, 800),
    String? readOnly,
  }) async {
    final id = reports.addWord('Letter', blocks, readOnly: readOnly);
    await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: bookServerWith(
        reports,
        (path) => switch (path) {
          '/api/v1/libraries' => jsonAnswer([
            {
              'id': ReportServer.library,
              'name': 'Notes',
              'library_type': 'reports',
            },
          ]),
          _ => jsonAnswer({'error': 'not_found'}, 404),
        },
      ),
      reportsRoot: folder,
    );
    await finishTransition(tester);
    final card = cardNamed('Notes');
    await tester.ensureVisible(card);
    await tester.tap(card);
    await finishTransition(tester);
    await until(tester, () => find.text('Letter').evaluate().isNotEmpty);
    await tester.tap(find.text('Letter').last);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await finishTransition(tester);
    await until(
      tester,
      () => find.byType(FleatherEditor).evaluate().isNotEmpty,
    );
    return id;
  }

  /// Leaves the document, its changes too, and lets Fleather's timers run out.
  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  Finder inTable(String text) => find.descendant(
    of: find.byType(WordTableView),
    matching: find.text(text, findRichText: true),
  );

  Iterable<FleatherController> editors(WidgetTester tester) => tester
      .widgetList<FleatherEditor>(find.byType(FleatherEditor))
      .map((editor) => editor.controller);

  WordCellController cell(WidgetTester tester) =>
      editors(tester).whereType<WordCellController>().single;

  WordController document(WidgetTester tester) =>
      editors(tester).firstWhere((editor) => editor is! WordCellController)
          as WordController;

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await finishTransition(tester);
  }

  Future<void> tapCell(
    WidgetTester tester,
    String text, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    await tester.tap(inTable(text), kind: kind, warnIfMissed: false);
    await settle(tester);
  }

  /// Puts [text] at the start of the cell in the panel.
  Future<void> type(WidgetTester tester, String text) async {
    cell(tester).replaceText(
      0,
      0,
      text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, String key) async {
    final button = find.byTooltip(said(key));
    await tester.ensureVisible(button.last);
    await tester.tap(button.last);
    await settle(tester);
  }

  Future<void> shape(WidgetTester tester, String key) async {
    await press(tester, 'word_table_shape');
    await tester.tap(find.text(said(key)));
    await settle(tester);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text(said('save')));
    await until(tester, () => shows('saved'));
  }

  /// The texts of the first table on the screen, by row.
  List<List<String>> texts(WidgetTester tester) {
    final view = tester.widget<WordTableView>(find.byType(WordTableView).first);
    return [
      for (final row in view.table.rows)
        [
          for (final cell in row.cells)
            [
              for (final block in cell.blocks)
                (block as WordParagraph).spans
                    .whereType<WordText>()
                    .map((span) => span.text)
                    .join(),
            ].join('/'),
        ],
    ];
  }

  /// Lets the editor's history take what was done as a step of its own.
  Future<void> step(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 600));

  for (final (name, platform, kind) in [
    ('a finger on a phone', TargetPlatform.android, PointerDeviceKind.touch),
    ('a finger on an iPhone', TargetPlatform.iOS, PointerDeviceKind.touch),
    ('a mouse', TargetPlatform.macOS, PointerDeviceKind.mouse),
  ]) {
    testWidgets('a cell tapped with $name opens, and the text around keeps its '
        'own taps', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      await open(tester, [says('above'), square, says('below')]);
      expect(find.byType(WordTablePanel), findsNothing);
      await tapCell(tester, 'b1', kind: kind);
      expect(shows('word_cell'), isTrue);
      expect(cell(tester).document.toPlainText(), 'b1\n');
      final focus = tester
          .widgetList<FleatherEditor>(find.byType(FleatherEditor))
          .last
          .focusNode!;
      expect(focus.hasFocus, isTrue);

      // One after the other, as a double tap would come.
      await tapCell(tester, 'a2', kind: kind);
      expect(cell(tester).document.toPlainText(), 'a2\n');

      await tester.tap(
        find.text('below', findRichText: true),
        kind: kind,
        warnIfMissed: false,
      );
      await settle(tester);
      expect(document(tester).selection.isCollapsed, isTrue);
      expect(focus.hasFocus, isFalse);
      debugDefaultTargetPlatformOverride = null;
      await end(tester);
    });
  }

  testWidgets('a cell is written in, undone in one history, and saved', (
    tester,
  ) async {
    final id = await open(tester, [says('x'), square, says('')]);
    await tapCell(tester, 'a1');
    await type(tester, 'new ');
    await step(tester);
    expect(texts(tester), [
      ['new a1', 'b1'],
      ['a2', 'b2'],
    ]);
    expect(shows('unsaved'), isTrue);

    cell(tester).undo();
    await settle(tester);
    expect(texts(tester).first.first, 'a1');
    expect(cell(tester).document.toPlainText(), 'a1\n');
    cell(tester).redo();
    await settle(tester);
    expect(cell(tester).document.toPlainText(), 'new a1\n');

    await save(tester);
    final sent = (reports.saves.single['blocks']! as List)[1] as Map;
    expect((sent['type'], sent['kept']), ('table', 0));
    final cells = (((sent['table'] as Map)['rows'] as List)[0] as Map)['cells'];
    expect((cells as List).first, {
      'cell': 0,
      'columns': 1,
      'rows': 1,
      'fill': null,
      'blocks': [
        {
          'type': 'paragraph',
          'heading': null,
          'list': null,
          'style': null,
          'alignment': null,
          'spans': [
            {'type': 'text', 'text': 'new a1', 'bold': null, 'italic': null},
          ],
        },
      ],
    });
    expect(reports.blocksOf(id), hasLength(3));
    expect(cell(tester).document.toPlainText(), 'new a1\n');
    await end(tester);
  });

  testWidgets('the undo shortcut in a cell undoes in the document', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await open(tester, [square, says('')]);
    await tapCell(tester, 'a1');
    await type(tester, 'new ');
    await step(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settle(tester);
    expect(texts(tester).first.first, 'a1');
    expect(cell(tester).document.toPlainText(), 'a1\n');
    debugDefaultTargetPlatformOverride = null;
    await end(tester);
  });

  testWidgets('rows and columns come and go, with undo', (tester) async {
    await open(tester, [square, says('')]);
    await tapCell(tester, 'a1');
    await shape(tester, 'word_row_above');
    await step(tester);
    await shape(tester, 'word_column_right');
    await step(tester);
    expect(texts(tester), [
      ['', '', ''],
      ['a1', '', 'b1'],
      ['a2', '', 'b2'],
    ]);
    expect(cell(tester).document.toPlainText(), 'a1\n', reason: 'still open');

    await shape(tester, 'word_row_delete');
    await step(tester);
    expect(find.byType(WordTablePanel), findsNothing, reason: 'its cell went');
    document(tester).undo();
    await settle(tester);
    document(tester).undo();
    await settle(tester);
    expect(texts(tester), [
      ['', ''],
      ['a1', 'b1'],
      ['a2', 'b2'],
    ]);

    await tapCell(tester, 'b2');
    await shape(tester, 'word_table_delete');
    expect(find.byType(WordTableView), findsNothing);
    expect(find.byType(WordTablePanel), findsNothing);
    await end(tester);
  });

  testWidgets('cells are selected together, filled, merged and split', (
    tester,
  ) async {
    await open(tester, [square, says('')]);
    await tapCell(tester, 'a1');
    expect(find.byTooltip(said('word_merge_one')), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tapCell(tester, 'b2', kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(shows('word_cells'), isTrue);
    expect(editors(tester).whereType<WordCellController>(), isEmpty);

    await press(tester, 'sheet_fill');
    await tester.tap(find.byTooltip(said('color_yellow')));
    await settle(tester);
    final view = tester.widget<WordTableView>(find.byType(WordTableView));
    expect(view.table.cells.map((cell) => cell.fill).toSet(), {0xFFFFFF00});

    await press(tester, 'sheet_merge');
    expect(texts(tester), [
      ['a1/b1/a2/b2'],
      <String>[],
    ]);
    expect(shows('word_cell'), isTrue, reason: 'one cell now');
    await press(tester, 'sheet_split');
    expect(texts(tester), [
      ['a1/b1/a2/b2', ''],
      ['', ''],
    ]);
    await end(tester);
  });

  testWidgets('a long press selects up to a cell, on a phone', (tester) async {
    await open(tester, [square, says('')], size: const Size(360, 740));
    await tapCell(tester, 'a1');
    expect(tester.takeException(), isNull);
    expect(cell(tester).document.toPlainText(), 'a1\n');
    await tester.longPress(inTable('b1'), warnIfMissed: false);
    await settle(tester);
    expect(shows('word_cells'), isTrue);
    await press(tester, 'sheet_merge');
    expect(texts(tester).first, ['a1/b1']);
    await press(tester, 'word_cell_close');
    expect(find.byType(WordTablePanel), findsNothing);
    await end(tester);
  });

  testWidgets(
    'a new table goes in, is written in while saved, and stays open',
    (tester) async {
      await open(tester, [says('text')]);
      document(tester)
          .updateSelection(const TextSelection.collapsed(offset: 2));
      await press(tester, 'word_table');
      await tester.tap(find.bySemanticsLabel('2 × 3'));
      await settle(tester);
      expect(texts(tester), [
        ['', '', ''],
        ['', '', ''],
      ]);
      await type(tester, 'head');

      final answered = Completer<void>();
      reports.holdsSaves = answered.future;
      await tester.tap(find.text(said('save')));
      await until(tester, () => reports.saves.isNotEmpty);
      await type(tester, 'The ');
      answered.complete();
      await until(tester, () => shows('unsaved'));
      final [_, sent as Map, _] = reports.saves.single['blocks']! as List;
      expect(sent['kept'], isNull);
      expect((sent['table'] as Map)['columns'], [3024, 3024, 3024]);

      expect(texts(tester).first.first, 'The head');
      expect(cell(tester).document.toPlainText(), 'The head\n');
      await type(tester, 'x');
      await save(tester);
      final again = (reports.saves.last['blocks']! as List)[1] as Map;
      expect(again['kept'], 0, reason: 'the server knows it now');
      final rows = (again['table'] as Map)['rows'] as List;
      expect([for (final row in rows) (row as Map)['row']], [0, 1]);
      expect(texts(tester).first.first, 'xThe head');
      await end(tester);
    },
  );

  testWidgets('a table that can only be read opens no cell', (tester) async {
    await open(tester, [square, says('')], readOnly: 'signed');
    await tapCell(tester, 'a1');
    expect(find.byType(WordTablePanel), findsNothing);
    await end(tester);
  });
}
