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
    this.lists = false,
  });

  final OfficeTextController editor;
  final FocusNode focus;

  /// Chooses among the text's styles.
  final Widget? styles;

  /// Whether a paragraph can be made a list's.
  final bool lists;

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
    child: ListenableBuilder(
      listenable: editor,
      builder: (context, _) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Spacing.small),
        child: Row(
          children: [
            _button(
              context,
              Icons.undo,
              'reports.word_undo',
              editor.canUndo ? editor.undo : null,
            ),
            _button(
              context,
              Icons.redo,
              'reports.word_redo',
              editor.canRedo ? editor.redo : null,
            ),
            ?styles,
            for (final (icon, key, attribute) in [
              (Icons.format_bold, 'reports.word_bold', ParchmentAttribute.bold),
              (
                Icons.format_italic,
                'reports.word_italic',
                ParchmentAttribute.italic,
              ),
              if (lists) ...[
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
              _button(
                context,
                icon,
                key,
                () => editor.toggle(attribute),
                isOn: editor.isOn(attribute),
              ),
            _button(
              context,
              Icons.format_indent_decrease,
              'reports.word_outdent',
              editor.canOutdent ? () => editor.indent(-1) : null,
            ),
            _button(
              context,
              Icons.format_indent_increase,
              'reports.word_indent',
              editor.canIndent ? () => editor.indent(1) : null,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _button(
    BuildContext context,
    IconData icon,
    String key,
    VoidCallback? onPressed, {
    bool? isOn,
  }) => IconButton(
    icon: Icon(icon),
    tooltip: context.t(key),
    isSelected: isOn,
    onPressed: onPressed == null
        ? null
        : () {
            onPressed();
            focus.requestFocus();
          },
  );
}
