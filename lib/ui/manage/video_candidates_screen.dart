import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// What an online source finds for [item], a movie or a show: by the title and the year of its
/// files at first, then by the words the admin types. A movie is looked up at TMDB; for a show the
/// admin chooses where the server can ask more than one. Picking an entry asks, then matches the
/// item to it, closes the screen with `true` and says what follows by itself.
class VideoCandidatesScreen extends StatefulWidget {
  const VideoCandidatesScreen({
    super.key,
    required this.session,
    required this.item,
  });

  final SessionController session;
  final MediaItem item;

  @override
  State<VideoCandidatesScreen> createState() => _VideoCandidatesScreenState();
}

class _VideoCandidatesScreenState extends State<VideoCandidatesScreen> {
  final _query = TextEditingController();

  /// The sources that can be asked for the item; null until the server said so for a show.
  List<String>? _sources;
  String? _chosen;

  // With none to ask, TMDB's refusal says what is missing.
  String get _source => _chosen ?? _sources?.firstOrNull ?? 'tmdb';

  /// What the server searched for by itself; the field starts with it.
  String? _ownQuery;

  /// What the last search found; null before it answered, and after it failed.
  List<VideoCandidate>? _found;
  var _busy = false;
  String? _errorKey;

  @override
  void initState() {
    super.initState();
    if (widget.item.kind == MediaItemKind.movie) {
      _sources = const ['tmdb'];
    }
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() => _run(() async {
    _sources ??= (await widget.session.authorized(
      (api, token) => VideoApi(api).detailsSettings(token),
    )).showsFrom;
    final typed = _query.text;
    // The server's own search takes the year of the files into account, which a typed title has
    // no place for.
    final query = typed.trim().isEmpty || typed == _ownQuery ? null : typed;
    final found = await widget.session.authorized(
      (api, token) =>
          VideoApi(api)
              .candidates(token, widget.item.id, source: _source, query: query),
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

  void _ask(String source) {
    // The entries of the one before would stand under the other's name.
    _found = null;
    _chosen = source;
    _search();
  }

  Future<void> _use(VideoCandidate candidate) async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'manage.use_metadata_question',
      explanationKey: 'media.use_entry_explanation',
      confirmKey: 'manage.use_metadata',
      values: {'title': candidate.title},
    );
    if (!confirmed || !mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final following = context.t('media.details_following');
    await _run(() async {
      await widget.session.authorized(
        (api, token) =>
            VideoApi(api).chooseEntry(token, widget.item.id, candidate),
      );
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(following)));
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    });
  }

  /// Runs [call] with the screen busy, so nothing else can start meanwhile; a failure is said
  /// above the entries, after [onFailure].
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
      appBar: AppBar(title: Text(context.t('media.find_details'))),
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
                  if (_sources case final sources? when sources.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.medium),
                      child: SegmentedButton<String>(
                        segments: [
                          for (final source in sources)
                            ButtonSegment(
                              value: source,
                              label: Text(sourceName(context, source)),
                            ),
                        ],
                        selected: {_source},
                        onSelectionChanged: _busy
                            ? null
                            : (chosen) => _ask(chosen.single),
                      ),
                    ),
                  TextField(
                    controller: _query,
                    enabled: !_busy,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      labelText: context.t('media.entry_search'),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.search),
                        tooltip: context.t('media.entry_search'),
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
                  else if (_found case final found?) ...[
                    for (final candidate in found)
                      _EntryCard(
                        candidate: candidate,
                        kind: widget.item.kind,
                        onTap: _busy ? null : () => _use(candidate),
                      ),
                    const SizedBox(height: Spacing.medium),
                    SourceCredit(provider: _source),
                  ],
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

/// A found entry: its poster, its title and year, its original title where that differs, and the
/// first lines of its description.
class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.candidate,
    required this.kind,
    required this.onTap,
  });

  final VideoCandidate candidate;
  final MediaItemKind kind;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final original = candidate.originalTitle;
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
                  aspectRatio: Covers.aspectRatio,
                  child: ProviderCover(
                    address: candidate.posterUrl,
                    icon: kind == MediaItemKind.show ? Icons.tv : Icons.movie,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(candidate.title, style: theme.textTheme.titleMedium),
                    if (candidate.year case final year?)
                      // A year is a name, not an amount: no digit grouping.
                      Text('$year', style: theme.textTheme.bodyMedium),
                    if (original != null && original != candidate.title)
                      Text(original, style: theme.textTheme.bodySmall),
                    if (candidate.overview case final overview?)
                      Text(
                        overview,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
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
