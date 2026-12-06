import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// What an online source finds for [series]: its own source at first, then the one the admin picks
/// among those it may use; searched for by the series' name at first, then by what the admin
/// types. Picking an entry asks, then matches the series to it and closes the screen with `true`.
class MetadataCandidatesScreen extends StatefulWidget {
  const MetadataCandidatesScreen({
    super.key,
    required this.session,
    required this.series,
  });

  final SessionController session;
  final ManagedSeries series;

  @override
  State<MetadataCandidatesScreen> createState() =>
      _MetadataCandidatesScreenState();
}

class _MetadataCandidatesScreenState extends State<MetadataCandidatesScreen> {
  late final _query = TextEditingController(text: widget.series.name);

  /// What the last search found; null before it answered, and after it failed.
  List<MetadataCandidate>? _found;

  /// The source searched; null for the series' own, until the first answer names it.
  String? _provider;

  /// Every source the series may be looked up through, its own first, as the first answer lists
  /// them.
  var _providers = const <String>[];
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
    final query = _query.text;
    final provider = _provider;
    final found = await widget.session.authorized(
      (api, token) => ManageApi(api).metadataCandidates(
        token,
        widget.series.id,
        query: query,
        provider: provider,
      ),
    );
    if (mounted) {
      setState(() {
        _found = found.candidates;
        _provider = found.provider;
        _providers = found.providers;
      });
    }
  }, onFailure: () => _found = null);

  /// Searches [provider] instead, for what the search field holds.
  void _switchTo(String provider) {
    if (provider == _provider) {
      return;
    }
    setState(() => _provider = provider);
    _search();
  }

  Future<void> _use(MetadataCandidate candidate) async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'manage.use_metadata_question',
      explanationKey: 'manage.use_metadata_explanation',
      confirmKey: 'manage.use_metadata',
      values: {'title': candidate.title},
    );
    if (!confirmed || !mounted) {
      return;
    }
    final provider = _provider;
    await _run(() async {
      await widget.session.authorized(
        (api, token) => ManageApi(api).chooseMetadataSource(
          token,
          widget.series.id,
          candidate.externalId,
          provider: provider,
        ),
      );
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
      appBar: AppBar(title: Text(context.t('manage.find_metadata'))),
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
                  if (_providers.length > 1) ...[
                    DropdownButtonFormField<String>(
                      // Built anew for each source: a field takes its first value only once.
                      key: ValueKey(_provider),
                      initialValue: _provider,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: context.t('manage.metadata_provider'),
                      ),
                      items: [
                        for (final provider in _providers)
                          DropdownMenuItem(
                            value: provider,
                            child: Text(sourceName(context, provider)),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (provider) {
                              if (provider != null) {
                                _switchTo(provider);
                              }
                            },
                    ),
                    const SizedBox(height: Spacing.medium),
                  ],
                  TextField(
                    controller: _query,
                    enabled: !_busy,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: InputDecoration(
                      labelText: context.t('manage.metadata_search'),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.search),
                        tooltip: context.t('manage.metadata_search'),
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
                        in _found ?? const <MetadataCandidate>[])
                      _CandidateCard(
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

/// A found entry: its cover, title, years and authors, the start of its description, and whether
/// its title is exactly what was searched for.
class _CandidateCard extends StatelessWidget {
  const _CandidateCard({required this.candidate, required this.onTap});

  final MetadataCandidate candidate;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = theme.textTheme.bodySmall;
    final years = releaseYears(context, candidate.startYear, candidate.endYear);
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
                  child: _ProviderCover(address: candidate.coverUrl),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(candidate.title, style: theme.textTheme.titleMedium),
                    if (years != null) Text(years, style: detail),
                    if (candidate.authors.isNotEmpty)
                      Text(candidate.authors.join(', '), style: detail),
                    if (candidate.exactMatch)
                      Text(
                        context.t('manage.exact_match'),
                        style: detail?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    if (candidate.description case final description?)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.small),
                        child: Text(
                          description,
                          style: detail,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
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

/// A found entry's cover, loaded from its source's image host — not from the server, so without
/// the session — and only over https; a placeholder for none, and in a browser.
class _ProviderCover extends StatelessWidget {
  const _ProviderCover({required this.address});

  final String? address;

  @override
  Widget build(BuildContext context) {
    final address = this.address;
    // The web page's Content-Security-Policy lets it load nothing but its own server's files.
    if (kIsWeb ||
        address == null ||
        Uri.tryParse(address)?.isScheme('https') != true) {
      return const CoverPlaceholder();
    }
    return Image.network(
      address,
      fit: BoxFit.cover,
      cacheWidth: Covers.candidateDecodeWidth,
      // The title next to the cover says what it shows.
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
          wasSynchronouslyLoaded || frame != null
          ? child
          : const CoverPlaceholder(),
      errorBuilder: (context, error, stackTrace) => const CoverPlaceholder(),
    );
  }
}
