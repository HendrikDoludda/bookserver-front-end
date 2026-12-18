import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:material_ui/material_ui.dart';

/// [format]'s name as the catalog writes it; null for one this version of the app doesn't know.
String? formatName(BuildContext context, BookFormat format) => switch (format) {
  BookFormat.pdf => context.t('browse.format_pdf'),
  BookFormat.epub => context.t('browse.format_epub'),
  BookFormat.cbz => context.t('browse.format_cbz'),
  BookFormat.imageComic => context.t('browse.format_image_comic'),
  BookFormat.audio || BookFormat.audioFolder || BookFormat.unsupported => null,
};
