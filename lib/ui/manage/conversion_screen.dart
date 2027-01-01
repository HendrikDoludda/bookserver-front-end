import 'dart:async';

import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// How the server converts movies and shows for devices and connections that don't take them as
/// they are: whose picture, how many at once and with what, and the conversions under way, each
/// with a button that ends it. What is under way is asked for again every 5 seconds.
class ConversionScreen extends StatefulWidget {
  const ConversionScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<ConversionScreen> createState() => _ConversionScreenState();
}

const _pollEvery = Duration(seconds: 5);

/// As many as the server takes.
const _mostAtOnce = 16;

class _ConversionScreenState extends State<ConversionScreen> {
  ConversionSettings? _settings;
  var _running = const <RunningConversion>[];

  /// Why the last load failed; what came before it stays on screen, no longer asked for.
  String? _errorKey;
  var _loading = true;
  var _saving = false;
  Timer? _next;

  /// Counts what was asked: an answer to any but the latest is dropped.
  var _asks = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  Future<T> _ask<T>(Future<T> Function(VideoApi api, String token) call) =>
      widget.session.authorized((api, token) => call(VideoApi(api), token));

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  Future<void> _load() async {
    _next?.cancel();
    final ask = ++_asks;
    try {
      final (settings, running) = await _ask(
        (api, token) async =>
            (await api.conversionSettings(token), await api.conversions(token)),
      );
      if (mounted && ask == _asks) {
        setState(() {
          _settings = settings;
          _running = running;
          _errorKey = null;
          _loading = false;
        });
        _next = Timer(_pollEvery, _load);
      }
    } on Exception catch (error) {
      if (mounted && ask == _asks) {
        setState(() {
          _errorKey = errorTextKey(error, CatalogScope.of(context));
          _loading = false;
        });
      }
    }
  }

  /// Runs [change], says in a bar at the bottom why it failed, and loads all again either way.
  Future<void> _change(
    Future<void> Function(VideoApi api, String token) change,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    _next?.cancel();
    // An answer still on its way would show what was before the change.
    _asks++;
    setState(() => _saving = true);
    try {
      await _ask(change);
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    }
    if (mounted) {
      await _load();
    }
    if (mounted) {
      setState(() => _saving = false);
    }
  }

  void _set({ConvertedPictures? pictures, int? atOnce}) {
    final now = _settings;
    if (now == null) {
      return;
    }
    _change(
      (api, token) => api.setConversionSettings(
        token,
        pictures: pictures ?? now.pictures,
        atOnce: atOnce ?? now.atOnce,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('manage.conversion')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.t('manage.reload'),
            onPressed: _loading ? null : _reload,
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _content(context),
          if (_loading)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final error = theme.colorScheme.error;
    final settings = _settings;
    if (settings == null) {
      return switch (_errorKey) {
        final errorKey? => Notice(
          text: context.t(errorKey),
          color: error,
          action: FilledButton.tonal(
            onPressed: _loading ? null : _reload,
            child: Text(context.t('manage.reload')),
          ),
        ),
        null => const SizedBox.shrink(),
      };
    }
    final able = settings.encoder != null;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.reading),
        child: ListView(
          padding: const EdgeInsets.all(Spacing.medium),
          children: [
            if (_errorKey case final errorKey?)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.medium),
                child: Text(
                  context.t(errorKey),
                  style: TextStyle(color: error),
                ),
              ),
            Text(context.t('manage.conversion_help')),
            const SizedBox(height: Spacing.medium),
            Text(
              _means(context, settings),
              style: able ? null : TextStyle(color: error),
            ),
            if (able && !settings.convertsHdr)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.medium),
                child: Text(context.t('manage.conversion_no_hdr')),
              ),
            const SizedBox(height: Spacing.large),
            Text(
              context.t('manage.conversion_pictures'),
              style: theme.textTheme.titleMedium,
            ),
            RadioGroup<ConvertedPictures>(
              groupValue: settings.pictures,
              onChanged: (chosen) => _set(pictures: chosen),
              child: Column(
                children: [
                  for (final choice in ConvertedPictures.values)
                    RadioListTile<ConvertedPictures>(
                      value: choice,
                      enabled: able && !_saving,
                      title: Text(
                        context.t('manage.conversion_${choice.name}'),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: Spacing.medium),
            DropdownButtonFormField<int>(
              // The field keeps its first value otherwise, whatever the server says since.
              key: ValueKey(settings.atOnce),
              initialValue: settings.atOnce,
              decoration: InputDecoration(
                labelText: context.t('manage.conversion_at_once'),
              ),
              items: [
                for (var count = 1; count <= _mostAtOnce; count++)
                  DropdownMenuItem(
                    value: count,
                    child: Text(context.number(count)),
                  ),
              ],
              onChanged: able && !_saving
                  ? (chosen) => _set(atOnce: chosen)
                  : null,
            ),
            const SizedBox(height: Spacing.large),
            Text(
              context.t('manage.conversion_running'),
              style: theme.textTheme.titleMedium,
            ),
            if (_running.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.medium),
                child: Text(context.t('manage.conversion_idle')),
              ),
            for (final one in _running) _runningTile(context, one),
          ],
        ),
      ),
    );
  }

  /// What the server converts with.
  static String _means(BuildContext context, ConversionSettings settings) =>
      switch (settings.encoder) {
        null => context.t('manage.conversion_none'),
        'software' => context.t('manage.conversion_processor'),
        final encoder => context.t('manage.conversion_chip', {
          'name': _chips[encoder] ?? encoder,
        }),
      };

  Widget _runningTile(BuildContext context, RunningConversion one) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      [
        one.title,
        if ((one.season, one.episode) case (final season?, final number?))
          context.t('media.episode_code', {'season': season, 'number': number}),
      ].join(' · '),
    ),
    subtitle: Text(
      [
        [
          one.username,
          context.t(
            one.picture
                ? 'manage.conversion_picture'
                : 'manage.conversion_sound',
          ),
        ].join(' · '),
        context.t('manage.scan_elapsed', {'time': durationText(one.running)}),
      ].join('\n'),
    ),
    trailing: TextButton(
      onPressed: _saving
          ? null
          : () => _change((api, token) => api.endConversion(token, one.id)),
      child: Text(context.t('manage.conversion_stop')),
    ),
  );
}

/// The chips' techniques by the server's names for them, which are names of products.
const _chips = {
  'video_toolbox': 'VideoToolbox',
  'nvenc': 'NVENC',
  'quick_sync': 'Quick Sync',
  'vaapi': 'VAAPI',
};
