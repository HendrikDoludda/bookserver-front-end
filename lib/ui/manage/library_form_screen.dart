import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/manage/cover_choice_screen.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A library's name, type, description, cover and series: for [library], or for a new one when it
/// is null. A library the server holds also has the online source its series are looked up
/// through, whether it is sensitive — never looked up — and whether its lookups find adult
/// entries, and starts the pass that fetches its series' details online. Saving or deleting
/// closes the form with `true`.
class LibraryFormScreen extends StatefulWidget {
  const LibraryFormScreen({super.key, required this.session, this.library});

  final SessionController session;

  /// The library to edit; null for a new one.
  final ManagedLibrary? library;

  @override
  State<LibraryFormScreen> createState() => _LibraryFormScreenState();
}

class _LibraryFormScreenState extends State<LibraryFormScreen> {
  late final _name = TextEditingController(text: widget.library?.name);
  late final _description = TextEditingController(
    text: widget.library?.description,
  );

  /// A new library's starts as books' first type while books is on, else the first of a module
  /// that is.
  late var _type =
      widget.library?.type ??
      LibraryType.values.firstWhere(
        (type) =>
            !type.hasOneFolder && ModulesScope.read(context).isOn(type.module),
        orElse: () => LibraryType.books,
      );
  late var _sensitive = widget.library?.sensitive ?? false;
  late var _adult = widget.library?.adultMetadata ?? false;

  /// The online source picked for the library; null for its type's default, as after a change of
  /// type.
  late String? _provider = widget.library?.metadataProvider;

  /// Every online source the server can look series up through; none from a server from before
  /// the choice.
  var _sources = const <MetadataProvider>[];

  /// The library as the server holds it: the one being edited, or the one this form created
  /// before a later call failed — so saving again changes it instead of creating a second one.
  late var _saved = widget.library;

  var _loading = true;
  String? _loadErrorKey;

  /// Every series, those in no library first: they are the ones waiting for one.
  var _series = const <ManagedSeries>[];

  /// What narrows the series shown; a tick stays whatever it hides.
  final _seriesFilter = TextEditingController();

  /// The series the library holds on the server, and those ticked in the form.
  var _held = <int>{};
  var _chosen = <int>{};

  /// What saving does with the cover; null leaves it as it is.
  CoverChoice? _cover;

  var _busy = false;
  String? _errorKey;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _seriesFilter.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  Future<void> _load() async {
    final booksOn = ModulesScope.read(context).isOn('books');
    try {
      final series = booksOn
          ? await widget.session.authorized(
              (api, token) => ManageApi(api).allSeries(token),
            )
          : const <ManagedSeries>[];
      final sources = await _loadSources();
      final libraryId = widget.library?.id;
      final held = {
        for (final one in series)
          if (one.libraryIds.contains(libraryId)) one.id,
      };
      if (mounted) {
        setState(() {
          _series = [
            ...series.where((one) => one.libraryIds.isEmpty),
            ...series.where((one) => one.libraryIds.isNotEmpty),
          ];
          _held = held;
          _chosen = {...held};
          _sources = sources;
          _loadErrorKey = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _loadErrorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  /// Every online source; none from a server from before the choice, which doesn't know the call.
  Future<List<MetadataProvider>> _loadSources() async {
    try {
      return await widget.session.authorized(
        (api, token) => ManageApi(api).metadataProviders(token),
      );
    } on ApiException catch (error) {
      if (error.status == 404) {
        return const [];
      }
      rethrow;
    }
  }

  /// Whether books reads a library of [_type]: only then has it series, a cover from them and
  /// online passes.
  bool get _readByBooks => _type.module == 'books';

  /// The online sources a library of [_type] may use, its default first; none for one books
  /// doesn't read, which takes no choice.
  List<MetadataProvider> get _sourcesOfType => [
    if (_readByBooks)
      for (final source in _sources)
        if (source.libraryTypes.contains(_type)) source,
  ];

  /// Picks the cover among the ticked series: saving adds them before it sets the cover.
  Future<void> _chooseCover() async {
    final candidates = [
      for (final one in _series)
        if (_chosen.contains(one.id)) one,
    ];
    final choice = await Navigator.of(context).push<CoverChoice>(
      MaterialPageRoute(
        builder: (_) => CoverChoiceScreen<ManagedSeries>(
          session: widget.session,
          kind: CoverKind.series,
          load: () async => candidates,
          idOf: (series) => series.id,
          nameOf: (_, series) => series.name,
        ),
      ),
    );
    if (choice != null && mounted) {
      setState(() => _cover = choice);
    }
  }

  /// Creates or changes the library, then adds and removes series until the server holds the
  /// ticked ones, then sets the cover picked. Each call is its own [SessionController.authorized]:
  /// that repeats a call once after a 401, and repeating a creation with the calls after it would
  /// create two libraries.
  Future<void> _save() async {
    final name = _name.text;
    final description = _description.text.trim().isEmpty
        ? null
        : _description.text;
    final type = _type;
    final sensitive = _sensitive;
    final adult = _adult;
    final provider = _provider;
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      final ManagedLibrary library;
      final saved = _saved;
      if (saved == null) {
        library = await widget.session.authorized(
          (api, token) => ManageApi(api).createLibrary(
            token,
            name: name,
            type: type,
            description: description,
          ),
        );
        _saved = library;
      } else {
        library = saved;
        // Only a source the admin picked is sent: after a change of type, the server drops a
        // choice the new type lacks by itself.
        final pickedSource =
            provider != null && provider != saved.metadataProvider;
        final sensitiveChanged =
            saved.sensitive != null && sensitive != saved.sensitive;
        if (name != saved.name ||
            type != saved.type ||
            description != saved.description ||
            sensitiveChanged ||
            adult != saved.adultMetadata ||
            pickedSource) {
          await widget.session.authorized(
            (api, token) => ManageApi(api).changeLibrary(
              token,
              saved.id,
              name: name != saved.name ? name : null,
              type: type != saved.type ? type : null,
              description: description != saved.description
                  ? Change(description)
                  : null,
              sensitive: sensitiveChanged ? sensitive : null,
              adultMetadata: adult != saved.adultMetadata ? adult : null,
              metadataProvider: pickedSource ? provider : null,
            ),
          );
          _saved = ManagedLibrary(
            id: saved.id,
            name: name,
            type: type,
            description: description,
            seriesCount: saved.seriesCount,
            sensitive: sensitiveChanged ? sensitive : saved.sensitive,
            adultMetadata: adult,
            metadataProvider: provider ?? saved.metadataProvider,
          );
        }
      }
      final libraryId = library.id;
      if (!_readByBooks) {
        if (mounted) {
          Navigator.of(context).pop(true);
        }
        return;
      }
      try {
        for (final seriesId in _chosen.difference(_held)) {
          await widget.session.authorized(
            (api, token) =>
                ManageApi(api).addSeries(token, libraryId, seriesId),
          );
          _held.add(seriesId);
        }
        for (final seriesId in _held.difference(_chosen)) {
          await widget.session.authorized(
            (api, token) =>
                ManageApi(api).removeSeries(token, libraryId, seriesId),
          );
          _held.remove(seriesId);
        }
        if (_cover case final cover?) {
          await widget.session.authorized(
            (api, token) => switch (cover) {
              PickedCover(:final id) => ManageApi(
                api,
              ).chooseLibraryCover(token, libraryId, id),
              AutomaticCover() => ManageApi(
                api,
              ).resetLibraryCover(token, libraryId),
            },
          );
        }
      } finally {
        // Also after a failure: the series it holds decide its automatic cover.
        await Cover.forget(widget.session, CoverKind.library, [libraryId]);
      }
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  /// Starts the server's pass over the library's series as the server holds them.
  Future<void> _fetchMetadata() => _startPass(
    (api, token, libraryId) => api.fetchLibraryMetadata(token, libraryId),
    'manage.fetch_metadata_started',
  );

  /// Starts the server's re-match of the library's series once the admin confirms it, as it
  /// replaces details the series have.
  Future<void> _rematchMetadata() async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'manage.rematch_metadata',
      explanationKey: 'manage.rematch_metadata_explanation',
      confirmKey: 'manage.rematch_metadata_confirm',
    );
    if (!confirmed || !mounted) {
      return;
    }
    await _startPass(
      (api, token, libraryId) => api.rematchLibraryMetadata(token, libraryId),
      'manage.rematch_metadata_started',
    );
  }

  /// Starts a pass over the saved library through [start]; it runs in the background, so the
  /// form stays open. Whether it started — [startedKey] — is said where the button is seen, not
  /// at the form's top, which may be scrolled away.
  Future<void> _startPass(
    Future<void> Function(ManageApi api, String token, int libraryId) start,
    String startedKey,
  ) async {
    final library = _saved;
    if (library == null) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _busy = true);
    String said;
    try {
      await widget.session.authorized(
        (api, token) => start(ManageApi(api), token, library.id),
      );
      said = catalog.text(startedKey);
    } on Exception catch (error) {
      said = catalog.text(switch (error) {
        // The server's key is shared with a series' lookups, and its text speaks of a series.
        ApiException(key: 'sensitive_item') =>
          'manage.library_sensitive_refused',
        _ => errorTextKey(error, catalog),
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(said)));
  }

  Future<void> _delete() async {
    final library = _saved;
    if (library == null) {
      return;
    }
    final confirmed = await confirmDelete(
      context,
      titleKey: 'manage.delete_library',
      explanationKey: 'manage.delete_library_explanation',
    );
    if (!confirmed || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await widget.session.authorized(
        (api, token) => ManageApi(api).deleteLibrary(token, library.id),
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = !_loading && !_busy && _loadErrorKey == null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          context.t(
            widget.library == null
                ? 'manage.new_library'
                : 'manage.edit_library',
          ),
        ),
        actions: [
          TextButton(
            onPressed: ready ? _save : null,
            child: Text(context.t('manage.save')),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _content(context),
          if (_loading || _busy)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    if (_loadErrorKey case final errorKey?) {
      return Notice(
        text: context.t(errorKey),
        color: theme.colorScheme.error,
        action: FilledButton.tonal(
          onPressed: _loading ? null : _reload,
          child: Text(context.t('manage.reload')),
        ),
      );
    }
    if (_loading) {
      return const SizedBox.shrink();
    }
    final modules = ModulesScope.of(context);
    final shown = [
      for (final one in _series)
        if (one.nameContains(_seriesFilter.text)) one,
    ];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.form),
        child: ListView(
          padding: const EdgeInsets.all(Spacing.medium),
          children: [
            if (_errorKey case final errorKey?)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.medium),
                child: Text(
                  context.t(errorKey),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            TextField(
              controller: _name,
              enabled: !_busy,
              decoration: InputDecoration(labelText: context.t('manage.name')),
            ),
            const SizedBox(height: Spacing.medium),
            DropdownButtonFormField<LibraryType>(
              initialValue: _type,
              decoration: InputDecoration(labelText: context.t('manage.type')),
              items: [
                for (final type in LibraryType.values)
                  if (type == _type ||
                      type == _saved?.type ||
                      (!type.hasOneFolder && modules.isOn(type.module)))
                    DropdownMenuItem(
                      value: type,
                      child: Text(context.t(typeTextKey(type))),
                    ),
              ],
              onChanged: _busy
                  ? null
                  : (type) => setState(() {
                      if (type != null && type != _type) {
                        _type = type;
                        _provider = null;
                      }
                    }),
            ),
            if (_saved != null && _sourcesOfType.isNotEmpty) ...[
              const SizedBox(height: Spacing.medium),
              _SourcePicker(
                // Built anew for each type: a field takes its first value only once.
                key: ValueKey(_type),
                sources: _sourcesOfType,
                picked: _provider,
                onPicked: _busy
                    ? null
                    : (name) => setState(() => _provider = name),
              ),
            ],
            const SizedBox(height: Spacing.medium),
            TextField(
              controller: _description,
              enabled: !_busy,
              maxLines: null,
              decoration: InputDecoration(
                labelText: context.t('manage.description'),
              ),
            ),
            if (_saved != null) ...[
              if (_saved?.sensitive != null) ...[
                const SizedBox(height: Spacing.medium),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _sensitive,
                  title: Text(context.t('manage.sensitive')),
                  subtitle: Text(context.t('manage.sensitive_help')),
                  onChanged: _busy
                      ? null
                      : (on) => setState(() => _sensitive = on),
                ),
              ],
            ],
            if (_saved != null && _readByBooks) ...[
              const SizedBox(height: Spacing.medium),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _adult,
                title: Text(context.t('manage.adult_metadata')),
                subtitle: Text(context.t('manage.adult_metadata_help')),
                onChanged: _busy ? null : (on) => setState(() => _adult = on),
              ),
              const SizedBox(height: Spacing.small),
              OutlinedButton(
                onPressed: _busy ? null : _fetchMetadata,
                child: Text(context.t('manage.fetch_metadata')),
              ),
              const SizedBox(height: Spacing.small),
              Text(
                context.t('manage.fetch_metadata_help'),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: Spacing.small),
              OutlinedButton(
                onPressed: _busy ? null : _rematchMetadata,
                child: Text(context.t('manage.rematch_metadata')),
              ),
              const SizedBox(height: Spacing.small),
              Text(
                context.t('manage.rematch_metadata_help'),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_readByBooks) ...[
              const SizedBox(height: Spacing.medium),
              CoverField(
                session: widget.session,
                current: switch (_saved) {
                  final saved? => (kind: CoverKind.library, id: saved.id),
                  null => null,
                },
                candidates: CoverKind.series,
                choice: _cover,
                onTap: _busy ? null : _chooseCover,
              ),
              const SizedBox(height: Spacing.large),
              Text(
                context.t('manage.library_series'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: Spacing.small),
              TextField(
                controller: _seriesFilter,
                enabled: !_busy,
                decoration: InputDecoration(
                  hintText: context.t('manage.series_filter'),
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (shown.isEmpty && _series.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.medium),
                  child: Text(context.t('manage.series_filter_none')),
                ),
              for (final one in shown)
                CheckboxListTile(
                  value: _chosen.contains(one.id),
                  title: Text(one.name),
                  subtitle: one.libraryIds.isEmpty
                      ? Text(context.t('manage.no_library'))
                      : null,
                  onChanged: _busy
                      ? null
                      : (ticked) => setState(() {
                          if (ticked ?? false) {
                            _chosen.add(one.id);
                          } else {
                            _chosen.remove(one.id);
                            // The server refuses the cover of a series the library doesn't hold.
                            if (_cover case PickedCover(:final id)
                                when id == one.id) {
                              _cover = null;
                            }
                          }
                        }),
                ),
            ],
            if (_saved != null) ...[
              const SizedBox(height: Spacing.large),
              OutlinedButton(
                onPressed: _busy ? null : _delete,
                child: Text(context.t('manage.delete')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The online sources a library may use, [picked] chosen — the first, its type's default, when it
/// is none of them.
class _SourcePicker extends StatelessWidget {
  const _SourcePicker({
    super.key,
    required this.sources,
    required this.picked,
    required this.onPicked,
  });

  final List<MetadataProvider> sources;
  final String? picked;
  final ValueChanged<String>? onPicked;

  @override
  Widget build(BuildContext context) {
    final onPicked = this.onPicked;
    return DropdownButtonFormField<String>(
      initialValue: sources.any((source) => source.name == picked)
          ? picked
          : sources.first.name,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: context.t('manage.metadata_provider'),
        helperText: context.t('manage.metadata_provider_help'),
        helperMaxLines: 3,
      ),
      items: [
        for (final source in sources)
          DropdownMenuItem(
            value: source.name,
            child: Text(
              source.needsKey && !source.keySet
                  ? context.t('manage.metadata_provider_no_key', {
                      'provider': sourceName(context, source.name),
                    })
                  : sourceName(context, source.name),
            ),
          ),
      ],
      onChanged: onPicked == null
          ? null
          : (name) {
              if (name != null) {
                onPicked(name);
              }
            },
    );
  }
}

/// The text key of [type]'s name.
String typeTextKey(LibraryType type) => switch (type) {
  LibraryType.books => 'manage.type_books',
  LibraryType.audiobooks => 'manage.type_audiobooks',
  LibraryType.comics => 'manage.type_comics',
  LibraryType.manga => 'manage.type_manga',
  LibraryType.magazines => 'manage.type_magazines',
  LibraryType.documents => 'manage.type_documents',
  LibraryType.others => 'manage.type_others',
  LibraryType.music => 'manage.type_music',
  LibraryType.photos => 'manage.type_photos',
  LibraryType.reports => 'manage.type_reports',
  LibraryType.movies => 'manage.type_movies',
  LibraryType.shows => 'manage.type_shows',
};
