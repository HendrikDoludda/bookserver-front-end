import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/library_form_screen.dart';
import 'package:bookserver/ui/manage/provider_key_screen.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:material_ui/material_ui.dart';

/// Every online source the server looks series up through, with the library types it serves; one
/// that answers only with the admin's own key says whether one is set, and opens the screen that
/// sets or removes it.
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
  // A new key gives the list a new state, which loads the sources again.
  var _generation = 0;

  Future<List<MetadataProvider>> _load() => widget.session.authorized(
    (api, token) => ManageApi(api).metadataProviders(token),
  );

  /// Opens the key screen of [source], and loads the list again once its key changed.
  Future<void> _openKey(MetadataProvider source) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProviderKeyScreen(
          session: widget.session,
          source: source,
          openLink: widget.openLink,
        ),
      ),
    );
    if (changed == true && mounted) {
      setState(() => _generation++);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListScreen<MetadataProvider>(
      key: ValueKey(_generation),
      title: context.t('manage.online_sources'),
      emptyKey: 'manage.online_sources_empty',
      reloadKey: 'manage.reload',
      load: _load,
      builder: (context, sources) => ListView(
        children: [
          for (final source in sources)
            ListTile(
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
                    context.t(
                      source.keySet ? 'manage.key_set' : 'manage.key_missing',
                    ),
                ].join('\n'),
              ),
              trailing: source.needsKey
                  ? const Icon(Icons.chevron_right)
                  : null,
              onTap: source.needsKey ? () => _openKey(source) : null,
            ),
        ],
      ),
    );
  }
}
