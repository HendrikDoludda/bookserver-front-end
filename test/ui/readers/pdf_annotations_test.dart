import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/home_screen.dart';
import 'package:bookserver/ui/readers/area_picker.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../support/fake_pdf_document.dart';
import '../../support/fake_pdf_engine.dart';
import '../../support/fake_server.dart';
import '../../support/screens.dart';

/// The user's annotations of the book 7 in the reader, against a server that keeps them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  late FakePdfEngine engine;
  late Directory temp;
  late List<Map<String, Object?>> stored;

  /// The status the server refuses every change with; null while it takes them.
  int? refusing;

  setUp(() {
    engine = FakePdfEngine();
    PdfrxEntryFunctions.instance = engine;
    temp = Directory.systemTemp.createTempSync('bookserver-pdf-');
    Pdfrx.cacheDirectoryPath = temp.path;
    Pdfrx.createHttpClient = null;
    stored = [];
    refusing = null;
  });
  tearDown(() => temp.deleteSync(recursive: true));

  Map<String, Object?> annotation(
    int id,
    List<double> rect, {
    String? comment,
  }) => {
    'id': id,
    'book_id': 7,
    'page': 0,
    'rects': [rect],
    'comment': comment,
    'created_at': 0,
    'updated_at': 0,
  };

  http.Response annotationsAnswer(http.Request request) {
    if (request.method != 'GET' && refusing != null) {
      return jsonAnswer({'error': 'invalid_annotation'}, refusing!);
    }
    final id = int.tryParse(request.url.pathSegments.last);
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as Map<String, Object?>;
    switch (request.method) {
      case 'GET':
        return jsonAnswer(stored);
      case 'POST':
        final added = {
          ...annotation(stored.length + 100, [0, 0, 1, 1]),
          ...body,
        };
        stored.add(added);
        return jsonAnswer(added, 201);
      case 'PATCH':
        final changed = stored.singleWhere((one) => one['id'] == id);
        changed['comment'] = body['comment'];
        return jsonAnswer(changed);
      default:
        stored.removeWhere((one) => one['id'] == id);
        return http.Response('', 204);
    }
  }

  /// Opens a PDF of two pages with text, read one page at a time in [mode].
  Future<FakeServer> openReader(
    WidgetTester tester, {
    String mode = 'ltr',
    bool annotationsFail = false,
  }) async {
    final server = bookServer((request) async {
      final path = request.url.path;
      if (path.contains('annotations')) {
        return annotationsFail
            ? jsonAnswer({'error': 'internal_error'}, 500)
            : annotationsAnswer(request);
      }
      return switch (path) {
        '/api/v1/libraries' => jsonAnswer([]),
        '/api/v1/books/7' => jsonAnswer({'series': 3, 'reading_mode': mode}),
        _ => notFound(),
      };
    });
    final session = await pumpApp(
      tester,
      catalog: english,
      store: signedInStore(),
      server: server,
    );
    await tester.pumpAndSettle();
    openBook(
      tester.element(find.byType(HomeScreen)),
      session,
      const Book(id: 7, title: 'Paper', format: BookFormat.pdf, volume: 1),
    );
    await finishTransition(tester);
    engine.opens.single.answer.complete(
      FakePdfDocument([
        FakePdfPage(lines: ['first line', 'second line']),
        FakePdfPage(lines: ['other page']),
      ]),
    );
    await settle(tester);
    return server;
  }

  PdfViewerController viewer(WidgetTester tester) =>
      tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;

  /// Where the point at [x] and [y], from 0 to 1 of page 1, is on screen.
  Offset onPage(WidgetTester tester, double x, double y) {
    final page = viewer(tester).layout.pageLayouts.first;
    return tester.getTopLeft(find.byType(PdfViewer)) +
        viewer(tester).documentToLocal(
          Offset(page.left + x * page.width, page.top + y * page.height),
        );
  }

  Future<void> tapOnPage(WidgetTester tester, double x, double y) async {
    await tester.tapAt(onPage(tester, x, y));
    // The viewer waits for a second tap first.
    await settle(tester);
  }

  Finder button(String key) =>
      find.widgetWithText(FilledButton, english.text(key));

  /// Selects from the middle of the first line into the second with the mouse and opens the menu.
  Future<void> selectText(WidgetTester tester) async {
    final drag = await tester.startGesture(
      onPage(tester, 151 / 600, 110 / 800),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 20));
    await drag.moveTo(onPage(tester, 140 / 600, 130 / 800));
    await tester.pump(const Duration(milliseconds: 20));
    await drag.moveTo(onPage(tester, 149 / 600, 150 / 800));
    await tester.pump(const Duration(milliseconds: 20));
    await drag.up();
    await settle(tester);
    expect(viewer(tester).textSelectionDelegate.hasSelectedText, isTrue);
    await tester.tapAt(
      onPage(tester, 170 / 600, 110 / 800),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await settle(tester);
  }

  testWidgets('selected text is highlighted from its menu, line by line', (
    tester,
  ) async {
    await openReader(tester);
    await selectText(tester);

    await tester.tap(find.text(english.text('reader.annotation_highlight')));
    await settle(tester);

    expect(stored.single['page'], 0);
    expect(stored.single['comment'], isNull);
    expect(stored.single['rects'], hasLength(2));
    expect(viewer(tester).textSelectionDelegate.hasSelectedText, isFalse);
    await close(tester);
  });

  testWidgets(
    'a comment is typed before the text is highlighted; cancelled, nothing is',
    (tester) async {
      await openReader(tester);
      for (final cancelled in [true, false]) {
        await selectText(tester);
        await tester.tap(find.text(english.text('reader.annotation_comment')));
        await settle(tester);
        expect(stored, isEmpty);
        await tester.enterText(find.byType(TextField), '  Why? ');
        await tester.tap(
          cancelled
              ? find.widgetWithText(TextButton, english.text('manage.cancel'))
              : button('manage.save'),
        );
        await settle(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(stored, hasLength(cancelled ? 0 : 1));
      }
      expect(stored.single['comment'], 'Why?');
      await close(tester);
    },
  );

  testWidgets(
    'a refused highlight says why, and a refused comment keeps what was typed',
    (tester) async {
      await openReader(tester);
      refusing = 400;
      await selectText(tester);
      await tester.tap(find.text(english.text('reader.annotation_highlight')));
      await settle(tester);
      expect(
        find.text(english.text('errors.invalid_annotation')),
        findsOneWidget,
      );

      await selectText(tester);
      await tester.tap(find.text(english.text('reader.annotation_comment')));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'Why?');
      await tester.tap(button('manage.save'));
      await settle(tester);
      expect(find.widgetWithText(TextField, 'Why?'), findsOneWidget);
      refusing = null;
      await tester.tap(button('manage.save'));
      await settle(tester);
      expect(stored.single['comment'], 'Why?');
      await close(tester);
    },
  );

  testWidgets(
    'a tap on a highlight opens it instead of turning the page; elsewhere it turns',
    (tester) async {
      stored = [
        annotation(1, [0.8, 0.4, 1, 0.6], comment: 'Look here'),
      ];
      await openReader(tester);

      await tapOnPage(tester, 0.95, 0.5);
      expect(find.widgetWithText(TextField, 'Look here'), findsOneWidget);
      expect(viewer(tester).pageNumber, 1);

      await tester.enterText(find.byType(TextField), '');
      await tester.tap(button('manage.save'));
      await settle(tester);
      expect(stored.single['comment'], isNull, reason: 'a plain highlight now');
      expect(viewer(tester).pageNumber, 1);

      await tapOnPage(tester, 0.95, 0.8);
      expect(find.byType(AlertDialog), findsNothing);
      expect(viewer(tester).pageNumber, 2);
      await close(tester);
    },
  );

  testWidgets(
    'a highlight is removed at once, one with a comment after a question',
    (tester) async {
      stored = [
        annotation(1, [0.4, 0.4, 0.6, 0.5]),
        annotation(2, [0.4, 0.6, 0.6, 0.7], comment: 'Long thought'),
      ];
      await openReader(tester);
      final remove = find.widgetWithText(
        TextButton,
        english.text('manage.remove'),
      );

      await tapOnPage(tester, 0.5, 0.45);
      await tester.tap(remove);
      await settle(tester);
      expect(stored.map((one) => one['id']), [2]);
      expect(find.byType(AlertDialog), findsNothing);

      await tapOnPage(tester, 0.5, 0.65);
      await tester.tap(remove);
      await settle(tester);
      expect(
        find.text(english.text('reader.annotation_remove_question')),
        findsOneWidget,
      );
      expect(stored, hasLength(1));
      await tester.tap(button('manage.remove'));
      await settle(tester);
      expect(stored, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      await close(tester);
    },
  );

  testWidgets(
    'a dragged area is highlighted, and the next drag moves the pages again',
    (tester) async {
      await openReader(tester, mode: 'continuous');
      final area = find.byTooltip(english.text('reader.annotation_area'));

      await tester.tap(area);
      await settle(tester);
      expect(
        find.text(english.text('reader.annotation_area_hint')),
        findsOneWidget,
      );
      await tester.tapAt(onPage(tester, 0.5, 0.3));
      await settle(tester);
      expect(
        find.byType(AreaPicker),
        findsOneWidget,
        reason: 'a tap is no area',
      );

      final from = onPage(tester, 0.25, 0.2);
      final drag = await tester.startGesture(from);
      await drag.moveTo(onPage(tester, 0.4, 0.25));
      await drag.moveTo(onPage(tester, 0.5, 0.3));
      await drag.up();
      await settle(tester);

      expect(find.byType(AreaPicker), findsNothing);
      final rect = ((stored.single['rects']! as List).single as List)
          .cast<double>();
      for (final (index, expected) in [0.25, 0.2, 0.5, 0.3].indexed) {
        expect(rect[index], moreOrLessEquals(expected, epsilon: 0.001));
      }
      expect(stored.single['page'], 0);
      await close(tester);
    },
  );

  testWidgets('without its annotations a PDF opens all the same, and says so', (
    tester,
  ) async {
    await openReader(tester, annotationsFail: true);

    expect(find.byType(PdfViewer), findsOneWidget);
    expect(
      find.text(english.text('reader.annotations_failed')),
      findsOneWidget,
    );
    await close(tester);
  });
}

/// Lets the viewer, its timers and any dialog come to rest; it never settles by itself.
Future<void> settle(WidgetTester tester) async {
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}
