import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';

/// A file picked to upload: its name, its size, and its bytes, read from the start each time
/// [open] is called.
class PickedFile {
  const PickedFile({
    required this.name,
    required this.size,
    required this.open,
  });

  final String name;

  /// Its size in bytes; null when the file could not be read.
  final int? size;

  final Stream<List<int>> Function() open;
}

/// What was dropped onto a screen: its files, as picked ones, and the names of its folders, which
/// are left out.
typedef Dropped = ({List<PickedFile> files, List<String> folders});

/// Picks the files to upload through the system's own picker, or takes those dropped onto a screen;
/// one per screen, which has [forget] delete the copies made for it once it closes.
class FilePicking {
  /// [temporary] is the app's temporary folder, where the system puts what it copies for the app.
  FilePicking({Directory? temporary})
    : _temporary = temporary ?? Directory.systemTemp;

  final Directory _temporary;

  /// What the system copied for the app of the files and folders dropped.
  final _copies = <FileSystemEntity>[];

  /// The files picked, none when the picker was closed. [preparing] is called when the system
  /// starts copying them for the app, which takes a while for large files on Android.
  Future<List<PickedFile>> pick({void Function()? preparing}) async {
    final picked = await FilePicker.pickFiles(
      onFileLoading: (status) {
        if (status == FilePickerStatus.picking) {
          preparing?.call();
        }
      },
    );
    return [
      for (final file in picked)
        PickedFile(
          name: file.name,
          size: await file.length(),
          open: file.readAsByteStream,
        ),
    ];
  }

  /// Deletes the copies the system made for the app: of picked files on Android and iOS, and on
  /// macOS of files and folders dropped from apps other than Finder.
  Future<void> forget() async {
    final copies = [..._copies];
    _copies.clear();
    for (final copy in copies) {
      await _delete(copy);
    }
    await FilePicker.clearTemporaryFiles();
  }

  /// The files and folders among [items] dropped onto a screen; what the system copied of them for
  /// the app is noted for [forget].
  Future<Dropped> dropped(List<DropItem> items) async {
    final files = <PickedFile>[];
    final folders = <String>[];
    for (final item in items) {
      // Windows and Linux hand a folder over as a file: only the disk tells them apart.
      final folder =
          item is DropItemDirectory ||
          await FileSystemEntity.isDirectory(item.path);
      if (item.fromPromise) {
        _copies.add(folder ? Directory(item.path) : File(item.path));
      }
      if (folder) {
        folders.add(item.name);
      } else {
        files.add(
          PickedFile(
            name: item.name,
            size: await _length(item),
            open: item.openRead,
          ),
        );
      }
    }
    return (files: files, folders: folders);
  }

  /// Deletes [copy] if it lies inside the app's temporary folder; one that can't be deleted stays.
  Future<void> _delete(FileSystemEntity copy) async {
    try {
      final temporary = await _temporary.resolveSymbolicLinks();
      final path = await copy.resolveSymbolicLinks();
      // A drop that took an original for a copy must never cost the original.
      if (!path.startsWith('$temporary${Platform.pathSeparator}')) {
        return;
      }
      if (copy is Directory) {
        await Directory(path).delete(recursive: true);
      } else {
        await File(path).delete();
      }
    } on FileSystemException {
      return;
    }
  }
}

/// [item]'s size in bytes; null when it can't be read.
Future<int?> _length(DropItem item) async {
  try {
    return await item.length();
  } on FileSystemException {
    return null;
  }
}
