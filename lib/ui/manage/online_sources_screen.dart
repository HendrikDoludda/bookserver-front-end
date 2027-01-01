import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/library_form_screen.dart';
import 'package:bookserver/ui/manage/metadata_contact_screen.dart';
import 'package:bookserver/ui/manage/online_pass_tiles.dart';
import 'package:bookserver/ui/manage/provider_key_screen.dart';
import 'package:bookserver/ui/manage/video_details_tiles.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:material_ui/material_ui.dart';

/// The server's names for the source of movies and shows, and for the one that helps out with
/// shows.
const _tmdb = 'tmdb';
const _tvmaze = 'tvmaze';

/// The contact the sources that ask for one are told, opening the screen that sets it, while books
/// or music is on; then every online source of the modules that are on, with the library types it
/// serves. One that answers only with the admin's own key says whether one is set, and opens the
/// screen that sets or removes it. MusicBrainz and TMDB come last, each with how its pass over the
/// albums or the movies and shows goes, and starting one; TMDB also with its language, the
/// switch that has TVmaze asked too and the titles without an entry.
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
    final books = modules.isOn('books');
    final music = modules.isOn('music');
    final sources = books || modules.isOn('video')
        ? await widget.session.authorized(
            (api, token) => ManageApi(api).metadataProviders(token),
          )
        : const <MetadataProvider>[];
    if (sources.isEmpty && !music) {
      return const [];
    }
    return [
      if (books || music) ?await _loadContact(),
      for (final source in sources)
        if (source.name != _tmdb && source.name != _tvmaze) _SourceRow(source),
      if (music) const _MusicBrainzRow(),
      for (final source in sources)
        if (source.name == _tmdb)
          _TmdbRow(
            source,
            await widget.session.authorized(
              (api, token) => VideoApi(api).detailsSettings(token),
            ),
          ),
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

  Widget _sourceTile(
    BuildContext context,
    MetadataProvider source, {
    List<String> more = const [],
  }) => ListTile(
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
        ...more,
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

  Widget _musicBrainzTiles() => OnlinePassTiles(
    texts: OnlinePassTexts.albums,
    load: () => widget.session.authorized(
      (api, token) => MusicApi(api).albumPassStatus(token),
    ),
    start: () => widget.session.authorized(
      (api, token) => MusicApi(api).startAlbumPass(token),
    ),
    source: (context, statusLines) => ListTile(
      leading: const Icon(Icons.album),
      title: Text(sourceName(context, 'musicbrainz')),
      subtitle: Text(
        [
          context.t('manage.source_types', {
            'types': context.t(typeTextKey(LibraryType.music)),
          }),
          ...statusLines,
        ].join('\n'),
      ),
    ),
  );

  Widget _tmdbTiles(MetadataProvider source, VideoDetailsSettings settings) =>
      OnlinePassTiles(
        texts: OnlinePassTexts.videos,
        canRun: source.keySet || settings.tvmaze,
        load: () => widget.session.authorized(
          (api, token) => VideoApi(api).passStatus(token),
        ),
        start: () => widget.session.authorized(
          (api, token) => VideoApi(api).startPass(token),
        ),
        source: (context, statusLines) =>
            _sourceTile(context, source, more: statusLines),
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
              _MusicBrainzRow() => [const Divider(), _musicBrainzTiles()],
              _TmdbRow(:final source, :final settings) => [
                const Divider(),
                _tmdbTiles(source, settings),
                VideoDetailsTiles(
                  session: widget.session,
                  settings: settings,
                  onChanged: () => setState(() => _generation++),
                ),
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

final class _TmdbRow extends _Row {
  const _TmdbRow(this.source, this.settings);

  final MetadataProvider source;
  final VideoDetailsSettings settings;
}
