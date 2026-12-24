import 'package:bookserver/data/modules_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The modules compiled into the server, each with its switch: one switched off is gone for
/// everyone until it is switched on again.
class ModulesScreen extends StatefulWidget {
  const ModulesScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<ModulesScreen> createState() => _ModulesScreenState();
}

class _ModulesScreenState extends State<ModulesScreen> {
  /// Whether each module is on, as the server last answered: by the load, then by each switch.
  final _enabled = <String, bool>{};

  /// The module whose switch is on its way to the server; null while none is.
  String? _changing;

  Future<List<ServerModule>> _load() async {
    final modules = await widget.session.authorized(
      (api, token) => ModulesApi(api).modules(token),
    );
    if (mounted) {
      setState(() {
        _enabled
          ..clear()
          ..addAll({for (final module in modules) module.name: module.enabled});
      });
    }
    return modules;
  }

  Future<void> _switch(String name, bool enabled) async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    final modules = ModulesScope.read(context);
    setState(() => _changing = name);
    try {
      final now = await widget.session.authorized(
        (api, token) =>
            ModulesApi(api).switchModule(token, name, enabled: enabled),
      );
      modules.changed(now);
      if (mounted) {
        setState(() => _enabled[now.name] = now.enabled);
      }
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    } finally {
      if (mounted) {
        setState(() => _changing = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListScreen<ServerModule>(
      title: context.t('manage.modules'),
      emptyKey: 'manage.modules_empty',
      reloadKey: 'manage.reload',
      load: _load,
      builder: (context, modules) => ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(Spacing.large),
            child: Text(context.t('manage.modules_help')),
          ),
          for (final module in modules)
            SwitchListTile(
              title: Text(_nameOf(context, module.name)),
              value: _enabled[module.name] ?? module.enabled,
              onChanged: _changing == null
                  ? (on) => _switch(module.name, on)
                  : null,
            ),
        ],
      ),
    );
  }
}

/// The module's name in the user's language; one this app doesn't know by the server's name.
String _nameOf(BuildContext context, String name) => switch (name) {
  'books' => context.t('manage.module_books'),
  'music' => context.t('manage.module_music'),
  'photos' => context.t('manage.module_photos'),
  'reports' => context.t('manage.module_reports'),
  'video' => context.t('manage.module_video'),
  _ => name,
};
