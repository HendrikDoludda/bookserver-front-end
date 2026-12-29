import 'package:bookserver/data/photo_source.dart';
import 'package:bookserver/ui/source_image.dart';

/// The small picture of the photo [key] on [source].
SourceImage thumbnailOf(PhotoSource source, String key) => SourceImage(
  of: (source.id, 'thumbnail', key),
  load: () => source.thumbnail(key),
);

/// The photo [key] on [source] in full.
SourceImage originalOf(PhotoSource source, String key) => SourceImage(
  of: (source.id, 'original', key),
  load: () => source.original(key),
);
