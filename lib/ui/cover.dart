import 'dart:io';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/ui/server_image.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

/// The cover of a book, a series or a library in the shape of a book cover; a placeholder while
/// it loads, and in its place when there is none.
class Cover extends StatelessWidget {
  const Cover({
    super.key,
    required this.session,
    required this.kind,
    required this.id,
  });

  final SessionController session;
  final CoverKind kind;
  final int id;

  /// The image a [Cover] shows, as the image cache knows it.
  static ImageProvider imageOf(
    SessionController session,
    CoverKind kind,
    int id,
  ) => ResizeImage(
    ServerImage(session, coverPath(kind, id)),
    width: Covers.decodeWidth,
  );

  /// Drops the covers of [ids] from the image cache, so each loads again where it shows next: a
  /// cover the server changed keeps its path, and the cache would keep the old picture.
  static Future<void> forget(
    SessionController session,
    CoverKind kind,
    Iterable<int> ids,
  ) => Future.wait([for (final id in ids) imageOf(session, kind, id).evict()]);

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: Covers.aspectRatio,
      child: Image(
        image: imageOf(session, kind, id),
        fit: BoxFit.cover,
        // The title next to the cover says what it shows.
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
            wasSynchronouslyLoaded || frame != null
            ? child
            : const CoverPlaceholder(),
        errorBuilder: (context, error, stackTrace) => const CoverPlaceholder(),
      ),
    );
  }
}

/// A cover kept on the device, [file], shown as [Cover] shows one from the server; the
/// placeholder without one.
class StoredCover extends StatelessWidget {
  const StoredCover({super.key, required this.file});

  final File? file;

  @override
  Widget build(BuildContext context) {
    final file = this.file;
    return AspectRatio(
      aspectRatio: Covers.aspectRatio,
      child: file == null
          ? const CoverPlaceholder()
          : Image(
              // Each download has a folder of its own, so a path is never another cover's.
              image: ResizeImage(FileImage(file), width: Covers.decodeWidth),
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
                  wasSynchronouslyLoaded || frame != null
                  ? child
                  : const CoverPlaceholder(),
              errorBuilder: (context, error, stackTrace) =>
                  const CoverPlaceholder(),
            ),
    );
  }
}

/// In a cover's place, a shortcut's [icon] in the shape of a book cover — or of [aspectRatio], such
/// as an episode's picture.
class ShortcutCover extends StatelessWidget {
  const ShortcutCover({
    super.key,
    required this.icon,
    this.aspectRatio = Covers.aspectRatio,
  });

  final IconData icon;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: aspectRatio,
      // Another colour than the placeholder's, so a shortcut never looks like a missing cover; the
      // light theme's orange needs a gray this light for the 3:1 an icon needs.
      child: ColoredBox(
        color: colors.surfaceContainerLowest,
        child: Center(
          child: Icon(icon, size: Covers.shortcutIcon, color: colors.highlight),
        ),
      ),
    );
  }
}

/// What a cover shows while it loads, and in its place when there is none.
class CoverPlaceholder extends StatelessWidget {
  const CoverPlaceholder({super.key, this.icon = Icons.auto_stories_outlined});

  /// What it stands for, a book's by default.
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Center(child: Icon(icon, color: colors.onSurfaceVariant)),
    );
  }
}

/// A found entry's cover, loaded from its online source's image host — not from the server, so
/// without the session — and only over https; a placeholder for none, and in a browser.
class ProviderCover extends StatelessWidget {
  const ProviderCover({
    super.key,
    required this.address,
    this.icon = Icons.auto_stories_outlined,
  });

  final String? address;

  /// What the placeholder shows, a book's by default.
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final address = this.address;
    // The web page's Content-Security-Policy lets it load nothing but its own server's files.
    if (kIsWeb ||
        address == null ||
        Uri.tryParse(address)?.isScheme('https') != true) {
      return CoverPlaceholder(icon: icon);
    }
    return Image.network(
      address,
      fit: BoxFit.cover,
      cacheWidth: Covers.candidateDecodeWidth,
      // The title next to the cover says what it shows.
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
          wasSynchronouslyLoaded || frame != null
          ? child
          : CoverPlaceholder(icon: icon),
      errorBuilder: (context, error, stackTrace) =>
          CoverPlaceholder(icon: icon),
    );
  }
}
