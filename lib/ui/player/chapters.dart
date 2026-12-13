import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/player/player_panel.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The chapter [position] is in: the last to start at or before it; null before the first.
MediaChapter? chapterAt(List<MediaChapter> chapters, Duration position) =>
    chapters.where((chapter) => chapter.start <= position).lastOrNull;

/// Where each chapter but the first starts on a bar running for [length], from 0 to 1.
List<double> chapterMarks(List<MediaChapter> chapters, Duration? length) {
  if (length == null || length <= Duration.zero) {
    return const [];
  }
  return [
    for (final chapter in chapters)
      if (chapter.start > Duration.zero && chapter.start < length)
        chapter.start.inMilliseconds / length.inMilliseconds,
  ];
}

/// The seek bar's track as Material draws it, cut by a notch where each chapter starts.
class ChapterTrackShape extends RoundedRectSliderTrackShape {
  const ChapterTrackShape({required this.marks, required this.color});

  /// Where the notches go along the track, from 0 to 1.
  final List<double> marks;
  final Color color;

  /// How wide a notch is.
  static const notchWidth = 2.0;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final paint = Paint()..color = color;
    for (final mark in marks) {
      final along = textDirection == TextDirection.ltr ? mark : 1 - mark;
      context.canvas.drawRect(
        Rect.fromCenter(
          center: Offset(track.left + along * track.width, track.center.dy),
          width: notchWidth,
          // Through the active part too, which is drawn taller.
          height: track.height + additionalActiveTrackHeight,
        ),
        paint,
      );
    }
  }
}

/// Opens the list of the item's chapters over the video.
Future<void> showChaptersPanel(BuildContext context, PlayerController player) =>
    showPlayerPanel(context, (context) => ChaptersPanel(player: player));

/// The item's chapters, each with its picture, name and start, the one playing marked; choosing
/// one goes there and closes the list.
class ChaptersPanel extends StatelessWidget {
  const ChaptersPanel({super.key, required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final chapters = player.chapters;
    final pictures = chapters.any((chapter) => chapter.image != null);
    return ListenableBuilder(
      listenable: player.engine.status,
      builder: (context, _) {
        final playing = chapterAt(chapters, player.position);
        return ListView(
          shrinkWrap: true,
          children: [
            PanelHeading(context.t('player.chapters')),
            for (final (number, chapter) in chapters.indexed)
              ListTile(
                leading: pictures
                    ? SizedBox(
                        width: Covers.chapterWidth,
                        child: MediaCover(
                          mediaServers: player.mediaServers,
                          recordId: player.recordId,
                          path: chapter.image,
                          icon: Icons.movie,
                          aspectRatio: Covers.videoAspectRatio,
                          decodeWidth: (Covers.chapterWidth * 3).ceil(),
                        ),
                      )
                    : null,
                title: Text(
                  chapter.title ??
                      context.t('player.chapter_number', {
                        'number': context.number(number + 1),
                      }),
                ),
                subtitle: Text(durationText(chapter.start)),
                selected: identical(chapter, playing),
                onTap: () {
                  Navigator.of(context).pop();
                  unawaited(player.seek(chapter.start));
                },
              ),
          ],
        );
      },
    );
  }
}
