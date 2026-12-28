import 'package:bookserver/data/sheet_functions.dart';

/// What is wrong with a formula at first sight.
enum FormulaProblem {
  /// A sign between its parts, or in a number, is another language's.
  separator,

  /// A bracket or a quote stays open, or something is missing at its end.
  open,
}

enum _Kind {
  number,
  text,
  error,

  /// A cell, a name, a function or a sheet, by what stands beside it.
  word,

  /// A sheet's name in quotes.
  quoted,

  /// `[…]`: a table's column, or another file.
  bracket,
  operator,
  percent,
  open,
  close,
  braceOpen,
  braceClose,
  separator,
  rowSeparator,
  colon,
  bang,
  space,

  /// A separator or a decimal sign of another language.
  foreign,

  /// A text, a quote or a bracket without an end.
  unfinished,
  other,
}

typedef _Token = ({_Kind kind, int start, int end, String text});

/// What helps with typing a formula, at one place of it.
typedef FormulaHelp = ({
  /// The functions the word before the cursor can become, and where it begins.
  List<SheetFunction> suggestions,
  int start,

  /// The function whose arguments are being typed, and which of them, from 0.
  ({SheetFunction function, int argument})? call,
});

/// Formulas as files have them, in English, and as they are typed: in German as in a German Excel,
/// in any other language as in the file.
class FormulaText {
  const FormulaText({required this.german});

  final bool german;

  /// What stands between two arguments.
  String get separator => german ? ';' : ',';

  static final _byName = {for (final it in sheetFunctions) it.name: it};
  static final _byGerman = {for (final it in sheetFunctions) it.german: it};

  static const _prefix = '_xlfn.';

  static const _errors = {
    '#REF!': '#BEZUG!',
    '#N/A': '#NV',
    '#DIV/0!': '#DIV/0!',
    '#VALUE!': '#WERT!',
    '#NAME?': '#NAME?',
    '#NUM!': '#ZAHL!',
    '#NULL!': '#NULL!',
    '#SPILL!': '#ÜBERLAUF!',
    '#CALC!': '#KALK!',
  };
  static final _germanErrors = _turned(_errors);

  /// The parts of a table that can be named in its brackets.
  static const _parts = {
    '#All': '#Alle',
    '#Data': '#Daten',
    '#Headers': '#Kopfzeilen',
    '#Totals': '#Ergebnisse',
    '#This Row': '#Diese Zeile',
  };
  static final _germanParts = _turned(_parts);

  static Map<String, String> _turned(Map<String, String> map) => {
    for (final MapEntry(:key, :value) in map.entries) value: key,
  };

  static final _wordStart = RegExp(r'[\p{L}\p{N}_.$\\?]', unicode: true);
  static final _word = RegExp(r'[\p{L}\p{N}_.$\\?]+', unicode: true);
  static final _wordInBraces = RegExp(r'[\p{L}\p{N}_$\\?]+', unicode: true);
  static final _space = RegExp(r'\s+');
  static final _digits = RegExp(r'(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?');
  static final _germanDigits = RegExp(r'\d+(?:,\d+)?(?:[eE][+-]?\d+)?');
  static final _germanFraction = RegExp(r',\d+(?:[eE][+-]?\d+)?');

  /// [error], as a file has it, as it is shown.
  String errorText(String error) => german ? _errors[error] ?? error : error;

  /// Of the text in quotes that starts at [at]; a doubled quote stands for one.
  static int? _quoteEnd(String text, int at) {
    final quote = text[at];
    for (var next = at + 1; next < text.length; next++) {
      if (text[next] == quote) {
        if (next + 1 < text.length && text[next + 1] == quote) {
          next++;
        } else {
          return next + 1;
        }
      }
    }
    return null;
  }

  static int? _bracketEnd(String text, int at) {
    var depth = 0;
    for (var next = at; next < text.length; next++) {
      switch (text[next]) {
        // Escapes the sign behind it in a column's name.
        case "'":
          next++;
        case '[':
          depth++;
        case ']':
          depth--;
          if (depth == 0) {
            return next + 1;
          }
      }
    }
    return null;
  }

  static bool _endsOperand(_Kind? kind) => switch (kind) {
    _Kind.number ||
    _Kind.text ||
    _Kind.error ||
    _Kind.word ||
    _Kind.quoted ||
    _Kind.bracket ||
    _Kind.close ||
    _Kind.braceClose ||
    _Kind.percent => true,
    _ => false,
  };

  static List<_Token> _tokens(String text, {required bool german}) {
    final tokens = <_Token>[];
    var inBraces = false;
    for (var at = 0; at < text.length;) {
      final char = text[at];
      final errors = german ? _germanErrors : _errors;
      (_Kind, int) ending(_Kind kind, int? end) =>
          end == null ? (_Kind.unfinished, text.length) : (kind, end);
      (_Kind, int)? matching(_Kind kind, RegExp pattern) =>
          switch (pattern.matchAsPrefix(text, at)) {
            final match? => (kind, match.end),
            null => null,
          };
      final (kind, end) = switch (char) {
        '"' => ending(_Kind.text, _quoteEnd(text, at)),
        "'" => ending(_Kind.quoted, _quoteEnd(text, at)),
        '[' => ending(_Kind.bracket, _bracketEnd(text, at)),
        '#' => switch (errors.keys
            .where((error) => text.startsWith(error, at))
            .firstOrNull) {
          final error? => (_Kind.error, at + error.length),
          null => (_Kind.other, at + 1),
        },
        '+' ||
        '-' ||
        '*' ||
        '/' ||
        '^' ||
        '&' ||
        '=' ||
        '<' ||
        '>' => (_Kind.operator, at + 1),
        '%' => (_Kind.percent, at + 1),
        '(' => (_Kind.open, at + 1),
        ')' => (_Kind.close, at + 1),
        '{' => (_Kind.braceOpen, at + 1),
        '}' => (_Kind.braceClose, at + 1),
        ':' => (_Kind.colon, at + 1),
        '!' => (_Kind.bang, at + 1),
        ';' when inBraces => (_Kind.rowSeparator, at + 1),
        ';' => (german ? _Kind.separator : _Kind.foreign, at + 1),
        ',' when !german => (_Kind.separator, at + 1),
        ',' =>
          (_endsOperand(tokens.lastOrNull?.kind)
                  ? null
                  : matching(_Kind.number, _germanFraction)) ??
              (_Kind.foreign, at + 1),
        '.' when german && inBraces => (_Kind.separator, at + 1),
        '.' when german => (_Kind.foreign, at + 1),
        _ =>
          matching(_Kind.space, _space) ??
              matching(_Kind.number, german ? _germanDigits : _digits) ??
              (_wordStart.matchAsPrefix(text, at) == null
                  ? null
                  : matching(
                      _Kind.word,
                      german && inBraces ? _wordInBraces : _word,
                    )) ??
              (_Kind.other, at + 1),
      };
      if (kind == _Kind.braceOpen || kind == _Kind.braceClose) {
        inBraces = kind == _Kind.braceOpen;
      }
      tokens.add((
        kind: kind,
        start: at,
        end: end,
        text: text.substring(at, end),
      ));
      at = end;
    }
    return tokens;
  }

  /// [formula], without its `=`, with each token as [turn] writes it.
  static String _written(
    List<_Token> tokens,
    String Function(_Token token, _Kind? before, _Kind? behind) turn,
  ) => [
    for (final (at, token) in tokens.indexed)
      turn(
        token,
        at == 0 ? null : tokens[at - 1].kind,
        tokens.elementAtOrNull(at + 1)?.kind,
      ),
  ].join();

  /// The function typed as [word], in any case; English names work in German too.
  SheetFunction? _typedFunction(String word) {
    final name = word.toUpperCase();
    return german ? _byGerman[name] ?? _byName[name] : _byName[name];
  }

  /// [typed], without its `=`, as a file has it.
  String toFile(String typed) => _written(_tokens(typed, german: german), (
    token,
    before,
    behind,
  ) {
    final text = token.text;
    return switch (token.kind) {
      _Kind.word when behind == _Kind.open => switch (_typedFunction(text)) {
        final it? => '${it.isNewer ? _prefix : ''}${it.name}',
        null => text,
      },
      _ when !german => text,
      _Kind.word when behind != _Kind.bang && before != _Kind.bang =>
        switch (text.toUpperCase()) {
          'WAHR' => 'TRUE',
          'FALSCH' => 'FALSE',
          _ => text,
        },
      _Kind.number => text.replaceFirst(',', '.'),
      _Kind.error => _germanErrors[text]!,
      _Kind.separator => ',',
      _Kind.bracket => _bracket(text, ';', ',', _germanParts),
      _ => text,
    };
  });

  /// [formula], as a file has it, as it is typed; as it is when it can't be read.
  String fromFile(String formula) {
    final tokens = _tokens(formula, german: false);
    if (tokens.any(
      (token) => token.kind == _Kind.unfinished || token.kind == _Kind.foreign,
    )) {
      return formula;
    }
    var inBraces = false;
    return _written(tokens, (token, before, behind) {
      final text = token.text;
      if (token.kind == _Kind.braceOpen || token.kind == _Kind.braceClose) {
        inBraces = token.kind == _Kind.braceOpen;
      }
      return switch (token.kind) {
        _Kind.word when behind == _Kind.open => _shownFunction(text),
        _ when !german => text,
        _Kind.word when behind != _Kind.bang && before != _Kind.bang =>
          switch (text.toUpperCase()) {
            'TRUE' => 'WAHR',
            'FALSE' => 'FALSCH',
            _ => text,
          },
        _Kind.number => _germanNumber(text),
        _Kind.error => _errors[text]!,
        _Kind.separator => inBraces ? '.' : ';',
        _Kind.bracket => _bracket(text, ',', ';', _parts),
        _ => text,
      };
    });
  }

  static String _germanNumber(String text) =>
      text.replaceFirst(RegExp(r'\.(?=\D|$)'), '').replaceFirst('.', ',');

  /// A name this app doesn't know stays as the file has it, so that it goes back as it came.
  String _shownFunction(String word) {
    final name = word.toUpperCase();
    final isPrefixed = name.startsWith(_prefix.toUpperCase());
    final known = _byName[isPrefixed ? name.substring(_prefix.length) : name];
    return known == null || isPrefixed && !known.isNewer
        ? word
        : known.nameIn(german: german);
  }

  /// `[[#Data],[Amount]]` with the sign between its parts, and the names of a table's parts, in
  /// the other language. A column's name stays, whatever is in it.
  static String _bracket(
    String text,
    String from,
    String to,
    Map<String, String> parts,
  ) {
    final written = StringBuffer();
    final hasSeveral = text.startsWith(RegExp(r'\[\s*\['));
    var depth = 0;
    for (var at = 0; at < text.length; at++) {
      final char = text[at];
      written.write(depth == 1 && hasSeveral && char == from ? to : char);
      if (char == "'" && at + 1 < text.length) {
        written.write(text[++at]);
      } else if (char == ']') {
        depth--;
      } else if (char == '[') {
        depth++;
        final part = parts.entries
            .where((part) => text.startsWith('${part.key}]', at + 1))
            .firstOrNull;
        if (part != null) {
          written.write(part.value);
          at += part.key.length;
        }
      }
    }
    return written.toString();
  }

  /// Looks what is [typed], without its `=`, through for what is quickly mistyped; the server
  /// checks the rest.
  FormulaProblem? problem(String typed) {
    final tokens = _tokens(typed, german: german);
    final brackets = <_Kind>[];
    for (final token in tokens) {
      switch (token.kind) {
        case _Kind.foreign:
          return FormulaProblem.separator;
        case _Kind.unfinished:
          return FormulaProblem.open;
        case _Kind.open || _Kind.braceOpen:
          brackets.add(token.kind);
        case _Kind.close || _Kind.braceClose:
          final opened = token.kind == _Kind.close
              ? _Kind.open
              : _Kind.braceOpen;
          if (brackets.lastOrNull != opened) {
            return FormulaProblem.open;
          }
          brackets.removeLast();
        case _:
      }
    }
    final last = _lastOf(tokens);
    return brackets.isNotEmpty ||
            last == null ||
            last == _Kind.operator ||
            last == _Kind.separator
        ? FormulaProblem.open
        : null;
  }

  static _Kind? _lastOf(List<_Token> tokens) =>
      tokens.reversed.where((it) => it.kind != _Kind.space).firstOrNull?.kind;

  static final _start = RegExp(r'^\s*=');

  /// The most functions suggested at once.
  static const _most = 8;

  /// What helps at [cursor] in the [line] typed; null when that is no formula.
  FormulaHelp? helpAt(String line, int cursor) {
    final from = _start.firstMatch(line)?.end;
    if (from == null || cursor < from || cursor > line.length) {
      return null;
    }
    final before = _tokens(line.substring(from, cursor), german: german);
    final open = <({SheetFunction? function, int argument})>[];
    var inBraces = false;
    for (final (at, token) in before.indexed) {
      switch (token.kind) {
        case _Kind.open:
          final name = at == 0 ? null : before[at - 1];
          open.add((
            function: name?.kind == _Kind.word
                ? _typedFunction(name!.text)
                : null,
            argument: 0,
          ));
        case _Kind.close when open.isNotEmpty:
          open.removeLast();
        case _Kind.braceOpen || _Kind.braceClose:
          inBraces = token.kind == _Kind.braceOpen;
        case _Kind.separator when open.isNotEmpty && !inBraces:
          final (:function, :argument) = open.removeLast();
          open.add((function: function, argument: argument + 1));
        case _:
      }
    }
    final word = before.lastOrNull;
    final beside = before.length < 2 ? null : before[before.length - 2].kind;
    final behind = line.substring(cursor);
    final isName =
        word?.kind == _Kind.word &&
        !inBraces &&
        beside != _Kind.bang &&
        beside != _Kind.colon &&
        !behind.startsWith(RegExp(r'[(!]')) &&
        _wordStart.matchAsPrefix(behind) == null;
    return (
      suggestions: isName ? _suggested(word!.text.toUpperCase()) : const [],
      start: from + (word?.start ?? 0),
      call: switch (open.lastOrNull) {
        (:final function?, :final argument) => (
          function: function,
          argument: argument,
        ),
        _ => null,
      },
    );
  }

  List<SheetFunction> _suggested(String word) {
    int rank(SheetFunction it) =>
        (it.nameIn(german: german).startsWith(word) ? 0 : 2) +
        (it.isCommon ? 0 : 1);
    return (sheetFunctions
            .where(
              (it) =>
                  it.isOffered &&
                  it.name != 'TRUE' &&
                  it.name != 'FALSE' &&
                  (it.nameIn(german: german).startsWith(word) ||
                      it.name.startsWith(word)),
            )
            .toList()
          ..sort((one, other) {
            final ranks = rank(one) - rank(other);
            return ranks != 0
                ? ranks
                : one
                      .nameIn(german: german)
                      .compareTo(other.nameIn(german: german));
          }))
        .take(_most)
        .toList();
  }

  /// Whether a cell could stand in the [line] typed, in place of what is there from [start] to
  /// [end].
  bool takesReference(String line, int start, int end) {
    final from = _start.firstMatch(line)?.end;
    if (from == null || start < from) {
      return false;
    }
    final before = _tokens(line.substring(from, start), german: german);
    final behind = _tokens(line.substring(end), german: german);
    final next = behind.where((it) => it.kind != _Kind.space).firstOrNull?.kind;
    return !before.any((it) => it.kind == _Kind.unfinished) &&
        switch (_lastOf(before)) {
          null ||
          _Kind.operator ||
          _Kind.open ||
          _Kind.separator ||
          _Kind.colon => true,
          _ => false,
        } &&
        switch (next) {
          null ||
          _Kind.operator ||
          _Kind.close ||
          _Kind.separator ||
          _Kind.percent => true,
          _ => false,
        };
  }
}
