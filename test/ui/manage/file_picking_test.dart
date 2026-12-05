import 'dart:typed_data';

import 'package:bookserver/ui/manage/file_picking.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';

/// A picked file whose bytes are [bytes]; its length unknown when they are null.
final class _FakeFile extends PlatformFile {
  _FakeFile(this.name, this.bytes);

  @override
  final String name;

  final List<int>? bytes;

  /// How often its bytes were read.
  var opened = 0;

  @override
  Uri get uri => Uri.file('/picked/$name');

  @override
  get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => null;

  @override
  Future<int?> length() async => bytes?.length;

  @override
  Future<Uint8List> readAsBytes() => throw UnimplementedError();

  @override
  Stream<Uint8List> readAsByteStream() {
    opened++;
    return Stream.value(Uint8List.fromList(bytes!));
  }
}

/// The system's picker: it answers [files], after the statuses [statuses], or throws [failure].
class _FakePicker extends FilePickerPlatform {
  _FakePicker(this.files, {this.statuses = const [], this.failure});

  final List<PlatformFile> files;
  final List<FilePickerStatus> statuses;
  final Exception? failure;

  var cleared = 0;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (failure case final failure?) {
      throw failure;
    }
    for (final status in statuses) {
      onFileLoading?.call(status);
    }
    return files;
  }

  @override
  Future<void> clearTemporaryFiles() async => cleared++;
}

void main() {
  late FilePickerPlatform original;
  setUp(() => original = FilePickerPlatform.instance);
  tearDown(() => FilePickerPlatform.instance = original);

  test('each picked file keeps its name and size, and reads from its start '
      'each time it is opened', () async {
    final book = _FakeFile('Berserk v01.cbz', [1, 2, 3, 4]);
    final empty = _FakeFile('cover.jpg', []);
    FilePickerPlatform.instance = _FakePicker([book, empty]);

    final picked = await const FilePicking().pick();

    expect(
      [for (final file in picked) file.name],
      ['Berserk v01.cbz', 'cover.jpg'],
    );
    expect([for (final file in picked) file.size], [4, 0]);
    expect(book.opened, 0);
    expect(await picked.first.open().expand((chunk) => chunk).toList(), [
      1,
      2,
      3,
      4,
    ]);
    expect(await picked.first.open().expand((chunk) => chunk).toList(), [
      1,
      2,
      3,
      4,
    ]);
    expect(book.opened, 2);
  });

  test('a file whose size the system can not tell has none', () async {
    FilePickerPlatform.instance = _FakePicker([_FakeFile('gone.pdf', null)]);

    final picked = await const FilePicking().pick();

    expect(picked.single.size, isNull);
  });

  test('a closed picker picks nothing', () async {
    FilePickerPlatform.instance = _FakePicker(const []);

    expect(await const FilePicking().pick(), isEmpty);
  });

  test('preparing is told once the system starts copying the files, '
      'not when it is done', () async {
    var told = 0;
    FilePickerPlatform.instance = _FakePicker(
      const [],
      statuses: const [FilePickerStatus.picking, FilePickerStatus.done],
    );

    await const FilePicking().pick(preparing: () => told++);
    expect(told, 1);

    FilePickerPlatform.instance = _FakePicker(
      const [],
      statuses: const [FilePickerStatus.done],
    );
    await const FilePicking().pick(preparing: () => told++);
    expect(told, 1);
  });

  test('a picker that fails passes its failure on', () async {
    FilePickerPlatform.instance = _FakePicker(
      const [],
      failure: const FormatException('no portal'),
    );

    expect(const FilePicking().pick(), throwsFormatException);
  });

  test('forgetting deletes the copies the system made', () async {
    final picker = _FakePicker(const []);
    FilePickerPlatform.instance = picker;

    await const FilePicking().forget();

    expect(picker.cleared, 1);
  });
}
