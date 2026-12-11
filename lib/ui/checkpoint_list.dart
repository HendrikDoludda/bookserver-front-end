import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A checkpoint in a series' story order, and whether it is a sub-arc, shown beneath its arc.
typedef StoryEntry = ({Checkpoint checkpoint, bool sub});

/// [checkpoints], in the order the server lists them, as a series' story runs: each arc followed by
/// its sub-arcs, also one that starts before it. A checkpoint whose arc isn't among them, or is a
/// sub-arc itself, counts as an arc.
List<StoryEntry> storyOrder(List<Checkpoint> checkpoints) {
  final arcs = {
    for (final checkpoint in checkpoints)
      if (checkpoint.parentId == null) checkpoint.id,
  };
  bool isSub(Checkpoint checkpoint) => arcs.contains(checkpoint.parentId);
  return [
    for (final arc in checkpoints)
      if (!isSub(arc)) ...[
        (checkpoint: arc, sub: false),
        for (final sub in checkpoints)
          if (isSub(sub) && sub.parentId == arc.id)
            (checkpoint: sub, sub: true),
      ],
  ];
}

/// What an admin does in the Checkpoints tab: adds a checkpoint, edits one, removes one.
typedef CheckpointActions = ({
  VoidCallback add,
  ValueChanged<Checkpoint> edit,
  ValueChanged<Checkpoint> remove,
});

/// A series' checkpoints as a sliver, in story order ([storyOrder]): each with its volume — and
/// page, but for a flowing EPUB's — its name and its description, opened at its place by a tap
/// through [onOpen]. [volumes] holds the series' books by id; a checkpoint in none of them is left
/// out. With [actions], for an admin, Add checkpoint sits above them and each has Edit and Remove.
class CheckpointList extends StatelessWidget {
  const CheckpointList({
    super.key,
    required this.checkpoints,
    required this.volumes,
    required this.onOpen,
    this.actions,
  });

  final List<Checkpoint> checkpoints;
  final Map<int, Book> volumes;
  final void Function(Book volume, Checkpoint checkpoint) onOpen;
  final CheckpointActions? actions;

  @override
  Widget build(BuildContext context) {
    final actions = this.actions;
    final entries = storyOrder([
      for (final checkpoint in checkpoints)
        if (volumes.containsKey(checkpoint.bookId)) checkpoint,
    ]);
    final add = actions == null
        ? null
        : Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: actions.add,
              icon: const Icon(Icons.add),
              label: Text(context.t('browse.checkpoint_add')),
            ),
          );
    if (entries.isEmpty) {
      return SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.small,
          children: [?add, Text(context.t('browse.checkpoints_none'))],
        ),
      );
    }
    final before = add == null ? 0 : 1;
    return SliverConstrainedCrossAxis(
      maxExtent: Widths.reading,
      sliver: SliverList.builder(
        itemCount: before + entries.length,
        itemBuilder: (context, index) {
          if (index < before) {
            return add;
          }
          final (:checkpoint, :sub) = entries[index - before];
          final volume = volumes[checkpoint.bookId]!;
          return _Entry(
            checkpoint: checkpoint,
            volume: volume,
            sub: sub,
            onTap: () => onOpen(volume, checkpoint),
            actions: actions,
          );
        },
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({
    required this.checkpoint,
    required this.volume,
    required this.sub,
    required this.onTap,
    required this.actions,
  });

  final Checkpoint checkpoint;
  final Book volume;
  final bool sub;
  final VoidCallback onTap;
  final CheckpointActions? actions;

  @override
  Widget build(BuildContext context) {
    final name = bookName(context, volume);
    // A flowing EPUB's place is a block, whose page differs with the window and the text size.
    final place = checkpoint.total == null
        ? context.t('browse.checkpoint_place', {
            'volume': name,
            'page': context.number(checkpoint.position + 1),
          })
        : name;
    final description = checkpoint.description;
    final actions = this.actions;
    return ListTile(
      contentPadding: EdgeInsetsDirectional.only(
        start: sub ? Spacing.large : 0,
      ),
      leading: Icon(sub ? Icons.subdirectory_arrow_right : Icons.flag_outlined),
      title: Text(checkpoint.name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(place), if (description != null) Text(description)],
      ),
      isThreeLine: description != null,
      onTap: onTap,
      trailing: actions == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  tooltip: context.t('browse.checkpoint_edit'),
                  onPressed: () => actions.edit(checkpoint),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: context.t('manage.remove'),
                  onPressed: () => actions.remove(checkpoint),
                ),
              ],
            ),
    );
  }
}
