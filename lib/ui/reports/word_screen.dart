import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/reports/report_actions.dart';
import 'package:bookserver/ui/reports/word_kept.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:fleather/fleather.dart';
import 'package:material_ui/material_ui.dart';

/// A Word document to write in, saved into its file by Save alone: until then its changes are only
/// on the screen, and leaving asks first. The menu holds Rename and Delete for who may.
class WordScreen extends StatefulWidget {
  const WordScreen({super.key, required this.reports, required this.report});

  final ReportsController reports;
  final ReportSummary report;

  @override
  State<WordScreen> createState() => _WordScreenState();
}

enum _Entry { rename, delete }

class _WordScreenState extends State<WordScreen> {
  final _focus = FocusNode();
  final _scroll = ScrollController();
  late var _summary = widget.report;

  /// Null until the document is open, as is [_editor].
  WordDocument? _document;
  WordController? _editor;
  StreamSubscription<ParchmentChange>? _edits;

  /// Why it couldn't be opened.
  Exception? _failure;

  /// Why the last save failed.
  Exception? _problem;
  var _unsaved = false;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    unawaited(_edits?.cancel());
    _editor?.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() => _failure = null);
    try {
      final document = await widget.reports.document(widget.report.id);
      if (mounted) {
        setState(() {
          _document = document;
          _summary = document.summary;
          _problem = null;
          _unsaved = false;
          _edit(document.blocks);
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          // With a text on the screen, that stays.
          if (_document == null) {
            _failure = error;
          } else {
            _problem = error;
          }
        });
      }
    }
  }

  /// Shows [blocks] in a new editor; the old one's undo steps no longer fit the document.
  void _edit(List<WordBlock> blocks) {
    unawaited(_edits?.cancel());
    final old = _editor;
    final editor = _editor = WordController(blocks);
    _edits = editor.document.changes.listen((_) {
      if (!_unsaved) {
        setState(() => _unsaved = true);
      }
    });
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

  Future<void> _save() async {
    final (document, editor) = (_document!, _editor!);
    final blocks = fromEditor(editor.document);
    setState(() {
      _saving = true;
      _unsaved = false;
      _problem = null;
    });
    try {
      final saved = await widget.reports.saveDocument(
        widget.report.id,
        basedOn: document.revision,
        blocks: blocks,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _document = saved;
        _summary = saved.summary;
        if (!keepsAll(blocks, document.blocks)) {
          _edit(renumbered(fromEditor(editor.document), blocks));
        }
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _problem = error;
          _unsaved = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _reload() async {
    if (!_unsaved ||
        await confirmDelete(
          context,
          titleKey: 'reports.reload_question',
          explanationKey: 'reports.reload_explanation',
          confirmKey: 'reports.reload',
        )) {
      await _open();
    }
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    if (await confirmDelete(
          context,
          titleKey: 'reports.leave_question',
          explanationKey: 'reports.leave_explanation',
          confirmKey: 'reports.leave',
        ) &&
        mounted) {
      navigator.pop();
    }
  }

  Future<void> _choose(_Entry entry) async {
    switch (entry) {
      case _Entry.rename:
        final renamed = await renameReport(context, widget.reports, _summary);
        if (renamed != null && mounted) {
          setState(() => _summary = renamed);
        }
      case _Entry.delete:
        await deleteReport(context, widget.reports, _summary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (document, editor) = (_document, _editor);
    final canSave = document != null && document.readOnly == null;
    return PopScope(
      canPop: !_unsaved && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_leave());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_summary.title),
          actions: [
            if (canSave)
              TextButton(
                onPressed: _unsaved && !_saving
                    ? () => unawaited(_save())
                    : null,
                child: Text(context.t('reports.save')),
              ),
            // As the list just had it.
            if (document != null && widget.report.canManage)
              PopupMenuButton<_Entry>(
                tooltip: context.t('player.more'),
                onSelected: (entry) => unawaited(_choose(entry)),
                itemBuilder: (context) => [
                  for (final (entry, key) in const [
                    (_Entry.rename, 'reports.rename'),
                    (_Entry.delete, 'reports.delete'),
                  ])
                    PopupMenuItem(value: entry, child: Text(context.t(key))),
                ],
              ),
          ],
        ),
        body: switch ((document, editor, _failure)) {
          (final document?, final editor?, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _status(context, document),
              if (canSave) _Toolbar(editor: editor, focus: _focus),
              Expanded(child: _text(context, editor, readOnly: !canSave)),
            ],
          ),
          (_, _, final failure?) => Notice(
            text: context.t(errorTextKey(failure, CatalogScope.of(context))),
            color: Theme.of(context).colorScheme.error,
            action: FilledButton.tonal(
              onPressed: () => unawaited(_open()),
              child: Text(context.t('browse.reload')),
            ),
          ),
          _ => const Align(
            alignment: Alignment.topCenter,
            child: LinearProgressIndicator(),
          ),
        },
      ),
    );
  }

  Widget _status(BuildContext context, WordDocument document) {
    final theme = Theme.of(context);
    final problem = _problem;
    final changed = problem is ApiException && problem.key == 'report_changed';
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Spacing.medium,
        vertical: Spacing.small,
      ),
      child: Column(
        spacing: Spacing.small,
        children: [
          Text(
            context.t(switch (document.readOnly) {
              WordReadOnly.signed => 'reports.read_only_signed',
              WordReadOnly.protected => 'reports.read_only_protected',
              WordReadOnly.strict => 'reports.read_only_strict',
              null when _saving => 'reports.saving',
              null when problem != null => errorTextKey(
                problem,
                CatalogScope.of(context),
              ),
              null when _unsaved => 'reports.unsaved',
              null => 'reports.saved',
            }),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: problem == null || _saving
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.colorScheme.error,
            ),
          ),
          if (changed)
            FilledButton.tonal(
              onPressed: () => unawaited(_reload()),
              child: Text(context.t('reports.reload')),
            ),
        ],
      ),
    );
  }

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
