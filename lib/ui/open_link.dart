import 'package:url_launcher/url_launcher.dart';

/// Opens [link] in the app that handles it; `false` when no app does.
typedef OpenLink = Future<bool> Function(Uri link);

/// Opens [link] outside this app: a browser, an authenticator.
Future<bool> openExternally(Uri link) =>
    launchUrl(link, mode: LaunchMode.externalApplication);
