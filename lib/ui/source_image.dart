import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// A picture that [load] fetches from whichever server has it. The image cache keeps it under
/// [of], which names the server as well as the picture.
@immutable
class SourceImage extends ImageProvider<SourceImage> {
  const SourceImage({required this.of, required this.load});

  final Object of;
  final Future<Uint8List> Function() load;

  @override
  Future<SourceImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    SourceImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _load(key, decode),
    scale: 1,
    debugLabel: '$of',
  );

  Future<ui.Codec> _load(SourceImage key, ImageDecoderCallback decode) async {
    try {
      final bytes = await key.load();
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // A microtask later, as NetworkImage does it: a load that fails at once does so before the
      // cache has stored it, and evicting earlier would find nothing.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is SourceImage && other.of == of;

  @override
  int get hashCode => of.hashCode;
}
