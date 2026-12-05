import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/language_form_screen.dart';
import 'package:bookserver/ui/manage/manage_languages_screen.dart';
import 'package:bookserver/ui/manage/translation_editor_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_server.dart';
import '../../support/languages_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Catalog english;
  setUpAll(() async {
    english = await Catalog.loadBuiltInEnglish();
  });

  Finder row(String name) => languageRow(name);

  Finder rowSays(String name, String text) =>
      find.descendant(of: row(name), matching: find.text(text));

  Finder field(String labelKey) =>
      find.widgetWithText(TextField, english.text(labelKey));

  Finder switchOf(String titleKey) =>
      find.widgetWithText(SwitchListTile, english.text(titleKey));

  Finder saveButton() =>
      find.widgetWithText(TextButton, english.text('manage.save'));

  Future<void> save(WidgetTester tester) async {
    await tester.tap(saveButton());
    await tester.pumpAndSettle();
  }

  testWidgets(
    'lists every language with its code, how many texts it translates and whether it is offered',
    (tester) async {
      final server = LanguagesServer(
        languages: [
          ...defaultLanguages,
          languageJson('pl', 'Polski', icon: '🇵🇱'),
        ],
      );
      await openLanguages(tester, server, english);

      expect(
        rowSays(
          'English',
          english.text('manage.language_source', {'code': 'en'}),
        ),
        findsOneWidget,
      );
      expect(
        rowSays('English', english.text('manage.default_language')),
        findsOneWidget,
      );
      expect(
        rowSays(
          'Deutsch',
          english.text('manage.language_translated', {
            'code': 'de',
            'translated': '4',
            'total': '6',
          }),
        ),
        findsOneWidget,
      );
      expect(
        rowSays('Deutsch', english.text('manage.language_offered')),
        findsOneWidget,
      );
      expect(
        rowSays(
          'Polski',
          english.text('manage.language_translated', {
            'code': 'pl',
            'translated': '0',
            'total': '6',
          }),
        ),
        findsOneWidget,
      );
      expect(
        rowSays('Polski', english.text('manage.language_not_offered')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row('Deutsch'), matching: find.text('🥨')),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(row('English')).dy,
        lessThan(tester.getTopLeft(row('Deutsch')).dy),
      );
      expect(
        tester.getTopLeft(row('Deutsch')).dy,
        lessThan(tester.getTopLeft(row('Polski')).dy),
        reason: "the server's order",
      );
    },
  );

  testWidgets(
    'a new language sends its code trimmed, its name and its icon, and joins the list not offered',
    (tester) async {
      final server = LanguagesServer();
      await openLanguages(tester, server, english);

      await tester.tap(find.byTooltip(english.text('manage.new_language')));
      await tester.pumpAndSettle();
      expect(find.byType(LanguageFormScreen), findsOneWidget);
      expect(
        switchOf('manage.language_offered'),
        findsNothing,
        reason: 'a new language starts not offered',
      );
      expect(
        find.text(english.text('manage.translate_texts')),
        findsNothing,
        reason: 'it has no texts before it exists',
      );
      await tester.enterText(field('manage.language_code'), ' pl ');
      await tester.enterText(field('manage.name'), 'Polski');
      await tester.enterText(field('manage.language_icon'), '🇵🇱');
      await save(tester);

      expect(server.changes, [
        'POST /api/v1/locales {"code":"pl","display_name":"Polski","icon":"🇵🇱"}',
      ]);
      expect(find.byType(LanguageFormScreen), findsNothing);
      expect(
        rowSays('Polski', english.text('manage.language_not_offered')),
        findsOneWidget,
      );
    },
  );

  testWidgets('a new language without an icon sends none', (tester) async {
    final server = LanguagesServer();
    await openLanguages(tester, server, english);

    await tester.tap(find.byTooltip(english.text('manage.new_language')));
    await tester.pumpAndSettle();
    await tester.enterText(field('manage.language_code'), 'pl');
    await tester.enterText(field('manage.name'), 'Polski');
    await tester.enterText(field('manage.language_icon'), '  ');
    await save(tester);

    expect(server.changes, [
      'POST /api/v1/locales {"code":"pl","display_name":"Polski"}',
    ]);
  });

  testWidgets(
    'a refused language says why, and the form keeps what was typed',
    (tester) async {
      final server = LanguagesServer();
      await openLanguages(tester, server, english);

      await tester.tap(find.byTooltip(english.text('manage.new_language')));
      await tester.pumpAndSettle();
      await tester.enterText(field('manage.language_code'), 'de');
      await tester.enterText(field('manage.name'), 'Deutsch');
      await save(tester);

      expect(find.text(english.text('errors.language_taken')), findsOneWidget);
      expect(find.byType(LanguageFormScreen), findsOneWidget);
      expect(find.widgetWithText(TextField, 'de'), findsOneWidget);
    },
  );

  testWidgets(
    "a language's form sends only what changed, null for an emptied icon",
    (tester) async {
      final server = LanguagesServer();
      await openLanguages(tester, server, english);

      await tester.tap(row('Deutsch'));
      await tester.pumpAndSettle();
      expect(find.text(english.text('manage.edit_language')), findsOneWidget);
      expect(
        field('manage.language_code'),
        findsNothing,
        reason: 'a code stays as it is',
      );
      await save(tester);
      expect(server.changes, isEmpty, reason: 'nothing changed');
      expect(find.byType(LanguageFormScreen), findsNothing);

      await tester.tap(row('Deutsch'));
      await tester.pumpAndSettle();
      await tester.enterText(field('manage.name'), 'Deutsch (DE)');
      await tester.enterText(field('manage.language_icon'), '');
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/locales/de {"display_name":"Deutsch (DE)","icon":null}',
      ]);
      expect(row('Deutsch (DE)'), findsOneWidget);

      await tester.tap(row('Deutsch (DE)'));
      await tester.pumpAndSettle();
      await tester.tap(switchOf('manage.language_offered'));
      await tester.pump();
      await tester.enterText(field('manage.language_order'), '0');
      await save(tester);

      expect(
        server.changes.last,
        'PATCH /api/v1/locales/de {"enabled":false,"sort_order":0}',
      );
      expect(
        tester.getTopLeft(row('Deutsch (DE)')).dy,
        lessThan(tester.getTopLeft(row('English')).dy),
        reason: 'listed by its new order',
      );
      expect(
        rowSays('Deutsch (DE)', english.text('manage.language_not_offered')),
        findsOneWidget,
      );
    },
  );

  testWidgets('Save waits for an order, which takes digits only', (
    tester,
  ) async {
    final server = LanguagesServer();
    await openLanguages(tester, server, english);
    await tester.tap(row('Deutsch'));
    await tester.pumpAndSettle();

    await tester.enterText(field('manage.language_order'), '');
    await tester.pump();
    expect(tester.widget<TextButton>(saveButton()).onPressed, isNull);

    await tester.enterText(field('manage.language_order'), '-4x');
    await tester.pump();
    expect(find.widgetWithText(TextField, '4'), findsOneWidget);
    await save(tester);

    expect(server.changes, ['PATCH /api/v1/locales/de {"sort_order":4}']);
  });

  testWidgets(
    'making a language the default offers it too; the default keeps both switches on',
    (tester) async {
      final server = LanguagesServer(
        languages: [...defaultLanguages, languageJson('pl', 'Polski')],
      );
      await openLanguages(tester, server, english);

      await tester.tap(row('English'));
      await tester.pumpAndSettle();
      for (final title in [
        'manage.default_language',
        'manage.language_offered',
      ]) {
        final shown = tester.widget<SwitchListTile>(switchOf(title));
        expect(shown.value, isTrue, reason: title);
        expect(shown.onChanged, isNull, reason: title);
      }
      expect(
        find.text(english.text('manage.default_language_current')),
        findsOneWidget,
      );
      expect(
        find.text(english.text('manage.language_offered_default')),
        findsOneWidget,
      );
      await tapBack(tester);

      await tester.tap(row('Polski'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SwitchListTile>(switchOf('manage.language_offered'))
            .value,
        isFalse,
      );
      await tester.tap(switchOf('manage.default_language'));
      await tester.pump();
      final offered = tester.widget<SwitchListTile>(
        switchOf('manage.language_offered'),
      );
      expect(offered.value, isTrue);
      expect(offered.onChanged, isNull);
      await save(tester);

      expect(server.changes, [
        'PATCH /api/v1/locales/pl {"enabled":true,"is_default":true}',
      ]);
      expect(
        rowSays('Polski', english.text('manage.default_language')),
        findsOneWidget,
      );
      expect(
        rowSays('English', english.text('manage.language_offered')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'turning the default on and off again leaves the language as it was',
    (tester) async {
      final server = LanguagesServer(
        languages: [...defaultLanguages, languageJson('pl', 'Polski')],
      );
      await openLanguages(tester, server, english);
      await tester.tap(row('Polski'));
      await tester.pumpAndSettle();

      await tester.tap(switchOf('manage.default_language'));
      await tester.pump();
      await tester.tap(switchOf('manage.default_language'));
      await tester.pump();
      expect(
        tester
            .widget<SwitchListTile>(switchOf('manage.language_offered'))
            .value,
        isFalse,
      );
      await save(tester);

      expect(server.changes, isEmpty);
    },
  );

  testWidgets("a refused change says why, and the form stays", (tester) async {
    final server = LanguagesServer();
    server.refuse = (request) => request.method == 'PATCH'
        ? jsonAnswer({'error': 'invalid_name'}, 400)
        : null;
    await openLanguages(tester, server, english);
    await tester.tap(row('Deutsch'));
    await tester.pumpAndSettle();

    await tester.enterText(field('manage.name'), ' ');
    await save(tester);

    expect(find.text(english.text('errors.invalid_name')), findsOneWidget);
    expect(find.byType(LanguageFormScreen), findsOneWidget);
  });

  testWidgets(
    "Translate texts opens a language's editor, but English's texts come with the server",
    (tester) async {
      final server = LanguagesServer();
      await openLanguages(tester, server, english);

      await tester.tap(row('Deutsch'));
      await tester.pumpAndSettle();
      await toFormEnd(tester, english);
      await tester.pump();
      expect(
        translateButton(english),
        findsOneWidget,
        reason:
            "the form's end shows it, the proof the check below can find it",
      );
      await tapBack(tester);

      await tester.tap(row('English'));
      await tester.pumpAndSettle();
      await toFormEnd(tester, english);
      await tester.pump();
      expect(translateButton(english), findsNothing);
      await tapBack(tester);

      await openTranslationEditor(tester, english, 'Deutsch');
      expect(find.byType(TranslationEditorScreen), findsOneWidget);
      expect(
        find.text(english.text('manage.texts_title', {'language': 'Deutsch'})),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a text saved in the editor shows at once once Languages is left, and the list counts it',
    (tester) async {
      final server = LanguagesServer(setting: 'de');
      await openLanguages(tester, server, english, followCatalog: true);
      final shownBefore = server.catalogsAsked('de');

      await openTranslationEditor(tester, english, 'Deutsch');
      await tester.enterText(
        await editorField(tester, 'browse.title'),
        'Bücher',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.tap(find.text('manage'));
      await tester.pumpAndSettle();
      await tester.enterText(
        await editorField(tester, 'manage.title'),
        'Verwaltung',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tapBack(tester);
      await tapBack(tester);

      expect(
        rowSays(
          'Deutsch',
          english.text('manage.language_translated', {
            'code': 'de',
            'translated': '5',
            'total': '6',
          }),
        ),
        findsOneWidget,
        reason: 'the list loads again after the form, whose editor saved a new text',
      );
      expect(server.catalogsAsked('de'), shownBefore);

      await tapBack(tester);

      expect(find.byType(ManageLanguagesScreen), findsNothing);
      expect(server.catalogsAsked('de'), shownBefore + 1);
      expect(find.text('Verwaltung'), findsOneWidget);
    },
  );

  testWidgets('leaving Languages without a change asks for no catalog', (
    tester,
  ) async {
    final server = LanguagesServer(setting: 'de');
    await openLanguages(tester, server, english, followCatalog: true);
    final shownBefore = server.catalogsAsked('de');

    await tester.tap(row('Deutsch'));
    await tester.pumpAndSettle();
    await save(tester);
    await tapBack(tester);

    expect(find.byType(ManageLanguagesScreen), findsNothing);
    expect(server.catalogsAsked('de'), shownBefore);
    expect(find.text('Verwalten'), findsOneWidget);
  });

  testWidgets('a change of a language shows at once too', (tester) async {
    final server = LanguagesServer(setting: 'de');
    await openLanguages(tester, server, english, followCatalog: true);

    await tester.tap(row('Deutsch'));
    await tester.pumpAndSettle();
    await tester.tap(switchOf('manage.language_offered'));
    await tester.pump();
    await save(tester);
    await tapBack(tester);

    expect(
      find.text(english.text('manage.title')),
      findsOneWidget,
      reason: 'German is offered no more, so the default shows',
    );
  });
}
