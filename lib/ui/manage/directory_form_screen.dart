import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/library_form_screen.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Adds a folder: its full path on the server, whether the server scans it for books — one it
/// doesn't holds another media server's files, uploaded into it — and whether a scanned one gets a
/// library of its own, of the type chosen, named after the folder unless another name is typed.
/// For the library [libraryId], a library of reports without a folder, only the path is asked.
/// Adding closes the form with `true`.
class DirectoryFormScreen extends StatefulWidget {
  const DirectoryFormScreen({super.key, required this.session, this.libraryId});

  final SessionController session;
  final int? libraryId;

  @override
  State<DirectoryFormScreen> createState() => _DirectoryFormScreenState();
}

class _DirectoryFormScreenState extends State<DirectoryFormScreen> {
  final _path = TextEditingController();
  final _name = TextEditingController();
  var _scanned = true;
  var _ownLibrary = true;

  /// Books' first type while books is on, else the first of a module that is.
  late var _type = LibraryType.values.firstWhere(
    (type) => ModulesScope.read(context).isOn(type.module),
    orElse: () => LibraryType.books,
  );

  /// Whether a library name is typed; until then, and once it is cleared, the name follows the
  /// folder's.
  var _nameTyped = false;

  var _busy = false;
  String? _errorKey;

  @override
  void dispose() {
    _path.dispose();
    _name.dispose();
    super.dispose();
  }

  void _pathChanged(String path) {
    if (!_nameTyped) {
      _name.text = folderName(path);
    }
  }

  Future<void> _add() async {
    final path = _path.text;
    final name = _name.text.trim();
    final scanned = _scanned;
    final libraryId = widget.libraryId;
    final type = scanned && _ownLibrary && libraryId == null ? _type : null;
    setState(() {
      _busy = true;
      _errorKey = null;
    });
    try {
      await widget.session.authorized(
        (api, token) => ManageApi(api).addDirectory(
          token,
          path: path,
          scanned: scanned,
          libraryType: type,
          // Without one, the server names the library after the folder.
          libraryName: type != null && name.isNotEmpty ? name : null,
          libraryId: libraryId,
        ),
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
    final theme = Theme.of(context);
    final asksLibrary = widget.libraryId == null;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('manage.add_folder')),
        actions: [
          TextButton(
            onPressed: _busy ? null : _add,
            child: Text(context.t('manage.add')),
          ),
        ],
      ),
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
                  if (_errorKey case final errorKey?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.medium),
                      child: Text(
                        context.t(errorKey),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  TextField(
                    controller: _path,
                    enabled: !_busy,
                    onChanged: _pathChanged,
                    decoration: InputDecoration(
                      labelText: context.t('manage.folder_path'),
                      helperText: context.t('manage.folder_path_help'),
                      helperMaxLines: 2,
                    ),
                  ),
                  if (asksLibrary) ...[
                    const SizedBox(height: Spacing.medium),
                    SwitchListTile(
                      value: _scanned,
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.t('manage.scan_for_books')),
                      subtitle: Text(
                        context.t(
                          _scanned
                              ? 'manage.scan_for_books_on'
                              : 'manage.scan_for_books_off',
                        ),
                      ),
                      onChanged: _busy
                          ? null
                          : (on) => setState(() => _scanned = on),
                    ),
                  ],
                  if (asksLibrary && _scanned)
                    SwitchListTile(
                      value: _ownLibrary,
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.t('manage.own_library')),
                      subtitle: Text(
                        context.t(
                          _ownLibrary
                              ? 'manage.own_library_on'
                              : 'manage.own_library_off',
                        ),
                      ),
                      onChanged: _busy
                          ? null
                          : (on) => setState(() => _ownLibrary = on),
                    ),
                  if (asksLibrary && _scanned && _ownLibrary) ...[
                    const SizedBox(height: Spacing.medium),
                    TextField(
                      controller: _name,
                      enabled: !_busy,
                      onChanged: (name) => _nameTyped = name.isNotEmpty,
                      decoration: InputDecoration(
                        labelText: context.t('manage.library_name'),
                      ),
                    ),
                    const SizedBox(height: Spacing.medium),
                    DropdownButtonFormField<LibraryType>(
                      initialValue: _type,
                      decoration: InputDecoration(
                        labelText: context.t('manage.type'),
                      ),
                      items: [
                        for (final type in LibraryType.values)
                          if (type == _type ||
                              ModulesScope.of(context).isOn(type.module))
                            DropdownMenuItem(
                              value: type,
                              child: Text(context.t(typeTextKey(type))),
                            ),
                      ],
                      onChanged: _busy
                          ? null
                          : (type) => setState(() => _type = type ?? _type),
                    ),
                  ],
                  if (_scanned) ...[
                    const SizedBox(height: Spacing.large),
                    Text(
                      context.t('manage.folder_scanned'),
                      style: theme.textTheme.bodySmall,
                    ),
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

/// The last part of [path], the folder's own name — `Manga` for `/books/Manga/` — in a path
/// written with `/` or, on a Windows server, `\`.
String folderName(String path) => path
    .split(RegExp(r'[/\\]'))
    .lastWhere((part) => part.isNotEmpty, orElse: () => '');
