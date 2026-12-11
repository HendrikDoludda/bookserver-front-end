/// Why a server address can't be used: as typed, for what answers there, or for the API
/// versions the server there serves.
enum AddressProblem {
  invalid,
  insecure,
  notABookserver,
  serverTooOld,
  appTooOld,

  /// A local address beside a public address that isn't `https://`.
  localNeedsHttps,

  /// What answers at the local address has no certificate for the public address.
  localNotTheServer,
}

class AddressException implements Exception {
  const AddressException(this.problem, {this.local = false});

  final AddressProblem problem;

  /// Whether the local address is the one refused, rather than the public one.
  final bool local;

  @override
  String toString() =>
      'AddressException(${problem.name}${local ? ', local' : ''})';
}

// `Uri` accepts a space or a non-ASCII letter in a host by percent-encoding it, so the host
// gets its own check.
final _hostCharacters = RegExp(r'^[a-z0-9._:-]+$');

// Traffic to these never leaves the device, so plain HTTP can't be read or changed on the way.
// Exact names only: `localhost.example.com` is someone else's server.
const _thisDevice = {'localhost', '127.0.0.1', '::1'};

/// The server's origin (scheme, host and port) from what someone typed. Without a scheme the
/// address counts as `https://`; `http://` passes when [allowHttp] is true, and otherwise only to
/// this device itself: `localhost`, `127.0.0.1` or `::1`.
Uri parseServerAddress(String typed, {required bool allowHttp}) {
  final text = typed.trim();
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null || !_isOrigin(uri)) {
    throw const AddressException(AddressProblem.invalid);
  }
  if (uri.scheme == 'http' && !allowHttp && !_thisDevice.contains(uri.host)) {
    throw const AddressException(AddressProblem.insecure);
  }
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
  );
}

bool _isOrigin(Uri uri) =>
    (uri.scheme == 'https' || uri.scheme == 'http') &&
    _hostCharacters.hasMatch(uri.host) &&
    (!uri.hasPort || (uri.port >= 1 && uri.port <= 65535)) &&
    uri.userInfo.isEmpty &&
    (uri.path.isEmpty || uri.path == '/') &&
    !uri.hasQuery &&
    !uri.hasFragment;

/// The server's local address from what someone typed, beside its [public] address; null when
/// it is the public address itself. The app reaches it over TLS checked against the public name,
/// so both are `https://`.
Uri? parseLocalAddress(String typed, {required Uri public}) {
  if (!public.isScheme('https')) {
    throw const AddressException(AddressProblem.localNeedsHttps, local: true);
  }
  final Uri local;
  try {
    local = parseServerAddress(typed, allowHttp: false);
  } on AddressException catch (error) {
    throw AddressException(error.problem, local: true);
  }
  if (!local.isScheme('https')) {
    throw const AddressException(AddressProblem.insecure, local: true);
  }
  return local == public ? null : local;
}
