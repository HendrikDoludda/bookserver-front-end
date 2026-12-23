import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/server_image.dart';
import 'package:material_ui/material_ui.dart';

/// A photo's thumbnail, cropped to fill its tile; plain gray while it loads, and before [photo] is
/// known.
class PhotoTile extends StatelessWidget {
  const PhotoTile({super.key, required this.session, required this.photo});

  final SessionController session;
  final Photo? photo;

  @override
  Widget build(BuildContext context) {
    final blank = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
    );
    final photo = this.photo;
    if (photo == null) {
      return blank;
    }
    return Semantics(
      image: true,
      label: context.t('photos.photo_from', {
        'date': dayText(context, photo.takenAt),
      }),
      child: Image(
        // Decoded as it is: the server's thumbnails are small already.
        image: ServerImage(session, PhotosApi.thumbnailPath(photo.id)),
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
            wasSynchronouslyLoaded || frame != null
            ? child
            : SizedBox.expand(child: blank),
        errorBuilder: (context, error, stackTrace) =>
            const CoverPlaceholder(icon: Icons.photo_outlined),
      ),
    );
  }
}
