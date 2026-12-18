import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:material_ui/material_ui.dart';

/// Opens [series], which a list outside its library found, in the first of its libraries among
/// [libraries] — loading the libraries when it is in none of them — and says so when it is in none
/// at all. Answers the libraries it opened the series with once its screen closes; null when it
/// opened nothing.
Future<List<Library>?> openSeries(
  BuildContext context, {
  required SessionController session,
  required CatalogController catalogs,
  required AccountController account,
  required DownloadsController downloads,
  required AudiobookPlayer audiobooks,
  required MediaServersController mediaServers,
  required Series series,
  required List<Library>? libraries,
}) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  void say(String key) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(catalog.text(key))));
  Library? known(List<Library>? libraries) => [
    for (final id in series.libraryIds)
      ...?libraries?.where((library) => library.id == id),
  ].firstOrNull;
  var library = known(libraries);
  if (library == null) {
    try {
      libraries = await session.authorized(
        (api, token) => BrowseApi(api).libraries(token),
      );
    } on Exception catch (error) {
      say(errorTextKey(error, catalog));
      return null;
    }
    library = known(libraries);
  }
  final (opened, all) = (library, libraries);
  if (opened == null || all == null) {
    say('errors.not_found');
    return null;
  }
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => BooksScreen(
        session: session,
        catalogs: catalogs,
        account: account,
        downloads: downloads,
        audiobooks: audiobooks,
        mediaServers: mediaServers,
        library: opened,
        libraries: all,
        series: series,
      ),
    ),
  );
  return all;
}
