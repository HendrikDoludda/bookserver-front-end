import 'dart:async';

import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The count forms a language may add to a count text beside English's `one` and `other`; the
/// server creates a form's key with its first text.
// The server's `EXTRA_PLURAL_FORMS`, in its `translation_seed.rs`.
const _extraForms = {'zero', 'two', 'few', 'many'};

/// How many of the counts that take a form its field names.
const _countsShown = 6;

/// The texts of [language]: one tab per namespace, one field per key under its English text. A
/// field is saved when it loses focus, and an emptied one removed — a language that comes with the
/// server then has its own text back; a refusal shows under its field. A count text has a field
/// for each form the language uses by the catalog's plural rules, each naming the counts that take
/// it. Leaving waits for the fields being saved, and asks first while one holds an unsaved text.
class TranslationEditorScreen extends StatefulWidget {
  const TranslationEditorScreen({
    super.key,
    required this.session,
    required this.language,
    required this.onSaved,
  });

  final SessionController session;
  final ManagedLanguage language;

  /// Hears of each text the server took.
  final VoidCallback onSaved;

  @override
  State<TranslationEditorScreen> createState() =>
      _TranslationEditorScreenState();
}

class _TranslationEditorScreenState extends State<TranslationEditorScreen> {
  var _loading = true;
  String? _loadErrorKey;

  /// The namespaces in the server's order, each with its fields.
  var _namespaces = const <({String name, List<_Field> fields})>[];

  /// Whether a field holds a text the server doesn't have yet, or is being saved: Back then waits.
  final _unsaved = ValueNotifier(false);

  /// The saves on their way.
  final _sending = <Future<void>>{};

  var _leaving = false;

  Iterable<_Field> get _fields =>
      _namespaces.expand((namespace) => namespace.fields);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    _unsaved.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  Future<void> _load() async {
    try {
      final texts = await widget.session.authorized(
        (api, token) =>
            ManageApi(api).languageTexts(token, widget.language.code),
      );
      if (!mounted) {
        return;
      }
      final namespaces = _arranged(texts, countForms(widget.language.code));
      for (final namespace in namespaces) {
        for (final field in namespace.fields) {
          field
            ..addListener(_checkUnsaved)
            ..controller.addListener(_checkUnsaved)
            ..focus.addListener(() => _left(field));
        }
      }
      setState(() {
        _namespaces = namespaces;
        _loadErrorKey = null;
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _loadErrorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _checkUnsaved() =>
      _unsaved.value = _fields.any((field) => field.sending || field.unsaved);

  /// Saves [field] once it has lost focus.
  void _left(_Field field) {
    if (mounted && !field.focus.hasFocus) {
      _save(field);
    }
  }

  /// Sends the text in [field] when it differs from the server's: an emptied field removes the
  /// language's text. A field being sent waits: its save looks at it again once it ends.
  void _save(_Field field) {
    if (field.sending) {
      return;
    }
    final typed = field.controller.text;
    if (!_differs(typed, field.saved)) {
      // Typed back to the server's text: a refusal of another text no longer holds.
      if (field.errorKey != null) {
        setState(() => field.showError(null));
      }
      return;
    }
    final sending = _send(field, typed);
    _sending.add(sending);
    unawaited(sending.whenComplete(() => _sending.remove(sending)));
  }

  Future<void> _send(_Field field, String typed) async {
    final code = widget.language.code;
    field.startSending();
    try {
      final answer = await widget.session.authorized(
        (api, token) => typed.trim().isEmpty
            ? ManageApi(api)
                  .removeText(token, code, field.namespace, field.name)
            : ManageApi(api)
                  .saveText(token, code, field.namespace, field.name, typed),
      );
      widget.onSaved();
      if (mounted) {
        field.took(answer.text, typed: typed);
      }
    } on Exception catch (error) {
      if (mounted) {
        field.showError(errorTextKey(error, CatalogScope.of(context)));
      }
    } finally {
      // The fields are disposed with the screen, which the end of a session closes at any time.
      if (mounted) {
        field.stopSending();
        // A tab names the namespaces holding a refused text.
        setState(() {});
        // Typed in and left again while this one was on its way.
        if (!field.focus.hasFocus && field.controller.text != typed) {
          _save(field);
        }
      }
    }
  }

  /// Leaves once every field is saved — the one being typed in, and a refused one tried once more —
  /// and, while a field still holds a text that wasn't saved, only once the admin confirms.
  Future<void> _leave() async {
    if (_leaving) {
      return;
    }
    _leaving = true;
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      // Sent here rather than by the focus listener, which hears of the unfocus only after the
      // check below.
      for (final field in _fields) {
        if (field.unsaved) {
          _save(field);
        }
      }
      while (_sending.isNotEmpty) {
        await Future.wait([..._sending]);
      }
      if (!mounted) {
        return;
      }
      if (_fields.any((field) => field.unsaved)) {
        final leave = await confirmDelete(
          context,
          titleKey: 'manage.texts_leave_question',
          explanationKey: 'manage.texts_leave_explanation',
          confirmKey: 'manage.texts_leave',
          cancelKey: 'manage.texts_stay',
        );
        if (!leave || !mounted) {
          return;
        }
      }
      Navigator.of(context).pop();
    } finally {
      _leaving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = Text(
      context.t('manage.texts_title', {
        'language': widget.language.displayName,
      }),
    );
    final namespaces = _namespaces;
    if (_loading || _loadErrorKey != null || namespaces.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: title),
        body: _loading
            ? const Align(
                alignment: Alignment.topCenter,
                child: LinearProgressIndicator(),
              )
            : switch (_loadErrorKey) {
                final errorKey? => Notice(
                  text: context.t(errorKey),
                  color: Theme.of(context).colorScheme.error,
                  action: FilledButton.tonal(
                    onPressed: _reload,
                    child: Text(context.t('manage.reload')),
                  ),
                ),
                null => const SizedBox.shrink(),
              },
      );
    }
    final error = Theme.of(context).colorScheme.error;
    return ValueListenableBuilder(
      valueListenable: _unsaved,
      builder: (context, unsaved, child) => PopScope(
        canPop: !unsaved,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            unawaited(_leave());
          }
        },
        child: child!,
      ),
      child: DefaultTabController(
        length: namespaces.length,
        child: Scaffold(
          appBar: AppBar(
            title: title,
            bottom: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                for (final namespace in namespaces)
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: Spacing.small,
                      children: [
                        Text(namespace.name),
                        if (namespace.fields.any(
                          (field) => field.errorKey != null,
                        ))
                          Icon(Icons.error_outline, color: error),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          body: TabBarView(
            children: [
              for (final namespace in namespaces)
                ListView.builder(
                  padding: const EdgeInsets.all(Spacing.medium),
                  itemCount: namespace.fields.length,
                  itemBuilder: (context, index) => Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: Widths.reading,
                      ),
                      child: _FieldTile(
                        namespace.fields[index],
                        key: ValueKey(namespace.fields[index].fullName),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether [typed] differs from the server's [saved] text: a field of blanks holds none.
bool _differs(String typed, String? saved) =>
    typed.trim().isEmpty ? saved != null : typed != saved;

/// One key's field: the language's text as the server holds it, the text typed, and how sending
/// it went.
class _Field extends ChangeNotifier {
  _Field({
    required this.namespace,
    required this.name,
    required this.english,
    required this.hint,
    required this.counts,
    required this.saved,
  }) : controller = TextEditingController(text: saved) {
    controller.addListener(_typed);
  }

  final String namespace;
  final String name;

  /// The key as the catalog names it: `browse.book_count.few`.
  String get fullName => '$namespace.$name';

  /// The English text shown above it: the key's own, or for a count form English doesn't use,
  /// English's `other`.
  final String? english;
  final String? hint;

  /// For a count text's form, the counts that take it in the language; null for any other key.
  final List<int>? counts;

  /// The language's text as the server holds it.
  String? saved;

  final TextEditingController controller;
  final focus = FocusNode();

  var sending = false;
  String? errorKey;

  /// The server has the text in the field, as it just took it: shown until the field changes.
  var justSaved = false;

  /// Whether the field holds a text the server doesn't have.
  bool get unsaved => _differs(controller.text, saved);

  void startSending() {
    sending = true;
    errorKey = null;
    justSaved = false;
    notifyListeners();
  }

  void stopSending() {
    sending = false;
    notifyListeners();
  }

  /// The server took [typed] and answered [text]: after a removal, a shipped language's own text.
  /// A field typed in again meanwhile keeps what it holds.
  void took(String? text, {required String typed}) {
    saved = text;
    if (controller.text == typed) {
      controller.text = text ?? '';
      justSaved = true;
    }
  }

  void showError(String? key) {
    errorKey = key;
    notifyListeners();
  }

  void _typed() {
    if (justSaved && controller.text != (saved ?? '')) {
      justSaved = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// [texts] by namespace in the server's order, each namespace's fields by name, a count text's
/// forms together in the order of [pluralForms]. A count text gets a field for each extra form the
/// language uses, by its [forms]; an extra form it doesn't use shows only while it holds a text.
List<({String name, List<_Field> fields})> _arranged(
  List<LanguageText> texts,
  Map<String, List<int>> forms,
) {
  final byNamespace = <String, List<LanguageText>>{};
  for (final text in texts) {
    (byNamespace[text.namespace] ??= []).add(text);
  }
  return [
    for (final MapEntry(key: namespace, value: keys) in byNamespace.entries)
      (name: namespace, fields: _fieldsOf(namespace, keys, forms)),
  ];
}

List<_Field> _fieldsOf(
  String namespace,
  List<LanguageText> keys,
  Map<String, List<int>> forms,
) {
  final byName = {for (final key in keys) key.name: key};
  // A count text: English has its `one` and its `other`.
  final countTexts = {
    for (final key in keys)
      if (_formOf(key.name) case (final base, 'one')
          when key.english != null && byName['$base.other']?.english != null)
        base,
  };
  final placed = <({String base, int order, _Field field})>[];
  for (final key in keys) {
    final parsed = _formOf(key.name);
    if (parsed == null || !countTexts.contains(parsed.$1)) {
      placed.add((
        base: key.name,
        order: -1,
        field: _Field(
          namespace: namespace,
          name: key.name,
          english: key.english,
          hint: key.hint,
          counts: null,
          saved: key.text,
        ),
      ));
      continue;
    }
    final (base, form) = parsed;
    if (_extraForms.contains(form) &&
        !forms.containsKey(form) &&
        key.text == null) {
      continue;
    }
    final other = byName['$base.other']!;
    placed.add((
      base: base,
      order: pluralForms.indexOf(form),
      field: _Field(
        namespace: namespace,
        name: key.name,
        english: key.english ?? other.english,
        hint: key.hint ?? other.hint,
        counts: forms[form] ?? const [],
        saved: key.text,
      ),
    ));
  }
  for (final base in countTexts) {
    final other = byName['$base.other']!;
    for (final MapEntry(key: form, value: counts) in forms.entries) {
      if (_extraForms.contains(form) && !byName.containsKey('$base.$form')) {
        placed.add((
          base: base,
          order: pluralForms.indexOf(form),
          field: _Field(
            namespace: namespace,
            name: '$base.$form',
            english: other.english,
            hint: other.hint,
            counts: counts,
            saved: null,
          ),
        ));
      }
    }
  }
  placed.sort(
    (a, b) => switch (a.base.compareTo(b.base)) {
      0 => a.order.compareTo(b.order),
      final byBase => byBase,
    },
  );
  return [for (final one in placed) one.field];
}

/// [name]'s base and plural form, when it ends in one: `book_count.few` is `book_count`'s `few`.
(String, String)? _formOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 1) {
    return null;
  }
  final form = name.substring(dot + 1);
  return pluralForms.contains(form) ? (name.substring(0, dot), form) : null;
}

/// A key's name, its English text, and its field, with the key's hint under it and, for a count
/// text's form, the counts that take it.
class _FieldTile extends StatelessWidget {
  const _FieldTile(this.field, {super.key});

  final _Field field;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: field,
      builder: (context, _) {
        final counts = field.counts;
        final hint = field.hint;
        final notes = [
          if (counts != null && counts.isNotEmpty)
            context.t('manage.count_form_for', {
              'numbers': _countsText(context, counts),
            }),
          ?hint,
        ];
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: Spacing.small),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.small,
            children: [
              Text(
                field.name,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (field.english case final english?) Text(english),
              TextField(
                controller: field.controller,
                focusNode: field.focus,
                maxLines: null,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  helper: notes.isEmpty
                      ? null
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [for (final note in notes) Text(note)],
                        ),
                  errorText: switch (field.errorKey) {
                    final errorKey? => context.t(errorKey),
                    null => null,
                  },
                  errorMaxLines: 4,
                  suffixIcon: field.sending
                      ? const Padding(
                          padding: EdgeInsets.all(Spacing.small),
                          child: SizedBox.square(
                            dimension: Spacing.medium,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : field.justSaved
                      ? Tooltip(
                          message: context.t('manage.text_saved'),
                          child: Icon(
                            Icons.check,
                            color: theme.colorScheme.primary,
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The first of [counts], as the catalog's language writes numbers, and `…` when there are more.
String _countsText(BuildContext context, List<int> counts) {
  final shown = [
    for (final count in counts.take(_countsShown)) context.number(count),
  ].join(', ');
  return counts.length > _countsShown ? '$shown …' : shown;
}
