import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The catalog [catalogs] holds and the theme, above [home] and every screen pushed over it, with
/// what [builder] puts around them all: the frame the app and the web page share.
class AppFrame extends StatelessWidget {
  const AppFrame({
    super.key,
    required this.catalogs,
    required this.navigatorKey,
    required this.onGenerateTitle,
    required this.home,
    this.navigatorObservers = const [],
    this.builder,
  });

  final CatalogController catalogs;
  final GlobalKey<NavigatorState> navigatorKey;
  final GenerateAppTitle onGenerateTitle;
  final Widget home;
  final List<NavigatorObserver> navigatorObservers;

  /// Puts what every screen shares around the navigator — the app's mini player.
  final TransitionBuilder? builder;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: catalogs,
      builder: (context, _) {
        final catalog = catalogs.catalog;
        final materialLocale = materialLocaleOf(catalog.language);
        return CatalogScope(
          catalog: catalog,
          child: MaterialApp(
            navigatorKey: navigatorKey,
            navigatorObservers: navigatorObservers,
            locale: materialLocale,
            supportedLocales: [materialLocale],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            onGenerateTitle: onGenerateTitle,
            theme: lightTheme,
            darkTheme: darkTheme,
            builder: builder,
            home: home,
          ),
        );
      },
    );
  }
}

/// The locale Material's own texts — the Back tooltip, the Cut/Copy/Paste menu — use for the
/// catalog's [language]: its own where `material_ui` has texts for it, else English.
// A locale no delegate supports would leave the app without MaterialLocalizations, which every
// Back button needs.
Locale materialLocaleOf(String language) {
  final parts = language.split('-');
  final locale = Locale(parts.first, parts.length > 1 ? parts[1] : null);
  final supported = GlobalMaterialLocalizations.delegates.every(
    (delegate) => delegate.isSupported(locale),
  );
  return supported ? locale : const Locale('en');
}
