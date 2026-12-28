import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/office_colors.dart';
import 'package:bookserver/ui/reports/office_toolbar.dart';
import 'package:bookserver/ui/reports/word_table_panel.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The formats of a Word document, for the selection of [editor].
class WordToolbar extends StatelessWidget {
  const WordToolbar({
    super.key,
    required this.editor,
    required this.focus,
    this.onTable,
  });

  final WordController editor;
  final FocusNode focus;

  /// Puts a table of so many rows and columns into the text; null where none can stand.
  final void Function(int rows, int columns)? onTable;

  /// Fonts most Office programs have.
  static const _fonts = [
    'Arial',
    'Calibri',
    'Courier New',
    'Georgia',
    'Times New Roman',
    'Verdana',
  ];

  static const _aligns = {
    WordAlign.left: (Icons.format_align_left, 'reports.sheet_align_left'),
    WordAlign.center: (Icons.format_align_center, 'reports.sheet_align_center'),
    WordAlign.right: (Icons.format_align_right, 'reports.sheet_align_right'),
    WordAlign.justify: (
      Icons.format_align_justify,
      'reports.word_align_justify',
    ),
  };

  static String _nameOf(BuildContext context, WordStyle style) {
    if (style.isDefault) {
      return context.t('reports.word_text');
    }
    if (style.heading case final level?) {
      return context.t('reports.word_heading', {'level': level});
    }
    return switch (style.name.toLowerCase()) {
      'title' => context.t('reports.word_title'),
      'subtitle' => context.t('reports.word_subtitle'),
      'quote' => context.t('reports.word_quote'),
      _ => style.name,
    };
  }

  @override
  Widget build(BuildContext context) => OfficeToolbar(
    editor: editor,
    focus: focus,
    isWord: true,
    styles: ListenableBuilder(
      listenable: editor,
      builder: (context, _) => Row(
        children: [
          _menu<WordStyle>(
            context,
            tooltipKey: 'reports.word_style',
            now: _nameOf(context, editor.style),
            choices: editor.styles.all,
            isChosen: (style) => style.id == editor.style.id,
            nameOf: (style) => _nameOf(context, style),
            onChosen: editor.setStyle,
          ),
          _menu<String>(
            context,
            tooltipKey: 'reports.word_font',
            now: editor.look.font ?? '–',
            choices: _offered,
            isChosen: (font) => font == editor.look.font,
            nameOf: (font) => font,
            onChosen: editor.setFont,
          ),
          _menu<double>(
            context,
            tooltipKey: 'reports.sheet_size',
            now: switch (editor.look.halfPoints) {
              final size? => writtenSize(size / 2),
              null => '–',
            },
            choices: officeSizes,
            isChosen: (size) => size * 2 == editor.look.halfPoints,
            nameOf: writtenSize,
            onChosen: (size) => editor.setHalfPoints((size * 2).round()),
          ),
        ],
      ),
    ),
    looks: [
      if (onTable case final onTable?) NewTableButton(onChosen: onTable),
      ListenableBuilder(
        listenable: editor,
        builder: (context, _) => Row(
          children: [
            OfficeColorButton(
              icon: Icons.format_color_text,
              tooltipKey: 'reports.sheet_color',
              now: _shown(editor.look.color),
              onChosen: _then(editor.setColor),
            ),
            OfficeColorButton(
              icon: Icons.border_color,
              tooltipKey: 'reports.word_highlight',
              now: _shown(editor.look.highlight),
              onChosen: _then(editor.setHighlight),
            ),
            for (final MapEntry(key: align, value: (icon, key))
                in _aligns.entries)
              OfficeButton(
                icon: icon,
                tooltipKey: key,
                focus: focus,
                onPressed: () => editor.setAlign(align),
                isOn: editor.align == align,
              ),
          ],
        ),
      ),
    ],
  );

  static int? _shown(int? color) => color == WordLook.plain ? null : color;

  /// [change], after which the text has the focus again.
  ValueChanged<T> _then<T>(ValueChanged<T> change) => (value) {
    change(value);
    focus.requestFocus();
  };

  /// The document's fonts and the common ones, by name.
  List<String> get _offered => {
    ..._fonts,
    for (final style in editor.styles.all) ?style.look.font,
    for (final line in editorLines(editor.document)) ...[
      ..._fontsIn(line.spans),
      if (line.between case final WordTable table)
        for (final cell in table.cells)
          for (final block in cell.blocks)
            if (block case WordParagraph(:final spans)) ..._fontsIn(spans),
    ],
  }.toList()..sort();

  static Iterable<String> _fontsIn(List<WordSpan> spans) =>
      spans.whereType<WordText>().map((text) => text.font).nonNulls;

  Widget _menu<T>(
    BuildContext context, {
    required String tooltipKey,
    required String now,
    required List<T> choices,
    required bool Function(T) isChosen,
    required String Function(T) nameOf,
    required ValueChanged<T> onChosen,
  }) => PopupMenuButton<T>(
    tooltip: context.t(tooltipKey),
    onSelected: _then(onChosen),
    itemBuilder: (_) => [
      for (final choice in choices)
        CheckedPopupMenuItem(
          value: choice,
          checked: isChosen(choice),
          child: Text(nameOf(choice)),
        ),
    ],
    child: Padding(
      padding: const EdgeInsets.all(Spacing.small),
      child: Row(children: [Text(now), const Icon(Icons.arrow_drop_down)]),
    ),
  );
}
