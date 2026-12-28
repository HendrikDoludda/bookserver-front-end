import 'dart:async';
import 'dart:io';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/sheet_grid.dart';
import 'package:bookserver/ui/reports/sheet_screen.dart';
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

  /// What the app shows.
  late Catalog catalog;

  late Directory folder;
  late ReportServer reports;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('sheet_screen');
    reports = ReportServer();
    catalog = english;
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
      catalog: catalog,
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

  /// Whether the cell showing [text] says that it may no longer hold.
  bool faded(WidgetTester tester, String text) =>
      tester.widget<Text>(cell(text)).style!.color!.a < 1;

  Future<void> openCosts(WidgetTester tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {
        'A1': 'Rent',
        'B1': 700,
        'B2': formula('B1*12', '8400'),
      }),
      ReportServer.sheet('Trips', {
        'A1': 'Rome',
        'A2': formula('Costs!B2', '8400'),
      }),
    ]);
    await open(tester, 'Costs');
  }

  /// The number typed into B1, twelve times, in every formula's cell.
  Map<String, String?> yearly(Map<String, Object?> body) {
    final changes = (body['changes']! as List).cast<Map<String, Object?>>();
    final rent = changes.firstWhere((change) => change['cell'] == 'B1');
    final number = (rent['value']! as Map)['number']! as double;
    return {'${body['sheet'] == 0 ? 'B' : 'A'}2': '${(number * 12).round()}'};
  }

  /// Lets half a second go by, after which results are asked for.
  Future<void> rest(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
  }

  testWidgets('results follow what is typed, and nothing is saved', (
    tester,
  ) async {
    reports.results = yearly;
    await openCosts(tester);
    await select(tester, 'B1');
    await type(tester, '750');
    await tester.pump(const Duration(milliseconds: 400));
    expect(reports.asked, isEmpty, reason: 'typing may go on');
    await select(tester, 'B1');
    await type(tester, '800');
    await tester.pump(const Duration(milliseconds: 400));
    expect(reports.asked, isEmpty);
    expect(faded(tester, '8400'), isTrue);

    await until(tester, () => true);
    await until(tester, () => cell('9600').evaluate().isNotEmpty);
    expect(faded(tester, '9600'), isFalse);
    expect(reports.asked, [
      {
        'based_on': 1,
        'changes': [
          changed('B1', {'type': 'number', 'number': 800.0}),
        ],
        'sheet': 0,
        'language': 'en',
      },
    ]);
    expect(reports.saves, isEmpty);
    expect(shows('reports.unsaved'), isTrue);

    // Undo leads back to the file, whose results are known.
    for (var steps = 0; steps < 2; steps++) {
      await tester.tap(find.byTooltip(english.text('reports.word_undo')));
      await tester.pump();
    }
    expect(faded(tester, '8400'), isFalse);
    expect(canSave(tester), isFalse);
    await rest(tester);
    expect(reports.asked, hasLength(1));
  });

  testWidgets(
    'a new formula waits for its result, and one left to Excel says so',
    (tester) async {
      reports.results = (_) => {'A2': '700', 'A3': null, 'B2': '8400'};
      await openCosts(tester);
      await select(tester, 'A2');
      await type(tester, '=B1');
      await type(tester, '=RAND()');
      String tip(int at) => tester
          .widgetList<Tooltip>(
            find.ancestor(
              of: find.byIcon(Icons.pending_outlined),
              matching: find.byType(Tooltip),
            ),
          )
          .elementAt(at)
          .message!;
      expect(find.byIcon(Icons.pending_outlined), findsNWidgets(2));
      expect(tip(0), english.text('reports.sheet_result_pending'));

      await finishTransition(tester);
      await until(tester, () => cell('700').evaluate().length == 2);
      expect(find.byIcon(Icons.pending_outlined), findsOneWidget);
      expect(tip(0), english.text('reports.sheet_outdated'));
      await select(tester, 'A3');
      expect(shows('reports.sheet_outdated'), isTrue);
    },
  );

  testWidgets('an answer to what has changed since is thrown away', (
    tester,
  ) async {
    reports.results = yearly;
    final held = Completer<void>();
    reports.holdsResults = held.future;
    await openCosts(tester);
    await select(tester, 'B1');
    await type(tester, '750');
    await rest(tester);
    await until(tester, () => reports.asked.length == 1);
    await select(tester, 'B1');
    await type(tester, '800');
    await finishTransition(tester);
    expect(reports.asked, hasLength(1), reason: 'one at a time');

    held.complete();
    var showedOld = false;
    await until(tester, () => true);
    for (var tries = 0; tries < 5 && reports.asked.length < 2; tries++) {
      showedOld |= cell('9000').evaluate().isNotEmpty;
      await until(tester, () => true);
    }
    await until(tester, () => cell('9600').evaluate().isNotEmpty);
    expect(showedOld, isFalse);
    expect(reports.asked, hasLength(2));
  });

  testWidgets('without an answer the old results stay, greyed', (tester) async {
    await openCosts(tester);
    await select(tester, 'B1');
    await type(tester, '750');
    await finishTransition(tester);
    await until(tester, () => true);
    expect(faded(tester, '8400'), isTrue);
    expect(shows('reports.unsaved'), isTrue);
    await save(tester);
    expect(shows('reports.saved'), isTrue);
  });

  testWidgets('another sheet gets the results of changes made on this one', (
    tester,
  ) async {
    reports.results = yearly;
    await openCosts(tester);
    await select(tester, 'B1');
    await type(tester, '750');
    await tapText(tester, 'Trips');
    await until(tester, () => cell('Rome').evaluate().isNotEmpty);
    await until(tester, () => cell('9000').evaluate().isNotEmpty);
    expect(reports.asked.last['sheet'], 1);
  });

  testWidgets('no results are asked for during a save, or for looks', (
    tester,
  ) async {
    reports.results = yearly;
    await openCosts(tester);
    await select(tester, 'A1');
    await tester.tap(find.byTooltip(english.text('reports.word_bold')));
    await finishTransition(tester);
    expect(reports.asked, isEmpty);

    final held = Completer<void>();
    reports.holdsSaves = held.future;
    await select(tester, 'B1');
    await type(tester, '750');
    await tapText(tester, english.text('reports.save'));
    await finishTransition(tester);
    expect(reports.asked, isEmpty);
    held.complete();
    await until(tester, () => shows('reports.saved'));
    await finishTransition(tester);
    expect(reports.asked, isEmpty, reason: 'nothing is unsaved');
  });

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
    expect(faded(tester, '8400'), isTrue);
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
    expect(find.byType(ChoiceChip), findsOneWidget);
  });

  Finder tab(String name) => find.widgetWithText(ChoiceChip, name);
  bool isShown(WidgetTester tester, String name) =>
      tester.widget<ChoiceChip>(tab(name)).selected;
  final add = find.byIcon(Icons.add);
  Finder inDialog(Type type) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(type),
  );
  bool asks() => find.byType(AlertDialog).evaluate().isNotEmpty;

  Future<void> openMenu(WidgetTester tester, String name) async {
    await tester.tap(tab(name), buttons: kSecondaryButton);
    await finishTransition(tester);
  }

  /// Opens the menu of the tab [name] and chooses the text of [key] in it.
  Future<void> choose(WidgetTester tester, String name, String key) async {
    await openMenu(tester, name);
    await tapText(tester, english.text(key));
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(inDialog(FilledButton));
    await tester.pump();
  }

  bool canConfirm(WidgetTester tester) =>
      tester.widget<FilledButton>(inDialog(FilledButton)).enabled;

  /// Confirms, and waits until the dialog is on its way out: it takes no more taps then.
  Future<void> confirmed(WidgetTester tester) async {
    final route = ModalRoute.of(tester.element(inDialog(FilledButton)))!;
    await confirm(tester);
    await until(tester, () => !route.isCurrent);
    expect(asks(), isFalse);
  }

  Object? changeOf(Map<String, Object?> save) => save['sheet_change'];

  testWidgets('a sheet is added behind the others, and shown', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Sheet2', {'A1': 'first'}),
    ]);
    await open(tester, 'Costs');
    await select(tester, 'B2');
    await tester.tap(add);
    await finishTransition(tester);
    expect(shows('reports.sheet_saves_first'), isFalse);
    final name = tester.widget<TextField>(inDialog(TextField)).controller!;
    expect(name.text, 'Sheet3', reason: 'Sheet2 is taken');
    await confirmed(tester);

    expect(changeOf(reports.saves.single), {'type': 'add', 'name': 'Sheet3'});
    expect(reports.saves.single['changes'], isEmpty);
    expect(isShown(tester, 'Sheet3'), isTrue);
    expect(isAt('A1'), isTrue);
    expect(cell('first'), findsNothing);
    // What is typed goes on from the file with the new sheet.
    await type(tester, 'x');
    await save(tester);
    expect(reports.saves.last['based_on'], 2);
    expect(reports.saves.last['sheet'], 1);
    expect(shows('reports.saved'), isTrue);
  });

  testWidgets('what is unsaved is saved before a sheet is added', (
    tester,
  ) async {
    final id = reports.addExcel('Costs', [ReportServer.sheet('One', const {})]);
    await open(tester, 'Costs');
    await tester.enterText(find.byType(TextField), 'typed');
    await tester.pump();
    await tester.tap(add);
    await finishTransition(tester);
    expect(shows('reports.sheet_saves_first'), isTrue);
    await tapText(tester, english.text('manage.cancel'));
    expect(reports.saves, isEmpty);

    await tester.tap(add);
    await finishTransition(tester);
    await confirmed(tester);
    expect(reports.saves.map((save) => save['based_on']), [1, 2]);
    expect(reports.saves.map(changeOf), [
      null,
      {'type': 'add', 'name': 'Sheet2'},
    ]);
    expect(reports.valueOf(id, 'A1'), {'type': 'text', 'text': 'typed'});
    expect(shows('reports.saved'), isTrue);
  });

  testWidgets('a formula that is not complete keeps the sheets as they are', (
    tester,
  ) async {
    reports.addExcel('Costs', [ReportServer.sheet('One', const {})]);
    await open(tester, 'Costs');
    await tester.enterText(find.byType(TextField), '=SUM(B1');
    await tester.pump();
    await tester.tap(add);
    await finishTransition(tester);
    expect(asks(), isFalse);
    expect(shows('reports.sheet_formula_open'), isTrue);
  });

  testWidgets('a save that fails leaves the sheets and the changes', (
    tester,
  ) async {
    final id = reports.addExcel('Costs', [ReportServer.sheet('One', const {})]);
    await open(tester, 'Costs');
    await type(tester, 'mine');
    reports.rewriteSheets(id, [ReportServer.sheet('One', const {})]);
    await tester.tap(add);
    await finishTransition(tester);
    await confirmed(tester);
    expect(reports.saves, hasLength(1));
    expect(cell('mine'), findsOneWidget);
    expect(shows('errors.report_changed'), isTrue);
    expect(shows('reports.reload'), isTrue);
  });

  testWidgets('a sheet is renamed, its name checked while typing', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('One', {'A1': 'first'}),
      ReportServer.sheet('Two', const {}),
    ]);
    await open(tester, 'Costs');
    await select(tester, 'B2');
    await choose(tester, 'Two', 'reports.rename');
    final field = inDialog(TextField);
    expect(tester.widget<TextField>(field).controller!.text, 'Two');
    for (final (name, problem) in [
      ('a/b', 'errors.sheet_name_invalid'),
      ('ONE', 'errors.sheet_name_taken'),
    ]) {
      await tester.enterText(field, name);
      await tester.pump();
      expect(shows(problem), isTrue, reason: name);
      expect(canConfirm(tester), isFalse, reason: name);
    }

    // Only the server knows the hidden sheets.
    reports.refusal = (409, 'sheet_name_taken');
    await tester.enterText(field, 'Hidden');
    await tester.pump();
    await confirm(tester);
    await until(tester, () => shows('errors.sheet_name_taken'));
    expect(asks(), isTrue);

    reports.refusal = null;
    await tester.enterText(field, 'Trips');
    await tester.pump();
    await confirmed(tester);
    expect(changeOf(reports.saves.last), {
      'type': 'rename',
      'sheet': 1,
      'name': 'Trips',
    });
    expect(tab('Trips'), findsOneWidget);
    expect(isShown(tester, 'One'), isTrue);
    expect(isAt('B2'), isTrue, reason: 'the shown sheet stays as it was');
  });

  testWidgets('a sheet is deleted once confirmed, the shown one staying', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('One', {'A1': 'first'}),
      ReportServer.sheet('Two', {'A1': 'second'}),
    ]);
    await open(tester, 'Costs');
    await tapText(tester, 'Two');
    await until(tester, () => cell('second').evaluate().isNotEmpty);
    await select(tester, 'B2');
    await tester.longPress(tab('One'));
    await finishTransition(tester);
    await tapText(tester, english.text('manage.delete'));
    expect(shows('reports.sheet_delete_explanation'), isTrue);
    await tapText(tester, english.text('manage.cancel'));
    expect(reports.saves, isEmpty);

    await choose(tester, 'One', 'manage.delete');
    await confirm(tester);
    await until(tester, () => tab('One').evaluate().isEmpty);
    expect(changeOf(reports.saves.single), {'type': 'delete', 'sheet': 0});
    expect(reports.saves.single['sheet'], 1);
    expect(isShown(tester, 'Two'), isTrue);
    expect(cell('second'), findsOneWidget);
    expect(isAt('B2'), isTrue);

    // The last one can't go; a tap on the open tab has the menu too.
    await tester.tap(tab('Two'));
    await finishTransition(tester);
    MenuItemButton item(String key) =>
        tester.widget(find.widgetWithText(MenuItemButton, english.text(key)));
    expect(item('manage.delete').onPressed, isNull);
    expect(item('reports.rename').onPressed, isNotNull);
  });

  testWidgets('deleting the shown sheet shows another, from its first cell', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('One', {'A1': 'first'}),
      ReportServer.sheet('Two', {'A1': 'second'}),
    ]);
    await open(tester, 'Costs');
    await type(tester, 'changed');
    await choose(tester, 'One', 'manage.delete');
    expect(shows('reports.sheet_delete_unsaved'), isTrue);
    await confirm(tester);
    await until(tester, () => cell('second').evaluate().isNotEmpty);
    expect(isAt('A1'), isTrue);
    expect(typed(tester), 'second');
    // Its steps are about sheets that have other numbers now.
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip(english.text('reports.word_undo')),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('a refused deletion says why, until something is typed', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('One', const {}),
      ReportServer.sheet('Two', const {}),
    ]);
    await open(tester, 'Costs');
    reports.refusal = (409, 'sheet_in_use');
    await choose(tester, 'Two', 'manage.delete');
    await confirm(tester);
    await until(tester, () => shows('errors.sheet_in_use'));
    expect(tab('Two'), findsOneWidget);
    await type(tester, 'x');
    expect(shows('errors.sheet_in_use'), isFalse);
    expect(shows('reports.unsaved'), isTrue);
  });

  testWidgets('nothing is typed or undone while a sheet is added', (
    tester,
  ) async {
    reports.addExcel('Costs', [ReportServer.sheet('One', const {})]);
    await open(tester, 'Costs');
    final answered = Completer<void>();
    reports.holdsSaves = answered.future;
    await tester.tap(add);
    await finishTransition(tester);
    await confirm(tester);
    await until(tester, () => reports.saves.isNotEmpty);
    await tapText(tester, english.text('manage.cancel'));
    expect(asks(), isFalse);
    expect(line(tester).readOnly, isTrue);
    await tester.tap(add);
    await finishTransition(tester);
    expect(asks(), isFalse);
    answered.complete();
    await until(tester, () => tab('Sheet2').evaluate().isNotEmpty);
    expect(isShown(tester, 'Sheet2'), isTrue);
    expect(line(tester).readOnly, isFalse);
  });

  testWidgets('a file whose sheets are protected keeps them', (tester) async {
    final id = reports.addExcel('Costs', [
      ReportServer.sheet('One', const {}),
      ReportServer.sheet('Two', const {}),
    ]);
    reports.lockSheets(id);
    await open(tester, 'Costs');
    expect(
      find.byTooltip(english.text('reports.sheet_sheets_locked')),
      findsOneWidget,
    );
    await tester.tap(add);
    await openMenu(tester, 'Two');
    expect(asks(), isFalse);
    expect(find.byType(MenuItemButton), findsNothing);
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
    expect(line(tester).readOnly, isTrue);
    expect(bold().onPressed, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(cell('Name'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.format_bold));
    await tester.pump();
    expect(
      tester.widget<Text>(cell('Name')).style!.fontWeight,
      FontWeight.bold,
    );
    await select(tester, 'A2');
    expect(shows('reports.sheet_locked_table'), isFalse);
    expect(line(tester).readOnly, isFalse);

    await tapText(tester, 'Two');
    await until(tester, () => cell('kept').evaluate().isNotEmpty);
    expect(shows('reports.sheet_protected'), isTrue);
    expect(bold().onPressed, isNull);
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
    expect(add, findsNothing);
    await openMenu(tester, 'Costs');
    expect(find.byType(MenuItemButton), findsNothing);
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

  /// Presses [key] with [held] held down.
  Future<void> chord(
    WidgetTester tester,
    LogicalKeyboardKey held,
    LogicalKeyboardKey key, [
    int times = 1,
  ]) async {
    await tester.sendKeyDownEvent(held);
    for (var time = 0; time < times; time++) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    await tester.sendKeyUpEvent(held);
    await tester.pump();
  }

  Future<void> tool(WidgetTester tester, String key) async {
    final button = find.byTooltip(english.text(key));
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await finishTransition(tester);
  }

  /// Chooses the entry [key] of the menu [menu].
  Future<void> pick(WidgetTester tester, String menu, String key) async {
    await tool(tester, menu);
    final entry = find.text(english.text(key)).last;
    await tester.ensureVisible(entry);
    await tester.tap(entry, warnIfMissed: false);
    await finishTransition(tester);
  }

  /// The addresses of the cells in view that are selected.
  Set<String> selected(WidgetTester tester) => {
    for (final widget in tester.widgetList<Semantics>(
      find.descendant(
        of: find.byType(SheetGrid),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics && (widget.properties.selected ?? false),
        ),
      ),
    ))
      widget.properties.label!.split(' ').first,
  };

  Finder header(String name) => find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == name,
  );

  Map<String, Object?> saved() => reports.saves.last;

  group('a formula being typed', () {
    /// Types [text] without Enter.
    Future<void> write(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
    }

    Finder suggested(String name) => find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.text(name),
    );
    bool hints(String text) => find
        .byWidgetPredicate(
          (widget) => widget is RichText && widget.text.toPlainText() == text,
        )
        .evaluate()
        .isNotEmpty;
    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    testWidgets('is suggested functions, taken with Tab', (tester) async {
      await openCosts(tester);
      await select(tester, 'A2');
      await write(tester, '=sumi');
      expect(suggested('SUMIF'), findsOneWidget);
      expect(shows('sheet_functions.sumif'), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.tab);
      expect(typed(tester), '=SUMIFS(');
      expect(isAt('A2'), isTrue);
      expect(suggested('SUMIF'), findsNothing);
      expect(hints('SUMIFS(sum range, range, condition, …)'), isTrue);

      await write(tester, '=TOD');
      await press(tester, LogicalKeyboardKey.tab);
      expect(typed(tester), '=TODAY()');
      await press(tester, LogicalKeyboardKey.tab);
      expect(isAt('B2'), isTrue, reason: 'nothing is suggested any more');
    });

    testWidgets('is suggested functions, taken with a tap or Enter', (
      tester,
    ) async {
      await openCosts(tester);
      await select(tester, 'A2');
      await write(tester, '=1+aver');
      await tester.tap(suggested('AVERAGE'));
      await tester.pump();
      expect(typed(tester), '=1+AVERAGE(');
      expect(line(tester).focusNode!.hasFocus, isTrue);

      await write(tester, '=ma');
      await press(tester, LogicalKeyboardKey.arrowDown);
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(typed(tester), '=MAX(');
      expect(isAt('A2'), isTrue);
    });

    testWidgets('keeps Enter and Escape for itself', (tester) async {
      await openCosts(tester);
      await select(tester, 'A2');
      await write(tester, '=ma');
      await press(tester, LogicalKeyboardKey.escape);
      expect(suggested('MAX'), findsNothing);
      expect(typed(tester), '=ma');
      await press(tester, LogicalKeyboardKey.escape);
      expect(typed(tester), '');

      await write(tester, '=B1+ma');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(isAt('A3'), isTrue, reason: 'a name of the file may begin so');
    });

    testWidgets('takes the cells tapped and dragged over', (tester) async {
      final id = reports.addExcel('Costs', [
        ReportServer.sheet(
          'Costs',
          {'A1': 1, 'B1': 2, 'C3': 3},
          {
            'merged': ['C3:D3'],
          },
        ),
      ]);
      await open(tester, 'Costs');
      await select(tester, 'A2');
      await write(tester, '=');
      await select(tester, 'A1');
      expect(typed(tester), '=A1');
      await select(tester, 'B1');
      expect(typed(tester), '=B1', reason: 'the last one is replaced');
      expect(isAt('A2'), isTrue);

      await write(tester, '=B1+');
      await select(tester, 'C3');
      expect(typed(tester), '=B1+C3');
      await write(tester, '=SUM(');
      final drag = await tester.startGesture(
        tester.getCenter(place('A1')),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(tester.getCenter(place('B1')));
      await drag.moveTo(tester.getCenter(place('B2')));
      await tester.pump();
      expect(typed(tester), '=SUM(A1:B2');
      await drag.up();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await select(tester, 'B1');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(typed(tester), '=SUM(A1:B1');
      expect(line(tester).focusNode!.hasFocus, isTrue);

      await type(tester, '${typed(tester)})');
      expect(isAt('A3'), isTrue);
      await save(tester);
      expect(reports.valueOf(id, 'A2'), {
        'type': 'formula',
        'formula': 'SUM(A1:B1)',
      });
    });

    testWidgets('takes whole columns, and a finished one lets go', (
      tester,
    ) async {
      await openCosts(tester);
      await select(tester, 'A2');
      await write(tester, '=SUM(');
      final header = find.descendant(
        of: find.byType(SheetGrid),
        matching: find.text('B'),
      );
      await tester.tap(header);
      await tester.pump();
      expect(typed(tester), '=SUM(B:B');
      await write(tester, '=SUM(B:B)');
      await select(tester, 'B1');
      expect(isAt('B1'), isTrue, reason: 'no cell belongs behind a bracket');
      expect(typed(tester), '700');

      // One that is there already isn't changed by a tap.
      await select(tester, 'A2');
      await select(tester, 'B2');
      expect(isAt('B2'), isTrue);
    });

    testWidgets('is German in German, and English in the file', (tester) async {
      catalog = Catalog.fromJson(
        const <String, Object?>{},
        language: 'de',
        fallback: english,
      );
      final id = reports.addExcel('Costs', [
        ReportServer.sheet('Costs', {
          'A1': 1,
          'B1': formula('IF(A1>0.5,SUM(A1,2),0)', '3'),
        }),
      ]);
      await open(tester, 'Costs');
      await select(tester, 'B1');
      expect(typed(tester), '=WENN(A1>0,5;SUMME(A1;2);0)');

      await select(tester, 'A2');
      await write(tester, '=summew');
      expect(suggested('SUMMEWENN'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.tab);
      expect(hints('SUMMEWENN(range; condition; [sum range])'), isTrue);
      await type(tester, '=SUMME(A1,B1)');
      expect(shows('reports.sheet_formula_semicolon'), isTrue);
      expect(isAt('A2'), isTrue);
      await type(tester, '=SUMME(A1;1,5)');
      expect(isAt('A3'), isTrue);
      await save(tester);
      expect(reports.valueOf(id, 'A2'), {
        'type': 'formula',
        'formula': 'SUM(A1,1.5)',
      });
    });
  });

  testWidgets('cells are selected by dragging, with a mouse or a finger', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet(
        'Costs',
        {'A1': 'a', 'C3': 'c'},
        {
          'merged': ['C3:D3'],
        },
      ),
    ]);
    await open(tester, 'Costs');
    var drag = await tester.startGesture(
      tester.getCenter(place('B2')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(tester.getCenter(place('B3')));
    await drag.moveTo(tester.getCenter(place('A2')));
    await tester.pump();
    expect(selected(tester), {'A2', 'B2'});
    expect(isAt('B2'), isTrue, reason: 'where it began');
    await drag.moveTo(tester.getCenter(place('C3')));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(selected(tester), containsAll(['B2', 'C3', 'D2']));

    drag = await tester.startGesture(tester.getCenter(place('A1')));
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(tester.getCenter(place('A2')));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(selected(tester), {'A1', 'A2'});

    final before = tester.getTopLeft(place('B2')).dy;
    await tester.drag(place('B2'), const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(selected(tester), {'A1', 'A2'}, reason: 'that scrolled');
    expect(tester.getTopLeft(place('B4')).dy, lessThan(before + 56));
  });

  testWidgets('a drag held at the edge scrolls on', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {'A1': 'a'}, {'frozen_rows': 1}),
    ]);
    await open(tester, 'Costs');
    final grid = tester.getRect(find.byType(SheetGrid));
    final drag = await tester.startGesture(
      tester.getCenter(place('B3')),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(
      Offset(tester.getCenter(place('B3')).dx, grid.bottom - 2),
    );
    for (var time = 0; time < 60; time++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await tester.pump();
    expect(place('B3').hitTestable(), findsNothing);
    expect(selected(tester), contains('B50'));
    final at = selected(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(selected(tester), at, reason: 'it ends with the drag');
  });

  testWidgets('cells, rows and columns are selected with keys and headers', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {'A1': 'a', 'B2': 'b', 'C3': 'c'}),
    ]);
    await open(tester, 'Costs');
    const shift = LogicalKeyboardKey.shiftLeft;
    await chord(tester, shift, LogicalKeyboardKey.arrowRight, 2);
    await chord(tester, shift, LogicalKeyboardKey.arrowDown);
    expect(selected(tester), {'A1', 'B1', 'C1', 'A2', 'B2', 'C2'});
    await chord(tester, shift, LogicalKeyboardKey.arrowLeft, 2);
    expect(selected(tester), {'A1', 'A2'});
    await tester.sendKeyDownEvent(shift);
    await tester.tap(place('B3'));
    await tester.sendKeyUpEvent(shift);
    await tester.pump();
    expect(selected(tester), hasLength(6));

    await tester.tap(header('2'));
    await tester.pump();
    expect(selected(tester), containsAll(['2', 'A2', 'F2']));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(cell('b'), findsNothing);
    expect(cell('a'), findsOneWidget);

    await tester.tap(header('C'));
    await tester.pump();
    expect(selected(tester), containsAll(['C', 'C1', 'C9']));
    await tool(tester, 'reports.word_bold');
    await chord(
      tester,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.keyA,
    );
    expect(selected(tester), containsAll(['A1', 'F9']));
    await save(tester);
    expect(
      [
        for (final change in saved()['changes']! as List)
          (change as Map)['cell'],
      ],
      ['B2', 'C1', 'C2', 'C3'],
      reason: 'a whole column ends where the sheet does',
    );
  });

  testWidgets('several cells are dressed at once, and undone at once', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {'A1': 'one', 'B1': 'two'}),
    ]);
    await open(tester, 'Costs');
    const shift = LogicalKeyboardKey.shiftLeft;
    await tool(tester, 'reports.sheet_underline');
    await chord(tester, shift, LogicalKeyboardKey.arrowRight);
    // The active cell is underlined already, so it goes from both.
    await tool(tester, 'reports.sheet_underline');
    TextStyle style(String text) => tester.widget<Text>(cell(text)).style!;
    for (final text in ['one', 'two']) {
      expect(style(text).decoration, isNot(TextDecoration.underline));
    }
    await tool(tester, 'reports.sheet_strikethrough');
    await tool(tester, 'reports.sheet_wrap');
    await tool(tester, 'reports.sheet_size');
    await tapText(tester, '20');
    await tool(tester, 'reports.sheet_fill');
    await tool(tester, 'reports.color_yellow');
    await tool(tester, 'reports.sheet_color');
    await tool(tester, 'reports.color_dark_blue');
    await pick(tester, 'reports.sheet_align', 'reports.sheet_align_center');
    await pick(tester, 'reports.sheet_align', 'reports.sheet_align_top');
    await pick(tester, 'reports.sheet_borders', 'reports.sheet_border_outline');
    for (final text in ['one', 'two']) {
      expect(style(text).decoration, TextDecoration.lineThrough);
      expect(style(text).color, const Color(0xFF000080));
      expect(style(text).fontSize, closeTo(14 * 20 / 11, 0.01));
    }
    expect(tester.getSize(place('A1')).height, greaterThan(28));
    await save(tester);
    const dressed = {
      'strikethrough': true,
      'size': 20.0,
      'color': '#000080',
      'fill': '#ffff00',
      'align': 'center',
      'vertical': 'top',
      'wrap': true,
    };
    expect(saved()['changes'], [
      {
        'sheet': 0,
        'cell': 'A1',
        ...dressed,
        'borders': {'left': 'thin', 'top': 'thin', 'bottom': 'thin'},
      },
      {
        'sheet': 0,
        'cell': 'B1',
        ...dressed,
        'borders': {'right': 'thin', 'top': 'thin', 'bottom': 'thin'},
      },
    ]);
    await tool(tester, 'reports.word_bold');
    expect(style('two').fontWeight, FontWeight.bold);
    await tool(tester, 'reports.word_undo');
    for (final text in ['one', 'two']) {
      expect(style(text).fontWeight, isNot(FontWeight.bold));
    }
    expect(shows('reports.saved'), isTrue);
  });

  testWidgets('a number shows in its new format at once', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet(
        'Costs',
        {'A1': 1234.5, 'B1': 777},
        {
          'looks': [
            {
              'format': 'number',
              'number_format': {'kind': 'standard', 'decimals': 0},
            },
          ],
        },
      ),
    ]);
    await open(tester, 'Costs');
    IconButton button(String key) => tester.widget(
      find
          .ancestor(
            of: find.byTooltip(english.text(key)),
            matching: find.byType(IconButton),
          )
          .first,
    );
    expect(button('reports.sheet_decimals_more').onPressed, isNull);
    await pick(tester, 'reports.sheet_format', 'reports.sheet_format_euro');
    expect(cell('1,234.50 €'), findsOneWidget);
    await tool(tester, 'reports.sheet_decimals_less');
    await tool(tester, 'reports.sheet_decimals_less');
    expect(button('reports.sheet_decimals_less').onPressed, isNull);
    // Rounded half up, as Excel does.
    expect(cell('1,235 €'), findsOneWidget);

    await select(tester, 'B1');
    await pick(tester, 'reports.sheet_format', 'reports.sheet_format_date');
    final color = tester.widget<Text>(cell('777')).style!.color!;
    expect(color.a, lessThan(1), reason: 'only the server can tell');
    await pick(tester, 'reports.sheet_format', 'reports.sheet_format_number');
    await type(tester, '2026-12-24');
    await save(tester);
    expect(saved()['changes'], [
      {
        'sheet': 0,
        'cell': 'A1',
        'number_format': {
          'kind': 'currency',
          'decimals': 0,
          'currency': 'euro',
        },
      },
      {
        'sheet': 0,
        'cell': 'B1',
        'value': {'type': 'date', 'date': '2026-12-24'},
      },
    ], reason: 'a date brings its own format');
  });

  testWidgets('too many cells and a pivot table are left alone, and say why', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet(
        'Costs',
        {'A1': 'a', 'C2': 'pivot', 'L1000': 'end'},
        {
          'locked': [
            {'area': 'C2:C3', 'why': 'pivot'},
          ],
        },
      ),
    ]);
    await open(tester, 'Costs');
    await tester.tap(header(english.text('reports.sheet_select_all')));
    await tester.pump();
    await tool(tester, 'reports.word_bold');
    expect(shows('reports.sheet_too_many'), isTrue);
    await tester.tap(header('2'));
    await tester.pump();
    expect(shows('reports.sheet_too_many'), isFalse);
    await tool(tester, 'reports.word_bold');
    expect(shows('reports.sheet_locked_pivot'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(cell('pivot'), findsOneWidget);
    expect(shows('reports.saved'), isTrue);
  });

  testWidgets('columns and rows are dragged to another size', (tester) async {
    reports.addExcel('Costs', [
      ReportServer.sheet('Costs', {'A1': 'a'}),
    ]);
    await open(tester, 'Costs');
    final width = tester.getSize(header('B')).width;
    final before = selected(tester);
    Future<void> dragEdge(
      Offset from,
      Offset by,
      PointerDeviceKind kind,
    ) async {
      final drag = await tester.startGesture(from, kind: kind);
      await drag.moveBy(by / 2);
      await drag.moveBy(by / 2);
      await tester.pump();
      await drag.up();
      await tester.pump();
    }

    await dragEdge(
      tester.getRect(header('B')).centerRight - const Offset(2, 0),
      const Offset(40, 0),
      PointerDeviceKind.mouse,
    );
    expect(tester.getSize(header('B')).width, closeTo(width + 40, 0.1));
    expect(selected(tester), before);
    await tool(tester, 'reports.word_undo');
    expect(tester.getSize(header('B')).width, width);

    // With a finger, once the columns are selected: both get the size.
    await tester.tap(header('B'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(header('C'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    await dragEdge(
      tester.getRect(header('C')).centerRight - const Offset(8, 0),
      const Offset(80, 0),
      PointerDeviceKind.touch,
    );
    expect(tester.getSize(header('B')).width, closeTo(width + 80, 0.1));
    expect(tester.getSize(header('C')).width, closeTo(width + 80, 0.1));
    await dragEdge(
      tester.getRect(header('3')).bottomCenter - const Offset(0, 2),
      const Offset(0, -500),
      PointerDeviceKind.mouse,
    );
    expect(tester.getSize(header('3')).height, closeTo(12, 0.1));
    await save(tester);
    expect(saved()['changes'], isEmpty);
    expect(saved()['sizes'], [
      {'sheet': 0, 'line': 'rows', 'first': 3, 'last': 3, 'size': 6.43},
      {
        'sheet': 0,
        'line': 'columns',
        'first': 2,
        'last': 3,
        'size': closeTo((width + 80 - 5) / 8, 0.01),
      },
    ]);
  });

  testWidgets('cells are merged once what is lost is accepted, and split', (
    tester,
  ) async {
    reports.addExcel('Costs', [
      ReportServer.sheet(
        'Costs',
        {'A1': 'stays', 'B1': 'goes', 'E1': 'Name'},
        {
          'tables': ['E1:F3'],
        },
      ),
    ]);
    await open(tester, 'Costs');
    const shift = LogicalKeyboardKey.shiftLeft;
    expect(
      find.byTooltip(english.text('reports.sheet_merge_one')),
      findsOneWidget,
    );
    await chord(tester, shift, LogicalKeyboardKey.arrowRight);
    await tool(tester, 'reports.sheet_merge');
    expect(shows('reports.sheet_merge_question'), isTrue);
    await tapText(tester, english.text('manage.cancel'));
    expect(cell('goes'), findsOneWidget);
    await tool(tester, 'reports.sheet_merge');
    await tester.tap(
      find.widgetWithText(FilledButton, english.text('reports.sheet_merge')),
    );
    await finishTransition(tester);
    expect(cell('goes'), findsNothing);
    expect(place('B1'), findsNothing);
    await save(tester);
    expect(saved()['changes'], [
      changed('B1', {'type': 'empty'}),
    ]);
    expect(saved()['merges'], [
      {
        'sheet': 0,
        'merge': ['A1:B1'],
        'split': <Object?>[],
      },
    ]);

    await tool(tester, 'reports.sheet_split');
    expect(place('B1'), findsOneWidget);
    await tool(tester, 'reports.word_undo');
    expect(place('B1'), findsNothing);

    await select(tester, 'E2');
    await chord(tester, shift, LogicalKeyboardKey.arrowDown);
    expect(
      find.byTooltip(english.text('reports.sheet_merge_blocked')),
      findsOneWidget,
    );
  });

  group('conditional formatting', () {
    Future<void> rules(WidgetTester tester) async {
      await tester.ensureVisible(find.byTooltip(english.text('reports.rules')));
      await tester.tap(find.byTooltip(english.text('reports.rules')));
      await finishTransition(tester);
    }

    Future<void> press(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.text(english.text(key)).last);
      await tester.pump();
      await tapText(tester, english.text(key));
    }

    Finder field(String key) =>
        find.widgetWithText(TextField, english.text(key));
    Future<void> close(WidgetTester tester) => tapText(tester, 'Close');
    Color? fillOf(WidgetTester tester, String text) =>
        (tester
                    .widget<Container>(
                      find
                          .ancestor(
                            of: cell(text),
                            matching: find.byType(Container),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration)
            .color;

    Map<String, Object?> rule(int id, Object? test, String fill) => {
      'id': id,
      'areas': ['A1:B9'],
      'test': test,
      'stop': false,
      'look': {'fill': fill},
      if (test == null) 'hidden': 'unknown',
    };

    testWidgets(
      'a rule is added for the selected cells, and shows once saved',
      (tester) async {
        reports.addExcel('Costs', [
          ReportServer.sheet('Costs', {'A1': 55, 'A2': 500}),
        ]);
        await open(tester, 'Costs');
        await chord(
          tester,
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.arrowDown,
        );
        await rules(tester);
        expect(shows('reports.rules_empty'), isTrue);
        await press(tester, 'reports.rule_add');
        expect(find.widgetWithText(TextField, 'A1:A2'), findsOneWidget);
        await tester.enterText(field('reports.rule_value'), '=A1');
        await press(tester, 'reports.rule_apply');
        expect(shows('reports.rule_formula'), isTrue);
        await tester.enterText(field('reports.rule_value'), 'many');
        await press(tester, 'reports.rule_apply');
        expect(shows('reports.rule_value_invalid'), isTrue);
        await tester.enterText(field('reports.rule_value'), '100');
        await tester.enterText(field('reports.rule_cells'), 'A0');
        await press(tester, 'reports.rule_apply');
        expect(shows('reports.rule_cells_invalid'), isTrue);
        await tester.enterText(field('reports.rule_cells'), 'a2:a1; c3');
        await press(tester, 'reports.rule_apply');
        expect(find.text('Greater than: 100'), findsOneWidget);
        expect(
          find.text('A1:A2, C3\n${english.text('reports.rule_waits')}'),
          findsOneWidget,
        );
        await close(tester);
        final before = fillOf(tester, '500');
        await save(tester);
        expect(saved()['rules'], [
          {
            'sheet': 0,
            'rules': [
              {
                'content': {
                  'areas': ['A1:A2', 'C3'],
                  'test': {
                    'type': 'compare',
                    'operator': 'greater',
                    'value': {'type': 'number', 'number': 100.0},
                  },
                  'stop': false,
                  'look': {'fill': '#ffff00'},
                },
              },
            ],
          },
        ]);
        expect(fillOf(tester, '500'), const Color(0xFFFFFF00));
        expect(fillOf(tester, '55'), before);
        // While a value is unsaved, nobody knows whether it still holds.
        await select(tester, 'A1');
        await type(tester, '56');
        expect(fillOf(tester, '500'), isNot(const Color(0xFFFFFF00)));
        expect(fillOf(tester, '500'), isNot(before));
      },
    );

    testWidgets(
      'rules are changed, moved and deleted, and one unknown is not',
      (tester) async {
        reports.addExcel('Costs', [
          ReportServer.sheet(
            'Costs',
            {'A1': 5},
            {
              'rules': [
                rule(0, {
                  'type': 'top',
                  'count': 3,
                  'percent': false,
                  'lowest': true,
                }, '#ff0000'),
                rule(1, null, '#ff0000'),
                rule(2, {'type': 'unique'}, '#00ff00'),
              ],
            },
          ),
        ]);
        await open(tester, 'Costs');
        await rules(tester);
        expect(shows('reports.rule_unknown'), isTrue);
        expect(
          find.byTooltip(english.text('reports.rule_delete')),
          findsNWidgets(2),
        );
        await press(tester, 'reports.rule_unknown');
        expect(shows('reports.rule_edit'), isFalse);

        await tester.tap(find.text('Lowest values: 3'));
        await finishTransition(tester);
        await tester.enterText(field('reports.rule_count'), '101');
        await press(tester, 'reports.rule_percent');
        await press(tester, 'reports.rule_apply');
        expect(
          find.text(english.text('reports.rule_count_invalid', {'most': 100})),
          findsOneWidget,
        );
        await tester.enterText(field('reports.rule_count'), '20');
        await press(tester, 'reports.rule_stop');
        await press(tester, 'reports.rule_apply');
        expect(find.text('Lowest values: 20 %'), findsOneWidget);

        await tester.tap(
          find.byTooltip(english.text('reports.rule_delete')).last,
        );
        await tester.pump();
        expect(find.text(english.text('reports.rule_unique')), findsNothing);

        final handle = find.byIcon(Icons.drag_handle);
        final drag = await tester.startGesture(tester.getCenter(handle.first));
        await tester.pump(const Duration(milliseconds: 50));
        await drag.moveBy(const Offset(0, 60));
        await tester.pump(const Duration(milliseconds: 300));
        await drag.moveBy(const Offset(0, 100));
        await tester.pump(const Duration(milliseconds: 300));
        await drag.up();
        await finishTransition(tester);
        await close(tester);
        await save(tester);
        expect(saved()['rules'], [
          {
            'sheet': 0,
            'rules': [
              {'id': 1},
              {
                'id': 0,
                'content': {
                  'areas': ['A1:B9'],
                  'test': {
                    'type': 'top',
                    'count': 20,
                    'percent': true,
                    'lowest': true,
                  },
                  'stop': true,
                  'look': {'fill': '#ff0000'},
                },
              },
            ],
          },
        ]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a colour scale is made with two or three colours', (
      tester,
    ) async {
      reports.addExcel('Costs', [
        ReportServer.sheet('Costs', {'A1': 5}),
      ]);
      await open(tester, 'Costs');
      await rules(tester);
      await press(tester, 'reports.rule_add');
      await press(tester, 'reports.rule_greater');
      await tester.scrollUntilVisible(
        find.text(english.text('reports.rule_scale')),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await press(tester, 'reports.rule_scale');
      await tester.enterText(field('reports.rule_value'), '101');
      await press(tester, 'reports.rule_apply');
      expect(shows('reports.rule_percent_invalid'), isTrue);
      await press(tester, 'reports.rule_three_colors');
      expect(field('reports.rule_value'), findsNothing);
      await tester.tap(find.byTooltip(english.text('reports.rule_color')).last);
      await tester.pump();
      await tester.tap(find.byTooltip(english.text('reports.color_green')));
      await tester.pump();
      await press(tester, 'reports.rule_apply');
      await close(tester);
      await save(tester);
      final sent =
          ((saved()['rules']! as List).single as Map)['rules']! as List;
      expect(((sent.single as Map)['content'] as Map)['test'], {
        'type': 'scale',
        'points': [
          {'at': 'lowest', 'color': '#f8696b'},
          {'at': 'highest', 'color': '#008000'},
        ],
      });
    });

    testWidgets('rules of a pivot table are only shown', (tester) async {
      reports.addExcel('Costs', [
        ReportServer.sheet(
          'Costs',
          {'A1': 5},
          {
            'rules_locked': true,
            'rules': [
              rule(0, {'type': 'unique'}, '#ff0000'),
            ],
          },
        ),
      ]);
      await open(tester, 'Costs');
      await rules(tester);
      expect(shows('reports.rules_locked'), isTrue);
      expect(shows('reports.rule_unique'), isTrue);
      expect(shows('reports.rule_add'), isFalse);
      expect(find.byIcon(Icons.drag_handle), findsNothing);
      await press(tester, 'reports.rule_unique');
      expect(shows('reports.rule_edit'), isFalse);
    });
  });
}
