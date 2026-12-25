import 'dart:async';

import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/document_frame.dart';
import 'package:bookserver/ui/reports/word_kept.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:fleather/fleather.dart';
import 'package:material_ui/material_ui.dart';

/// A Word document to write in. The document's frame says when it is saved.
class WordScreen extends DocumentScreen {
  const WordScreen({super.key, required super.reports, required super.report});

  @override
  State<WordScreen> createState() => _WordScreenState();
}

class _WordScreenState extends DocumentScreenState<WordScreen, WordDocument> {
  final _focus = FocusNode();
  final _scroll = ScrollController();

  /// Null until the document is open.
  WordController? _editor;
  StreamSubscription<ParchmentChange>? _edits;

  @override
  void dispose() {
    unawaited(_edits?.cancel());
    _editor?.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Future<WordDocument> fetch() => widget.reports.document(widget.report.id);

  @override
  void show(WordDocument document) => _edit(document.blocks);

  /// Shows [blocks] in a new editor; the old one's undo steps no longer fit the document.
  void _edit(List<WordBlock> blocks) {
    unawaited(_edits?.cancel());
    final old = _editor;
    final editor = _editor = WordController(blocks);
    _edits = editor.document.changes.listen((_) => markUnsaved(true));
    if (old != null) {
      final end = editor.document.length - 1;
      editor.updateSelection(
        TextSelection.collapsed(
          offset: old.selection.extentOffset.clamp(0, end),
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  @override
  Future<(WordDocument, VoidCallback)> store(WordDocument document) async {
    final editor = _editor!;
    final blocks = fromEditor(editor.document);
    final saved = await widget.reports.saveDocument(
      widget.report.id,
      basedOn: document.revision,
      blocks: blocks,
    );
    return (
      saved,
      () {
        if (!keepsAll(blocks, document.blocks)) {
          _edit(renumbered(fromEditor(editor.document), blocks));
        }
      },
    );
  }

  @override
  Widget buildContent(
    BuildContext context,
    WordDocument document, {
    required bool canEdit,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (canEdit) _Toolbar(editor: _editor!, focus: _focus),
      Expanded(child: _text(context, _editor!, readOnly: !canEdit)),
    ],
  );

  Widget _text(
    BuildContext context,
    WordController editor, {
    required bool readOnly,
  }) => SafeArea(
    top: false,
    child: FleatherEditor(
      key: ObjectKey(editor),
      controller: editor,
      focusNode: _focus,
      scrollController: _scroll,
      readOnly: readOnly,
      showCursor: !readOnly,
      expands: true,
      maxContentWidth: Widths.reading,
      padding: const EdgeInsets.all(Spacing.medium),
      embedBuilder: (context, node) => switch (keptIn(node.value)) {
        final kept? => WordKeptView(kept: kept, inline: node.value.inline),
        null => const SizedBox.shrink(),
      },
    ),
  );
}

/// What a Word document is formatted with, for the selection of [editor].
class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.editor, required this.focus});

  final WordController editor;
  final FocusNode focus;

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
            _styles(context),
            for (final (icon, key, attribute) in [
              (Icons.format_bold, 'reports.word_bold', ParchmentAttribute.bold),
              (
                Icons.format_italic,
                'reports.word_italic',
                ParchmentAttribute.italic,
              ),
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
              editor.inList && editor.level > 0
                  ? () => editor.indent(-1)
                  : null,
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

  Widget _styles(BuildContext context) {
    String nameOf(int level) => level == 0
        ? context.t('reports.word_text')
        : context.t('reports.word_heading', {'level': level});
    return PopupMenuButton<int>(
      tooltip: context.t('reports.word_style'),
      onSelected: (level) {
        editor.setHeading(level == 0 ? null : level);
        focus.requestFocus();
      },
      itemBuilder: (_) => [
        for (var level = 0; level <= 6; level++)
          PopupMenuItem(value: level, child: Text(nameOf(level))),
      ],
      child: Padding(
        padding: const EdgeInsets.all(Spacing.small),
        child: Row(
          children: [
            Text(nameOf(editor.heading ?? 0)),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }
}
