import 'package:bookserver/data/invites_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/code_shown_once_dialog.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Who may create an account on the server: the open invites, each good for one sign-up within
/// its 7 days, to make a new one or withdraw one; and the switch that lets anyone sign up without
/// one.
class InvitesScreen extends StatefulWidget {
  const InvitesScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<InvitesScreen> createState() => _InvitesScreenState();
}

class _InvitesScreenState extends State<InvitesScreen> {
  final _reloads = ValueNotifier(0);

  /// Whether anyone may sign up without an invite; null until the first load answers it.
  bool? _open;

  /// Counts the switch's answered changes, so a load that ran across one keeps its answer.
  var _switched = 0;
  var _changing = false;

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<List<OpenInvite>> _load() async {
    final switchedBefore = _switched;
    final (open, invites) = await widget.session.authorized((api, token) async {
      final invites = InvitesApi(api);
      return (await invites.signUpOpen(token), await invites.invites(token));
    });
    if (mounted && switchedBefore == _switched) {
      setState(() => _open = open);
    }
    return invites;
  }

  Future<void> _create() async {
    if (await _send((invites, token) => invites.create(token))
        case (final invite,)? when mounted) {
      _reloads.value++;
      await showCodeShownOnce(
        context,
        title: context.t('manage.invite_code_title'),
        code: invite.code,
        explanation: context.t('manage.invite_code_explanation', {
          'time': dateTimeText(context, invite.expiresAt),
        }),
      );
    }
  }

  Future<void> _withdraw(OpenInvite invite) async {
    await _send((invites, token) => invites.withdraw(token, invite.id));
    // Also after a refusal: `invite_not_found` means it is gone, and after a failed connection
    // only the server knows whether it went.
    if (mounted) {
      _reloads.value++;
    }
  }

  Future<void> _setOpen(bool open) async {
    final asked =
        !open ||
        await confirmDelete(
          context,
          titleKey: 'manage.open_sign_up_question',
          explanationKey: 'manage.open_sign_up_explanation',
          confirmKey: 'manage.open_sign_up_confirm',
        );
    if (!asked || !mounted) {
      return;
    }
    if (await _send(
          (invites, token) => invites.setSignUpOpen(token, open: open),
        )
        case (final now,)? when mounted) {
      setState(() {
        _open = now;
        _switched++;
      });
    }
  }

  /// Sends [request] while no other change can be made, and answers its result — in a record, so
  /// that a request answering nothing is told from a refusal, which says why and answers null.
  Future<(T,)?> _send<T>(
    Future<T> Function(InvitesApi invites, String token) request,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _changing = true);
    try {
      return (
        await widget.session.authorized(
          (api, token) => request(InvitesApi(api), token),
        ),
      );
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
      return null;
    } finally {
      if (mounted) {
        setState(() => _changing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListScreen<OpenInvite>(
      title: context.t('manage.invites'),
      emptyKey: 'manage.invites_empty',
      reloadKey: 'manage.reload',
      load: _load,
      reloadOn: _reloads,
      // The switch stays above the list when it is empty too.
      buildEmpty: true,
      actions: [
        IconButton(
          icon: const Icon(Icons.add),
          tooltip: context.t('manage.new_invite'),
          onPressed: _changing ? null : _create,
        ),
      ],
      builder: (context, invites) => ListView(
        children: [
          SwitchListTile(
            title: Text(context.t('manage.sign_up_open')),
            subtitle: Text(context.t('manage.sign_up_open_explanation')),
            value: _open ?? false,
            onChanged: _open == null || _changing ? null : _setOpen,
          ),
          const Divider(),
          if (invites.isEmpty)
            Padding(
              padding: const EdgeInsets.all(Spacing.large),
              child: Text(
                context.t('manage.invites_empty'),
                textAlign: TextAlign.center,
              ),
            ),
          for (final invite in invites)
            ListTile(
              leading: const Icon(Icons.mail_outline),
              title: Text(
                context.t('manage.invite_expires', {
                  'time': dateTimeText(context, invite.expiresAt),
                }),
              ),
              subtitle: Text(
                context.t('manage.invite_made_by', {
                  'username': invite.createdBy,
                  'date': dateText(context, invite.createdAt),
                }),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: context.t('manage.withdraw_invite'),
                onPressed: _changing ? null : () => _withdraw(invite),
              ),
            ),
        ],
      ),
    );
  }
}
