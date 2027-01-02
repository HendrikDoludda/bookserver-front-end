import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/media/media_about.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The icon of an item of [kind] where it has no picture of its own.
IconData mediaItemIcon(MediaItemKind kind) => switch (kind) {
  MediaItemKind.movie => Icons.movie,
  MediaItemKind.show => Icons.tv,
  MediaItemKind.season => Icons.video_library,
  MediaItemKind.episode => Icons.ondemand_video,
  MediaItemKind.trailer => Icons.theaters,
};

/// A movie's, a show's or a season's card: its poster, its title, [detail] under it, how far the
/// user watched it, and [action] on the poster if given. An episode's has its wide still and its
/// show's title.
class MediaItemCard extends StatelessWidget {
  const MediaItemCard({
    super.key,
    required this.mediaServers,
    required this.recordId,
    required this.item,
    required this.onTap,
    this.detail,
    this.onLongPress,
    this.action,
  });

  final MediaServersController mediaServers;

  /// The account's record of the server [item] is on.
  final String recordId;
  final MediaItem item;
  final VoidCallback onTap;
  final String? detail;

  /// What a long press, or a secondary click, does: its menu.
  final VoidCallback? onLongPress;

  /// Its play button; null for none.
  final CardAction? action;

  @override
  Widget build(BuildContext context) {
    final aspectRatio = item.kind == MediaItemKind.episode
        ? Covers.videoAspectRatio
        : Covers.aspectRatio;
    return CoverCard(
      cover: MediaCover(
        mediaServers: mediaServers,
        recordId: recordId,
        path: item.image,
        icon: mediaItemIcon(item.kind),
        aspectRatio: aspectRatio,
      ),
      coverAspectRatio: aspectRatio,
      name: switch (item.showTitle) {
        final show? when item.kind == MediaItemKind.episode => show,
        _ => mediaTitle(context, item),
      },
      detail: detail,
      progress: item.progress,
      finished: item.played,
      finishedLabel: context.t('media.watched'),
      onTap: onTap,
      onLongPress: onLongPress,
      action: action,
    );
  }
}
