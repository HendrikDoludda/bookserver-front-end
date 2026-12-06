{{flutter_js}}
{{flutter_build_config}}

// No serviceWorkerSettings: the worker Flutter registers by default only unregisters itself again.
_flutter.loader.load({
  config: {
    // tool/mirror_noto_fonts.dart copies the engine's fallback fonts here, so the page
    // loads nothing from fonts.gstatic.com.
    fontFallbackBaseUrl: "assets/fonts/noto/",
  },
});
