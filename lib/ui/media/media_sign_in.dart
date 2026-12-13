import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/ui/media/media_server_form_screen.dart';
import 'package:bookserver/ui/media/plex_sign_in_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the sign-in for a media server of [kind]: Plex's code, else the address and password
/// form; a new server, or [again] signed in again.
Future<void> openMediaSignIn(
  BuildContext context, {
  required SessionController session,
  required MediaServersController mediaServers,
  required MediaServerKind kind,
  MediaServerRecord? again,
}) => Navigator.of(context).push(
  MaterialPageRoute<bool>(
    builder: (_) => kind == MediaServerKind.plex
        ? PlexSignInScreen(mediaServers: mediaServers, again: again)
        : MediaServerFormScreen(
            session: session,
            mediaServers: mediaServers,
            kind: kind,
            again: again,
          ),
  ),
);
