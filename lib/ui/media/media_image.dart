import 'dart:async';
import 'dart:ui' as ui;

import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// A media server's picture, such as a poster, loaded through its [server] — the adapter, which
/// sends the server's own sign-in with the request.
@immutable
class MediaImage extends ImageProvider<MediaImage> {
  const MediaImage({
    required this.server,
    required this.recordId,
    required this.path,
    required this.width,
  });

  final MediaServer server;

  /// The id of the record [server] signs in with: the image cache keeps the picture under it,
  /// since the same path on another server is another picture.
  final String recordId;

  /// The picture's path on the server, as a library or an item names it.
  final String path;

  /// How wide the server sends it, at most.
  final int width;

  @override
  Future<MediaImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(MediaImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(key, decode), scale: 1);

  Future<ui.Codec> _load(MediaImage key, ImageDecoderCallback decode) async {
    try {
      final bytes = await key.server.image(key.path, width: key.width);
      return await decode(
        await ui.ImmutableBuffer.fromUint8List(bytes),
        // The book server sends a picture in its own size, which may be many times a card's.
        getTargetSize: (width, _) =>
            ui.TargetImageSize(width: width > key.width ? key.width : null),
      );
    } catch (_) {
      // A microtask later, as NetworkImage does it: a load that fails at once does so before the
      // cache has stored it, and evicting earlier would find nothing.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is MediaImage &&
      other.recordId == recordId &&
      other.path == path &&
      other.width == width;

  @override
  int get hashCode => Object.hash(recordId, path, width);
}

/// The picture at [path] on the server of the account's record [recordId], in the shape of a book
/// cover — or of [aspectRatio] — as a card's cover; [icon] in a shortcut's style while it loads,
/// and in its place when there is none or the record is signed out.
class MediaCover extends StatelessWidget {
  const MediaCover({
    super.key,
    required this.mediaServers,
    required this.recordId,
    required this.path,
    required this.icon,
    this.aspectRatio = Covers.aspectRatio,
    this.decodeWidth,
  });

  final MediaServersController mediaServers;
  final String recordId;
  final String? path;
  final IconData icon;
  final double aspectRatio;

  /// How wide the server sends the picture, at most: a card's when null.
  final int? decodeWidth;

  @override
  Widget build(BuildContext context) {
    final path = this.path;
    final record = mediaServers.recordOf(recordId);
    final fallback = ShortcutCover(icon: icon, aspectRatio: aspectRatio);
    if (path == null || record == null || !record.signedIn) {
      return fallback;
    }
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: Image(
        image: MediaImage(
          server: mediaServers.serverOf(record),
          recordId: recordId,
          path: path,
          width: decodeWidth ?? Covers.decodeWidth,
        ),
        fit: BoxFit.cover,
        // The name under the cover says what it shows.
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
            wasSynchronouslyLoaded || frame != null ? child : fallback,
        errorBuilder: (context, error, stackTrace) => fallback,
      ),
    );
  }
}
