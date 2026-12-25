import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/reports/reports_scope.dart';
import 'package:material_ui/material_ui.dart';

/// Forgets [server], so the app asks for one — after asking, while books downloaded from it, media
/// servers added with an account on it or changes to reports it lacks are on the device, and then
/// deleting them. Null [downloads] or [mediaServers]: the app keeps none.
Future<void> changeServer(
  BuildContext context, {
  required SessionController session,
  required Uri server,
  required DownloadsController? downloads,
  required MediaServersController? mediaServers,
}) async {
  final reports = ReportsScope.read(context);
  final unsent = reports?.waitingOn(server) ?? 0;
  final downloaded = await downloads?.countOn(server) ?? 0;
  final added = await mediaServers?.countOn(server) ?? 0;
  if (downloaded > 0 || added > 0 || unsent > 0) {
    if (!context.mounted ||
        !await confirmDeleteCounts(
          context,
          titleKey: 'login.change_server_title',
          counts: [
            ('login.change_server_downloads', downloaded),
            ('login.change_server_media', added),
            ('login.change_server_reports', unsent),
          ],
          explanationKey: 'login.change_server_explanation',
          confirmKey: 'login.change_server',
        )) {
      return;
    }
  }
  // Gone from the device at once; the media servers are told meanwhile.
  final mediaGone = added > 0 ? mediaServers?.deleteServer(server) : null;
  if (downloads != null && downloaded > 0) {
    await downloads.deleteServer(server);
  }
  await reports?.deleteServer(server);
  await session.forgetServer();
  await mediaGone;
}
