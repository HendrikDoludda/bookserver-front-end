import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether this device can display HEIC photos.
abstract final class HeicSupport {
  static const asset = 'assets/photos/heic_check.heic';

  static Future<bool>? _known;

  /// The answer in place of the device's, in tests.
  @visibleForTesting
  static bool? forTests;

  /// Found once and kept while the app runs.
  static Future<bool> check() async =>
      forTests ?? await (_known ??= decodes(rootBundle));

  /// Whether the tiny HEIC in [bundle] decodes: support depends on the system's version and the
  /// device, so no list of systems tells.
  @visibleForTesting
  static Future<bool> decodes(AssetBundle bundle) async {
    try {
      final data = await bundle.load(asset);
      final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      final frame = await codec.getNextFrame();
      frame.image.dispose();
      codec.dispose();
      return true;
    } catch (_) {
      return false;
    }
  }
}
