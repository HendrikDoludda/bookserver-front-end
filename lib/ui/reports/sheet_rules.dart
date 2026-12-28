import 'dart:async';

import 'package:bookserver/data/sheet_rules.dart';
import 'package:bookserver/data/sheet_text.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/office_colors.dart';
import 'package:bookserver/ui/reports/sheet_grid.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the conditional formatting of the sheet in [edits]. A new rule is for the cells in
/// [selected] unless others are typed.
Future<void> showSheetRules(
  BuildContext context, {
  required WorkbookEdits edits,
  required SheetText text,
  required Area selected,
  required ValueChanged<List<SheetRule>>? onChanged,
}) => showDialog<void>(
  context: context,
  builder: (context) => _RulesDialog(
    edits: edits,
    text: text,
    selected: selected,
    onChanged: onChanged,
  ),
);

/// The kinds of rules offered, each with its text's key.
enum _Kind {
  less('reports.rule_less', RuleOperator.less),
  lessOrEqual('reports.rule_less_or_equal', RuleOperator.lessOrEqual),
  equal('reports.rule_equal', RuleOperator.equal),
  notEqual('reports.rule_not_equal', RuleOperator.notEqual),
  greaterOrEqual('reports.rule_greater_or_equal', RuleOperator.greaterOrEqual),
  greater('reports.rule_greater', RuleOperator.greater),
  between('reports.rule_between', RuleOperator.between),
  notBetween('reports.rule_not_between', RuleOperator.notBetween),
  contains('reports.rule_contains', null, RuleTextPart.contains),
  notContains('reports.rule_not_contains', null, RuleTextPart.notContains),
  begins('reports.rule_begins', null, RuleTextPart.begins),
  ends('reports.rule_ends', null, RuleTextPart.ends),
  duplicate('reports.rule_duplicate'),
  unique('reports.rule_unique'),
  highest('reports.rule_highest'),
  lowest('reports.rule_lowest'),
  scale('reports.rule_scale');

  const _Kind(this.key, [this.operator, this.part]);

  final String key;
  final RuleOperator? operator;
  final RuleTextPart? part;

  bool get isTop => this == highest || this == lowest;

  static _Kind of(RuleTest test) => switch (test) {
    CompareTest(:final operator) => values.firstWhere(
      (kind) => kind.operator == operator,
    ),
    TextTest(:final part) => values.firstWhere((kind) => kind.part == part),
    RepeatTest(:final unique) => unique ? _Kind.unique : duplicate,
    TopTest(:final lowest) => lowest ? _Kind.lowest : highest,
    ScaleTest() => scale,
  };
}

/// The format of the first of [areas], which a rule's values are shown and typed in.
CellFormat _formatOf(WorkbookEdits edits, List<Area> areas) {
  final first = areas.firstOrNull?.first;
  final format = first == null
      ? CellFormat.number
      : edits.contentAt(first).look.format;
  // In a cell of texts a 5 is a text, but not in what a rule compares with.
  return format == CellFormat.text ? CellFormat.number : format;
}

/// Such as `Between: 1 – 5`.
String _describe(
  BuildContext context,
  WorkbookEdits edits,
  SheetText text,
  RuleContent content,
) {
  final format = _formatOf(edits, content.areas);
  final kind = context.t(_Kind.of(content.test).key);
  final more = switch (content.test) {
    CompareTest(:final value, :final to) => [
      for (final value in [value, ?to])
        value is TextCell ? '"${value.text}"' : text.write(value, format),
    ].join(' – '),
    TextTest(:final text) => '"$text"',
    TopTest(:final count, :final percent) => percent ? '$count %' : '$count',
    RepeatTest() || ScaleTest() => null,
  };
  return more == null ? kind : '$kind: $more';
}

class _RulesDialog extends StatelessWidget {
  const _RulesDialog({
    required this.edits,
    required this.text,
    required this.selected,
    required this.onChanged,
  });

  final WorkbookEdits edits;
  final SheetText text;
  final Area selected;

  /// Null while the rules can only be read.
  final ValueChanged<List<SheetRule>>? onChanged;

  Future<void> _edit(BuildContext context, [SheetRule? old]) async {
    final content = await showDialog<RuleContent>(
      context: context,
      builder: (context) => _RuleDialog(
        edits: edits,
        text: text,
        areas: old?.content?.areas ?? [selected],
        old: old?.content,
      ),
    );
    if (content == null) {
      return;
    }
    onChanged!([
      // Excel puts a new rule before the others too.
      if (old == null) SheetRule(id: null, content: content),
      for (final rule in edits.rules)
        identical(rule, old) ? rule.withContent(content) : rule,
    ]);
  }

  void _move(int from, int to) {
    final rules = [...edits.rules];
    rules.insert(to, rules.removeAt(from));
    onChanged!(rules);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: edits,
    builder: (context, _) {
      final rules = edits.rules;
      final isLocked = edits.sheet.rulesLocked;
      final canChange = onChanged != null && !isLocked;
      return AlertDialog(
        title: Text(context.t('reports.rules')),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.small,
            children: [
              if (isLocked) Text(context.t('reports.rules_locked')),
              Text(
                context.t(
                  rules.isEmpty ? 'reports.rules_empty' : 'reports.rules_order',
                ),
              ),
              if (rules.isNotEmpty)
                Flexible(
                  child: ReorderableListView.builder(
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    itemCount: rules.length,
                    onReorderItem: _move,
                    itemBuilder: (context, index) =>
                        _row(context, rules, index, canChange: canChange),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (canChange)
            TextButton.icon(
              icon: const Icon(Icons.add),
              label: Text(context.t('reports.rule_add')),
              onPressed: () => unawaited(_edit(context)),
            ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      );
    },
  );

  Widget _row(
    BuildContext context,
    List<SheetRule> rules,
    int index, {
    required bool canChange,
  }) {
    final rule = rules[index];
    final content = rule.content;
    final note = edits.waits(rule)
        ? 'reports.rule_waits'
        : switch (rule.hidden) {
            RuleHidden.unknown => 'reports.rule_unknown_note',
            RuleHidden.outdated => 'reports.rule_outdated',
            RuleHidden.tooMany => 'reports.rule_too_many',
            null => null,
          };
    return ListTile(
      key: ObjectKey(rule),
      contentPadding: EdgeInsets.zero,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Spacing.small,
        children: [
          if (canChange)
            ReorderableDragStartListener(
              index: index,
              child: const Icon(Icons.drag_handle),
            ),
          _Sample(content: content),
        ],
      ),
      title: Text(
        content == null
            ? context.t('reports.rule_unknown')
            : _describe(context, edits, text, content),
      ),
      subtitle: Text(
        [
          rule.cells,
          if (content?.stop ?? false) context.t('reports.rule_stop'),
          if (note != null) context.t(note),
        ].join('\n'),
      ),
      onTap: canChange && content != null
          ? () => unawaited(_edit(context, rule))
          : null,
      trailing: canChange && content != null
          ? IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: context.t('reports.rule_delete'),
              onPressed: () => onChanged!([
                for (final other in rules)
                  if (!identical(other, rule)) other,
              ]),
            )
          : null,
    );
  }
}

/// How a rule makes cells look.
class _Sample extends StatelessWidget {
  const _Sample({required this.content});

  final RuleContent? content;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final look = content?.look ?? const RuleLook();
    final scale = switch (content?.test) {
      ScaleTest(:final points) => [
        for (final point in points) colorInFile(point.color)!,
      ],
      _ => null,
    };
    final fill = colorInFile(look.fill);
    return ExcludeSemantics(
      child: Container(
        width: 48,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scale == null ? fill ?? colors.surface : null,
          gradient: scale == null ? null : LinearGradient(colors: scale),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: scale != null
            ? null
            : Text(
                content == null ? '…' : 'Aa',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: readableOn(
                    fill ?? colors.surface,
                    wanted: colorInFile(look.color),
                    usual: fill == null ? colors.onSurface : null,
                  ),
                  fontWeight: (look.bold ?? false) ? FontWeight.bold : null,
                  fontStyle: (look.italic ?? false) ? FontStyle.italic : null,
                  decoration: TextDecoration.combine([
                    if (look.underline ?? false) TextDecoration.underline,
                    if (look.strikethrough ?? false) TextDecoration.lineThrough,
                  ]),
                ),
              ),
      ),
    );
  }
}

/// One point of a scale as it is typed.
class _Point {
  _Point(this.at, this.color, [double? value, SheetText? text])
    : value = TextEditingController(
        text: value == null
            ? ''
            : text!.write(NumberCell(value), CellFormat.number),
      );

  ScaleAt at;
  int color;
  final TextEditingController value;

  bool get hasValue => at != ScaleAt.lowest && at != ScaleAt.highest;
}

/// Makes a rule, or changes [old]; closes with what it is to be.
class _RuleDialog extends StatefulWidget {
  const _RuleDialog({
    required this.edits,
    required this.text,
    required this.areas,
    required this.old,
  });

  final WorkbookEdits edits;
  final SheetText text;
  final List<Area> areas;
  final RuleContent? old;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  late final RuleTest? _old = widget.old?.test;
  late var _kind = _old == null ? _Kind.greater : _Kind.of(_old);
  late final _cells = TextEditingController(text: widget.areas.join(', '));
  late final _value = TextEditingController(
    text: switch (_old) {
      CompareTest(:final value) => _write(value),
      TextTest(:final text) => text,
      _ => '',
    },
  );
  late final _to = TextEditingController(
    text: switch (_old) {
      CompareTest(:final to?) => _write(to),
      _ => '',
    },
  );
  late final _count = TextEditingController(
    text: switch (_old) {
      TopTest(:final count) => '$count',
      _ => '10',
    },
  );
  late var _isPercent = switch (_old) {
    TopTest(:final percent) => percent,
    _ => false,
  };
  late final _points = switch (_old) {
    ScaleTest(:final points) => [
      for (final (:at, :value, :color) in points)
        _Point(at, color, value, widget.text),
    ],
    // Excel's own first choice.
    _ => [
      _Point(ScaleAt.lowest, 0xFFF8696B),
      _Point(ScaleAt.percentile, 0xFFFFEB84, 50, widget.text),
      _Point(ScaleAt.highest, 0xFF63BE7B),
    ],
  };
  late var _stop = widget.old?.stop ?? false;
  late var _look = switch (widget.old) {
    RuleContent(:final look, :final test) when test is! ScaleTest => look,
    _ => const RuleLook(fill: 0xFFFFFF00),
  };

  /// What keeps the rule from being made: a text's key for each field, by its controller.
  var _problems = <TextEditingController, String>{};

  String _write(CellValue value) =>
      widget.text.write(value, _formatOf(widget.edits, widget.areas));

  @override
  void dispose() {
    for (final field in [_cells, _value, _to, _count]) {
      field.dispose();
    }
    for (final point in _points) {
      point.value.dispose();
    }
    super.dispose();
  }

  static List<Area>? _areas(String typed) {
    try {
      final areas = [
        for (final name in typed.toUpperCase().split(RegExp(r'[\s,;]+')))
          if (name.isNotEmpty) Area.parse(name),
      ];
      bool isIn(Place place) =>
          place.row >= 1 &&
          place.row <= lastPlace.row &&
          place.column <= lastPlace.column;
      return areas.isEmpty ||
              !areas.every((area) => isIn(area.first) && isIn(area.last))
          ? null
          // Typed from any corner, such as B9:A1.
          : [
              for (final Area(:first, :last) in areas)
                Area(first, first).around(Area(last, last)),
            ];
    } on FormatException {
      return null;
    }
  }

  double? _number(TextEditingController field) =>
      switch (widget.text.read(field.text, CellFormat.number)) {
        NumberCell(:final number, percent: false) => number,
        _ => null,
      };

  /// The rule as typed; null, with what is wrong in [_problems], when there is none.
  RuleTest? _test(CellFormat format) {
    RuleTest? wrong(TextEditingController field, String key) {
      _problems[field] = key;
      return null;
    }

    if (_kind.operator case final operator?) {
      final value = widget.text.read(_value.text, format);
      if (operator.takesText) {
        return switch (value) {
          // It finds what is empty.
          EmptyCell() => CompareTest(operator, const TextCell('')),
          FormulaCell() => wrong(_value, 'reports.rule_formula'),
          TextCell(:final text) when text.length > 255 => wrong(
            _value,
            'reports.rule_text_invalid',
          ),
          _ => CompareTest(operator, value),
        };
      }
      bool isOrdered(CellValue value) =>
          value is NumberCell || value is DateCell;
      String problemOf(CellValue value) => value is FormulaCell
          ? 'reports.rule_formula'
          : 'reports.rule_value_invalid';
      if (!isOrdered(value)) {
        return wrong(_value, problemOf(value));
      }
      if (!operator.hasRange) {
        return CompareTest(operator, value);
      }
      final to = widget.text.read(_to.text, format);
      if (!isOrdered(to)) {
        return wrong(_to, problemOf(to));
      }
      final isInOrder = switch ((value, to)) {
        (NumberCell(number: final from), NumberCell(number: final to)) =>
          from <= to,
        (DateCell(date: final from), DateCell(date: final to)) =>
          from.compareTo(to) <= 0,
        _ => false,
      };
      return isInOrder
          ? CompareTest(operator, value, to)
          : wrong(_to, 'reports.rule_range_invalid');
    }
    if (_kind.part case final part?) {
      final text = _value.text;
      final isSearched =
          part == RuleTextPart.contains || part == RuleTextPart.notContains;
      // Excel's search takes these for any characters.
      final hasWildcard = isSearched && text.contains(RegExp('[*?~]'));
      return text.isEmpty || text.length > 255 || hasWildcard
          ? wrong(_value, 'reports.rule_text_invalid')
          : TextTest(part, text);
    }
    if (_kind.isTop) {
      final count = int.tryParse(_count.text);
      return count == null || count < 1 || count > (_isPercent ? 100 : 1000)
          ? wrong(_count, 'reports.rule_count_invalid')
          : TopTest(count, percent: _isPercent, lowest: _kind == _Kind.lowest);
    }
    if (_kind == _Kind.scale) {
      final points = <ScalePoint>[];
      for (final point in _points) {
        final value = point.hasValue ? _number(point.value) : null;
        final isShare =
            point.at == ScaleAt.percent || point.at == ScaleAt.percentile;
        if (point.hasValue && value == null) {
          return wrong(point.value, 'reports.rule_number_invalid');
        }
        if (isShare && (value! < 0 || value > 100)) {
          return wrong(point.value, 'reports.rule_percent_invalid');
        }
        points.add((at: point.at, value: value, color: point.color));
      }
      return ScaleTest(points);
    }
    return RepeatTest(unique: _kind == _Kind.unique);
  }

  void _done() {
    _problems = {};
    final areas = _areas(_cells.text);
    if (areas == null) {
      _problems[_cells] = 'reports.rule_cells_invalid';
    }
    final test = _test(_formatOf(widget.edits, areas ?? widget.areas));
    if (areas == null || test == null) {
      setState(() {});
      return;
    }
    final isScale = test is ScaleTest;
    Navigator.of(context).pop(
      RuleContent(
        areas: areas,
        test: test,
        stop: !isScale && _stop,
        look: isScale ? const RuleLook() : _look,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      context.t(widget.old == null ? 'reports.rule_add' : 'reports.rule_edit'),
    ),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.medium,
        children: [
          _field(_cells, 'reports.rule_cells'),
          DropdownButtonFormField<_Kind>(
            initialValue: _kind,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.t('reports.rule_kind'),
            ),
            items: [
              for (final kind in _Kind.values)
                DropdownMenuItem(
                  value: kind,
                  child: Text(
                    context.t(kind.key),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (kind) => setState(() {
              _kind = kind!;
              _problems = {};
            }),
          ),
          if (_kind.operator case final operator?) ...[
            _field(
              _value,
              operator.hasRange ? 'reports.rule_from' : 'reports.rule_value',
            ),
            if (operator.hasRange) _field(_to, 'reports.rule_to'),
          ],
          if (_kind.part != null) _field(_value, 'reports.rule_text'),
          if (_kind.isTop) ...[
            _field(_count, 'reports.rule_count', isNumber: true),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.t('reports.rule_percent')),
              value: _isPercent,
              onChanged: (on) => setState(() => _isPercent = on),
            ),
          ],
          if (_kind == _Kind.scale) ..._scale(context) else ..._looks(context),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.t('manage.cancel')),
      ),
      FilledButton(
        onPressed: _done,
        child: Text(context.t('reports.rule_apply')),
      ),
    ],
  );

  Widget _field(
    TextEditingController field,
    String labelKey, {
    bool isNumber = false,
  }) => TextField(
    controller: field,
    autocorrect: false,
    enableSuggestions: false,
    keyboardType: isNumber ? TextInputType.number : TextInputType.text,
    inputFormatters: [if (isNumber) FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(
      labelText: context.t(labelKey),
      errorText: switch (_problems[field]) {
        final key? => context.t(key, {'most': _isPercent ? 100 : 1000}),
        null => null,
      },
      errorMaxLines: 3,
    ),
    onSubmitted: (_) => _done(),
  );

  List<Widget> _looks(BuildContext context) {
    // On, or left to the cell again.
    bool? turned(bool? now) => (now ?? false) ? null : true;
    RuleLook with_({
      bool? Function()? bold,
      bool? Function()? italic,
      bool? Function()? underline,
      bool? Function()? strikethrough,
      int? Function()? color,
      int? Function()? fill,
    }) => RuleLook(
      bold: bold == null ? _look.bold : bold(),
      italic: italic == null ? _look.italic : italic(),
      underline: underline == null ? _look.underline : underline(),
      strikethrough: strikethrough == null
          ? _look.strikethrough
          : strikethrough(),
      color: color == null ? _look.color : color(),
      fill: fill == null ? _look.fill : fill(),
      borders: _look.borders,
    );
    void put(RuleLook look) => setState(() => _look = look);
    Widget button(IconData icon, String key, bool? now, RuleLook look) =>
        IconButton(
          icon: Icon(icon),
          tooltip: context.t(key),
          isSelected: now ?? false,
          onPressed: () => put(look),
        );
    return [
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          button(
            Icons.format_bold,
            'reports.word_bold',
            _look.bold,
            with_(bold: () => turned(_look.bold)),
          ),
          button(
            Icons.format_italic,
            'reports.word_italic',
            _look.italic,
            with_(italic: () => turned(_look.italic)),
          ),
          button(
            Icons.format_underlined,
            'reports.sheet_underline',
            _look.underline,
            with_(underline: () => turned(_look.underline)),
          ),
          button(
            Icons.format_strikethrough,
            'reports.sheet_strikethrough',
            _look.strikethrough,
            with_(strikethrough: () => turned(_look.strikethrough)),
          ),
          OfficeColorButton(
            icon: Icons.format_color_text,
            tooltipKey: 'reports.sheet_color',
            now: _look.color,
            onChosen: (color) => put(with_(color: () => color)),
          ),
          OfficeColorButton(
            icon: Icons.format_color_fill,
            tooltipKey: 'reports.sheet_fill',
            now: _look.fill,
            onChosen: (color) => put(with_(fill: () => color)),
          ),
          _Sample(
            content: RuleContent(
              areas: const [],
              test: const RepeatTest(unique: false),
              look: _look,
            ),
          ),
        ],
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(context.t('reports.rule_stop')),
        value: _stop,
        onChanged: (on) => setState(() => _stop = on),
      ),
    ];
  }

  List<Widget> _scale(BuildContext context) => [
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(context.t('reports.rule_three_colors')),
      value: _points.length == 3,
      onChanged: (on) => setState(() {
        if (on) {
          _points.insert(
            1,
            _Point(ScaleAt.percentile, 0xFFFFEB84, 50, widget.text),
          );
        } else {
          final gone = _points.removeAt(1);
          // Its field still stands in the tree until this frame is drawn.
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => gone.value.dispose(),
          );
        }
      }),
    ),
    for (final (index, point) in _points.indexed)
      Row(
        key: ObjectKey(point),
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.small,
        children: [
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<ScaleAt>(
              initialValue: point.at,
              isExpanded: true,
              items: [
                for (final (at, key) in [
                  if (index == 0) (ScaleAt.lowest, 'reports.scale_lowest'),
                  if (index == _points.length - 1)
                    (ScaleAt.highest, 'reports.scale_highest'),
                  (ScaleAt.number, 'reports.scale_number'),
                  (ScaleAt.percent, 'reports.scale_percent'),
                  (ScaleAt.percentile, 'reports.scale_percentile'),
                ])
                  DropdownMenuItem(
                    value: at,
                    child: Text(
                      context.t(key),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (at) => setState(() => point.at = at!),
            ),
          ),
          if (point.hasValue)
            Expanded(flex: 2, child: _field(point.value, 'reports.rule_value')),
          ColoredBox(
            color: colorInFile(point.color)!,
            child: const SizedBox(width: 12, height: 48),
          ),
          OfficeColorButton(
            icon: Icons.palette_outlined,
            tooltipKey: 'reports.rule_color',
            now: point.color,
            // A scale has no point without a colour.
            onChosen: (color) =>
                setState(() => point.color = color ?? point.color),
          ),
        ],
      ),
  ];
}
