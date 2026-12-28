import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:fleather/fleather.dart';
import 'package:material_ui/material_ui.dart';

/// The formats an Office file's text is edited with, for the selection of [editor].
class OfficeToolbar extends StatelessWidget {
  const OfficeToolbar({
    super.key,
    required this.editor,
    required this.focus,
    this.styles,
    this.isWord = false,
    this.looks = const [],
  });

  final OfficeTextController editor;
  final FocusNode focus;

  /// Chooses among the text's styles.
  final Widget? styles;

  /// Whether it is a Word document's, whose text can be underlined, struck through and listed.
  final bool isWord;

  /// What else changes the look of the text and its paragraphs.
  final List<Widget> looks;

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: ListenableBuilder(
      listenable: editor,
      builder: (context, _) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Spacing.small),
        child: Row(
          children: [
            OfficeButton(
              icon: Icons.undo,
              tooltipKey: 'reports.word_undo',
              focus: focus,
              onPressed: editor.canUndo ? editor.undo : null,
            ),
            OfficeButton(
              icon: Icons.redo,
              tooltipKey: 'reports.word_redo',
              focus: focus,
              onPressed: editor.canRedo ? editor.redo : null,
            ),
            ?styles,
            for (final (icon, key, attribute) in [
              (Icons.format_bold, 'reports.word_bold', ParchmentAttribute.bold),
              (
                Icons.format_italic,
                'reports.word_italic',
                ParchmentAttribute.italic,
              ),
              if (isWord) ...[
                (
                  Icons.format_underlined,
                  'reports.sheet_underline',
                  ParchmentAttribute.underline,
                ),
                (
                  Icons.format_strikethrough,
                  'reports.sheet_strikethrough',
                  ParchmentAttribute.strikethrough,
                ),
              ],
            ])
              OfficeButton(
                icon: icon,
                tooltipKey: key,
                focus: focus,
                onPressed: () => editor.toggle(attribute),
                isOn: editor.isOn(attribute),
              ),
            ...looks,
            for (final (icon, key, attribute) in [
              if (isWord) ...[
                (
                  Icons.format_list_bulleted,
                  'reports.word_bullets',
                  ParchmentAttribute.ul,
                ),
                (
                  Icons.format_list_numbered,
                  'reports.word_numbers',
                  ParchmentAttribute.ol,
                ),
              ],
            ])
              OfficeButton(
                icon: icon,
                tooltipKey: key,
                focus: focus,
                onPressed: () => editor.toggle(attribute),
                isOn: editor.isOn(attribute),
              ),
            OfficeButton(
              icon: Icons.format_indent_decrease,
              tooltipKey: 'reports.word_outdent',
              focus: focus,
              onPressed: editor.canOutdent ? () => editor.indent(-1) : null,
            ),
            OfficeButton(
              icon: Icons.format_indent_increase,
              tooltipKey: 'reports.word_indent',
              focus: focus,
              onPressed: editor.canIndent ? () => editor.indent(1) : null,
            ),
          ],
        ),
      ),
    ),
  );
}

/// A button of the toolbar; the text keeps the focus.
class OfficeButton extends StatelessWidget {
  const OfficeButton({
    super.key,
    required this.icon,
    required this.tooltipKey,
    required this.focus,
    required this.onPressed,
    this.isOn,
  });

  final IconData icon;
  final String tooltipKey;
  final FocusNode focus;
  final VoidCallback? onPressed;
  final bool? isOn;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Icon(icon),
    tooltip: context.t(tooltipKey),
    isSelected: isOn,
    onPressed: onPressed == null
        ? null
        : () {
            onPressed!();
            focus.requestFocus();
          },
  );
}

/// The font sizes offered, in points.
const officeSizes = <double>[
  8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72, //
];

/// [size] without a needless `.0`.
String writtenSize(double size) =>
    size == size.roundToDouble() ? '${size.toInt()}' : '$size';
