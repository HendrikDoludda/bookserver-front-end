import 'dart:async';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The server's limits for a checkpoint's name and description, in Unicode code points.
const _longestName = 200;
const _longestDescription = 300;

/// What a checkpoint dialog leaves: the volume chosen and the page typed, counted from 0, where it
/// asked for them; the name, the description — null for none — and the arc chosen, null for none.
typedef CheckpointFields = ({
  Book? volume,
  int? page,
  String name,
  String? description,
  int? arcId,
});

/// Asks under [title] for a checkpoint's place, name, description and arc, and saves them through
/// [save]. The place is a volume from [volumes] — when there are any, [volume] chosen first — and
/// a page in it, numbered as the readers number pages, starting at [page]; without a [page], the
/// line [at] says where it goes instead, if anything. The arc is one of [arcs] or none, [arcId]
/// chosen first, and can't be changed while it [keepsArc]. What can't be saved says so under its
/// field; a refusal says why and keeps what was typed.
Future<void> showCheckpointDialog(
  BuildContext context, {
  required String title,
  required List<Checkpoint> arcs,
  required Future<void> Function(CheckpointFields fields) save,
  List<Book> volumes = const [],
  Book? volume,
  int? page,
  String? at,
  String name = '',
  String? description,
  int? arcId,
  bool keepsArc = false,
}) => showDialog<void>(
  context: context,
  builder: (context) => _CheckpointDialog(
    title: title,
    arcs: arcs,
    save: save,
    volumes: volumes,
    volume: volume,
    page: page,
    at: at,
    name: name,
    description: description,
    arcId: arcId,
    keepsArc: keepsArc,
  ),
);

class _CheckpointDialog extends StatefulWidget {
  const _CheckpointDialog({
    required this.title,
    required this.arcs,
    required this.save,
    required this.volumes,
    required this.volume,
    required this.page,
    required this.at,
    required this.name,
    required this.description,
    required this.arcId,
    required this.keepsArc,
  });

  final String title;
  final List<Checkpoint> arcs;
  final Future<void> Function(CheckpointFields fields) save;
  final List<Book> volumes;
  final Book? volume;
  final int? page;
  final String? at;
  final String name;
  final String? description;
  final int? arcId;
  final bool keepsArc;

  @override
  State<_CheckpointDialog> createState() => _CheckpointDialogState();
}

class _CheckpointDialogState extends State<_CheckpointDialog> {
  late var _volume = widget.volume;
  late final _page = TextEditingController(
    text: switch (widget.page) {
      final page? => '${page + 1}',
      null => '',
    },
  );
  late final _name = TextEditingController(text: widget.name);
  late final _description = TextEditingController(
    text: widget.description ?? '',
  );
  late var _arcId = widget.arcId;
  String? _pageError;
  String? _nameError;
  String? _descriptionError;
  String? _refusal;
  var _saving = false;

  @override
  void dispose() {
    _page.dispose();
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final asksPage = widget.page != null;
    final page = int.tryParse(_page.text.trim());
    final count = _volume?.pageCount;
    final name = _name.text.trim();
    final description = _description.text.trim();
    final pageFits =
        !asksPage ||
        (page != null && page >= 1 && (count == null || page <= count));
    final nameFits = name.isNotEmpty && name.runes.length <= _longestName;
    final descriptionFits = description.runes.length <= _longestDescription;
    setState(() {
      _pageError = pageFits
          ? null
          : context.t('errors.invalid_checkpoint_position');
      _nameError = nameFits ? null : context.t('errors.invalid_name');
      _descriptionError = descriptionFits
          ? null
          : context.t('errors.invalid_checkpoint_description');
      _refusal = null;
    });
    if (!pageFits || !nameFits || !descriptionFits) {
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.save((
        volume: _volume,
        page: asksPage ? page! - 1 : null,
        name: name,
        description: description.isEmpty ? null : description,
        arcId: _arcId,
      ));
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _refusal = context.t(errorTextKey(error, CatalogScope.of(context)));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final at = widget.at;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.medium,
          children: [
            if (widget.volumes.isNotEmpty)
              DropdownButtonFormField<Book>(
                initialValue: _volume,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: context.t('browse.checkpoint_book'),
                ),
                items: [
                  for (final volume in widget.volumes)
                    DropdownMenuItem(
                      value: volume,
                      child: Text(
                        bookName(context, volume),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (volume) => setState(() => _volume = volume),
              ),
            if (widget.page != null)
              TextField(
                controller: _page,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: context.t('browse.checkpoint_page'),
                  errorText: _pageError,
                ),
              )
            else if (at != null)
              Text(at),
            TextField(
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: context.t('browse.checkpoint_name'),
                errorText: _nameError,
              ),
            ),
            TextField(
              controller: _description,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(
                labelText: context.t('browse.checkpoint_description'),
                errorText: _descriptionError,
              ),
            ),
            DropdownButtonFormField<int?>(
              initialValue: _arcId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.t('browse.checkpoint_arc'),
                helperText: widget.keepsArc
                    ? context.t('browse.checkpoint_arc_kept')
                    : null,
                helperMaxLines: 3,
              ),
              items: [
                DropdownMenuItem(
                  value: null,
                  child: Text(context.t('browse.checkpoint_arc_none')),
                ),
                for (final arc in widget.arcs)
                  DropdownMenuItem(
                    value: arc.id,
                    child: Text(arc.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: widget.keepsArc
                  ? null
                  : (arcId) => setState(() => _arcId = arcId),
            ),
            if (_refusal case final refusal?)
              Text(
                refusal,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t('manage.cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : () => unawaited(_submit()),
          child: Text(context.t('manage.save')),
        ),
      ],
    );
  }
}

/// Asks whether to remove [checkpoint], naming [subArcs], which go with it; true once the admin
/// says yes.
Future<bool> confirmCheckpointRemoval(
  BuildContext context,
  Checkpoint checkpoint,
  List<Checkpoint> subArcs,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          context.t('browse.checkpoint_remove_question', {
            'name': checkpoint.name,
          }),
        ),
        content: subArcs.isEmpty
            ? null
            : Text(
                context.t('browse.checkpoint_remove_sub_arcs', {
                  'names': subArcs.map((arc) => arc.name).join(', '),
                }),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.t('manage.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.t('manage.remove')),
          ),
        ],
      ),
    ) ??
    false;
