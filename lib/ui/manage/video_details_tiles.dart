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

/// What an admin sets about the details of movies and shows: the language TMDB's are fetched in —
/// another one has the server fetch them all again —, whether shows are looked up at TVmaze too,
/// and the titles without any.
class VideoDetailsTiles extends StatefulWidget {
  const VideoDetailsTiles({
    super.key,
    required this.session,
    required this.settings,
    required this.onChanged,
  });

  final SessionController session;
  final VideoDetailsSettings settings;

  /// Runs once the server took other settings, and with them starts a pass.
  final VoidCallback onChanged;

  @override
  State<VideoDetailsTiles> createState() => _VideoDetailsTilesState();
}

class _VideoDetailsTilesState extends State<VideoDetailsTiles> {
  var _busy = false;

  Future<void> _change({String? language, bool? tvmaze}) async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _busy = true);
    try {
      await widget.session.authorized(
        (api, token) => VideoApi(api).setDetailsSettings(
          token,
          language: language ?? widget.settings.language,
          tvmaze: tvmaze ?? widget.settings.tvmaze,
        ),
      );
      if (mounted) {
        widget.onChanged();
      }
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _chooseLanguage() async {
    final current = widget.settings.language;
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
    if (chosen != null && chosen != current && mounted) {
      await _change(language: chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.translate),
          title: Text(context.t('media.details_language')),
          subtitle: Text(
            [
              languageName(settings.language),
              context.t('media.details_language_help'),
            ].join('\n'),
          ),
          enabled: !_busy,
          onTap: _busy ? null : _chooseLanguage,
        ),
        SwitchListTile(
          secondary: const Icon(Icons.live_tv),
          title: Text(context.t('media.tvmaze_switch')),
          subtitle: Text(context.t('media.tvmaze_help')),
          value: settings.tvmaze,
          onChanged: _busy ? null : (on) => _change(tvmaze: on),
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
