import 'dart:async';

import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/ui/reports/document_frame.dart';
import 'package:bookserver/ui/reports/word_looks.dart';
import 'package:bookserver/ui/reports/word_kept.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/reports/word_toolbar.dart';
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
  void show(WordDocument document) => _edit(document.blocks, document.styles);

  /// Shows [blocks] in a new editor; the old one's undo steps no longer fit the document.
  void _edit(List<WordBlock> blocks, WordStyles styles) {
    unawaited(_edits?.cancel());
    final old = _editor;
    final editor = _editor = WordController(blocks, styles);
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
    final blocks = fromEditor(editor.document, editor.styles);
    final saved = await widget.reports.saveDocument(
      widget.report.id,
      basedOn: document.revision,
      blocks: blocks,
    );
    return (
      saved,
      () {
        if (!keepsAll(blocks, document.blocks)) {
          _edit(
            renumbered(fromEditor(editor.document, editor.styles), blocks),
            saved.styles,
          );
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
      if (canEdit) WordToolbar(editor: _editor!, focus: _focus),
      Expanded(child: _text(context, _editor!, readOnly: !canEdit)),
    ],
  );

  Widget _text(
    BuildContext context,
    WordController editor, {
    required bool readOnly,
  }) => SafeArea(
    top: false,
    child: WordLooks(
      styles: editor.styles,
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
    ),
  );
}
