import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Plays the trailer of a movie or a show, or opens a menu of their names for several. Only for a
/// page whose [trailers] aren't empty.
class TrailerButton extends StatelessWidget {
  const TrailerButton({super.key, required this.place, required this.trailers});

  final MediaPlace place;
  final List<MediaItem> trailers;

  void _play(BuildContext context, MediaItem trailer) => unawaited(
    Navigator.of(context).push(
      FullScreenRoute<void>(
        builder: (_) => VideoPlayerScreen(
          mediaServers: place.mediaServers,
          record: place.record,
          details: MediaDetails(item: trailer),
          start: Duration.zero,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    const icon = Icon(Icons.theaters);
    final label = Text(context.t('media.trailer'));
    if (trailers case [final trailer]) {
      return OutlinedButton.icon(
        icon: icon,
        label: label,
        onPressed: () => _play(context, trailer),
      );
    }
    return MenuAnchor(
      menuChildren: [
        for (final trailer in trailers)
          MenuItemButton(
            onPressed: () => _play(context, trailer),
            child: Text(trailer.title),
          ),
      ],
      builder: (context, menu, _) => OutlinedButton.icon(
        icon: icon,
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [label, const Icon(Icons.arrow_drop_down)],
        ),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}
