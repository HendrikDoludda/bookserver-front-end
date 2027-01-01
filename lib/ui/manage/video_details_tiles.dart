import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/unmatched_videos_screen.dart';
import 'package:bookserver/ui/media/media_names.dart';
import 'package:material_ui/material_ui.dart';

/// The languages TMDB's details are offered in, by the codes it takes.
const _offered = [
  ...['ar', 'bg', 'ca', 'cs', 'da', 'de', 'el', 'en', 'es', 'et', 'eu', 'fa'],
  ...['fi', 'fr', 'gl', 'he', 'hi', 'hr', 'hu', 'id', 'it', 'ja', 'ko', 'lt'],
  ...['lv', 'nl', 'no', 'pl', 'pt', 'ro', 'ru', 'sk', 'sl', 'sr', 'sv', 'th'],
  ...['tr', 'uk', 'vi', 'zh'],
];

/// What an admin sets about the details of movies and shows: the language they are fetched in —
/// another one has the server fetch them all again — and the titles without any.
class VideoDetailsTiles extends StatefulWidget {
  const VideoDetailsTiles({
    super.key,
    required this.session,
    required this.onLanguage,
  });

  final SessionController session;

  /// Runs once the server took another language, and with it starts a pass.
  final VoidCallback onLanguage;

  @override
  State<VideoDetailsTiles> createState() => _VideoDetailsTilesState();
}

class _VideoDetailsTilesState extends State<VideoDetailsTiles> {
  String? _language;
  String? _errorKey;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _ask((api, token) => api.detailsLanguage(token));
  }

  Future<bool> _ask(
    Future<String> Function(VideoApi api, String token) call,
  ) async {
    try {
      final language = await widget.session.authorized(
        (api, token) => call(VideoApi(api), token),
      );
      if (mounted) {
        setState(() {
          _language = language;
          _errorKey = null;
        });
      }
      return true;
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
      return false;
    }
  }

  Future<void> _choose(String current) async {
    final codes = {..._offered, current}.toList()
      ..sort((a, b) => languageName(a).compareTo(languageName(b)));
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.t('media.details_language')),
        children: [
          for (final code in codes)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(code),
              child: Row(
                children: [
                  Expanded(child: Text(languageName(code))),
                  if (code == current) const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen == null || chosen == current || !mounted) {
      return;
    }
    setState(() => _busy = true);
    final set = await _ask(
      (api, token) => api.setDetailsLanguage(token, chosen),
    );
    if (mounted) {
      setState(() => _busy = false);
      if (set) {
        widget.onLanguage();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final language = _language;
    final errorKey = _errorKey;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.translate),
          title: Text(context.t('media.details_language')),
          subtitle: Text(
            [
              if (errorKey != null)
                context.t(errorKey)
              else if (language != null)
                languageName(language),
              context.t('media.details_language_help'),
            ].join('\n'),
          ),
          enabled: language != null && !_busy,
          onTap: language == null || _busy ? null : () => _choose(language),
        ),
        ListTile(
          leading: const Icon(Icons.help_outline),
          title: Text(context.t('media.unmatched')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => UnmatchedVideosScreen(session: widget.session),
            ),
          ),
        ),
      ],
    );
  }
}
