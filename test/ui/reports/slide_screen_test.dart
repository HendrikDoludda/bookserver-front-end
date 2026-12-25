import 'dart:async';
import 'dart:io';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/slide_text.dart';
import 'package:bookserver/ui/reports/slide_view.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/report_server.dart';
import '../../support/screens.dart';
import '../../support/slides.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async => english = await Catalog.loadBuiltInEnglish());

  late Directory folder;
  late ReportServer reports;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('slide_screen');
    reports = ReportServer();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  /// Two slides: a title with a table and a picture, and an empty box.
  List<Map<String, Object?>> trip({String title = 'Rome'}) => [
    slide([
      shape([50, 30, 800, 80], text: textBox(0, [paragraph(title)])),
      shape(
        [50, 200, 400, 80],
        table: {
          'columns': [200.0, 200.0],
          'rows': [40.0, 40.0],
          'cells': [
            for (var cell = 0; cell < 2; cell++)
              {
                'row': 0,
                'column': cell,
                'rows': 1,
                'columns': 1,
                'fill': null,
                'text': textBox(cell + 1, [paragraph('Cell $cell')]),
              },
          ],
        },
      ),
      shape([500, 200, 200, 200], picture: 5),
      shape([700, 200, 200, 200], placeholder: 'chart'),
    ], notes: textBox(3, [paragraph('Say hello')])),
    slide([
      shape([50, 30, 800, 80], text: textBox(0, [paragraph('')])),
      shape([50, 300, 800, 80], text: textBox(null, [paragraph('Fixed')])),
    ], hidden: true),
  ];

  Future<void> until(WidgetTester tester, bool Function() done) async {
    await runFilesUntil(tester, done);
    expect(done(), isTrue, reason: 'it never came to that');
    await finishTransition(tester);
  }

  String said(String key, [Map<String, Object> values = const {}]) =>
      english.text('reports.$key', values);

  bool shows(String key, [Map<String, Object> values = const {}]) =>
      find.text(said(key, values)).evaluate().isNotEmpty;

  Future<void> open(WidgetTester tester, String title) async {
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
    await until(tester, () => find.text(title).evaluate().isNotEmpty);
    await tester.tap(find.text(title).last);
    await finishTransition(tester);
    await until(tester, () => find.byType(SlideView).evaluate().isNotEmpty);
  }

  Finder onSlide(String text) => find.descendant(
    of: find.byType(SlideView),
    matching: find.text(text, findRichText: true),
  );

  SlideTextController editor(WidgetTester tester) =>
      tester.widget<FleatherEditor>(find.byType(FleatherEditor)).controller
          as SlideTextController;

  Future<void> tapOn(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await finishTransition(tester);
  }

  /// Puts [text] at the start of the text in the panel.
  Future<void> type(WidgetTester tester, String text) async {
    editor(tester).replaceText(0, 0, text);
    await tester.pump();
  }

  Finder saveButton() => find.widgetWithText(TextButton, said('save'));
  bool canSave(WidgetTester tester) =>
      tester.widget<TextButton>(saveButton()).enabled;

  Future<void> save(WidgetTester tester) async {
    await tester.tap(saveButton());
    await finishTransition(tester);
    await until(tester, () => !shows('saving'));
  }

  Object? sentText(int save, int change) {
    final changes = reports.saves[save]['changes']! as List;
    final paragraphs = (changes[change] as Map)['paragraphs']! as List;
    return [
      for (final paragraph in paragraphs.cast<Map<String, Object?>>())
        (paragraph['spans']! as List)
            .map((span) => (span as Map)['text'])
            .join(),
    ];
  }

  testWidgets('a box, a cell and the notes are edited and saved together', (
    tester,
  ) async {
    reports.addPowerPoint('Trip', trip());
    await open(tester, 'Trip');
    expect(canSave(tester), isFalse);
    expect(shows('slide_name', {'number': 1}), isTrue);
    expect(find.text(said('slide_chart')), findsOneWidget);

    await tapOn(tester, onSlide('Rome'));
    expect(shows('slide_edit', {'number': 1}), isTrue);
    await type(tester, 'Old ');
    expect(onSlide('Old Rome'), findsOneWidget, reason: 'while typing');
    expect(shows('unsaved'), isTrue);

    await tapOn(tester, onSlide('Cell 1'));
    await type(tester, 'My ');
    await tapOn(tester, find.text(said('slide_notes')).first);
    expect(shows('slide_notes_edit', {'number': 1}), isTrue);
    await type(tester, 'Then ');
    await save(tester);

    expect(shows('saved'), isTrue);
    expect(canSave(tester), isFalse);
    expect(reports.saves.single['based_on'], 1);
    expect(
      [for (var change = 0; change < 3; change++) sentText(0, change)],
      [
        ['Old Rome'],
        ['My Cell 1'],
        ['Then Say hello'],
      ],
    );
    expect(onSlide('My Cell 1'), findsOneWidget);
  });

  testWidgets('what is typed during a save stays unsaved', (tester) async {
    reports.addPowerPoint('Trip', trip());
    await open(tester, 'Trip');
    await tapOn(tester, onSlide('Rome'));
    await type(tester, 'a');
    final hold = Completer<void>();
    reports.holdsSaves = hold.future;
    await tester.tap(saveButton());
    await tester.pump();
    expect(shows('saving'), isTrue);
    await type(tester, 'b');
    hold.complete();
    reports.holdsSaves = null;
    await until(tester, () => !shows('saving'));
    expect((shows('unsaved'), canSave(tester)), (true, true));
    await save(tester);
    expect(sentText(1, 0), ['baRome']);
    expect(reports.saves[1]['based_on'], 2);
    expect(shows('saved'), isTrue);
  });

  testWidgets('a file changed meanwhile is told, and loaded again', (
    tester,
  ) async {
    final id = reports.addPowerPoint('Trip', trip());
    await open(tester, 'Trip');
    await tapOn(tester, onSlide('Rome'));
    await type(tester, 'x');
    reports.redraw(id, trip(title: 'Paris'));
    await save(tester);
    expect(find.text(english.text('errors.report_changed')), findsOneWidget);
    expect(onSlide('xRome'), findsOneWidget, reason: 'nothing is lost');
    await tester.tap(find.text(said('reload')).last);
    await finishTransition(tester);
    await tester.tap(find.text(said('reload')).last);
    await finishTransition(tester);
    await until(tester, () => onSlide('Paris').evaluate().isNotEmpty);
    expect(canSave(tester), isFalse);
    expect(editor(tester).document.toPlainText(), 'Paris\n');
  });

  testWidgets('leaving with changes asks first', (tester) async {
    reports.addPowerPoint('Trip', trip());
    await open(tester, 'Trip');
    await tapOn(tester, onSlide('Rome'));
    await type(tester, 'x');
    await tester.tap(find.byTooltip(said('slide_close')));
    await finishTransition(tester);
    expect(find.byType(FleatherEditor), findsNothing);
    expect(onSlide('xRome'), findsOneWidget, reason: 'the change stays');
    await tester.tap(find.byType(BackButton));
    await finishTransition(tester);
    expect(shows('leave_question'), isTrue);
    await tester.tap(find.text(said('leave')));
    await finishTransition(tester);
    expect(find.byType(SlideView), findsNothing);
    expect(reports.saves, isEmpty);
  });

  testWidgets('an empty box can be tapped, a fixed text cannot', (
    tester,
  ) async {
    reports.addPowerPoint('Trip', trip().sublist(1));
    await open(tester, 'Trip');
    expect(
      find.text(
        '${said('slide_name', {'number': 1})} (${said('slide_hidden')})',
      ),
      findsOneWidget,
    );
    await tester.tap(onSlide('Fixed'), warnIfMissed: false);
    await finishTransition(tester);
    expect(find.byType(FleatherEditor), findsNothing);
    await tapOn(tester, onSlide(said('slide_empty_text')));
    await type(tester, 'New');
    expect(onSlide('New'), findsOneWidget);
    expect(onSlide(said('slide_empty_text')), findsNothing);
  });

  testWidgets('a protected one is only read, its notes too', (tester) async {
    reports.addPowerPoint('Trip', trip(), readOnly: 'protected');
    await open(tester, 'Trip');
    expect(shows('read_only_protected'), isTrue);
    expect(saveButton(), findsNothing);
    await tester.tap(onSlide('Rome'), warnIfMissed: false);
    await finishTransition(tester);
    expect(find.byType(FleatherEditor), findsNothing);
    await tapOn(tester, find.text(said('slide_notes')).first);
    final notes = tester.widget<FleatherEditor>(find.byType(FleatherEditor));
    expect(notes.readOnly, isTrue);
    expect(find.byTooltip(said('word_bold')), findsNothing);
  });

  testWidgets('the panel is beside the slides on a wide window, else below', (
    tester,
  ) async {
    reports.addPowerPoint('Trip', trip());
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    await open(tester, 'Trip');
    for (final (size, isBeside) in [
      (const Size(1200, 800), true),
      (const Size(390, 700), false),
    ]) {
      tester.view.physicalSize = size;
      await finishTransition(tester);
      await tapOn(tester, onSlide('Rome'));
      final slide = tester.getRect(find.byType(SlideView).first);
      final panel = tester.getRect(find.byType(FleatherEditor));
      expect(panel.left >= slide.right, isBeside);
      expect(panel.top >= slide.bottom, !isBeside);
      expect(slide.top, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip(said('slide_close')));
      await finishTransition(tester);
    }
  });

  testWidgets('New offers no presentation', (tester) async {
    reports.addPowerPoint('Trip', trip());
    await open(tester, 'Trip');
    await tester.tap(find.byType(BackButton));
    await finishTransition(tester);
    expect(find.byIcon(Icons.slideshow), findsOneWidget, reason: 'in the list');
    await tester.tap(find.byTooltip(said('new')));
    await finishTransition(tester);
    expect(find.text(said('kind_excel')), findsOneWidget);
    expect(find.text(said('kind_powerpoint')), findsNothing);
  });
}
