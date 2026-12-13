import 'dart:async';

import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/media/plex.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/form_page.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:material_ui/material_ui.dart';

/// Signs in to a Plex account with a code entered at plex.tv/link, then adds the servers ticked
/// among the account's — or signs [again] in again with its server's new sign-in. Pops with true
/// once it has. An account sign-in no record keeps ends at plex.tv when the screen closes.
class PlexSignInScreen extends StatefulWidget {
  const PlexSignInScreen({
    super.key,
    required this.mediaServers,
    this.again,
    this.openLink = openExternally,
  });

  final MediaServersController mediaServers;

  /// The Plex record to sign in again, which the account has to have.
  final MediaServerRecord? again;

  final OpenLink openLink;

  @override
  State<PlexSignInScreen> createState() => _PlexSignInScreenState();
}

class _PlexSignInScreenState extends State<PlexSignInScreen> {
  static final _link = Uri.https('plex.tv', '/link');

  /// The id the app signs in to Plex with: a record signed in again keeps its own.
  late final _clientId = widget.again?.deviceId ?? newMediaId();

  PlexSignIn get _plex => widget.mediaServers.plexSignIn;

  /// Counts the codes asked for: an answer about an earlier one, or one arriving after the screen
  /// closed, is dropped.
  var _attempt = 0;
  var _closed = false;

  PlexPin? _pin;

  /// The account's sign-in, while no record keeps it.
  String? _accountToken;
  List<PlexResource>? _servers;
  final _chosen = <String>{};
  var _adding = false;
  String? _error;

  /// Whether what failed is a code that ran out, which a new one fixes.
  var _expired = false;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  @override
  void dispose() {
    _closed = true;
    _endUnkept();
    super.dispose();
  }

  bool _current(int attempt) => !_closed && attempt == _attempt;

  /// Ends the account sign-in no record kept, without waiting.
  void _endUnkept() {
    final token = _accountToken;
    _accountToken = null;
    if (token != null) {
      unawaited(
        _plex
            .signOut(accountToken: token, clientId: _clientId)
            .catchError((Object _) {}, test: (error) => error is Exception),
      );
    }
  }

  /// Starts over with a new code, after a failure.
  void _retry() {
    setState(() {
      _pin = null;
      _servers = null;
      _error = null;
      _expired = false;
    });
    unawaited(_ask());
  }

  /// Asks plex.tv for a code, waits until it is entered, then for the account's servers.
  Future<void> _ask() async {
    _endUnkept();
    final attempt = ++_attempt;
    try {
      final pin = await _plex.start(clientId: _clientId);
      if (!_current(attempt)) {
        return;
      }
      setState(() => _pin = pin);
      final token = await _plex.token(
        pin,
        clientId: _clientId,
        stopped: () => !_current(attempt),
      );
      if (token == null) {
        return;
      }
      _accountToken = token;
      if (!_current(attempt)) {
        _endUnkept();
        return;
      }
      final servers = await _plex.servers(
        accountToken: token,
        clientId: _clientId,
      );
      if (!_current(attempt)) {
        return;
      }
      if (widget.again case final again?) {
        await _signInAgain(again, servers, token);
        return;
      }
      setState(() {
        _servers = servers;
        _chosen
          ..clear()
          ..addAll([
            for (final server in servers)
              if (_canAdd(server)) server.serverId,
          ]);
      });
    } on Exception catch (error) {
      if (_current(attempt)) {
        setState(() {
          _expired = error is PlexCodeExpired;
          _error = context.t(
            _expired
                ? 'media.plex_code_expired'
                : errorTextKey(error, CatalogScope.of(context)),
          );
        });
      }
    }
  }

  /// Signs [again] in with its server's new sign-in, if the account has it.
  Future<void> _signInAgain(
    MediaServerRecord again,
    List<PlexResource> servers,
    String token,
  ) async {
    final server = servers
        .where((server) => server.serverId == again.serverId)
        .firstOrNull;
    if (server == null || server.addresses.isEmpty) {
      setState(
        () => _error = context.t(
          server == null ? 'media.plex_missing' : 'media.plex_no_address',
          {'name': again.name},
        ),
      );
      return;
    }
    _accountToken = null;
    await widget.mediaServers.update(
      _plex.record(
        server,
        accountToken: token,
        clientId: _clientId,
        again: again,
      ),
    );
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  bool _added(PlexResource server) => widget.mediaServers.servers.any(
    (record) =>
        record.kind == MediaServerKind.plex &&
        record.serverId == server.serverId,
  );

  bool _canAdd(PlexResource server) =>
      server.addresses.isNotEmpty && !_added(server);

  Future<void> _add() async {
    final token = _accountToken;
    final servers = _servers;
    if (token == null || servers == null || _chosen.isEmpty) {
      return;
    }
    setState(() => _adding = true);
    // The records keep the sign-in from here on.
    _accountToken = null;
    for (final server in servers) {
      // A session that ends meanwhile takes the account and closes this screen.
      if (!widget.mediaServers.ready) {
        return;
      }
      if (_chosen.contains(server.serverId) && _canAdd(server)) {
        await widget.mediaServers.add(
          _plex.record(server, accountToken: token, clientId: _clientId),
        );
      }
    }
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _error;
    final pin = _pin;
    final servers = _servers;
    return FormPage(
      children: [
        Text(
          context.t('media.sign_in_to', {
            'name': widget.again?.name ?? context.t('media.kind_plex'),
          }),
          style: theme.textTheme.headlineSmall,
        ),
        if (error != null) ...[
          Text(error, style: TextStyle(color: theme.colorScheme.error)),
          FilledButton(
            onPressed: _retry,
            child: Text(
              context.t(_expired ? 'media.plex_new_code' : 'server.try_again'),
            ),
          ),
        ] else if (servers != null)
          ..._serverList(context, servers)
        else if (pin != null) ...[
          Text(context.t('media.plex_code_explanation')),
          SelectableText(
            pin.code,
            textAlign: TextAlign.center,
            style: theme.textTheme.displayMedium?.copyWith(letterSpacing: 8),
          ),
          OutlinedButton.icon(
            onPressed: () => widget.openLink(_link),
            icon: const Icon(Icons.open_in_new),
            label: Text(context.t('media.plex_open_link')),
          ),
          Text(context.t('media.plex_waiting')),
          const LinearProgressIndicator(),
        ] else
          const LinearProgressIndicator(),
      ],
    );
  }

  List<Widget> _serverList(BuildContext context, List<PlexResource> servers) {
    if (servers.isEmpty) {
      return [Text(context.t('media.plex_none'))];
    }
    return [
      Text(context.t('media.plex_choose')),
      Column(
        children: [
          for (final server in servers)
            CheckboxListTile(
              value: _added(server) || _chosen.contains(server.serverId),
              onChanged: _adding || !_canAdd(server)
                  ? null
                  : (chosen) => setState(
                      () => chosen ?? false
                          ? _chosen.add(server.serverId)
                          : _chosen.remove(server.serverId),
                    ),
              title: Text(server.name),
              subtitle: switch (server) {
                _ when _added(server) => Text(
                  context.t('media.plex_added_already'),
                ),
                PlexResource(addresses: []) => Text(
                  context.t('media.plex_no_address'),
                ),
                PlexResource(owned: false) => Text(
                  context.t('media.plex_shared'),
                ),
                _ => null,
              },
            ),
        ],
      ),
      FilledButton(
        onPressed: _adding || _chosen.isEmpty ? null : _add,
        child: Text(context.t('manage.add')),
      ),
      if (_adding) const LinearProgressIndicator(),
    ];
  }
}
