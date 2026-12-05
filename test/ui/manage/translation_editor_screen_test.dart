import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/language_form_screen.dart';
import 'package:bookserver/ui/manage/translation_editor_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/screens.dart';
import '../../support/languages_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  /// English and German as a fresh server has them, and four languages with no texts of their own.
  final languages = [
    ...defaultLanguages,
    languageJson('pl', 'Polski'),
    languageJson('ar', 'العربية'),
    languageJson('ja', '日本語'),
    languageJson('cs', 'Čeština'),
  ];

  const countHint = 'Under a series; {count} is its number of books.';

  /// Opens the editor of the language [name] from Manage → Languages, on a screen tall enough that
  /// every field of a tab is built.
  Future<void> openEditor(
    WidgetTester tester,
    LanguagesServer server,
    String name,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openLanguages(tester, server, english);
    await openTranslationEditor(tester, english, name);
  }

  /// Back to Languages from an editor, and on to the editor of the language [name].
  Future<void> switchEditor(WidgetTester tester, String name) async {
    await tapBack(tester);
    await tapBack(tester);
    await openTranslationEditor(tester, english, name);
  }

  Finder tile(String key) => find.byKey(ValueKey(key));

  Finder inTile(String key, Finder matching) =>
      find.descendant(of: tile(key), matching: matching);

  /// The keys of the fields the open tab shows for [namespace], in their order.
  List<String> keysShown(WidgetTester tester, String namespace) => [
    for (final widget in tester.widgetList(
      find.byWidgetPredicate(
        (widget) => switch (widget.key) {
          ValueKey<String>(:final value) => value.startsWith('$namespace.'),
          _ => false,
        },
      ),
    ))
      (widget.key! as ValueKey<String>).value,
  ];

  /// Every text [finder] shows outside text fields, in their order.
  List<String> textsIn(WidgetTester tester, Finder finder) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(of: finder, matching: find.byType(Text)),
    ))
      text.data!,
  ];

  /// What the field of the key [key] holds.
  String typedIn(WidgetTester tester, String key) => tester
      .widget<TextField>(inTile(key, find.byType(TextField)))
      .controller!
      .text;

  String forCounts(String numbers) =>
      english.text('manage.count_form_for', {'numbers': numbers});

  Finder savedMark(String key) =>
      inTile(key, find.byTooltip(english.text('manage.text_saved')));

  Finder refusedMark(String namespace) => find.descendant(
    of: find.widgetWithText(Tab, namespace),
    matching: find.byIcon(Icons.error_outline),
  );

  Future<void> openTab(WidgetTester tester, String namespace) async {
    await tester.tap(find.widgetWithText(Tab, namespace));
    await tester.pumpAndSettle();
  }

  /// Leaves the field being typed in, as tapping elsewhere does.
  Future<void> leaveField(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
  }

  String put(String code, String key, String text) {
    final dot = key.indexOf('.');
    return 'PUT /api/v1/locales/$code/texts/${key.substring(0, dot)}/'
        '${key.substring(dot + 1)} {"text":"$text"}';
  }

  String delete(String code, String key) {
    final dot = key.indexOf('.');
    return 'DELETE /api/v1/locales/$code/texts/${key.substring(0, dot)}/'
        '${key.substring(dot + 1)}';
  }

  testWidgets(
    "shows a tab per namespace, and in it each key's name, its English text above its field and its hint under it",
    (tester) async {
      final server = LanguagesServer(languages: languages);
      await openEditor(tester, server, 'Deutsch');

      expect(textsIn(tester, find.byType(TabBar)), [
        'browse',
        'email',
        'manage',
      ], reason: "in the server's order");
      expect(keysShown(tester, 'browse'), [
        'browse.author',
        'browse.book_count.one',
        'browse.book_count.other',
        'browse.title',
      ]);
      expect(textsIn(tester, tile('browse.author')), [
        'author',
        'Author',
        'The author of a book.',
      ]);
      expect(typedIn(tester, 'browse.author'), 'Autor');
      expect(
        tester.getBottomLeft(inTile('browse.author', find.text('Author'))).dy,
        lessThanOrEqualTo(
          tester.getTopLeft(inTile('browse.author', find.byType(TextField))).dy,
        ),
        reason: 'the English text stands above the field',
      );
      expect(
        tester
            .getTopLeft(
              inTile('browse.author', find.text('The author of a book.')),
            )
            .dy,
        greaterThanOrEqualTo(
          tester
              .getBottomLeft(inTile('browse.author', find.byType(EditableText)))
              .dy,
        ),
        reason: 'the hint stands under what is typed',
      );
      expect(
        textsIn(tester, tile('browse.book_count.one')),
        ['book_count.one', '{count} book', forCounts('1'), countHint],
        reason:
            "a count form's field names its counts, and has its text's hint",
      );
      expect(typedIn(tester, 'browse.book_count.one'), '{count} Buch');
      expect(textsIn(tester, tile('browse.book_count.other')), [
        'book_count.other',
        '{count} books',
        forCounts('0, 2, 3, 4, 5, 6 …'),
        countHint,
      ]);
      expect(typedIn(tester, 'browse.book_count.other'), '{count} Bücher');
      expect(textsIn(tester, tile('browse.title')), [
        'title',
        'Books',
      ], reason: 'no placeholder: the English text is above the field');
      expect(typedIn(tester, 'browse.title'), '');

      await openTab(tester, 'email');
      expect(keysShown(tester, 'email'), ['email.subject']);
      expect(textsIn(tester, tile('email.subject')), ['subject', 'Your code']);

      await openTab(tester, 'manage');
      expect(keysShown(tester, 'manage'), ['manage.title']);
      expect(typedIn(tester, 'manage.title'), 'Verwalten');

      expect(server.changes, isEmpty);
    },
  );

  testWidgets(
    'a field is saved once it is left and says so until it changes; an unchanged one sends nothing',
    (tester) async {
      final server = LanguagesServer();
      await openEditor(tester, server, 'Deutsch');

      final title = await editorField(tester, 'browse.title');
      await tester.enterText(title, 'Bücher');
      await tester.pump();
      expect(server.changes, isEmpty, reason: 'nothing is sent while typing');

      await leaveField(tester);
      expect(server.changes, [put('de', 'browse.title', 'Bücher')]);
      expect(server.texts['de']!['browse.title'], 'Bücher');
      expect(savedMark('browse.title'), findsOneWidget);

      await tester.enterText(title, 'Bücher!');
      await tester.pump();
      expect(
        savedMark('browse.title'),
        findsNothing,
        reason: 'the field holds a text the server does not have',
      );

      await tester.enterText(title, 'Bücher');
      await leaveField(tester);
      await tester.enterText(
        await editorField(tester, 'browse.author'),
        'Autor',
      );
      await leaveField(tester);

      expect(
        server.changes,
        hasLength(1),
        reason: "typed back to the server's text, and typed what it holds",
      );
    },
  );

  testWidgets(
    "an emptied field removes the language's text: one that comes with the server has its own back",
    (tester) async {
      final server = LanguagesServer(
        languages: languages,
        texts: {
          ...defaultTexts,
          'pl': {'browse.title': 'Książki'},
        },
      );
      await openEditor(tester, server, 'Deutsch');

      final author = await editorField(tester, 'browse.author');
      await tester.enterText(author, 'Verfasser');
      await leaveField(tester);
      await tester.enterText(author, '');
      await leaveField(tester);

      expect(server.changes, [
        put('de', 'browse.author', 'Verfasser'),
        delete('de', 'browse.author'),
      ]);
      expect(typedIn(tester, 'browse.author'), 'Autor');
      expect(savedMark('browse.author'), findsOneWidget);

      await switchEditor(tester, 'Polski');
      expect(typedIn(tester, 'browse.title'), 'Książki');
      await tester.enterText(await editorField(tester, 'browse.title'), '   ');
      await leaveField(tester);

      expect(
        server.changes.last,
        delete('pl', 'browse.title'),
        reason: 'a field of blanks holds no text',
      );
      expect(typedIn(tester, 'browse.title'), '');
      expect(server.texts['pl'], isEmpty);

      await tester.enterText(await editorField(tester, 'browse.author'), '  ');
      await leaveField(tester);
      expect(
        server.changes,
        hasLength(3),
        reason: 'blanks where there was no text change nothing',
      );
    },
  );

  testWidgets(
    'a refused text says why under its field and on its tab, and stays to be fixed',
    (tester) async {
      final server = LanguagesServer();
      await openEditor(tester, server, 'Deutsch');
      final refusal = english.text('errors.placeholder_mismatch');

      final other = await editorField(tester, 'browse.book_count.other');
      await tester.enterText(other, 'Bücher');
      await leaveField(tester);

      expect(
        inTile('browse.book_count.other', find.text(refusal)),
        findsOneWidget,
      );
      expect(refusedMark('browse'), findsOneWidget);
      expect(refusedMark('manage'), findsNothing);
      expect(typedIn(tester, 'browse.book_count.other'), 'Bücher');
      expect(server.texts['de']!['browse.book_count.other'], '{count} Bücher');

      await tester.enterText(other, '{count} Bücher');
      await leaveField(tester);
      expect(
        find.text(refusal),
        findsNothing,
        reason: "typed back to the server's text, which needs no saving",
      );
      expect(refusedMark('browse'), findsNothing);
      expect(server.changes, hasLength(1));

      await tester.enterText(other, 'Bücher');
      await leaveField(tester);
      await tester.enterText(other, '{count} Bände');
      await leaveField(tester);

      expect(find.text(refusal), findsNothing);
      expect(refusedMark('browse'), findsNothing);
      expect(
        server.changes.last,
        put('de', 'browse.book_count.other', '{count} Bände'),
      );
      expect(savedMark('browse.book_count.other'), findsOneWidget);
    },
  );

  testWidgets('Back saves the field being typed in, then leaves', (
    tester,
  ) async {
    final server = LanguagesServer();
    await openEditor(tester, server, 'Deutsch');

    await tester.enterText(await editorField(tester, 'browse.title'), 'Bücher');
    await tester.pump();
    await tapBack(tester);

    expect(server.changes, [put('de', 'browse.title', 'Bücher')]);
    expect(find.byType(TranslationEditorScreen), findsNothing);
    expect(find.byType(LanguageFormScreen), findsOneWidget);
  });

  testWidgets('Back with nothing to save leaves at once', (tester) async {
    final server = LanguagesServer();
    await openEditor(tester, server, 'Deutsch');
    server.hold = Completer<void>();

    await tester.enterText(await editorField(tester, 'browse.author'), 'Autor');
    await tester.pump();
    await tapBack(tester);

    expect(find.byType(TranslationEditorScreen), findsNothing);
    expect(server.changes, isEmpty);
  });

  testWidgets('Back waits for a text on its way, then leaves', (tester) async {
    final server = LanguagesServer();
    await openEditor(tester, server, 'Deutsch');
    final held = Completer<void>();
    server.hold = held;

    await tester.enterText(await editorField(tester, 'browse.title'), 'Bücher');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(
      inTile('browse.title', find.byType(CircularProgressIndicator)),
      findsOneWidget,
    );

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TranslationEditorScreen), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    held.complete();
    await tester.pumpAndSettle();

    expect(find.byType(TranslationEditorScreen), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(server.changes, [put('de', 'browse.title', 'Bücher')]);
  });

  testWidgets(
    'Back tries a refused text once more, then asks: Stay keeps it, Leave drops it',
    (tester) async {
      final server = LanguagesServer();
      await openEditor(tester, server, 'Deutsch');
      final refused = put('de', 'browse.book_count.other', 'Bücher');

      await tester.enterText(
        await editorField(tester, 'browse.book_count.other'),
        'Bücher',
      );
      await leaveField(tester);
      await tapBack(tester);

      expect(server.changes, [refused, refused]);
      expect(
        find.text(english.text('manage.texts_leave_question')),
        findsOneWidget,
      );
      expect(
        find.text(english.text('manage.texts_leave_explanation')),
        findsOneWidget,
      );

      await tester.tap(find.text(english.text('manage.texts_stay')));
      await tester.pumpAndSettle();
      expect(find.byType(TranslationEditorScreen), findsOneWidget);
      expect(typedIn(tester, 'browse.book_count.other'), 'Bücher');

      await tapBack(tester);
      await tester.tap(find.text(english.text('manage.texts_leave')));
      await tester.pumpAndSettle();

      expect(find.byType(TranslationEditorScreen), findsNothing);
      expect(server.texts['de']!['browse.book_count.other'], '{count} Bücher');
    },
  );

  testWidgets(
    'Back saves a refused text fixed while its field is still typed in, and asks nothing',
    (tester) async {
      final server = LanguagesServer();
      await openEditor(tester, server, 'Deutsch');
      final other = await editorField(tester, 'browse.book_count.other');

      await tester.enterText(other, 'Bücher');
      await leaveField(tester);
      await tester.enterText(other, '{count} Bände');
      await tester.pump();
      await tapBack(tester);

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(TranslationEditorScreen), findsNothing);
      expect(server.texts['de']!['browse.book_count.other'], '{count} Bände');
    },
  );

  testWidgets(
    "Polish has a field for few and many under English's other, each naming the counts that take it",
    (tester) async {
      final server = LanguagesServer(languages: languages);
      await openEditor(tester, server, 'Polski');

      expect(keysShown(tester, 'browse'), [
        'browse.author',
        'browse.book_count.one',
        'browse.book_count.few',
        'browse.book_count.many',
        'browse.book_count.other',
        'browse.title',
      ]);
      expect(textsIn(tester, tile('browse.book_count.one')), [
        'book_count.one',
        '{count} book',
        forCounts('1'),
        countHint,
      ]);
      expect(textsIn(tester, tile('browse.book_count.few')), [
        'book_count.few',
        '{count} books',
        forCounts('2, 3, 4, 22, 23, 24 …'),
        countHint,
      ]);
      expect(textsIn(tester, tile('browse.book_count.many')), [
        'book_count.many',
        '{count} books',
        forCounts('0, 5, 6, 7, 8, 9 …'),
        countHint,
      ]);
      expect(textsIn(tester, tile('browse.book_count.other')), [
        'book_count.other',
        '{count} books',
        countHint,
      ], reason: 'no whole count takes Polish other');

      await tester.enterText(
        await editorField(tester, 'browse.book_count.few'),
        '{count} książki',
      );
      await leaveField(tester);

      expect(server.changes, [
        put('pl', 'browse.book_count.few', '{count} książki'),
      ]);
      expect(server.texts['pl'], {'browse.book_count.few': '{count} książki'});
      expect(savedMark('browse.book_count.few'), findsOneWidget);
    },
  );

  testWidgets(
    'Arabic has a field for zero, two, few and many; Japanese for none, though it keeps one',
    (tester) async {
      final server = LanguagesServer(languages: languages);
      await openEditor(tester, server, 'العربية');

      expect(keysShown(tester, 'browse'), [
        'browse.author',
        'browse.book_count.zero',
        'browse.book_count.one',
        'browse.book_count.two',
        'browse.book_count.few',
        'browse.book_count.many',
        'browse.book_count.other',
        'browse.title',
      ]);
      for (final (form, numbers) in [
        ('zero', '0'),
        ('one', '1'),
        ('two', '2'),
        ('few', '3, 4, 5, 6, 7, 8 …'),
        ('many', '11, 12, 13, 14, 15, 16 …'),
        ('other', '100, 101, 102, 200'),
      ]) {
        expect(
          inTile('browse.book_count.$form', find.text(forCounts(numbers))),
          findsOneWidget,
          reason: form,
        );
      }

      await switchEditor(tester, '日本語');

      expect(keysShown(tester, 'browse'), [
        'browse.author',
        'browse.book_count.one',
        'browse.book_count.other',
        'browse.title',
      ]);
      expect(textsIn(tester, tile('browse.book_count.one')), [
        'book_count.one',
        '{count} book',
        countHint,
      ], reason: "no count takes Japanese one, but the server counts the key");
      expect(
        inTile(
          'browse.book_count.other',
          find.text(forCounts('0, 1, 2, 3, 4, 5 …')),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    "a form the language doesn't use shows only while it holds a text: another language's forms stay hidden",
    (tester) async {
      final server = LanguagesServer(
        languages: languages,
        english: {
          ...defaultEnglish,
          // Saving a Polish text for them gave the server these keys.
          'browse.book_count.few': null,
          'browse.book_count.many': null,
        },
        texts: {
          ...defaultTexts,
          'pl': {
            'browse.book_count.few': '{count} książki',
            'browse.book_count.many': '{count} książek',
          },
          'cs': {'browse.book_count.many': '{count} knihy'},
        },
      );
      await openEditor(tester, server, 'Deutsch');

      expect(keysShown(tester, 'browse'), [
        'browse.author',
        'browse.book_count.one',
        'browse.book_count.other',
        'browse.title',
      ]);

      await switchEditor(tester, 'Čeština');

      expect(
        keysShown(tester, 'browse'),
        [
          'browse.author',
          'browse.book_count.one',
          'browse.book_count.few',
          'browse.book_count.many',
          'browse.book_count.other',
          'browse.title',
        ],
        reason:
            'Czech uses few; it uses many for no whole count, but holds a text',
      );
      expect(
        typedIn(tester, 'browse.book_count.few'),
        '',
        reason: "Polish's text is Polish's",
      );
      expect(textsIn(tester, tile('browse.book_count.few')), [
        'book_count.few',
        '{count} books',
        forCounts('2, 3, 4'),
        countHint,
      ]);
      expect(typedIn(tester, 'browse.book_count.many'), '{count} knihy');
      expect(textsIn(tester, tile('browse.book_count.many')), [
        'book_count.many',
        '{count} books',
        countHint,
      ]);
    },
  );

  testWidgets(
    'a field typed in again while its text is on its way sends the newer text once the first is answered',
    (tester) async {
      final server = LanguagesServer();
      await openEditor(tester, server, 'Deutsch');
      final held = Completer<void>();
      server.hold = held;

      final title = await editorField(tester, 'browse.title');
      await tester.enterText(title, 'Bücher');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.enterText(title, 'Bücherei');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(
        server.changes,
        hasLength(1),
        reason: 'one text of a field at a time',
      );

      held.complete();
      await tester.pumpAndSettle();

      expect(server.changes, [
        put('de', 'browse.title', 'Bücher'),
        put('de', 'browse.title', 'Bücherei'),
      ]);
      expect(typedIn(tester, 'browse.title'), 'Bücherei');
      expect(server.texts['de']!['browse.title'], 'Bücherei');
      expect(savedMark('browse.title'), findsOneWidget);
    },
  );

  testWidgets("texts that couldn't be loaded say why, and Reload asks again", (
    tester,
  ) async {
    final server = LanguagesServer();
    server.refuse = (request) =>
        request.url.path.endsWith('/texts') ? notFound() : null;
    await openEditor(tester, server, 'Deutsch');

    expect(find.text(english.text('errors.not_found')), findsOneWidget);
    expect(tile('browse.author'), findsNothing);

    server.refuse = null;
    await tester.tap(find.text(english.text('manage.reload')));
    await tester.pumpAndSettle();

    expect(find.text(english.text('errors.not_found')), findsNothing);
    expect(tile('browse.author'), findsOneWidget);
  });
}
