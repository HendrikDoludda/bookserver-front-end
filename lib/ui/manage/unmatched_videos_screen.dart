import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/video_candidates_screen.dart';
import 'package:material_ui/material_ui.dart';

/// The movies and shows no entry of TMDB was found for, or whose details an admin forgot: a tap
/// looks for one.
class UnmatchedVideosScreen extends StatefulWidget {
  const UnmatchedVideosScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<UnmatchedVideosScreen> createState() => _UnmatchedVideosScreenState();
}

class _UnmatchedVideosScreenState extends State<UnmatchedVideosScreen> {
  /// Loads the list again, keeping it on screen: one of its titles was matched.
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<void> _find(MediaItem item) async {
    final matched = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            VideoCandidatesScreen(session: widget.session, item: item),
      ),
    );
    if (matched == true && mounted) {
      _reloads.value++;
    }
  }

  @override
  Widget build(BuildContext context) => ListScreen<UnmatchedVideo>(
    title: context.t('media.unmatched'),
    emptyKey: 'media.unmatched_empty',
    reloadKey: 'manage.reload',
    reloadOn: _reloads,
    load: () => widget.session.authorized(
      (api, token) => VideoApi(api).unmatched(token),
    ),
    builder: (context, titles) => ListView.builder(
      itemCount: titles.length,
      itemBuilder: (context, index) {
        final UnmatchedVideo(:item, :leftAlone) = titles[index];
        final detail = [
          if (item.year case final year?) '$year',
          if (leftAlone) context.t('media.unmatched_left_alone'),
        ].join(' · ');
        return ListTile(
          leading: Icon(
            item.kind == MediaItemKind.show ? Icons.tv : Icons.movie,
          ),
          title: Text(item.title),
          subtitle: detail.isEmpty ? null : Text(detail),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _find(item),
        );
      },
    ),
  );
}
