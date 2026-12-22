import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// What MusicBrainz finds for [album]: by its title and artist at first, then by the words the
/// admin types. Picking a release asks, then matches the album to it and closes the screen with
/// the album as it is now.
class AlbumCandidatesScreen extends StatefulWidget {
  const AlbumCandidatesScreen({
    super.key,
    required this.session,
    required this.album,
  });

  final SessionController session;
  final MusicAlbum album;

  @override
  State<AlbumCandidatesScreen> createState() => _AlbumCandidatesScreenState();
}

class _AlbumCandidatesScreenState extends State<AlbumCandidatesScreen> {
  final _query = TextEditingController();

  /// What the server searched for the album's own title and artist; the field starts with it.
  String? _ownQuery;

  /// What the last search found; null before it answered, and after it failed.
  List<ReleaseCandidate>? _found;
  var _busy = false;
  String? _errorKey;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() => _run(() async {
    final typed = _query.text;
    // The album's own search matches its title and artist field by field; the same text typed back
    // as words would find releases that merely mention them.
    final query = typed.trim().isEmpty || typed == _ownQuery ? null : typed;
    final found = await widget.session.authorized(
      (api, token) =>
          MusicApi(api).albumCandidates(token, widget.album.id, query: query),
    );
    if (mounted) {
      setState(() {
        _found = found.candidates;
        if (_ownQuery == null) {
          _ownQuery = found.query;
          _query.text = found.query;
        }
      });
    }
  }, onFailure: () => _found = null);

  Future<void> _use(ReleaseCandidate candidate) async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'manage.use_metadata_question',
      explanationKey: 'music.use_release_explanation',
      confirmKey: 'manage.use_metadata',
      values: {'title': candidate.title},
    );
    if (!confirmed || !mounted) {
      return;
    }
    await _run(() async {
      final album = await widget.session.authorized(
        (api, token) =>
            MusicApi(api)
                .chooseRelease(token, widget.album.id, candidate.releaseId),
      );
      if (mounted) {
        Navigator.of(context).pop(album);
      }
    });
  }

  /// Runs [call] with the screen busy, so nothing else can start meanwhile; a failure is said
  /// above the releases, after [onFailure].
  Future<void> _run(
    Future<void> Function() call, {
    VoidCallback? onFailure,
  }) async {
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await call();
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          onFailure?.call();
          _errorKey = errorTextKey(error, CatalogScope.of(context));
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(context.t('music.find_details'))),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Widths.form),
              child: ListView(
                padding: const EdgeInsets.all(Spacing.medium),
                children: [
                  TextField(
                    controller: _query,
                    enabled: !_busy,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      labelText: context.t('music.release_search'),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.search),
                        tooltip: context.t('music.release_search'),
                        onPressed: _busy ? null : _search,
                      ),
                    ),
                  ),
                  const SizedBox(height: Spacing.medium),
                  if (_errorKey case final errorKey?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.medium),
                      child: Text(
                        context.t(errorKey),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  if (_found case final found? when found.isEmpty)
                    Text(context.t('manage.metadata_empty'))
                  else
                    for (final candidate
                        in _found ?? const <ReleaseCandidate>[])
                      _ReleaseCard(
                        candidate: candidate,
                        onTap: _busy ? null : () => _use(candidate),
                      ),
                ],
              ),
            ),
          ),
          if (_busy)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }
}

/// A found release: its cover, title and artist; its year, country, media and tracks; its type,
/// and whether it holds as many tracks as the album.
class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({required this.candidate, required this.onTap});

  final ReleaseCandidate candidate;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = theme.textTheme.bodySmall;
    final facts = [
      if (candidate.year case final year?) '$year',
      ?candidate.country,
      ?candidate.format,
      if (candidate.trackCount case final count?)
        context.plural('music.track_count', count),
    ];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Spacing.small),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.medium,
            children: [
              SizedBox(
                width: Covers.candidateWidth,
                child: AspectRatio(
                  aspectRatio: 1,
                  child: ProviderCover(
                    address: candidate.coverUrl,
                    icon: Icons.album,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(candidate.title, style: theme.textTheme.titleMedium),
                    if (candidate.artist case final artist?)
                      Text(artist, style: theme.textTheme.bodyMedium),
                    if (facts.isNotEmpty)
                      Text(facts.join(' · '), style: detail),
                    if (candidate.releaseType case final type?)
                      Text(type, style: detail),
                    if (candidate.sameTrackCount)
                      Text(
                        context.t('music.same_track_count'),
                        style: detail?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
