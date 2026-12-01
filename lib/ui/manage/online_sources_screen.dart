import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/library_form_screen.dart';
import 'package:bookserver/ui/manage/metadata_contact_screen.dart';
import 'package:bookserver/ui/manage/provider_key_screen.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:material_ui/material_ui.dart';

/// The contact the sources that ask for one are told, opening the screen that sets it; then every
/// online source the server looks series up through, with the library types it serves. One that
/// answers only with the admin's own key says whether one is set, and opens the screen that sets
/// or removes it.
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
    final sources = await widget.session.authorized(
      (api, token) => ManageApi(api).metadataProviders(token),
    );
    if (sources.isEmpty) {
      return const [];
    }
    return [
      ?await _loadContact(),
      for (final source in sources) _SourceRow(source),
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
