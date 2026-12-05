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

/// Picks the files to upload through the system's own picker.
class FilePicking {
  const FilePicking();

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

  /// Deletes the copies the system made of picked files for the app, on Android and iOS.
  Future<void> forget() => FilePicker.clearTemporaryFiles();
}
