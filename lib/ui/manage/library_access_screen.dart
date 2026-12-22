import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/users_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Which libraries the member [user] sees: all of them, or the ones ticked. Each change is saved
/// as it is made.
class LibraryAccessScreen extends StatefulWidget {
  const LibraryAccessScreen({
    super.key,
    required this.session,
    required this.user,
  });

  final SessionController session;
  final ManagedUser user;

  @override
  State<LibraryAccessScreen> createState() => _LibraryAccessScreenState();
}

class _LibraryAccessScreenState extends State<LibraryAccessScreen> {
  /// What they see, as the server last answered it.
  LibraryAccess? _access;
  var _changing = false;

  /// Counts the changes sent: a load that one overtook holds an older answer.
  var _changes = 0;

  Future<List<ManagedLibrary>> _load() async {
    final changes = _changes;
    final (libraries, access) = await widget.session.authorized(
      (api, token) async => (
        await ManageApi(api).libraries(token),
        await UsersApi(api).libraryAccess(token, widget.user.id),
      ),
    );
    if (mounted && changes == _changes) {
      setState(() => _access = access);
    }
    return libraries;
  }

  Future<void> _change(LibraryAccess access) async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    _changes++;
    setState(() => _changing = true);
    try {
      final now = await widget.session.authorized(
        (api, token) =>
            UsersApi(api).setLibraryAccess(token, widget.user.id, access),
      );
      if (mounted) {
        setState(() => _access = now);
      }
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    } finally {
      if (mounted) {
        setState(() => _changing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final username = {'username': widget.user.username};
    return ListScreen<ManagedLibrary>(
      title: context.t('manage.user_libraries', username),
      emptyKey: 'manage.libraries_empty',
      // The switch is of use before the first library: it decides whether they will see it.
      buildEmpty: true,
      reloadKey: 'manage.reload',
      load: _load,
      builder: (context, libraries) => switch (_access) {
        null => const SizedBox.shrink(),
        final access => _choice(context, libraries, access, username),
      },
    );
  }

  Widget _choice(
    BuildContext context,
    List<ManagedLibrary> libraries,
    LibraryAccess access,
    Map<String, String> username,
  ) {
    final ticked = access.libraryIds;
    return ListView(
      children: [
        SwitchListTile(
          title: Text(context.t('manage.all_libraries')),
          subtitle: Text(context.t('manage.all_libraries_help', username)),
          value: access.all,
          onChanged: _changing
              ? null
              : (all) => _change(LibraryAccess(all: all, libraryIds: ticked)),
        ),
        if (!access.all) ...[
          if (ticked.isEmpty)
            Padding(
              padding: const EdgeInsets.all(Spacing.large),
              child: Text(context.t('manage.no_library_seen', username)),
            ),
          for (final library in libraries)
            CheckboxListTile(
              title: Text(library.name),
              value: ticked.contains(library.id),
              // The ticks of libraries not listed here, whose module is off, go along unchanged.
              onChanged: _changing
                  ? null
                  : (on) => _change(
                      LibraryAccess(
                        all: false,
                        libraryIds: on ?? false
                            ? {...ticked, library.id}
                            : ticked.difference({library.id}),
                      ),
                    ),
            ),
        ],
      ],
    );
  }
}
