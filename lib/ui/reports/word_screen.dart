import 'dart:async';

import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/document_frame.dart';
import 'package:bookserver/ui/reports/office_toolbar.dart';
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
      if (canEdit) _toolbar(_editor!),
      Expanded(child: _text(context, _editor!, readOnly: !canEdit)),
    ],
  );

  Widget _toolbar(WordController editor) => OfficeToolbar(
    editor: editor,
    focus: _focus,
    lists: true,
    styles: _Styles(editor: editor, focus: _focus),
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

/// Chooses between plain text and the headings, for the selection of [editor].
class _Styles extends StatelessWidget {
  const _Styles({required this.editor, required this.focus});

  final WordController editor;
  final FocusNode focus;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: editor, builder: _build);

  Widget _build(BuildContext context, Widget? _) {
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
