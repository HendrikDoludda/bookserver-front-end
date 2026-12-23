import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// [time], when a photo was taken, as the camera's clock showed it: its day, then its time of day.
String takenText(BuildContext context, DateTime time) {
  // Never through a local DateTime, which skips an hour where the device's clocks change.
  final clock = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay(hour: time.hour, minute: time.minute),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${dayText(context, time)} $clock';
}

/// Opens a sheet with what the server knows of photo [id].
Future<void> showPhotoDetails(
  BuildContext context,
  SessionController session,
  int id,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _PhotoDetailsSheet(session: session, id: id),
);

class _PhotoDetailsSheet extends StatefulWidget {
  const _PhotoDetailsSheet({required this.session, required this.id});

  final SessionController session;
  final int id;

  @override
  State<_PhotoDetailsSheet> createState() => _PhotoDetailsSheetState();
}

class _PhotoDetailsSheetState extends State<_PhotoDetailsSheet> {
  late Future<PhotoDetails> _details = _load();

  Future<PhotoDetails> _load() => widget.session.authorized(
    (api, token) => PhotosApi(api).detailsOf(widget.id, token),
  );

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FutureBuilder(
      future: _details,
      builder: (context, loaded) {
        if (loaded.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(Spacing.large),
            child: Center(heightFactor: 1, child: CircularProgressIndicator()),
          );
        }
        if (loaded.data case final details?) {
          return _list(context, details);
        }
        return Center(
          heightFactor: 1,
          child: Notice(
            text: context.t(
              // A failure that is no exception is a bug, not something to show as text.
              errorTextKey(
                loaded.error! as Exception,
                CatalogScope.of(context),
              ),
            ),
            color: Theme.of(context).colorScheme.error,
            action: FilledButton.tonal(
              onPressed: () => setState(() {
                _details = _load();
              }),
              child: Text(context.t('browse.reload')),
            ),
          ),
        );
      },
    ),
  );

  Widget _list(BuildContext context, PhotoDetails details) {
    final photo = details.photo;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: Spacing.medium),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (key, value) in [
            ('photos.taken', takenText(context, photo.takenAt)),
            if (details.camera case final camera?) ('photos.camera', camera),
            (
              'photos.size',
              context.t('photos.pixels', {
                'width': photo.width,
                'height': photo.height,
              }),
            ),
            ('photos.file', details.fileName),
            ('photos.album', details.albumName),
            (
              'photos.location',
              context.t(
                details.hasLocation
                    ? 'photos.location_kept'
                    : 'photos.location_missing',
              ),
            ),
          ])
            ListTile(title: Text(context.t(key)), subtitle: Text(value)),
        ],
      ),
    );
  }
}
