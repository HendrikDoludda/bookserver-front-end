import 'dart:io';
import 'dart:typed_data';

import 'package:bookserver/ui/manage/file_picking.dart';
import 'package:desktop_drop/desktop_drop.dart';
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

    final picked = await FilePicking().pick();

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

    final picked = await FilePicking().pick();

    expect(picked.single.size, isNull);
  });

  test('a closed picker picks nothing', () async {
    FilePickerPlatform.instance = _FakePicker(const []);

    expect(await FilePicking().pick(), isEmpty);
  });

  test('preparing is told once the system starts copying the files, '
      'not when it is done', () async {
    var told = 0;
    FilePickerPlatform.instance = _FakePicker(
      const [],
      statuses: const [FilePickerStatus.picking, FilePickerStatus.done],
    );

    await FilePicking().pick(preparing: () => told++);
    expect(told, 1);

    FilePickerPlatform.instance = _FakePicker(
      const [],
      statuses: const [FilePickerStatus.done],
    );
    await FilePicking().pick(preparing: () => told++);
    expect(told, 1);
  });

  test('a picker that fails passes its failure on', () async {
    FilePickerPlatform.instance = _FakePicker(
      const [],
      failure: const FormatException('no portal'),
    );

    expect(FilePicking().pick(), throwsFormatException);
  });

  test('forgetting deletes the copies the system made', () async {
    final picker = _FakePicker(const []);
    FilePickerPlatform.instance = picker;

    await FilePicking().forget();

    expect(picker.cleared, 1);
  });

  group('a drop', () {
    late Directory folder;
    setUp(() async => folder = await Directory.systemTemp.createTemp('drop'));
    tearDown(() => folder.delete(recursive: true));

    test('its files keep their names and sizes, and read from their start '
        'each time they are opened', () async {
      final book = File('${folder.path}/Berserk v03.cbz')
        ..writeAsBytesSync([1, 2, 3]);

      final dropped = await FilePicking().dropped([DropItemFile(book.path)]);

      expect(dropped.folders, isEmpty);
      final file = dropped.files.single;
      expect(file.name, 'Berserk v03.cbz');
      expect(file.size, 3);
      expect(await file.open().expand((chunk) => chunk).toList(), [1, 2, 3]);
      expect(await file.open().expand((chunk) => chunk).toList(), [1, 2, 3]);
    });

    test('its folders are left out, whether the system says so, as macOS '
        'does, or only the disk knows, as on Windows and Linux', () async {
      // Named a folder by the system, though the disk holds nothing there.
      final extras = Directory('${folder.path}/Extras');
      final pages = Directory('${folder.path}/Pages')..createSync();
      final book = File('${folder.path}/a.cbz')..writeAsBytesSync([1]);

      final dropped = await FilePicking().dropped([
        DropItemDirectory(extras.path, const []),
        DropItemFile(pages.path),
        DropItemFile(book.path),
      ]);

      expect(dropped.folders, ['Extras', 'Pages']);
      expect([for (final file in dropped.files) file.name], ['a.cbz']);
    });

    test('a file gone before it was read has no size', () async {
      final dropped = await FilePicking().dropped([
        DropItemFile('${folder.path}/gone.cbz'),
      ]);

      expect(dropped.files.single.name, 'gone.cbz');
      expect(dropped.files.single.size, isNull);
    });

    test('forgetting deletes what the system copied for the app, files and '
        'folders alike, and leaves the originals', () async {
      final picker = _FakePicker(const []);
      FilePickerPlatform.instance = picker;
      final copies = Directory('${folder.path}/Drops/20261205_101500_000Z')
        ..createSync(recursive: true);
      final mailed = File('${copies.path}/Berserk v05.cbz')
        ..writeAsBytesSync([1]);
      final series = Directory('${copies.path}/Vagabond')..createSync();
      File('${series.path}/Vagabond v01.cbz').writeAsBytesSync([2]);
      final original = File('${folder.path}/Berserk v06.cbz')
        ..writeAsBytesSync([3]);
      final picking = FilePicking(temporary: folder);

      final dropped = await picking.dropped([
        DropItemFile(mailed.path, fromPromise: true),
        DropItemDirectory(series.path, const [], fromPromise: true),
        DropItemFile(original.path),
      ]);

      expect(
        [for (final file in dropped.files) file.name],
        ['Berserk v05.cbz', 'Berserk v06.cbz'],
      );
      expect(dropped.folders, ['Vagabond']);
      expect(mailed.existsSync(), isTrue);

      await picking.forget();

      expect(mailed.existsSync(), isFalse);
      expect(series.existsSync(), isFalse);
      expect(original.readAsBytesSync(), [3]);
      expect(picker.cleared, 1);
    });

    test('nothing outside the app\'s temporary folder is deleted, whatever '
        'the drop calls a copy', () async {
      FilePickerPlatform.instance = _FakePicker(const []);
      final temporary = Directory('${folder.path}/tmp')..createSync();
      final beside = Directory('${folder.path}/tmpfiles')..createSync();
      final outside = File('${folder.path}/Berserk v05.cbz')
        ..writeAsBytesSync([1]);
      final besideFile = File('${beside.path}/Berserk v06.cbz')
        ..writeAsBytesSync([2]);
      final series = Directory('${folder.path}/Vagabond')..createSync();
      final linked = Link('${temporary.path}/Berserk v07.cbz')
        ..createSync(outside.path);
      final picking = FilePicking(temporary: temporary);

      await picking.dropped([
        DropItemFile(outside.path, fromPromise: true),
        DropItemFile(besideFile.path, fromPromise: true),
        DropItemDirectory(series.path, const [], fromPromise: true),
        DropItemFile(linked.path, fromPromise: true),
      ]);
      await picking.forget();

      expect(outside.readAsBytesSync(), [1]);
      expect(besideFile.readAsBytesSync(), [2]);
      expect(series.existsSync(), isTrue);
      expect(linked.existsSync(), isTrue);
    });

    test(
      'a copy gone already is passed over, and each is deleted once',
      () async {
        final picker = _FakePicker(const []);
        FilePickerPlatform.instance = picker;
        final picking = FilePicking(temporary: folder);
        final copy = File('${folder.path}/Berserk v05.cbz')
          ..writeAsBytesSync([1]);

        await picking.dropped([
          DropItemFile('${folder.path}/gone.cbz', fromPromise: true),
          DropItemFile(copy.path, fromPromise: true),
        ]);
        await picking.forget();
        expect(copy.existsSync(), isFalse);
        expect(picker.cleared, 1);

        copy.writeAsBytesSync([2]);
        await picking.forget();

        expect(copy.readAsBytesSync(), [2]);
        expect(picker.cleared, 2);
      },
    );
  });
}
