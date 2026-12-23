import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/server_image.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// One photo filling its space: the thumbnail at once and the original over it once
/// [loadOriginal] has let it load, or why it didn't with Try again. A spinner before [photo] is
/// known.
class ViewedPhoto extends StatefulWidget {
  const ViewedPhoto({
    super.key,
    required this.session,
    required this.photo,
    required this.loadOriginal,
    required this.onOriginal,
    required this.onFailed,
    required this.onGone,
  });

  // The longer side a photo decodes to at most: sharp on a full phone screen at about 28 MB, where
  // 24 megapixels would take 98.
  static const decodeSide = 3072;

  final SessionController session;
  final Photo? photo;

  /// Lets the original load; one that started stays when this turns false.
  final bool loadOriginal;

  /// Called once the original shows.
  final VoidCallback onOriginal;

  /// Called each time the original has failed to load.
  final VoidCallback onFailed;

  /// Called as this leaves the tree, where a rebuild can't be asked for: its original loads anew
  /// the next time.
  final VoidCallback onGone;

  static ImageProvider originalOf(SessionController session, int id) =>
      ResizeImage(
        ServerImage(
          session,
          PhotosApi.originalPath(id),
          timeout: PhotosApi.originalTimeout,
        ),
        width: decodeSide,
        height: decodeSide,
        policy: ResizeImagePolicy.fit,
      );

  @override
  State<ViewedPhoto> createState() => _ViewedPhotoState();
}

class _ViewedPhotoState extends State<ViewedPhoto> {
  late var _original = widget.loadOriginal;
  var _told = false;
  var _toldFailed = false;

  // A new Image, under a new key, asks the image cache again; ResizeImage has already taken the
  // failed load out of it.
  var _attempt = 0;

  @override
  void didUpdateWidget(ViewedPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    _original |= widget.loadOriginal;
  }

  void _shown() {
    if (_told) {
      return;
    }
    _told = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onOriginal();
      }
    });
  }

  void _failed() {
    if (_toldFailed) {
      return;
    }
    _toldFailed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onFailed();
      }
    });
  }

  void _tryAgain() => setState(() {
    _attempt++;
    _toldFailed = false;
  });

  @override
  void dispose() {
    widget.onGone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photo;
    if (photo == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Semantics(
      image: true,
      label: context.t('photos.photo_from', {
        'date': dayText(context, photo.takenAt),
      }),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image(
            image: ServerImage(
              widget.session,
              PhotosApi.thumbnailPath(photo.id),
            ),
            fit: BoxFit.contain,
            excludeFromSemantics: true,
            errorBuilder: (context, error, stackTrace) =>
                const SizedBox.shrink(),
          ),
          if (_original)
            Image(
              key: ValueKey(_attempt),
              image: ViewedPhoto.originalOf(widget.session, photo.id),
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded || frame != null) {
                  _shown();
                }
                return child;
              },
              errorBuilder: (context, error, stackTrace) {
                _failed();
                return _failure(context);
              },
            ),
        ],
      ),
    );
  }

  Widget _failure(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.all(Spacing.medium),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(Spacing.medium),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: Spacing.small,
              children: [
                Text(
                  context.t('photos.original_failed'),
                  textAlign: TextAlign.center,
                ),
                FilledButton.tonal(
                  onPressed: _tryAgain,
                  child: Text(context.t('reader.retry')),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
