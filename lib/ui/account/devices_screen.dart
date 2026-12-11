import 'package:bookserver/data/account_api.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Every device the user is signed in on, with when each was last used, and Sign out for every
/// one but this.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  /// The sessions signed out since the list loaded, left out of it. The server never gives an id
  /// twice, so one can stay here through a reload.
  final _ended = <int>{};
  var _ending = false;

  Future<List<DeviceSession>> _load() => widget.session.authorized(
    (api, token) => AccountApi(api).sessions(token),
  );

  Future<void> _signOut(DeviceSession device) async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'account.device_sign_out_question',
      explanationKey: 'account.device_sign_out_explanation',
      confirmKey: 'account.device_sign_out',
      values: {'device': device.deviceName},
    );
    if (!confirmed || !mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _ending = true);
    try {
      await widget.session.authorized(
        (api, token) => AccountApi(api).endSession(token, device.id),
      );
    } on Exception catch (error) {
      // One signed out already — from another device, or by its own sign-out — is gone as asked.
      if (error is! ApiException || error.key != 'not_found') {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
          );
        return;
      }
    } finally {
      if (mounted) {
        setState(() => _ending = false);
      }
    }
    if (mounted) {
      setState(() => _ended.add(device.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListScreen<DeviceSession>(
      title: context.t('account.devices'),
      // This device is always in it.
      emptyKey: 'connection.unexpected_answer',
      reloadKey: 'settings.reload',
      load: _load,
      builder: (context, devices) => ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(Spacing.medium),
            child: Text(context.t('account.devices_explanation')),
          ),
          for (final device in devices)
            if (!_ended.contains(device.id)) _row(context, device),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, DeviceSession device) => ListTile(
    leading: Icon(_icons[device.platform] ?? Icons.devices),
    title: Text(device.deviceName),
    subtitle: Wrap(
      spacing: Spacing.medium,
      children: [
        Text(
          device.current
              ? context.t('account.this_device')
              : context.t('account.device_last_used', {
                  'time': dateTimeText(context, device.lastUsed),
                }),
        ),
        Text(
          context.t('account.device_signed_in', {
            'date': dateText(context, device.signedIn),
          }),
        ),
      ],
    ),
    trailing: device.current
        ? null
        : TextButton(
            onPressed: _ending ? null : () => _signOut(device),
            child: Text(context.t('account.device_sign_out')),
          ),
  );
}

const _icons = {
  'ios': Icons.phone_iphone,
  'android': Icons.phone_android,
  'macos': Icons.laptop_mac,
  'windows': Icons.desktop_windows,
  'linux': Icons.computer,
  'web': Icons.public,
};
