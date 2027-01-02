import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/scores.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/scores.dart';
import 'package:material_ui/material_ui.dart';

/// The users' own scores for [item], a movie or a show of the book server's own, as its details
/// have them, and after a change as the server answers it. [onChanged] runs once the server has
/// the change.
class MediaScores extends StatefulWidget {
  const MediaScores({
    super.key,
    required this.place,
    required this.item,
    required this.scores,
    required this.onChanged,
  });

  final MediaPlace place;
  final MediaItem item;
  final Scores scores;
  final VoidCallback onChanged;

  @override
  State<MediaScores> createState() => _MediaScoresState();
}

class _MediaScoresState extends State<MediaScores> {
  late var _scores = widget.scores;

  @override
  void didUpdateWidget(MediaScores oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.scores, oldWidget.scores)) {
      _scores = widget.scores;
    }
  }

  @override
  Widget build(BuildContext context) => ScoresLine(
    scores: _scores,
    save: (score) => widget.place.session.authorized(
      (api, token) =>
          VideoApi(api).setMyScore(token, widget.item.id, score: score),
    ),
    onSaved: (scores) {
      if (mounted) {
        setState(() => _scores = scores);
        widget.onChanged();
      }
    },
  );
}
