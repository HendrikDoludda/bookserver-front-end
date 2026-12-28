import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/office_colors.dart';
import 'package:bookserver/ui/reports/sheet_borders.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Changes how the selected cells look. The buttons show the look of the active one.
class SheetToolbar extends StatelessWidget {
  const SheetToolbar({
    super.key,
    required this.look,
    required this.defaultSize,
    required this.merges,
    required this.mergeProblem,
    this.onUndo,
    this.onRedo,
    this.onLook,
    this.onBorders,
    this.onMerge,
    this.onRules,
  });

  final CellLook look;
  final double defaultSize;

  /// Whether the merge button merges; otherwise it splits.
  final bool merges;

  /// Why the selected cells can't be merged, as a text's key.
  final String? mergeProblem;

  /// Each null while it can't be done.
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final ValueChanged<CellLook Function(CellLook)>? onLook;
  final void Function(BorderChoice choice, LineWidth width)? onBorders;
  final VoidCallback? onMerge;
  final VoidCallback? onRules;

  static const _sizes = <double>[
    8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72, //
  ];

  static const _formats = <(String, NumberLook)>[
    (
      'reports.sheet_format_standard',
      (kind: NumberKind.standard, decimals: 0, currency: null),
    ),
    (
      'reports.sheet_format_number',
      (kind: NumberKind.number, decimals: 2, currency: null),
    ),
    (
      'reports.sheet_format_thousands',
      (kind: NumberKind.thousands, decimals: 2, currency: null),
    ),
    (
      'reports.sheet_format_euro',
      (kind: NumberKind.currency, decimals: 2, currency: Currency.euro),
    ),
    (
      'reports.sheet_format_dollar',
      (kind: NumberKind.currency, decimals: 2, currency: Currency.dollar),
    ),
    (
      'reports.sheet_format_pound',
      (kind: NumberKind.currency, decimals: 2, currency: Currency.pound),
    ),
    (
      'reports.sheet_format_percent',
      (kind: NumberKind.percent, decimals: 0, currency: null),
    ),
    (
      'reports.sheet_format_date',
      (kind: NumberKind.date, decimals: 0, currency: null),
    ),
    (
      'reports.sheet_format_text',
      (kind: NumberKind.text, decimals: 0, currency: null),
    ),
  ];

  static const _borders = [
    ('reports.sheet_border_none', BorderChoice.none, LineWidth.thin),
    ('reports.sheet_border_all', BorderChoice.all, LineWidth.thin),
    ('reports.sheet_border_outline', BorderChoice.outline, LineWidth.thin),
    ('reports.sheet_border_bottom', BorderChoice.bottom, LineWidth.thin),
    ('reports.sheet_border_all_thick', BorderChoice.all, LineWidth.thick),
    (
      'reports.sheet_border_outline_thick',
      BorderChoice.outline,
      LineWidth.thick,
    ),
    ('reports.sheet_border_bottom_thick', BorderChoice.bottom, LineWidth.thick),
  ];

  @override
  Widget build(BuildContext context) {
    final onLook = this.onLook;
    final numbers = look.numberLook;
    VoidCallback? sets(CellLook Function(CellLook) change) =>
        onLook == null ? null : () => onLook(change);
    VoidCallback? decimals(int by) {
      if (onLook == null || numbers == null || !hasDecimals(numbers)) {
        return null;
      }
      final count = numbers.decimals + by;
      if (count < 0 || count > mostDecimals) {
        return null;
      }
      return sets((look) {
        // Each cell keeps its own kind, those without decimals all of theirs.
        final own = look.numberLook;
        return own == null || !hasDecimals(own)
            ? look
            : look.withNumbers((
                kind: own.kind,
                decimals: count,
                currency: own.currency,
              ));
      });
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Spacing.small),
      child: Row(
        children: [
          _button(context, Icons.undo, 'reports.word_undo', onUndo),
          _button(context, Icons.redo, 'reports.word_redo', onRedo),
          _button(
            context,
            Icons.format_bold,
            'reports.word_bold',
            sets((other) => other.copyWith(bold: !look.bold)),
            isOn: look.bold,
          ),
          _button(
            context,
            Icons.format_italic,
            'reports.word_italic',
            sets((other) => other.copyWith(italic: !look.italic)),
            isOn: look.italic,
          ),
          _button(
            context,
            Icons.format_underlined,
            'reports.sheet_underline',
            sets((other) => other.copyWith(underline: !look.underline)),
            isOn: look.underline,
          ),
          _button(
            context,
            Icons.format_strikethrough,
            'reports.sheet_strikethrough',
            sets((other) => other.copyWith(strikethrough: !look.strikethrough)),
            isOn: look.strikethrough,
          ),
          _size(context),
          OfficeColorButton(
            icon: Icons.format_color_text,
            tooltipKey: 'reports.sheet_color',
            now: look.color,
            onChosen: onLook == null
                ? null
                : (color) =>
                      onLook((look) => look.copyWith(color: () => color)),
          ),
          OfficeColorButton(
            icon: Icons.format_color_fill,
            tooltipKey: 'reports.sheet_fill',
            now: look.fill,
            onChosen: onLook == null
                ? null
                : (color) => onLook((look) => look.copyWith(fill: () => color)),
          ),
          _align(context),
          _button(
            context,
            Icons.wrap_text,
            'reports.sheet_wrap',
            sets((other) => other.copyWith(wrap: !look.wrap)),
            isOn: look.wrap,
          ),
          PopupMenuButton<(BorderChoice, LineWidth)>(
            icon: const Icon(Icons.border_all),
            tooltip: context.t('reports.sheet_borders'),
            enabled: onBorders != null,
            onSelected: (chosen) => onBorders?.call(chosen.$1, chosen.$2),
            itemBuilder: (context) => [
              for (final (key, choice, width) in _borders)
                PopupMenuItem(
                  value: (choice, width),
                  child: Text(context.t(key)),
                ),
            ],
          ),
          PopupMenuButton<NumberLook>(
            icon: const Icon(Icons.numbers),
            tooltip: context.t('reports.sheet_format'),
            enabled: onLook != null,
            onSelected: (chosen) =>
                onLook?.call((look) => look.withNumbers(chosen)),
            itemBuilder: (context) => [
              for (final (key, format) in _formats)
                CheckedPopupMenuItem(
                  value: format,
                  checked:
                      format.kind == numbers?.kind &&
                      format.currency == numbers?.currency,
                  child: Text(context.t(key)),
                ),
            ],
          ),
          _text(context, ',0', 'reports.sheet_decimals_less', decimals(-1)),
          _text(context, ',00', 'reports.sheet_decimals_more', decimals(1)),
          _button(
            context,
            merges ? Icons.call_merge : Icons.call_split,
            mergeProblem ??
                (merges ? 'reports.sheet_merge' : 'reports.sheet_split'),
            mergeProblem == null ? onMerge : null,
          ),
          _button(context, Icons.rule, 'reports.rules', onRules),
        ],
      ),
    );
  }

  Widget _size(BuildContext context) {
    final now = look.size ?? defaultSize;
    String written(double size) =>
        size == size.roundToDouble() ? '${size.toInt()}' : '$size';
    return PopupMenuButton<double>(
      tooltip: context.t('reports.sheet_size'),
      enabled: onLook != null,
      onSelected: (size) => onLook?.call(
        (look) => look.copyWith(size: () => size == defaultSize ? null : size),
      ),
      itemBuilder: (context) => [
        for (final size in _sizes)
          CheckedPopupMenuItem(
            value: size,
            checked: size == now,
            child: Text(written(size)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          written(now),
          style: onLook == null
              ? TextStyle(color: Theme.of(context).disabledColor)
              : null,
        ),
      ),
    );
  }

  Widget _align(BuildContext context) {
    PopupMenuItem<CellLook Function(CellLook)> item(
      IconData icon,
      String key,
      CellLook Function(CellLook) change, {
      required bool isOn,
    }) => PopupMenuItem(
      value: change,
      child: Row(
        spacing: Spacing.small,
        children: [
          Icon(icon),
          Expanded(child: Text(context.t(key))),
          if (isOn) const Icon(Icons.check),
        ],
      ),
    );
    return PopupMenuButton<CellLook Function(CellLook)>(
      icon: Icon(switch (look.align) {
        CellAlign.center => Icons.format_align_center,
        CellAlign.right => Icons.format_align_right,
        _ => Icons.format_align_left,
      }),
      tooltip: context.t('reports.sheet_align'),
      enabled: onLook != null,
      onSelected: (change) => onLook?.call(change),
      itemBuilder: (context) => [
        for (final (icon, key, align) in [
          (Icons.format_clear, 'reports.sheet_align_auto', null),
          (Icons.format_align_left, 'reports.sheet_align_left', CellAlign.left),
          (
            Icons.format_align_center,
            'reports.sheet_align_center',
            CellAlign.center,
          ),
          (
            Icons.format_align_right,
            'reports.sheet_align_right',
            CellAlign.right,
          ),
        ])
          item(
            icon,
            key,
            (look) => look.copyWith(align: () => align),
            isOn: look.align == align,
          ),
        const PopupMenuDivider(),
        for (final (icon, key, vertical) in [
          (
            Icons.vertical_align_top,
            'reports.sheet_align_top',
            CellVertical.top,
          ),
          (
            Icons.vertical_align_center,
            'reports.sheet_align_middle',
            CellVertical.center,
          ),
          (
            Icons.vertical_align_bottom,
            'reports.sheet_align_bottom',
            CellVertical.bottom,
          ),
        ])
          item(
            icon,
            key,
            (look) => look.copyWith(vertical: vertical),
            isOn: look.vertical == vertical,
          ),
      ],
    );
  }

  static Widget _button(
    BuildContext context,
    IconData icon,
    String key,
    VoidCallback? onPressed, {
    bool? isOn,
  }) => IconButton(
    icon: Icon(icon),
    tooltip: context.t(key),
    isSelected: isOn,
    onPressed: onPressed,
  );

  static Widget _text(
    BuildContext context,
    String text,
    String key,
    VoidCallback? onPressed,
  ) => IconButton(
    icon: Text(text),
    tooltip: context.t(key),
    onPressed: onPressed,
  );
}
