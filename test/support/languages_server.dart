import 'dart:async';
import 'dart:convert';

import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';
import 'screens.dart';

/// Stands in for a server whose languages an admin manages. It answers the account as an admin's,
/// no libraries, and the user's language [setting]; the languages from [languages], each counted
/// as the server counts them; the keys from [english], each with its English text — null for a
/// count form English doesn't use — and its hint from [hints]; and each language's texts from
/// [texts], English's being [english]. The catalog the app shows comes from the same.
///
/// A language added starts not offered and last; a change moves the default as the server does,
/// and turning the default off is refused. A text for English is refused, and so is one whose
/// placeholders differ from its English text's — a count form's from English `other`'s; a count
/// form English doesn't use, beside an English `one` and `other`, gets its key with its first
/// text. A removed text comes back as [shipped] has it, if it does. While [hold] is set, a saved
/// or removed text waits for it; [refuse] answers any request before all that when it gives one.
class LanguagesServer {
  LanguagesServer({
    List<Map<String, Object?>> languages = defaultLanguages,
    Map<String, String?> english = defaultEnglish,
    this.hints = defaultHints,
    Map<String, Map<String, String>> texts = defaultTexts,
    this.shipped = defaultTexts,
    this.setting,
  }) : languages = [
         for (final one in languages) {...one},
       ],
       english = {...english},
       texts = {
         for (final MapEntry(:key, :value) in texts.entries) key: {...value},
       };

  /// The languages as the server keeps them, without their counts.
  final List<Map<String, Object?>> languages;

  /// Every key, as `namespace.name`, with its English text.
  final Map<String, String?> english;

  /// The keys' hints, as `namespace.name`.
  final Map<String, String> hints;

  /// Each language's texts by its code, the keys as `namespace.name`.
  final Map<String, Map<String, String>> texts;

  /// The texts each language comes with, by its code.
  final Map<String, Map<String, String>> shipped;

  /// The user's language setting.
  String? setting;

  /// While set, a saved or removed text waits for it.
  Completer<void>? hold;

  /// Answers a request before anything else, when it gives an answer.
  http.Response? Function(http.Request request)? refuse;

  late final FakeServer fake = bookServer(_answer);

  /// The requests that changed something, as `METHOD /path` with their JSON body if any.
  List<String> get changes => [
    for (final request in fake.requests)
      if (request.method != 'GET')
        '${request.method} ${request.url.path}'
            '${request.body.isEmpty ? '' : ' ${request.body}'}',
  ];

  /// How often the app asked for the texts of the language [code] to show them.
  int catalogsAsked(String code) => fake.requests
      .where(
        (request) => request.url.path == '/api/v1/locales/$code/translations',
      )
      .length;

  Future<http.Response> _answer(http.Request request) async {
    if (refuse?.call(request) case final refusal?) {
      return refusal;
    }
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as Map<String, Object?>;
    return switch ((
      request.method,
      request.url.pathSegments.skip(2).toList(),
    )) {
      ('GET', ['account']) => jsonAnswer({
        'id': 1,
        'username': 'alice',
        'email': 'alice@example.com',
        'email_verified': true,
        'role': 'admin',
        'created_at': 1700000000,
        'last_login': null,
      }),
      ('GET', ['account', 'settings']) => jsonAnswer({'locale': setting}),
      ('GET', ['libraries']) => jsonAnswer(const <Object?>[]),
      ('GET', ['locales']) => jsonAnswer([
        for (final one in _ordered)
          if (one['enabled'] == true)
            {
              'code': one['code'],
              'display_name': one['display_name'],
              'icon': one['icon'],
              'is_default': one['is_default'],
            },
      ]),
      ('GET', ['locales', 'managed']) => jsonAnswer([
        for (final one in _ordered) _counted(one),
      ]),
      ('POST', ['locales']) => _add(body),
      ('PATCH', ['locales', final code]) => _change(code, body),
      ('GET', ['locales', final code, 'translations']) => _catalog(code),
      ('GET', ['locales', final code, 'texts']) =>
        _language(code) == null
            ? notFound()
            : jsonAnswer([
                for (final key in [...english.keys]..sort()) _entry(code, key),
              ]),
      ('PUT', ['locales', final code, 'texts', final namespace, final name]) =>
        await _held(() => _save(code, '$namespace.$name', body['text'])),
      (
        'DELETE',
        ['locales', final code, 'texts', final namespace, final name],
      ) =>
        await _held(() => _remove(code, '$namespace.$name')),
      _ => notFound(),
    };
  }

  Future<http.Response> _held(http.Response Function() answer) async {
    if (hold case final hold?) {
      await hold.future;
    }
    return answer();
  }

  List<Map<String, Object?>> get _ordered => [...languages]
    ..sort(
      (a, b) => switch ((a['sort_order']! as int).compareTo(
        b['sort_order']! as int,
      )) {
        0 => (a['code']! as String).compareTo(b['code']! as String),
        final byOrder => byOrder,
      },
    );

  Map<String, Object?>? _language(String code) =>
      languages.where((one) => one['code'] == code).firstOrNull;

  Map<String, String> _textsOf(String code) => code == 'en'
      ? {for (final MapEntry(:key, :value) in english.entries) key: ?value}
      : texts[code] ?? const {};

  /// [language] with the keys that have an English text, and those of them it has a text for.
  Map<String, Object?> _counted(Map<String, Object?> language) {
    final sourced = [
      for (final MapEntry(:key, :value) in english.entries)
        if (value != null) key,
    ];
    final own = _textsOf(language['code']! as String);
    return {
      ...language,
      'translated': sourced.where(own.containsKey).length,
      'total': sourced.length,
    };
  }

  /// The key [key] as the editor lists it for [code].
  Map<String, Object?> _entry(String code, String key) {
    final dot = key.indexOf('.');
    return {
      'namespace': key.substring(0, dot),
      'name': key.substring(dot + 1),
      'english': english[key],
      'hint': hints[key],
      'text': _textsOf(code)[key],
    };
  }

  http.Response _catalog(String code) {
    if (_language(code) == null) {
      return notFound();
    }
    final catalog = <String, Map<String, String>>{};
    for (final MapEntry(:key, :value) in _textsOf(code).entries) {
      final dot = key.indexOf('.');
      (catalog[key.substring(0, dot)] ??= {})[key.substring(dot + 1)] = value;
    }
    return jsonAnswer(catalog);
  }

  http.Response _add(Map<String, Object?> body) {
    final code = body['code']! as String;
    if (_language(code) != null) {
      return jsonAnswer({'error': 'language_taken'}, 409);
    }
    final added = {
      'code': code,
      'display_name': body['display_name'],
      'icon': body['icon'],
      'is_default': false,
      'enabled': false,
      'sort_order':
          languages.fold(0, (most, one) {
            final order = one['sort_order']! as int;
            return order > most ? order : most;
          }) +
          1,
    };
    languages.add(added);
    return jsonAnswer(_counted(added), 201);
  }

  http.Response _change(String code, Map<String, Object?> body) {
    final language = _language(code);
    if (language == null) {
      return notFound();
    }
    final becomesDefault =
        body['is_default'] == true && language['is_default'] != true;
    final enabled = body['enabled'] ?? language['enabled'];
    if ((language['is_default'] == true || becomesDefault) && enabled != true) {
      return jsonAnswer({'error': 'default_language_disabled'}, 409);
    }
    for (final field in ['display_name', 'icon', 'enabled', 'sort_order']) {
      if (body.containsKey(field)) {
        language[field] = body[field];
      }
    }
    if (becomesDefault) {
      for (final one in languages) {
        one['is_default'] = one == language;
      }
    }
    return jsonAnswer(_counted(language));
  }

  http.Response _save(String code, String key, Object? text) {
    if (_language(code) == null) {
      return notFound();
    }
    if (code == 'en') {
      return jsonAnswer({'error': 'source_language_read_only'}, 409);
    }
    final source = _source(key);
    if (source == null) {
      return notFound();
    }
    if (!_samePlaceholders(text! as String, source)) {
      return jsonAnswer({'error': 'placeholder_mismatch'}, 400);
    }
    english.putIfAbsent(key, () => null);
    (texts[code] ??= {})[key] = text as String;
    return jsonAnswer(_entry(code, key));
  }

  http.Response _remove(String code, String key) {
    if (code == 'en') {
      return jsonAnswer({'error': 'source_language_read_only'}, 409);
    }
    if (_language(code) == null || !english.containsKey(key)) {
      return notFound();
    }
    texts[code]?.remove(key);
    if (shipped[code]?[key] case final own?) {
      (texts[code] ??= {})[key] = own;
    }
    return jsonAnswer(_entry(code, key));
  }

  /// The English text [key] follows: its own, else for a count form English doesn't use, English
  /// `other`'s, while English has `one` and `other`; null for no key.
  String? _source(String key) {
    if (english[key] case final own?) {
      return own;
    }
    final dot = key.lastIndexOf('.');
    final base = key.substring(0, dot);
    final form = key.substring(dot + 1);
    if (const {'zero', 'two', 'few', 'many'}.contains(form) &&
        english['$base.one'] != null) {
      return english['$base.other'];
    }
    return null;
  }

  static bool _samePlaceholders(String text, String source) {
    Set<String> of(String text) => {
      for (final match in RegExp(r'\{([a-z0-9_]+)\}').allMatches(text))
        match[1]!,
    };
    final mine = of(text);
    final theirs = of(source);
    return mine.length == theirs.length && mine.containsAll(theirs);
  }
}

/// A language as the server keeps it, without its counts.
Map<String, Object?> languageJson(
  String code,
  String name, {
  String? icon,
  bool isDefault = false,
  bool enabled = false,
  int sortOrder = 9,
}) => {
  'code': code,
  'display_name': name,
  'icon': icon,
  'is_default': isDefault,
  'enabled': enabled,
  'sort_order': sortOrder,
};

/// English, the default, and German, offered, as a fresh server has them.
const defaultLanguages = [
  {
    'code': 'en',
    'display_name': 'English',
    'icon': null,
    'is_default': true,
    'enabled': true,
    'sort_order': 1,
  },
  {
    'code': 'de',
    'display_name': 'Deutsch',
    'icon': '🥨',
    'is_default': false,
    'enabled': true,
    'sort_order': 2,
  },
];

/// A few keys of three namespaces, a count text among them.
const defaultEnglish = <String, String?>{
  'browse.author': 'Author',
  'browse.book_count.one': '{count} book',
  'browse.book_count.other': '{count} books',
  'browse.title': 'Books',
  'email.subject': 'Your code',
  'manage.title': 'Manage',
};

const defaultHints = {
  'browse.author': 'The author of a book.',
  'browse.book_count.other': 'Under a series; {count} is its number of books.',
};

/// German's texts, as it comes with the server.
const defaultTexts = {
  'de': {
    'browse.author': 'Autor',
    'browse.book_count.one': '{count} Buch',
    'browse.book_count.other': '{count} Bücher',
    'manage.title': 'Verwalten',
  },
};

/// Starts the app signed in as an admin of [server], following its catalog when [followCatalog],
/// and opens Manage → Languages.
Future<void> openLanguages(
  WidgetTester tester,
  LanguagesServer server,
  Catalog english, {
  bool followCatalog = false,
}) async {
  await pumpApp(
    tester,
    catalog: english,
    store: signedInStore(),
    server: server.fake,
    followAccount: true,
    followCatalog: followCatalog,
  );
  await tester.pumpAndSettle();
  await chooseInUserMenu(tester, english, 'menu.manage');
  await tester.pumpAndSettle();
  await tester.tap(find.text(english.text('manage.languages')));
  await tester.pumpAndSettle();
}

/// The Languages list's row of the language [name].
Finder languageRow(String name) => find.widgetWithText(ListTile, name);

/// A language's form's button that opens the editor of its texts.
Finder translateButton(Catalog english) =>
    find.widgetWithText(OutlinedButton, english.text('manage.translate_texts'));

/// Scrolls a language's form to its end, where Translate texts is.
// Each text field holds a scrollable of its own: the form's list is the first, around them.
Future<void> toFormEnd(WidgetTester tester, Catalog english) =>
    tester.scrollUntilVisible(
      find.widgetWithText(TextField, english.text('manage.language_order')),
      100,
      scrollable: find.byType(Scrollable).first,
    );

/// Opens the form of the language [name] from Languages, then the editor of its texts.
Future<void> openTranslationEditor(
  WidgetTester tester,
  Catalog english,
  String name,
) async {
  await tester.tap(languageRow(name));
  await tester.pumpAndSettle();
  await toFormEnd(tester, english);
  await tester.scrollUntilVisible(
    translateButton(english),
    100,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(translateButton(english));
  await tester.pumpAndSettle();
}

/// The editor's field of the key [key], as `namespace.name`, scrolled to in its tab's list: the
/// first scrollable that runs down, around the fields' own.
Future<Finder> editorField(WidgetTester tester, String key) async {
  await tester.scrollUntilVisible(
    find.byKey(ValueKey(key)),
    100,
    scrollable: find
        .byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        )
        .first,
  );
  return find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(TextField),
  );
}

/// Taps Back in the top bar, whatever language its tooltip is in.
Future<void> tapBack(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
}
