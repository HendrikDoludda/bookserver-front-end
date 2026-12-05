import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/upload_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The folders inside an added folder, level by level, to choose the one an upload goes into: a
/// folder opens its own, Up goes back a level, and Use this folder closes the screen with the
/// level shown — `/` between its names, empty for the added folder itself.
class FolderChoiceScreen extends StatefulWidget {
  const FolderChoiceScreen({
    super.key,
    required this.session,
    required this.directory,
    this.start = '',
  });

  final SessionController session;
  final ManagedDirectory directory;

  /// The level it opens at.
  final String start;

  @override
  State<FolderChoiceScreen> createState() => _FolderChoiceScreenState();
}

class _FolderChoiceScreenState extends State<FolderChoiceScreen> {
  late var _names = [
    for (final name in widget.start.split('/'))
      if (name.isNotEmpty) name,
  ];

  String get _path => _names.join('/');

  @override
  Widget build(BuildContext context) {
    final location = ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.folder_open),
      title: Text(_names.isEmpty ? widget.directory.path : _path),
      subtitle: _names.isEmpty ? null : Text(widget.directory.path),
    );
    return ListScreen<String>(
      // A new key gives each level a state of its own, which loads its folders.
      key: ValueKey(_path),
      title: context.t('manage.choose_folder'),
      load: () => widget.session.authorized(
        (api, token) =>
            UploadApi(api).folders(token, widget.directory.id, _path),
      ),
      emptyKey: 'manage.subfolders_empty',
      emptyHeader: location,
      reloadKey: 'manage.reload',
      reloadInAppBar: false,
      actions: [
        if (_names.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.arrow_upward),
            tooltip: context.t('manage.folder_up'),
            onPressed: () =>
                setState(() => _names = _names.sublist(0, _names.length - 1)),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_path),
          child: Text(context.t('manage.use_this_folder')),
        ),
      ],
      builder: (context, folders) => ListView(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
        children: [
          location,
          const Divider(),
          for (final folder in folders)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder),
              title: Text(folder),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => setState(() => _names = [..._names, folder]),
            ),
        ],
      ),
    );
  }
}
