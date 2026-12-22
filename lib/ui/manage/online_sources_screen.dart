import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/library_form_screen.dart';
import 'package:bookserver/ui/manage/metadata_contact_screen.dart';
import 'package:bookserver/ui/manage/provider_key_screen.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:material_ui/material_ui.dart';

/// The contact the sources that ask for one are told, opening the screen that sets it; then every
/// online source the server looks series up through, with the library types it serves — while
/// books is on. One that answers only with the admin's own key says whether one is set, and opens
/// the screen that sets or removes it. While music is on, MusicBrainz last: how its bulk pass over
/// the albums goes, and starting one.
class OnlineSourcesScreen extends StatefulWidget {
  const OnlineSourcesScreen({
    super.key,
    required this.session,
    this.openLink = openExternally,
  });

  final SessionController session;
  final OpenLink openLink;

  @override
  State<OnlineSourcesScreen> createState() => _OnlineSourcesScreenState();
}

class _OnlineSourcesScreenState extends State<OnlineSourcesScreen> {
  // A new key or contact gives the list a new state, which loads it again.
  var _generation = 0;

  Future<List<_Row>> _load() async {
    final modules = ModulesScope.read(context);
    final music = modules.isOn('music');
    final sources = modules.isOn('books')
        ? await widget.session.authorized(
            (api, token) => ManageApi(api).metadataProviders(token),
          )
        : const <MetadataProvider>[];
    if (sources.isEmpty && !music) {
      return const [];
    }
    return [
      ?await _loadContact(),
      for (final source in sources) _SourceRow(source),
      if (music) const _MusicBrainzRow(),
    ];
  }

  /// The contact's row; none from a server from before the contact could be set in the app, which
  /// doesn't know the call.
  Future<_ContactRow?> _loadContact() async {
    try {
      return _ContactRow(
        await widget.session.authorized(
          (api, token) => ManageApi(api).metadataContact(token),
        ),
      );
    } on ApiException catch (error) {
      if (error.status == 404) {
        return null;
      }
      rethrow;
    }
  }

  /// Opens [screen], and loads the list again once it changed something.
  Future<void> _open(Widget screen) async {
    final changed = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => screen));
    if (changed == true && mounted) {
      setState(() => _generation++);
    }
  }

  Widget _contactTile(BuildContext context, MetadataContact? contact) =>
      ListTile(
        leading: const Icon(Icons.alternate_email),
        title: Text(context.t('manage.contact')),
        subtitle: Text(switch (contact) {
          null => context.t('manage.contact_none'),
          MetadataContact(:final contact, from: ContactSource.app) =>
            '$contact\n${context.t('manage.contact_from_app')}',
          MetadataContact(:final contact, from: ContactSource.server) =>
            '$contact\n${context.t('manage.contact_from_server')}',
        }),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(
          MetadataContactScreen(session: widget.session, contact: contact),
        ),
      );

  Widget _sourceTile(BuildContext context, MetadataProvider source) => ListTile(
    leading: Icon(source.needsKey ? Icons.key : Icons.travel_explore),
    title: Text(sourceName(context, source.name)),
    subtitle: Text(
      [
        if (source.libraryTypes.isNotEmpty)
          context.t('manage.source_types', {
            'types': [
              for (final type in source.libraryTypes)
                context.t(typeTextKey(type)),
            ].join(', '),
          }),
        if (source.needsKey)
          context.t(source.keySet ? 'manage.key_set' : 'manage.key_missing'),
      ].join('\n'),
    ),
    trailing: source.needsKey ? const Icon(Icons.chevron_right) : null,
    onTap: source.needsKey
        ? () => _open(
            ProviderKeyScreen(
              session: widget.session,
              source: source,
              openLink: widget.openLink,
            ),
          )
        : null,
  );

  @override
  Widget build(BuildContext context) {
    return ListScreen<_Row>(
      key: ValueKey(_generation),
      title: context.t('manage.online_sources'),
      emptyKey: 'manage.online_sources_empty',
      reloadKey: 'manage.reload',
      load: _load,
      builder: (context, rows) => ListView(
        children: [
          for (final row in rows)
            ...switch (row) {
              _ContactRow(:final contact) => [
                _contactTile(context, contact),
                const Divider(),
              ],
              _SourceRow(:final source) => [_sourceTile(context, source)],
              _MusicBrainzRow() => [
                const Divider(),
                _AlbumPassTiles(session: widget.session),
              ],
            },
        ],
      ),
    );
  }
}

/// A row of the list: the contact, first, then each source.
sealed class _Row {
  const _Row();
}

final class _ContactRow extends _Row {
  const _ContactRow(this.contact);

  /// Null while there is none.
  final MetadataContact? contact;
}

final class _SourceRow extends _Row {
  const _SourceRow(this.source);

  final MetadataProvider source;
}

final class _MusicBrainzRow extends _Row {
  const _MusicBrainzRow();
}

/// MusicBrainz, the source of music libraries, with how its bulk pass over the albums goes —
/// asked again every few seconds while one runs —, then the choice that starts one.
class _AlbumPassTiles extends StatefulWidget {
  const _AlbumPassTiles({required this.session});

  final SessionController session;

  @override
  State<_AlbumPassTiles> createState() => _AlbumPassTilesState();
}

class _AlbumPassTilesState extends State<_AlbumPassTiles> {
  // A pass looks up about one album a second.
  static const _refreshEvery = Duration(seconds: 3);

  AlbumPassStatus? _status;
  String? _errorKey;
  var _starting = false;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final status = await widget.session.authorized(
        (api, token) => MusicApi(api).albumPassStatus(token),
      );
      _show(status);
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    }
  }

  void _show(AlbumPassStatus status) {
    if (!mounted) {
      return;
    }
    setState(() {
      _status = status;
      _errorKey = null;
    });
    _refresh?.cancel();
    if (status.running != null) {
      _refresh = Timer(_refreshEvery, _load);
    }
  }

  Future<void> _start() async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _starting = true);
    try {
      final status = await widget.session.authorized(
        (api, token) => MusicApi(api).startAlbumPass(token),
      );
      _show(status);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text('music.fetch_details_started'))),
        );
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    } finally {
      if (mounted) {
        setState(() => _starting = false);
      }
    }
  }

  String _counts(BuildContext context, AlbumPassProgress progress) =>
      context.t('music.pass_counts', {
        'matched': context.number(progress.matched),
        'unmatched': context.number(progress.unmatched),
        'failed': context.number(progress.failed),
      });

  /// How the pass goes: the running one's progress, else how the last ended.
  List<String> _statusLines(BuildContext context) {
    if (_errorKey case final errorKey?) {
      return [context.t(errorKey)];
    }
    final status = _status;
    if (status == null) {
      return const [];
    }
    if (status.running case final running?) {
      return [
        context.t('music.pass_progress', {
          'done': context.number(running.done),
          'albums': context.number(running.albums),
        }),
        _counts(context, running),
      ];
    }
    if (status.last case final last?) {
      return [
        if (switch (status.outcome) {
              AlbumPassOutcome.completed => 'music.pass_completed',
              AlbumPassOutcome.providerUnavailable =>
                'music.pass_provider_unavailable',
              AlbumPassOutcome.failed => 'music.pass_failed',
              null => null,
            }
            case final key?)
          context.t(key),
        _counts(context, last),
      ];
    }
    return [context.t('music.pass_idle')];
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final canStart = status != null && status.running == null && !_starting;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.album),
          title: Text(sourceName(context, 'musicbrainz')),
          subtitle: Text(
            [
              context.t('manage.source_types', {
                'types': context.t(typeTextKey(LibraryType.music)),
              }),
              ..._statusLines(context),
            ].join('\n'),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.travel_explore),
          title: Text(context.t('music.fetch_details')),
          subtitle: Text(context.t('music.fetch_details_help')),
          enabled: canStart,
          onTap: canStart ? _start : null,
        ),
      ],
    );
  }
}
