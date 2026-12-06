import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/users_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Every account on the server, to make one an admin or a member, or to mark its email address
/// as verified.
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

enum _Change { makeAdmin, makeMember, markEmailVerified }

class _ManageUsersScreenState extends State<ManageUsersScreen> {
  /// Each account as a change answered it since the list loaded, by id, shown in place of its row.
  final _changed = <int, ManagedUser>{};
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
    final users = await widget.session.authorized(
      (api, token) => UsersApi(api).users(token),
    );
    // A change answered before this load started is in the list it answers; one answered while it
    // ran may not be.
    _changed.removeWhere((id, user) => identical(changedBefore[id], user));
    return users;
  }

  Future<void> _change(ManagedUser user, _Change change) async {
    final yourself = user.id == _yourId;
    if (change == _Change.makeMember && yourself) {
      final confirmed = await confirmDelete(
        context,
        titleKey: 'manage.demote_yourself_question',
        explanationKey: 'manage.demote_yourself_explanation',
        confirmKey: 'manage.demote_yourself',
      );
      if (!confirmed || !mounted) {
        return;
      }
    }
    // Taken now: the screen may be closed by the time the change is answered.
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    final navigator = Navigator.of(context);
    setState(() => _changing = true);
    try {
      final changed = await widget.session.authorized((api, token) {
        final users = UsersApi(api);
        return switch (change) {
          _Change.makeAdmin => users.changeRole(token, user.id, admin: true),
          _Change.makeMember => users.changeRole(token, user.id, admin: false),
          _Change.markEmailVerified => users.markEmailVerified(token, user.id),
        };
      });
      if (mounted) {
        setState(() => _changed[changed.id] = changed);
      }
      if (yourself && !changed.isAdmin) {
        // Manage isn't theirs any more: the account's answer takes it from the menu, and on the web
        // page shows why.
        widget.account.reload();
        navigator.popUntil((route) => route.isFirst);
      }
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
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
          for (final user in users) _row(context, _changed[user.id] ?? user),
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
            ],
          ),
          Wrap(
            spacing: Spacing.medium,
            children: [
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
      trailing: PopupMenuButton<_Change>(
        enabled: !_changing,
        onSelected: (change) => _change(user, change),
        itemBuilder: (context) => [
          if (user.isAdmin)
            PopupMenuItem(
              value: _Change.makeMember,
              child: Text(context.t('manage.make_member')),
            )
          else
            PopupMenuItem(
              value: _Change.makeAdmin,
              child: Text(context.t('manage.make_admin')),
            ),
          if (!user.emailVerified)
            PopupMenuItem(
              value: _Change.markEmailVerified,
              child: Text(context.t('manage.mark_email_verified')),
            ),
        ],
      ),
    );
  }
}
