import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/change_server.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/form_page.dart';
import 'package:material_ui/material_ui.dart';

/// Says that the app and its server don't fit and which of the two to update, with Try again,
/// which asks the server once more, and Change server, which forgets it.
class UpdateNeededScreen extends StatefulWidget {
  const UpdateNeededScreen({
    super.key,
    required this.session,
    required this.problem,
    this.server,
    this.downloads,
    this.mediaServers,
  });

  final SessionController session;
  final AddressProblem problem;

  /// The server to change from; null where the app has no other, as on the web page.
  final Uri? server;

  /// What [changeServer] deletes with it.
  final DownloadsController? downloads;
  final MediaServersController? mediaServers;

  @override
  State<UpdateNeededScreen> createState() => _UpdateNeededScreenState();
}

class _UpdateNeededScreenState extends State<UpdateNeededScreen> {
  var _busy = false;

  Future<void> _changeServer(Uri server) => changeServer(
    context,
    session: widget.session,
    server: server,
    downloads: widget.downloads,
    mediaServers: widget.mediaServers,
  );

  /// Once the server fits, the session's stage moves on and replaces this screen.
  Future<void> _tryAgain() async {
    setState(() => _busy = true);
    try {
      await widget.session.checkServer();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = errorTextKey(
      AddressException(widget.problem),
      CatalogScope.of(context),
    );
    return FormPage(
      back: false,
      children: [
        Text(
          context.t(key),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        FilledButton(
          onPressed: _busy ? null : _tryAgain,
          child: Text(context.t('server.try_again')),
        ),
        if (widget.server case final server?)
          TextButton(
            onPressed: _busy ? null : () => _changeServer(server),
            child: Text(context.t('login.change_server')),
          ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
