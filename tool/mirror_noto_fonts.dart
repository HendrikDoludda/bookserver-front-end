import 'dart:io';

import 'package:http/http.dart' as http;

/// The engine's default `fontFallbackBaseUrl`, where its font list's paths lie.
final Uri gstatic = Uri.parse('https://fonts.gstatic.com/s/');

const fontListInSdk =
    'bin/cache/flutter_web_sdk/lib/_engine/engine/font_fallback_data.dart';

final _entry = RegExp(r"NotoFont\(\s*'[^']*',\s*'([^']*)'");

// Each path becomes a file under the build, so only this shape is let through: no `..`, no
// absolute path, nothing but a family folder, a version folder and a font.
final _fontPath = RegExp(r'^[a-z0-9]+/v[0-9]+/[A-Za-z0-9_.-]+\.woff2$');

/// The paths of the fonts the engine's fallback list names.
List<String> fontPathsIn(String fontList) {
  final paths = [
    for (final match in _entry.allMatches(fontList)) match.group(1)!,
  ];
  final named = 'NotoFont('.allMatches(fontList).length;
  if (paths.isEmpty || paths.length != named) {
    throw FormatException(
      'Read ${paths.length} of the $named fonts in the list: its format changed',
    );
  }
  for (final path in paths) {
    if (!_fontPath.hasMatch(path)) {
      throw FormatException('Not a font path: $path');
    }
  }
  return paths;
}

class Mirrored {
  const Mirrored({required this.fetched, required this.bytes});

  final int fetched;
  final int bytes;
}

/// Fetches each font into [folder] under its own path, keeping one already there.
Future<Mirrored> mirrorFonts(
  List<String> paths,
  Directory folder,
  http.Client client, {
  int parallel = 8,
}) async {
  final waiting = paths.toList();
  var failed = false;
  var fetched = 0;
  var bytes = 0;

  Future<void> fetchWaiting() async {
    try {
      while (waiting.isNotEmpty && !failed) {
        final path = waiting.removeLast();
        final file = File('${folder.path}/$path');
        if (file.existsSync() && file.lengthSync() > 0) {
          bytes += file.lengthSync();
          continue;
        }
        final address = gstatic.resolve(path);
        final response = await client.get(address);
        if (response.statusCode != 200) {
          throw HttpException('${response.statusCode} for $address');
        }
        if (!_isWoff2(response.bodyBytes)) {
          throw HttpException('No WOFF2 font at $address');
        }
        await file.parent.create(recursive: true);
        // Renamed only once whole, so a run that breaks off leaves no half font to be kept next time.
        final part = File('${file.path}.part');
        await part.writeAsBytes(response.bodyBytes, flush: true);
        await part.rename(file.path);
        fetched++;
        bytes += response.bodyBytes.length;
      }
    } catch (_) {
      failed = true;
      rethrow;
    }
  }

  await Future.wait([for (var i = 0; i < parallel; i++) fetchWaiting()]);
  return Mirrored(fetched: fetched, bytes: bytes);
}

bool _isWoff2(List<int> bytes) =>
    bytes.length > 4 &&
    bytes[0] == 0x77 &&
    bytes[1] == 0x4F &&
    bytes[2] == 0x46 &&
    bytes[3] == 0x32;

Future<void> main(List<String> args) async {
  if (args.length > 1) {
    stderr.writeln('Usage: dart run tool/mirror_noto_fonts.dart [build/web]');
    exit(64);
  }
  final page = args.isEmpty ? 'build/web' : args.single;
  if (!File('$page/index.html').existsSync()) {
    stderr.writeln('$page holds no built page: run flutter build web first.');
    exit(1);
  }
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot == null) {
    stderr.writeln("Run it with Flutter's own dart, which names its SDK.");
    exit(1);
  }
  final fontList = File('$flutterRoot/$fontListInSdk');
  if (!fontList.existsSync()) {
    stderr.writeln('${fontList.path} is missing: run flutter build web first.');
    exit(1);
  }

  final paths = fontPathsIn(fontList.readAsStringSync());
  final client = http.Client();
  try {
    final mirrored = await mirrorFonts(
      paths,
      Directory('$page/assets/fonts/noto'),
      client,
    );
    final megabytes = (mirrored.bytes / 1000000).toStringAsFixed(1);
    stdout.writeln(
      '${paths.length} fonts, ${mirrored.fetched} fetched now: $megabytes MB in $page/assets/fonts/noto',
    );
  } finally {
    client.close();
  }
}
