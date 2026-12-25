import 'dart:async';

import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/presentation_edits.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/document_frame.dart';
import 'package:bookserver/ui/reports/office_toolbar.dart';
import 'package:bookserver/ui/reports/slide_text.dart';
import 'package:bookserver/ui/reports/slide_view.dart';
import 'package:bookserver/ui/reports/word_kept.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/server_image.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:fleather/fleather.dart';
import 'package:material_ui/material_ui.dart';

/// How much of the height the panel takes where it stands below the slides.
const _panelShare = 0.55;

/// A PowerPoint file, its slides one below the other. A text that is tapped is edited in a panel
/// beside or below them.
class SlideScreen extends DocumentScreen {
  const SlideScreen({super.key, required super.reports, required super.report});

  @override
  State<SlideScreen> createState() => _SlideScreenState();
}

class _SlideScreenState extends DocumentScreenState<SlideScreen, Presentation> {
  final _focus = FocusNode();
  final _textScroll = ScrollController();

  /// Null until the presentation is open.
  PresentationEdits? _edits;

  /// The text in the panel; null while that is closed, as is [_editor].
  TextPlace? _open;
  SlideTextController? _editor;
  StreamSubscription<ParchmentChange>? _typing;

  /// The slide whose text is in the panel.
  final _openSlide = GlobalKey();

  @override
  void dispose() {
    unawaited(_typing?.cancel());
    _editor?.dispose();
    _edits?.dispose();
    _focus.dispose();
    _textScroll.dispose();
    super.dispose();
  }

  @override
  Future<Presentation> fetch() => widget.reports.presentation(widget.report.id);

  @override
  void show(Presentation document) {
    final old = _edits;
    _edits = PresentationEdits(document);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    final open = _open;
    _edit(open != null && _edits!.textAt(open) != null ? open : null);
  }

  /// Puts the text at [place] into the panel, or closes that for null.
  void _edit(TextPlace? place) {
    unawaited(_typing?.cancel());
    final old = _editor;
    _open = place;
    if (place == null) {
      _editor = null;
      _typing = null;
    } else {
      final editor = _editor = SlideTextController(_edits!.textAt(place)!);
      _typing = editor.document.changes.listen((_) {
        _edits!.change(place, slideParagraphs(editor.document));
        markUnsaved(_edits!.isNotEmpty);
      });
    }
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void _tap(TextPlace place) {
    if (place == _open) {
      _focus.requestFocus();
      return;
    }
    setState(() => _edit(place));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _focus.requestFocus();
      if (_openSlide.currentContext case final slide?) {
        // The panel has just taken a part of the slides' room.
        unawaited(
          Scrollable.ensureVisible(
            slide,
            duration: kThemeAnimationDuration,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          ),
        );
      }
    });
  }

  @override
  Future<(Presentation, VoidCallback)> store(Presentation document) async {
    final edits = _edits!;
    final sent = edits.send();
    final saved = await widget.reports.savePresentation(
      widget.report.id,
      basedOn: document.revision,
      changes: sent,
    );
    return (
      saved,
      () {
        final recounted = edits.saved(sent, saved);
        if (_open case final open?) {
          final isGone = edits.textAt(open) == null;
          if (isGone || recounted.contains(open)) {
            _edit(isGone ? null : open);
          }
        }
        markUnsaved(edits.isNotEmpty);
      },
    );
  }

  @override
  Widget buildContent(
    BuildContext context,
    Presentation document, {
    required bool canEdit,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final isBeside = constraints.maxWidth >= Breakpoints.sidebarBeside;
      final open = _open;
      return Flex(
        direction: isBeside ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _slides(context, document, canEdit: canEdit)),
          if (open != null)
            SizedBox(
              width: isBeside ? Widths.sidePanel : null,
              height: isBeside ? null : constraints.maxHeight * _panelShare,
              child: _panel(context, document, open, canEdit: canEdit),
            ),
        ],
      );
    },
  );

  Widget _slides(
    BuildContext context,
    Presentation document, {
    required bool canEdit,
  }) {
    if (document.slides.isEmpty) {
      return Center(child: Text(context.t('reports.slide_empty')));
    }
    return ListenableBuilder(
      listenable: _edits!,
      builder: (context, _) => ListView.builder(
        padding: const EdgeInsets.all(Spacing.medium),
        itemCount: document.slides.length,
        itemBuilder: (context, index) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Widths.slide),
            child: _slide(context, document, index, canEdit: canEdit),
          ),
        ),
      ),
    );
  }

  Widget _slide(
    BuildContext context,
    Presentation document,
    int index, {
    required bool canEdit,
  }) {
    final slide = document.slides[index];
    final theme = Theme.of(context);
    final open = _open;
    final name = context.t('reports.slide_name', {'number': index + 1});
    return Padding(
      key: open?.slide == index ? _openSlide : ValueKey(index),
      padding: const EdgeInsets.only(bottom: Spacing.large),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.small,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  slide.hidden
                      ? '$name (${context.t('reports.slide_hidden')})'
                      : name,
                  style: theme.textTheme.labelLarge,
                ),
              ),
              if (slide.notes?.number case final number?)
                TextButton.icon(
                  onPressed: () => _tap((slide: index, text: number)),
                  icon: const Icon(Icons.notes),
                  label: Text(context.t('reports.slide_notes')),
                ),
            ],
          ),
          DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: SlideView(
              slide: slide,
              size: Size(document.width, document.height),
              pictureOf: (number) => ServerImage(
                widget.reports.session,
                ReportsApi.picturePath(
                  widget.report.id,
                  number,
                  document.revision,
                ),
              ),
              shown: (text) => _edits!.shown(index, text),
              selected: open?.slide == index ? open?.text : null,
              onTap: canEdit
                  ? (number) => _tap((slide: index, text: number))
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel(
    BuildContext context,
    Presentation document,
    TextPlace open, {
    required bool canEdit,
  }) {
    final editor = _editor!;
    final theme = Theme.of(context);
    final isNotes = document.slides[open.slide].notes?.number == open.text;
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(start: Spacing.medium),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.t(
                      isNotes
                          ? 'reports.slide_notes_edit'
                          : 'reports.slide_edit',
                      {'number': open.slide + 1},
                    ),
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _edit(null)),
                  icon: const Icon(Icons.close),
                  tooltip: context.t('reports.slide_close'),
                ),
              ],
            ),
          ),
          if (canEdit) OfficeToolbar(editor: editor, focus: _focus),
          Expanded(
            child: SafeArea(
              top: false,
              child: FleatherEditor(
                key: ObjectKey(editor),
                controller: editor,
                focusNode: _focus,
                scrollController: _textScroll,
                readOnly: !canEdit,
                showCursor: canEdit,
                expands: true,
                padding: const EdgeInsets.all(Spacing.medium),
                embedBuilder: (context, node) => switch (keptIn(node.value)) {
                  final kept? => WordKeptView(
                    kept: kept,
                    inline: node.value.inline,
                  ),
                  null => const SizedBox.shrink(),
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
