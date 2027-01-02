import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/upload_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/manage/file_picking.dart';
import 'package:bookserver/ui/manage/folder_choice_screen.dart';
import 'package:bookserver/ui/media/media_names.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/size_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

// Long enough that a folder name typed in one go is previewed once, short enough to feel immediate.
const _pause = Duration(milliseconds: 300);

/// Puts files into one of the folders the server scans: the added folder, a folder inside it —
/// typed, or chosen level by level — and the files, picked or, on a desktop, dropped onto the
/// screen, each previewed as the scan will read its name, which a rename changes before anything is
/// sent. Upload sends them one after another, each line ending uploaded or with why not; a failure
/// leaves the rest going, and Upload sends again what hasn't arrived. Leaving while a file is sent
/// asks first, and stops the upload.
class UploadScreen extends StatefulWidget {
  const UploadScreen({super.key, required this.session, this.picking});

  final SessionController session;

  /// The picker the screen uses; one of its own when null.
  final FilePicking? picking;

  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

/// One file of the list: the file, the name it goes up as, what the latest preview said of it,
/// and how its upload went.
class _Line {
  _Line(this.file) : name = file.name, unreadable = file.size == null;

  final PickedFile file;
  String name;

  /// What the latest preview said of the file; null until one answered.
  FilePreview? preview;

  /// The file can't be read: it is gone, or never told its size.
  bool unreadable;

  /// Why its last upload failed, as a catalog key; cleared when it is renamed or sent again.
  String? problemKey;

  /// Where it lies inside the added folder once uploaded.
  String? storedAt;

  bool get sendable =>
      storedAt == null && !unreadable && preview is AcceptedFile;
}

class _UploadScreenState extends State<UploadScreen> {
  final _folder = TextEditingController();
  final _progress = ValueNotifier<double?>(0);
  final _lines = <_Line>[];
  late final _picker = widget.picking ?? FilePicking();

  /// The added folders; null until they loaded.
  List<ManagedDirectory>? _directories;
  String? _loadErrorKey;
  int? _directoryId;

  Timer? _waiting;

  /// Counts the previews: an answer to any but the latest is dropped.
  var _previews = 0;
  var _previewing = false;

  /// The folder field changed since the latest preview started.
  var _stale = false;
  UploadPreview? _preview;
  String? _previewErrorKey;

  var _picking = false;
  var _preparing = false;

  /// Files were picked or dropped: the system may have copied some for the app.
  var _added = false;

  /// Files are dragged over the screen.
  var _dragging = false;

  /// The file on its way while an upload runs, and what stops the run.
  _Line? _sending;
  Completer<void>? _cancel;

  bool get _uploading => _cancel != null;

  /// Files may be added: there is an added folder to put them into, and no upload runs.
  bool get _adding => (_directories?.isNotEmpty ?? false) && !_uploading;

  ManagedDirectory? get _directory => _directories
      ?.where((directory) => directory.id == _directoryId)
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _stop();
    _waiting?.cancel();
    _folder.dispose();
    _progress.dispose();
    if (_added) {
      unawaited(_picker.forget());
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final directories = await widget.session.authorized(
        (api, token) => ManageApi(api).directories(token),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _directories = directories;
        _directoryId = directories.firstOrNull?.id;
      });
      if (directories.isNotEmpty) {
        await _refresh();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _loadErrorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    }
  }

  void _reload() {
    setState(() => _loadErrorKey = null);
    _load();
  }

  void _chooseDirectory(int? id) {
    if (id == null || id == _directoryId) {
      return;
    }
    setState(() {
      _directoryId = id;
      _preview = null;
    });
    unawaited(_refresh());
  }

  void _typed(String _) {
    _waiting?.cancel();
    _waiting = Timer(_pause, _refresh);
    if (!_stale) {
      setState(() => _stale = true);
    }
  }

  /// Previews the files not uploaded yet in the folder typed — the folder alone without any.
  Future<void> _refresh() async {
    _waiting?.cancel();
    final directory = _directory;
    if (directory == null) {
      return;
    }
    final preview = ++_previews;
    final lines = [
      for (final line in _lines)
        if (line.storedAt == null) line,
    ];
    setState(() {
      _previewing = true;
      _stale = false;
    });
    try {
      final answer = await _previewOf(directory, _folder.text, [
        for (final line in lines) line.name,
      ]);
      if (mounted && preview == _previews) {
        setState(() {
          _preview = answer;
          _previewErrorKey = null;
          for (final (index, line) in lines.indexed) {
            line.preview = answer.files[index];
          }
        });
      }
    } on Exception catch (error) {
      if (mounted && preview == _previews) {
        setState(() {
          _preview = null;
          _previewErrorKey = errorTextKey(error, CatalogScope.of(context));
          for (final line in lines) {
            line.preview = null;
          }
        });
      }
    } finally {
      if (mounted && preview == _previews) {
        setState(() => _previewing = false);
      }
    }
  }

  /// One preview of [names] in [folder] of [directory], asked in parts of at most
  /// [UploadApi.maxPreviewNames]; at least one, for the folder alone.
  Future<UploadPreview> _previewOf(
    ManagedDirectory directory,
    String folder,
    List<String> names,
  ) async {
    UploadPreview? first;
    final files = <FilePreview>[];
    for (
      var start = 0;
      start == 0 || start < names.length;
      start += UploadApi.maxPreviewNames
    ) {
      final part = names.sublist(
        start,
        min(start + UploadApi.maxPreviewNames, names.length),
      );
      final preview = await widget.session.authorized(
        (api, token) =>
            UploadApi(api)
                .preview(token, directory.id, folder: folder, names: part),
      );
      first ??= preview;
      files.addAll(preview.files);
    }
    return UploadPreview(
      folder: first!.folder,
      newFolders: first.newFolders,
      room: first.room,
      files: files,
    );
  }

  Future<void> _browse() async {
    final directory = _directory;
    if (directory == null) {
      return;
    }
    final chosen = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => FolderChoiceScreen(
          session: widget.session,
          directory: directory,
          start: _existingFolder(),
        ),
      ),
    );
    if (chosen != null && mounted) {
      _folder.text = chosen;
      await _refresh();
    }
  }

  /// The part of the folder that exists already, as the latest preview found it.
  String _existingFolder() {
    final preview = _preview;
    if (preview == null) {
      return '';
    }
    final names = [
      for (final name in preview.folder.split('/'))
        if (name.isNotEmpty) name,
    ];
    return names.sublist(0, names.length - preview.newFolders.length).join('/');
  }

  Future<void> _add() async {
    // Taken now: the screen may be closed by the time the picker fails.
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _picking = true);
    try {
      final files = await _picker.pick(
        preparing: () {
          if (mounted) {
            setState(() => _preparing = true);
          }
        },
      );
      _added = true;
      if (mounted && files.isNotEmpty) {
        setState(() => _lines.addAll([for (final file in files) _Line(file)]));
        await _refresh();
      }
    } on Exception {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text('manage.picker_unavailable'))),
        );
    } finally {
      if (mounted) {
        setState(() {
          _picking = false;
          _preparing = false;
        });
      }
    }
  }

  /// Adds the files dropped onto the screen; the folders among them are left out, and said so.
  Future<void> _drop(List<DropItem> items) async {
    if (!_adding) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    final dropped = await _picker.dropped(items);
    _added = true;
    if (!mounted) {
      return;
    }
    if (dropped.folders.isNotEmpty) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              catalog.plural('manage.dropped_folders', dropped.folders.length),
            ),
          ),
        );
    }
    if (dropped.files.isEmpty) {
      return;
    }
    setState(
      () => _lines.addAll([for (final file in dropped.files) _Line(file)]),
    );
    // An upload started meanwhile previews them once it ends.
    if (!_uploading) {
      await _refresh();
    }
  }

  Future<void> _rename(_Line line) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(name: line.name),
    );
    if (name == null || name == line.name || !mounted) {
      return;
    }
    setState(() {
      line
        ..name = name
        ..problemKey = null
        ..preview = null;
    });
    await _refresh();
  }

  Future<void> _remove(_Line line) async {
    setState(() => _lines.remove(line));
    await _refresh();
  }

  /// Sends every file the preview accepted, one after another, into the folder it resolved.
  Future<void> _upload() async {
    final directory = _directory;
    final preview = _preview;
    if (directory == null || preview == null || _uploading) {
      return;
    }
    final catalog = CatalogScope.of(context);
    final cancel = Completer<void>();
    final lines = [
      for (final line in _lines)
        if (line.sendable) line,
    ];
    setState(() => _cancel = cancel);
    for (final line in lines) {
      if (!mounted || cancel.isCompleted) {
        break;
      }
      final size = line.file.size!;
      _progress.value = 0;
      setState(() {
        _sending = line;
        line.problemKey = null;
      });
      try {
        line.storedAt = await widget.session.authorized(
          (api, token) => UploadApi(api).upload(
            token,
            directory.id,
            folder: preview.folder,
            name: line.name,
            body: line.file.open(),
            length: size,
            onProgress: (sent) {
              if (mounted) {
                // The bar runs on once every byte went: the server still syncs and places it.
                _progress.value = sent < size ? sent / size : null;
              }
            },
            cancel: cancel.future,
          ),
        );
      } on UploadCancelled {
        break;
      } on FileSystemException {
        line.unreadable = true;
      } on ConnectionException catch (error) {
        await _settle(line, directory, preview.folder, size, error, catalog);
      } on Exception catch (error) {
        line.problemKey = errorTextKey(error, catalog);
      }
    }
    if (mounted) {
      setState(() {
        _sending = null;
        _cancel = null;
      });
      await _refresh();
    }
  }

  /// Settles [line] after its connection broke: the file arrived if a preview now finds its name
  /// taken, as only the answer was lost; else the failure stands, or the drive's lack of room.
  Future<void> _settle(
    _Line line,
    ManagedDirectory directory,
    String folder,
    int size,
    ConnectionException broken,
    Catalog catalog,
  ) async {
    try {
      final again = await widget.session.authorized(
        (api, token) => UploadApi(api)
            .preview(token, directory.id, folder: folder, names: [line.name]),
      );
      switch (again.files.single) {
        case RefusedFile(problem: 'file_taken'):
          line.storedAt = folder.isEmpty ? line.name : '$folder/${line.name}';
        case AcceptedFile() when size > again.room:
          line.problemKey = 'errors.insufficient_storage';
        case _:
          line.problemKey = errorTextKey(broken, catalog);
      }
    } on Exception catch (error) {
      line.problemKey = errorTextKey(error, catalog);
    }
  }

  void _stop() {
    if (_cancel case final cancel? when !cancel.isCompleted) {
      cancel.complete();
    }
  }

  Future<void> _leave() async {
    final stop = await confirmDelete(
      context,
      titleKey: 'manage.upload_leave_question',
      explanationKey: 'manage.upload_leave_explanation',
      confirmKey: 'manage.upload_leave',
      cancelKey: 'manage.upload_keep',
    );
    if (stop && mounted) {
      _stop();
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final directories = _directories;
    final loading = directories == null && _loadErrorKey == null;
    final screen = Scaffold(
      appBar: AppBar(
        title: Text(context.t('manage.upload')),
        actions: [
          if (directories != null && directories.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: context.t('manage.reload'),
              onPressed: _uploading ? null : _refresh,
            ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          switch ((directories, _loadErrorKey)) {
            (_, final errorKey?) => Notice(
              text: context.t(errorKey),
              color: Theme.of(context).colorScheme.error,
              action: FilledButton.tonal(
                onPressed: _reload,
                child: Text(context.t('manage.reload')),
              ),
            ),
            (null, null) => const SizedBox.shrink(),
            ([], null) => Notice(text: context.t('manage.upload_no_folders')),
            (final listed?, null) => _form(context, listed),
          },
          if (loading || _previewing)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
          if (_dragging && _adding) const _DropHint(),
        ],
      ),
      bottomNavigationBar: directories != null && directories.isNotEmpty
          ? _buttons(context)
          : null,
    );
    return PopScope(
      canPop: !_uploading,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_leave());
        }
      },
      child: isPhoneOrTablet()
          ? screen
          : DropTarget(
              onDragEntered: (_) => setState(() => _dragging = true),
              onDragExited: (_) => setState(() => _dragging = false),
              onDragDone: (details) => unawaited(_drop(details.files)),
              child: screen,
            ),
    );
  }

  Widget _form(BuildContext context, List<ManagedDirectory> directories) {
    final theme = Theme.of(context);
    final preview = _preview;
    final texts = _textsFor(_directory);
    final need = _lines
        .where((line) => line.sendable)
        .fold(0, (sum, line) => sum + line.file.size!);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.reading),
        child: ListView(
          padding: const EdgeInsets.all(Spacing.medium),
          children: [
            DropdownButtonFormField<int>(
              initialValue: _directoryId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.t('manage.upload_directory'),
              ),
              items: [
                for (final directory in directories)
                  DropdownMenuItem(
                    value: directory.id,
                    child: Text(
                      directory.path,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _uploading ? null : _chooseDirectory,
            ),
            const SizedBox(height: Spacing.medium),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.small,
              children: [
                Expanded(
                  child: TextField(
                    controller: _folder,
                    enabled: !_uploading,
                    onChanged: _typed,
                    decoration: InputDecoration(
                      labelText: context.t('manage.upload_folder'),
                      helperText: context.t(texts.folderHelp),
                      helperMaxLines: 3,
                      errorText: switch (_previewErrorKey) {
                        final key? => context.t(key),
                        null => null,
                      },
                      errorMaxLines: 4,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.small),
                  child: OutlinedButton(
                    onPressed: _uploading ? null : _browse,
                    child: Text(context.t('manage.browse_folders')),
                  ),
                ),
              ],
            ),
            if (preview != null) ...[
              const SizedBox(height: Spacing.medium),
              Text(_folderLine(context, preview)),
              Text(
                context.t('manage.upload_room', {
                  'size': sizeText(context, preview.room),
                }),
                style: theme.textTheme.bodySmall,
              ),
              if (need > preview.room)
                Text(
                  context.t('manage.upload_room_short', {
                    'need': sizeText(context, need),
                    'room': sizeText(context, preview.room),
                  }),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
            ],
            const SizedBox(height: Spacing.small),
            const Divider(),
            if (_preparing)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.t('manage.upload_preparing')),
                subtitle: const LinearProgressIndicator(),
              )
            else if (_lines.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.medium),
                child: Text(context.t(texts.empty)),
              ),
            for (final line in _lines) _lineTile(context, line),
            if (_lines.any((line) => line.storedAt != null))
              Padding(
                padding: const EdgeInsets.only(top: Spacing.medium),
                child: Text(
                  context.t(texts.note),
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _lineTile(BuildContext context, _Line line) {
    final colors = Theme.of(context).colorScheme;
    final catalog = CatalogScope.of(context);
    final error = TextStyle(color: colors.error);
    final (Widget icon, String? text, TextStyle? style) = switch (line) {
      _Line(storedAt: final path?) => (
        Icon(Icons.check_circle, color: colors.primary),
        context.t('manage.upload_arrived', {'path': path}),
        null,
      ),
      _Line(unreadable: true) => (
        Icon(Icons.error_outline, color: colors.error),
        context.t('manage.upload_unreadable'),
        error,
      ),
      _Line(problemKey: final key?) => (
        Icon(Icons.error_outline, color: colors.error),
        context.t(key),
        error,
      ),
      _Line(preview: RefusedFile(:final problem)) => (
        Icon(Icons.block, color: colors.error),
        context.t(
          catalog.has('errors.$problem')
              ? 'errors.$problem'
              : 'connection.unexpected_answer',
        ),
        error,
      ),
      _Line(preview: final AcceptedFile file) => (
        Tooltip(
          message: context.t(_kindKey(file)),
          child: Icon(
            _kindIcon(file),
            semanticLabel: context.t(_kindKey(file)),
          ),
        ),
        _destination(context, file),
        null,
      ),
      _ => (const Icon(Icons.insert_drive_file_outlined), null, null),
    };
    final sending = identical(line, _sending);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: icon,
      title: Text(line.name),
      subtitle: text == null && !sending
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (text != null) Text(text, style: style),
                if (sending)
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.small),
                    child: ValueListenableBuilder(
                      valueListenable: _progress,
                      builder: (context, share, _) =>
                          LinearProgressIndicator(value: share),
                    ),
                  ),
              ],
            ),
      trailing: _uploading || line.storedAt != null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!line.unreadable)
                  IconButton(
                    icon: const Icon(Icons.edit),
                    tooltip: context.t('manage.rename'),
                    onPressed: () => _rename(line),
                  ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: context.t('manage.remove'),
                  onPressed: () => _remove(line),
                ),
              ],
            ),
    );
  }

  /// Add files and Upload, Upload on the hand's side on a phone or tablet and on the right on a
  /// desktop.
  Widget _buttons(BuildContext context) {
    final sendable = _lines.where((line) => line.sendable).length;
    final ready =
        !_uploading &&
        !_previewing &&
        !_stale &&
        _preview != null &&
        sendable > 0;
    final add = OutlinedButton.icon(
      onPressed: _uploading || _picking ? null : _add,
      icon: const Icon(Icons.add),
      label: Text(context.t('manage.add_files')),
    );
    final send = FilledButton(
      onPressed: ready ? _upload : null,
      child: Text(
        _uploading
            ? context.t('manage.uploading')
            : context.plural('manage.upload_send', sendable),
      ),
    );
    final onLeft =
        isPhoneOrTablet() &&
        PreferencesScope.of(context).preferences.handedness == Handedness.left;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.medium),
        child: Row(
          // Physical sides, as the thumb's controls are: a right-to-left language turns nothing.
          textDirection: TextDirection.ltr,
          children: onLeft
              ? [send, const Spacer(), add]
              : [add, const Spacer(), send],
        ),
      ),
    );
  }
}

/// What the screen shows over its form while files are dragged over it.
class _DropHint extends StatelessWidget {
  const _DropHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onPrimaryContainer;
    return IgnorePointer(
      child: ColoredBox(
        color: theme.colorScheme.primaryContainer,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: Spacing.small,
            children: [
              Icon(Icons.file_download_outlined, color: color),
              Text(
                context.t('manage.drop_files'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where the files go, as the preview resolved the folder.
String _folderLine(BuildContext context, UploadPreview preview) =>
    switch ((preview.folder, preview.newFolders)) {
      ('', _) => context.t('manage.upload_into_itself'),
      (final folder, []) => context.t('manage.upload_into', {'folder': folder}),
      (final folder, final made) => context.t('manage.upload_into_new', {
        'folder': folder,
        'new': made.join('/'),
      }),
    };

/// The keys of what the form says of [directory]: how folders are typed, which files it takes, and
/// when the uploaded ones show up.
({String folderHelp, String empty, String note}) _textsFor(
  ManagedDirectory? directory,
) => switch (directory) {
  ManagedDirectory(scanned: false) => (
    folderHelp: 'manage.upload_folder_help',
    empty: 'manage.upload_files_empty_media',
    note: 'manage.upload_media_note',
  ),
  ManagedDirectory(libraryType: LibraryType.movies) => (
    folderHelp: 'manage.upload_folder_help_movies',
    empty: 'manage.upload_files_empty_movies',
    note: 'manage.upload_scan_note_videos',
  ),
  ManagedDirectory(libraryType: LibraryType.shows) => (
    folderHelp: 'manage.upload_folder_help_shows',
    empty: 'manage.upload_files_empty_shows',
    note: 'manage.upload_scan_note_videos',
  ),
  _ => (
    folderHelp: 'manage.upload_folder_help',
    empty: 'manage.upload_files_empty',
    note: 'manage.upload_scan_note',
  ),
};

/// What becomes of an accepted file once it is uploaded.
String _destination(BuildContext context, AcceptedFile file) => switch (file) {
  final BookFile file => _bookDestination(context, file),
  final MovieFile file => [
    if (file.isNew)
      context.t('manage.upload_new_movie', {
        'title': _dated(file.title, file.year),
      })
    else
      _dated(file.title, file.year),
    ?file.version,
    if (!file.isNew) context.t('manage.upload_another_version'),
  ].join(' · '),
  final EpisodeFile file => [
    if (file.isNewShow)
      context.t('manage.upload_new_show', {
        'title': _dated(file.show, file.year),
      })
    else
      _dated(file.show, file.year),
    ?_placeText(context, file.place),
    ?file.title,
    ?file.version,
    if (!file.isNew) context.t('manage.upload_another_version'),
  ].join(' · '),
  SubtitleFile(video: null) => context.t('manage.upload_subtitle_alone'),
  SubtitleFile(:final video?, :final language) => [
    context.t('manage.upload_subtitle_for', {'video': video}),
    if (language != null) languageName(language),
  ].join(' · '),
  PictureFile(title: null) => context.t('manage.upload_picture_alone'),
  PictureFile(:final title?, :final place) => context.t(
    'manage.upload_picture_for',
    {
      'title': [title, ?_placeText(context, place)].join(' · '),
    },
  ),
  TrailerFile(title: null) => context.t('manage.upload_trailer_alone'),
  TrailerFile(:final title?) => context.t('manage.upload_trailer_for', {
    'title': title,
  }),
};

/// [title] with its year as movies and shows are named on disk: `Heat (1995)`.
String _dated(String title, int? year) =>
    year == null ? title : '$title ($year)';

/// The season or the episodes at [place]; null for a show as a whole.
String? _placeText(BuildContext context, ShowPlace place) => switch (place) {
  (season: _, episodes: _, airedOn: final day?) => dayText(context, day),
  (season: null, episodes: _, airedOn: _) => null,
  (season: 0, episodes: [], airedOn: _) => context.t('media.season_specials'),
  (season: final season?, episodes: [], airedOn: _) => context.t(
    'media.season_number',
    {'number': season},
  ),
  (season: final season?, episodes: [final number], airedOn: _) => context.t(
    'media.season_episode',
    {'season': season, 'number': number},
  ),
  (season: final season?, episodes: final numbers, airedOn: _) => context.t(
    'manage.upload_episodes',
    {'season': season, 'numbers': numbers.join(', ')},
  ),
};

/// The series an accepted file's book joins, or the one it starts, with its volume and chapter; a
/// media file is stored as it is.
String _bookDestination(BuildContext context, BookFile file) {
  if (file.kind == UploadKind.media) {
    return context.t('manage.upload_media');
  }
  final name = numbersName(context, file.volume, file.chapter);
  return switch ((file.series, name)) {
    (final series?, final name?) => context.t('manage.upload_joins_as', {
      'series': series.name,
      'name': name,
    }),
    (final series?, null) => context.t('manage.upload_joins', {
      'series': series.name,
    }),
    (null, final name?) => context.t('manage.upload_new_series_as', {
      'title': file.title,
      'name': name,
    }),
    (null, null) => context.t('manage.upload_new_series', {
      'title': file.title,
    }),
  };
}

String _kindKey(AcceptedFile file) => switch (file) {
  BookFile(:final kind) => switch (kind) {
    UploadKind.book => 'manage.file_book',
    UploadKind.page => 'manage.file_page',
    UploadKind.comicInfo => 'manage.file_comic_info',
    UploadKind.media => 'manage.file_media',
    UploadKind.track => 'manage.file_track',
    UploadKind.cover => 'manage.file_cover',
  },
  MovieFile() || EpisodeFile() => 'manage.file_video',
  SubtitleFile() => 'manage.file_subtitle',
  PictureFile() => 'manage.file_picture',
  TrailerFile() => 'manage.file_trailer',
};

IconData _kindIcon(AcceptedFile file) => switch (file) {
  BookFile(:final kind) => switch (kind) {
    UploadKind.book => Icons.menu_book,
    UploadKind.page => Icons.image_outlined,
    UploadKind.comicInfo => Icons.description_outlined,
    UploadKind.media => Icons.movie_outlined,
    UploadKind.track => Icons.audiotrack_outlined,
    UploadKind.cover => Icons.photo_outlined,
  },
  MovieFile() || EpisodeFile() => Icons.movie_outlined,
  SubtitleFile() => Icons.subtitles_outlined,
  PictureFile() => Icons.photo_outlined,
  TrailerFile() => Icons.theaters_outlined,
};

/// Asks for a file's new name: the old one, its part before the extension selected.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.name});

  final String name;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.name)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: switch (widget.name.lastIndexOf('.')) {
        > 0 && final dot => dot,
        _ => widget.name.length,
      },
    );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() =>
      Navigator.of(context).pop(_name.text.isEmpty ? null : _name.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.t('manage.rename_file')),
      content: TextField(
        controller: _name,
        autofocus: true,
        decoration: InputDecoration(labelText: context.t('manage.file_name')),
        onSubmitted: (_) => _done(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t('manage.cancel')),
        ),
        FilledButton(onPressed: _done, child: Text(context.t('manage.rename'))),
      ],
    );
  }
}
