import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/music/music_names.dart';
import 'package:material_ui/material_ui.dart';

/// A track in a list: [leading] — its number on its album, its cover elsewhere — its title, its
/// artists unless [withArtists] is false, and its length; marked while it [playing]. A tap runs
/// [onTap]; the button at its end and a long press run [onMore], given the context to open a menu
/// over — or the row ends in [action] instead.
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.track,
    required this.onTap,
    this.leading,
    this.playing = false,
    this.withArtists = true,
    this.onMore,
    this.action,
  });

  final MusicTrack track;
  final VoidCallback? onTap;
  final Widget? leading;
  final bool playing;
  final bool withArtists;
  final void Function(BuildContext anchor)? onMore;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final onMore = this.onMore;
    final length = track.durationMs;
    return ListTile(
      leading: leading,
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: withArtists
          ? Text(
              trackArtistNames(context, track),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      selected: playing,
      onTap: onTap,
      onLongPress: onMore == null ? null : () => onMore(context),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (length != null)
            Text(durationText(Duration(milliseconds: length))),
          ?action,
          if (onMore != null)
            Builder(
              builder: (button) => IconButton(
                icon: const Icon(Icons.more_vert),
                tooltip: context.t('player.more'),
                onPressed: () => onMore(button),
              ),
            ),
        ],
      ),
    );
  }
}
