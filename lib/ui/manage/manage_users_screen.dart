import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/users_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Every account on the server, to make one an admin or a member, to mark its email address as
/// verified, and to disable, delete or help another account that can't sign in.
class ManageUsersScreen extends StatefulWidget {
  const ManageUsersScreen({
    super.key,
    required this.session,
    required this.account,
  });

  final SessionController session;

  /// The signed-in user's own account: marked in the list, and asked for again once they made
  /// themselves a member.
  final AccountController account;

  @override
  State<ManageUsersScreen> createState() => _ManageUsersScreenState();
}

enum _Action {
  makeAdmin('manage.make_admin'),
  makeMember('manage.make_member'),
  markEmailVerified('manage.mark_email_verified'),
  turnOffTwoFactor('manage.turn_off_two_factor'),
  resetPassword('manage.reset_password'),
  disable('manage.disable_user'),
  enable('manage.enable_user'),
  delete('manage.delete_user');

  const _Action(this.textKey);

  /// Its name in a row's menu.
  final String textKey;
}

class _ManageUsersScreenState extends State<ManageUsersScreen> {
  /// Each account as a change answered it since the list loaded, by id, shown in place of its row.
  final _changed = <int, ManagedUser>{};

  /// The accounts deleted since the list loaded, left out of it.
  final _deleted = <int>{};
  var _changing = false;

  // Taken once: an account asked for again that fails is forgotten, and demoting yourself must
  // still ask first.
  late final int? _yourId;

  @override
  void initState() {
    super.initState();
    _yourId = widget.account.account?.id;
  }

  Future<List<ManagedUser>> _load() async {
    final changedBefore = Map.of(_changed);
    final deletedBefore = Set.of(_deleted);
    final users = await widget.session.authorized(
      (api, token) => UsersApi(api).users(token),
    );
    // A change answered before this load started is in the list it answers; one answered while it
    // ran may not be.
    _changed.removeWhere((id, user) => identical(changedBefore[id], user));
    _deleted.removeAll(deletedBefore);
    return users;
  }

  Future<void> _choose(ManagedUser user, _Action action) async {
    if (!await _confirmed(user, action) || !mounted) {
      return;
    }
    final id = user.id;
    switch (action) {
      case _Action.makeAdmin:
        await _change(user, (users, t) => users.changeRole(t, id, admin: true));
      case _Action.makeMember:
        await _change(
          user,
          (users, t) => users.changeRole(t, id, admin: false),
        );
      case _Action.markEmailVerified:
        await _change(user, (users, t) => users.markEmailVerified(t, id));
      case _Action.turnOffTwoFactor:
        await _change(user, (users, t) => users.turnOffTwoFactor(t, id));
      case _Action.disable:
        await _change(
          user,
          (users, t) => users.setDisabled(t, id, disabled: true),
        );
      case _Action.enable:
        await _change(
          user,
          (users, t) => users.setDisabled(t, id, disabled: false),
        );
      case _Action.delete:
        if (await _send((users, t) => users.delete(t, id)) != null && mounted) {
          setState(() => _deleted.add(id));
        }
      case _Action.resetPassword:
        if (await _send((users, t) => users.resetCode(t, id))
            case (final code,)? when mounted) {
          await showDialog<void>(
            context: context,
            // Only Done closes it: a tap beside it would lose a code shown only once.
            barrierDismissible: false,
            builder: (_) => _ResetCodeDialog(user: user, code: code),
          );
        }
    }
  }

  /// Asks first where [action] can't be taken back, or locks you out of Manage.
  Future<bool> _confirmed(ManagedUser user, _Action action) async {
    final values = {'username': user.username};
    return switch (action) {
      _Action.makeMember when user.id == _yourId => confirmDelete(
        context,
        titleKey: 'manage.demote_yourself_question',
        explanationKey: 'manage.demote_yourself_explanation',
        confirmKey: 'manage.demote_yourself',
      ),
      _Action.disable => confirmDelete(
        context,
        titleKey: 'manage.disable_user_question',
        explanationKey: 'manage.disable_user_explanation',
        confirmKey: 'manage.disable_user_confirm',
        values: values,
      ),
      _Action.delete => confirmDelete(
        context,
        titleKey: 'manage.delete_user_question',
        explanationKey: 'manage.delete_user_explanation',
        values: values,
      ),
      _Action.turnOffTwoFactor => confirmDelete(
        context,
        titleKey: 'manage.turn_off_two_factor_question',
        explanationKey: 'manage.turn_off_two_factor_explanation',
        confirmKey: 'manage.turn_off_two_factor_confirm',
        values: values,
      ),
      _Action.makeAdmin ||
      _Action.makeMember ||
      _Action.markEmailVerified ||
      _Action.resetPassword ||
      _Action.enable => true,
    };
  }

  /// Sends a change the server answers with the account as it is now, which replaces its row.
  Future<void> _change(
    ManagedUser user,
    Future<ManagedUser> Function(UsersApi users, String token) request,
  ) async {
    // Taken now: the screen may be closed by the time the change is answered.
    final navigator = Navigator.of(context);
    if (await _send(request) case (final changed,)?) {
      if (mounted) {
        setState(() => _changed[changed.id] = changed);
      }
      if (user.id == _yourId && !changed.isAdmin) {
        // Manage isn't theirs any more: the account's answer takes it from the menu, and on the web
        // page shows why.
        widget.account.reload();
        navigator.popUntil((route) => route.isFirst);
      }
    }
  }

  /// Sends [request] while no other change can be made, and answers its result — in a record, so
  /// that a request answering nothing is told from a refusal, which says why and answers null.
  Future<(T,)?> _send<T>(
    Future<T> Function(UsersApi users, String token) request,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _changing = true);
    try {
      return (
        await widget.session.authorized(
          (api, token) => request(UsersApi(api), token),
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
    return ListScreen<ManagedUser>(
      title: context.t('manage.users'),
      // The admin looking at the list is in it, so an empty one makes no sense.
      emptyKey: 'connection.unexpected_answer',
      reloadKey: 'manage.reload',
      load: _load,
      builder: (context, users) => ListView(
        children: [
          for (final user in users)
            if (!_deleted.contains(user.id))
              _row(context, _changed[user.id] ?? user),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, ManagedUser user) {
    final colors = Theme.of(context).colorScheme;
    final yourself = user.id == _yourId;
    return ListTile(
      leading: Icon(user.isAdmin ? Icons.admin_panel_settings : Icons.person),
      title: Text(
        yourself
            ? context.t('manage.user_you', {'username': user.username})
            : user.username,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: Spacing.small,
            children: [
              Flexible(child: Text(user.email)),
              Tooltip(
                message: context.t(
                  user.emailVerified
                      ? 'manage.email_verified'
                      : 'manage.email_unverified',
                ),
                child: user.emailVerified
                    ? Icon(Icons.verified, color: colors.primary)
                    : Icon(Icons.error_outline, color: colors.error),
              ),
              if (user.twoFactor)
                Tooltip(
                  message: context.t('manage.two_factor_on'),
                  child: Icon(Icons.phonelink_lock, color: colors.primary),
                ),
            ],
          ),
          Wrap(
            spacing: Spacing.medium,
            children: [
              if (user.disabled)
                Text(
                  context.t('manage.user_disabled'),
                  style: TextStyle(color: colors.error),
                ),
              Text(
                context.t(
                  user.isAdmin ? 'manage.role_admin' : 'manage.role_member',
                ),
              ),
              Text(
                context.t('manage.user_joined', {
                  'date': dateText(context, user.createdAt),
                }),
              ),
              Text(switch (user.lastSignIn) {
                final time? => context.t('manage.user_last_sign_in', {
                  'date': dateText(context, time),
                }),
                null => context.t('manage.user_never_signed_in'),
              }),
            ],
          ),
        ],
      ),
      trailing: PopupMenuButton<_Action>(
        enabled: !_changing,
        onSelected: (action) => _choose(user, action),
        itemBuilder: (context) => [
          for (final action in [
            if (user.isAdmin) _Action.makeMember else _Action.makeAdmin,
            if (!user.emailVerified) _Action.markEmailVerified,
            // The server refuses these on your own account; your own settings have the last two.
            if (!yourself) ...[
              if (user.twoFactor) _Action.turnOffTwoFactor,
              _Action.resetPassword,
              if (user.disabled) _Action.enable else _Action.disable,
              _Action.delete,
            ],
          ])
            PopupMenuItem(
              value: action,
              child: Text(context.t(action.textKey)),
            ),
        ],
      ),
    );
  }
}

/// The reset code just made for [user], to read out or copy: the server shows it only this once.
class _ResetCodeDialog extends StatefulWidget {
  const _ResetCodeDialog({required this.user, required this.code});

  final ManagedUser user;
  final HandedResetCode code;

  @override
  State<_ResetCodeDialog> createState() => _ResetCodeDialogState();
}

class _ResetCodeDialogState extends State<_ResetCodeDialog> {
  var _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code.code));
    if (mounted) {
      setState(() => _copied = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(
        context.t('manage.reset_code_title', {
          'username': widget.user.username,
        }),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.medium,
        children: [
          SelectableText(
            widget.code.code,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.merge(monospace),
          ),
          Text(
            context.t('manage.reset_code_explanation', {
              'username': widget.user.username,
              'time': dateTimeText(context, widget.code.expiresAt),
            }),
          ),
          if (_copied)
            Text(context.t('two_factor.copied'), textAlign: TextAlign.center),
        ],
      ),
      actions: [
        TextButton(onPressed: _copy, child: Text(context.t('two_factor.copy'))),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t('two_factor.done')),
        ),
      ],
    );
  }
}
