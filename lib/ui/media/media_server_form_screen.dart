import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/form_page.dart';
import 'package:bookserver/ui/media/media_kind_name.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Signs in to a Jellyfin or an Emby server with its address, a username and a password, and adds
/// it to the account's media servers — or signs [again] in again. Pops with true once it has.
class MediaServerFormScreen extends StatefulWidget {
  const MediaServerFormScreen({
    super.key,
    required this.session,
    required this.mediaServers,
    required this.kind,
    this.again,
  });

  final SessionController session;
  final MediaServersController mediaServers;

  /// The kind chosen, which the screen names; what answers at the address decides the kind added.
  final MediaServerKind kind;

  /// The record to sign in again, whose server has to answer at the address.
  final MediaServerRecord? again;

  @override
  State<MediaServerFormScreen> createState() => _MediaServerFormScreenState();
}

class _MediaServerFormScreenState extends State<MediaServerFormScreen> {
  late final _address = TextEditingController(
    text: widget.again?.addresses.first.toString() ?? '',
  );
  final _username = TextEditingController();
  final _password = TextEditingController();
  late final _typed = Listenable.merge([_address, _username, _password]);
  var _busy = false;
  String? _addressError;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _canSignIn =>
      !_busy &&
      _address.text.trim().isNotEmpty &&
      _username.text.trim().isNotEmpty;

  /// The origin typed, or null after saying why it can't be one.
  Uri? _origin() {
    final text = _address.text.trim();
    final typed = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (typed != null &&
        typed.host.isNotEmpty &&
        typed.path.isNotEmpty &&
        typed.path != '/') {
      _addressError = context.t('media.address_path');
      return null;
    }
    final Uri origin;
    try {
      origin = parseServerAddress(text, allowHttp: widget.session.allowHttp);
    } on AddressException catch (error) {
      _addressError = context.t(errorTextKey(error, CatalogScope.of(context)));
      return null;
    }
    // Requests for the book server's own address go where its routes send them, password and all.
    final session = widget.session;
    if (session.stage case LoggedIn(:final server)
        when origin == server || origin == session.localAddress) {
      _addressError = context.t('media.book_server_address');
      return null;
    }
    return origin;
  }

  Future<void> _signIn() async {
    if (!_canSignIn) {
      return;
    }
    setState(() {
      _addressError = null;
      _error = null;
    });
    final origin = _origin();
    if (origin == null) {
      setState(() {});
      return;
    }
    setState(() => _busy = true);
    final again = widget.again;
    try {
      final record = await widget.mediaServers.jellyfinSignIn.signIn(
        address: origin,
        username: _username.text.trim(),
        password: _password.text,
        again: again,
      );
      if (again == null) {
        await widget.mediaServers.add(record);
      } else {
        await widget.mediaServers.update(record);
      }
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on NotThatMediaServer {
      if (mounted) {
        setState(
          () => _addressError = again == null
              ? context.t('media.not_a_media_server')
              : context.t('media.not_that_server', {'name': again.name}),
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () =>
              _error = context.t(errorTextKey(error, CatalogScope.of(context))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _error;
    return FormPage(
      children: [
        Text(
          context.t('media.sign_in_to', {
            'name': widget.again?.name ?? mediaKindName(context, widget.kind),
          }),
          style: theme.textTheme.headlineSmall,
        ),
        TextField(
          controller: _address,
          enabled: !_busy,
          autofocus: widget.again == null,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: context.t('server.address_label'),
            helperText: context.t('media.address_explanation'),
            helperMaxLines: 3,
            errorText: _addressError,
            errorMaxLines: 3,
          ),
        ),
        AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.medium,
            children: [
              TextField(
                controller: _username,
                enabled: !_busy,
                autofocus: widget.again != null,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.username],
                decoration: InputDecoration(
                  labelText: context.t('media.username'),
                ),
              ),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _signIn(),
                decoration: InputDecoration(
                  labelText: context.t('media.password'),
                ),
              ),
            ],
          ),
        ),
        if (error != null)
          Text(error, style: TextStyle(color: theme.colorScheme.error)),
        ListenableBuilder(
          listenable: _typed,
          builder: (context, _) => FilledButton(
            onPressed: _canSignIn ? _signIn : null,
            child: Text(context.t('media.sign_in')),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
