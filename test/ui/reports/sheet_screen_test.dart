import 'dart:async';
import 'dart:io';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/sheet_grid.dart';
import 'package:bookserver/ui/reports/sheet_screen.dart';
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
    folder = Directory.systemTemp.createTempSync('sheet_screen');
    reports = ReportServer();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> until(WidgetTester tester, bool Function() done) async {
    await runFilesUntil(tester, done);
    expect(done(), isTrue, reason: 'it never came to that');
    await finishTransition(tester);
  }

  bool shows(String key) => find.text(english.text(key)).evaluate().isNotEmpty;

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await finishTransition(tester);
  }

  Future<void> openLibrary(WidgetTester tester) async {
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
          '/api/v1/account' => jsonAnswer({
            'id': 1,
            'username': 'alice',
            'email': 'alice@example.com',
            'email_verified': true,
            'role': 'member',
            'created_at': 1700000000,
            'last_login': null,
          }),
          _ => jsonAnswer({'error': 'not_found'}, 404),
        },
      ),
      followAccount: true,
      reportsRoot: folder,
    );
    await finishTransition(tester);
    final card = cardNamed('Notes');
    await tester.ensureVisible(card);
    await tester.tap(card);
    await finishTransition(tester);
  }

  bool isOpen() => find.byType(SheetGrid).evaluate().isNotEmpty;

  Future<void> open(WidgetTester tester, String title) async {
    await openLibrary(tester);
    await until(tester, () => find.text(title).evaluate().isNotEmpty);
    await tapText(tester, title);
    await until(tester, isOpen);
  }

  Finder cell(String text) =>
      find.descendant(of: find.byType(SheetGrid), matching: find.text(text));
  Finder place(String name) => find.byWidgetPredicate(
    (widget) =>
        widget is Semantics &&
        (widget.properties.label?.startsWith('$name ') ?? false),
  );
  TextField line(WidgetTester tester) => tester.widget(find.byType(TextField));
  String typed(WidgetTester tester) => line(tester).controller!.text;

  /// Which cell the line above the grid is for.
  bool isAt(String name) => find
      .text(english.text('reports.sheet_content', {'cell': name}))
      .evaluate()
      .isNotEmpty;

  Future<void> select(WidgetTester tester, String name) async {
    await tester.tap(place(name));
    await tester.pump();
  }

  /// Types [text] into the selected cell and presses Enter.
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
  }

  Future<void> save(WidgetTester tester) async {
    await tapText(tester, english.text('reports.save'));
    await until(tester, () => !shows('reports.saving'));
  }

  bool canSave(WidgetTester tester) => tester
      .widget<TextButton>(
        find.widgetWithText(TextButton, english.text('reports.save')),
      )
      .enabled;

  Map<String, Object?> formula(String text, String shown) => {
    'value': {'type': 'formula', 'formula': text},
    'shown': shown,
    'numeric': true,
  };

  Map<String, Object?> changed(String cell, Map<String, Object?> value) => {
    'sheet': 0,
    'cell': cell,
    'value': value,
  };

  testWidgets('is typed in, and only Save changes the file', (tester) async {
    final id = reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {
        'A1': 'Rent',
        'B1': 700,
        'B2': formula('B1*12', '8400'),
      }),
    ]);
    await open(tester, 'Costs');
    expect(cell('Rent'), findsOneWidget);
    expect(isAt('A1'), isTrue);
    expect(typed(tester), 'Rent');
    expect(canSave(tester), isFalse);

    await select(tester, 'B1');
    await type(tester, '750');
    expect(isAt('B2'), isTrue);
    expect(typed(tester), '=B1*12');
    // The old result may no longer hold.
    expect(shows('reports.sheet_outdated'), isTrue);
    expect(cell('8400'), findsOneWidget);
    expect(shows('reports.unsaved'), isTrue);
    expect(reports.saves, isEmpty);

    await save(tester);
    expect(shows('reports.saved'), isTrue);
    expect(reports.saves.single['based_on'], 1);
    expect(reports.saves.single['language'], 'en');
    expect(reports.saves.single['changes'], [
      changed('B1', {'type': 'number', 'number': 750.0}),
    ]);
    expect(reports.valueOf(id, 'B1'), {'type': 'number', 'number': 750.0});
    expect(cell('8400'), findsNothing);
    expect(find.byIcon(Icons.pending_outlined), findsOneWidget);
    expect(canSave(tester), isFalse);
  });

  testWidgets('saves what still stands in the line', (tester) async {
    reports.addExcel('Costs', [ReportServer.sheet('Costs', const {})]);
    await open(tester, 'Costs');
    await tester.enterText(find.byType(TextField), 'Rent');
    await tester.pump();
    expect(canSave(tester), isTrue);
    await save(tester);
    expect(reports.saves.single['changes'], [
      changed('A1', {'type': 'text', 'text': 'Rent'}),
    ]);
  });

  testWidgets('a formula that is not complete goes nowhere', (tester) async {
    reports.addExcel('Costs', [ReportServer.sheet('Costs', const {})]);
    await open(tester, 'Costs');
    await type(tester, '=SUM(B1;B2)');
    expect(shows('reports.sheet_formula_semicolon'), isTrue);
    expect(isAt('A1'), isTrue);
    await tester.enterText(find.byType(TextField), '=SUM(B1');
    await tester.pump();
    expect(shows('reports.sheet_formula_semicolon'), isFalse);
    await tapText(tester, english.text('reports.save'));
    await select(tester, 'B2');
    expect(isAt('A1'), isTrue);
    expect(shows('reports.sheet_formula_open'), isTrue);
    expect(reports.saves, isEmpty);

    await tester.tap(find.byTooltip(english.text('manage.cancel')));
    await tester.pump();
    expect(typed(tester), '');
    expect(canSave(tester), isFalse);
  });

  testWidgets('is worked in with the keyboard', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {'A1': 'a', 'B1': 'b'}),
    ]);
    await open(tester, 'Costs');
    Future<void> press(LogicalKeyboardKey key, {String? character}) async {
      await tester.sendKeyEvent(key, character: character);
      await tester.pump();
    }

    await press(LogicalKeyboardKey.arrowRight);
    expect(isAt('B1'), isTrue);
    await press(LogicalKeyboardKey.delete);
    expect(cell('b'), findsNothing);
    await press(LogicalKeyboardKey.keyX, character: 'x');
    expect(typed(tester), 'x');
    await press(LogicalKeyboardKey.tab);
    expect(isAt('C1'), isTrue);
    expect(cell('x'), findsOneWidget);
    // Back in the grid, the arrows move again.
    await press(LogicalKeyboardKey.arrowDown);
    expect(isAt('C2'), isTrue);
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowUp);
    expect(isAt('C1'), isTrue);

    await press(LogicalKeyboardKey.keyY, character: 'y');
    await press(LogicalKeyboardKey.escape);
    expect(typed(tester), '');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await press(LogicalKeyboardKey.keyZ);
    await press(LogicalKeyboardKey.keyZ);
    expect(isAt('B1'), isTrue);
    expect(cell('b'), findsOneWidget);
    await press(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(tester.widget<Text>(cell('b')).style!.fontWeight, FontWeight.bold);
  });

  testWidgets('bold and italic, undone and done again', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {'A1': 'Rent'}),
    ]);
    await open(tester, 'Costs');
    Future<void> press(String key) async {
      await tester.tap(find.byTooltip(english.text(key)));
      await tester.pump();
    }

    await press('reports.word_bold');
    await press('reports.word_italic');
    await press('reports.word_undo');
    var style = tester.widget<Text>(cell('Rent')).style!;
    expect((style.fontWeight, style.fontStyle), (FontWeight.bold, null));
    await press('reports.word_undo');
    expect(shows('reports.saved'), isTrue);
    await press('reports.word_redo');
    await save(tester);
    expect(reports.saves.single['changes'], [
      {'sheet': 0, 'cell': 'A1', 'bold': true},
    ]);
    style = tester.widget<Text>(cell('Rent')).style!;
    expect(style.fontWeight, FontWeight.bold);
  });

  testWidgets('changes on several sheets are saved together', (tester) async {
    final id = reports.addExcel('Costs', [
      ReportServer.sheet('One', {'A1': 'first'}),
      ReportServer.sheet('Two', {'A1': 'second'}),
    ]);
    await open(tester, 'Costs');
    await type(tester, 'changed');
    await tapText(tester, 'Two');
    await until(tester, () => cell('second').evaluate().isNotEmpty);
    await type(tester, 'too');

    // Undo goes back to the sheet it changes.
    final undo = find.byTooltip(english.text('reports.word_undo'));
    await tester.tap(undo);
    await tester.pump();
    expect(cell('second'), findsOneWidget);
    await tester.tap(undo);
    await until(tester, () => cell('first').evaluate().isNotEmpty);
    expect(shows('reports.saved'), isTrue);
    final redo = find.byTooltip(english.text('reports.word_redo'));
    await tester.tap(redo);
    await tester.pump();
    await tester.tap(redo);
    await until(tester, () => cell('too').evaluate().isNotEmpty);

    await save(tester);
    expect(reports.saves.single['sheet'], 1);
    expect(reports.valueOf(id, 'A1'), {'type': 'text', 'text': 'changed'});
    expect(reports.valueOf(id, 'A1', sheet: 1), {
      'type': 'text',
      'text': 'too',
    });
  });

  testWidgets('keeps what is typed during a save', (tester) async {
    reports.addExcel('Costs', [ReportServer.sheet('Costs', const {})]);
    await open(tester, 'Costs');
    await type(tester, 'one');
    final answered = Completer<void>();
    reports.holdsSaves = answered.future;
    await tapText(tester, english.text('reports.save'));
    await until(tester, () => reports.saves.isNotEmpty);
    expect(shows('reports.saving'), isTrue);
    await type(tester, 'two');
    await tester.enterText(find.byType(TextField), 'thr');
    answered.complete();
    await until(tester, () => shows('reports.unsaved'));
    expect(typed(tester), 'thr');
    expect(isAt('A3'), isTrue);

    await save(tester);
    expect(reports.saves.last['based_on'], 2);
    expect(reports.saves.last['changes'], [
      changed('A2', {'type': 'text', 'text': 'two'}),
      changed('A3', {'type': 'text', 'text': 'thr'}),
    ]);
  });

  testWidgets('keeps the changes when the file changed, until reloaded', (
    tester,
  ) async {
    final id = reports.addExcel('Costs', [
      ReportServer.sheet('One', {'A1': 'mine'}),
      ReportServer.sheet('Two', const {}),
    ]);
    await open(tester, 'Costs');
    reports.rewriteSheets(id, [
      ReportServer.sheet('One', {'A1': 'theirs'}),
      ReportServer.sheet('Two', const {}),
    ]);
    await type(tester, 'still mine');
    bool told() =>
        find.text(english.text('errors.report_changed')).evaluate().isNotEmpty;
    // Another sheet would come from the new file.
    await tapText(tester, 'Two');
    await until(tester, told);
    expect(cell('still mine'), findsOneWidget);
    await save(tester);
    expect(told(), isTrue);
    expect(reports.valueOf(id, 'A1'), {'type': 'text', 'text': 'theirs'});

    await tapText(tester, english.text('reports.reload'));
    await tapText(tester, english.text('reports.reload'));
    await until(tester, () => shows('reports.saved'));
    expect(cell('theirs'), findsOneWidget);
    expect(isAt('A2'), isTrue);
  });

  testWidgets('opens again without the sheet that is gone', (tester) async {
    final id = reports.addExcel('Costs', [
      ReportServer.sheet('One', {'A1': 'first'}),
      ReportServer.sheet('Two', {'A1': 'second'}),
    ]);
    await open(tester, 'Costs');
    await tapText(tester, 'Two');
    await until(tester, () => cell('second').evaluate().isNotEmpty);
    await type(tester, 'x');
    reports.rewriteSheets(id, [
      ReportServer.sheet('One', {'A1': 'left'}),
    ]);
    await save(tester);
    await tapText(tester, english.text('reports.reload'));
    await tapText(tester, english.text('reports.reload'));
    await until(tester, () => cell('left').evaluate().isNotEmpty);
    expect(find.byType(ChoiceChip), findsNothing);
  });

  testWidgets('a formula the server refuses stays to be corrected', (
    tester,
  ) async {
    reports.addExcel('Costs', [ReportServer.sheet('Costs', const {})]);
    await open(tester, 'Costs');
    await type(tester, '=Nowhere!A1');
    reports.refusal = (400, 'formula_invalid');
    await save(tester);
    expect(find.text(english.text('errors.formula_invalid')), findsOneWidget);
    await select(tester, 'A1');
    expect(typed(tester), '=Nowhere!A1');
    expect(canSave(tester), isTrue);
  });

  testWidgets('is left with unsaved changes only once confirmed', (
    tester,
  ) async {
    reports.addExcel('Costs', [ReportServer.sheet('Costs', const {})]);
    await open(tester, 'Costs');
    // Even what is only in the line counts.
    await tester.enterText(find.byType(TextField), 'x');
    await tester.pump();
    await tester.tap(find.byType(BackButton));
    await finishTransition(tester);
    expect(shows('reports.leave_question'), isTrue);
    await tapText(tester, english.text('reports.leave'));
    expect(find.byType(SheetScreen), findsNothing);
    expect(reports.saves, isEmpty);
  });

  testWidgets('locked cells and protected sheets say why', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet(
        'One',
        {'A1': 'Name', 'A2': 'free'},
        {
          'locked': [
            {'area': 'A1:B1', 'why': 'table'},
          ],
        },
      ),
      ReportServer.sheet('Two', {'A1': 'kept'}, {'protected': true}),
    ]);
    await open(tester, 'Costs');
    IconButton bold() => tester.widget(
      find.ancestor(
        of: find.byIcon(Icons.format_bold),
        matching: find.byType(IconButton),
      ),
    );
    expect(shows('reports.sheet_locked_table'), isTrue);
    expect((line(tester).readOnly, bold().onPressed), (true, null));
    await select(tester, 'A2');
    expect(shows('reports.sheet_locked_table'), isFalse);
    expect(line(tester).readOnly, isFalse);

    await tapText(tester, 'Two');
    await until(tester, () => cell('kept').evaluate().isNotEmpty);
    expect(shows('reports.sheet_protected'), isTrue);
    expect(line(tester).readOnly, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(cell('kept'), findsOneWidget);
  });

  testWidgets('a signed file is only read', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {'A1': 12}),
    ], readOnly: 'signed');
    await open(tester, 'Costs');
    expect(shows('reports.read_only_signed'), isTrue);
    expect(shows('reports.save'), isFalse);
    expect(line(tester).readOnly, isTrue);
    expect(typed(tester), '12');
    expect(find.byTooltip(english.text('reports.word_bold')), findsNothing);
  });

  testWidgets('merged cells across the edge of frozen rows show once', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet(
        'Costs',
        {'A1': 'Title', 'A5': 'below'},
        {
          'merged': ['A1:C3'],
          'frozen_rows': 2,
          'frozen_columns': 1,
        },
      ),
    ]);
    await open(tester, 'Costs');
    expect(cell('Title'), findsOneWidget);
    await select(tester, 'A5');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(isAt('A1'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(isAt('D1'), isTrue);
  });

  testWidgets('the selected cell is kept in view', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {'A1': 'top', 'A1048576': 'bottom'}),
    ]);
    await open(tester, 'Costs');
    for (var press = 0; press < 40; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(isAt('A41'), isTrue);
    expect(place('A41').hitTestable(), findsOneWidget);
    expect(place('A1').hitTestable(), findsNothing);
    for (var press = 0; press < 15; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(place('P41').hitTestable(), findsOneWidget);
    for (var press = 0; press < 40; press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
    }
    expect(place('P1').hitTestable(), findsOneWidget);
  });

  testWidgets('is made with New', (tester) async {
    await openLibrary(tester);
    await until(tester, () => shows('reports.empty'));
    await tester.tap(find.byTooltip(english.text('reports.new')));
    await finishTransition(tester);
    await tapText(tester, english.text('reports.kind_excel'));
    await tester.enterText(find.byType(TextField), 'Costs');
    await tester.pump();
    await tapText(tester, english.text('manage.save'));
    await until(tester, isOpen);
    expect(reports.fileOf(1), 'Costs.xlsx');
  });
}
