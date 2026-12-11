import 'package:flutter/foundation.dart';

/// What the server's local address answered when the app tried it.
enum LocalAnswer {
  /// The server at the public address: its certificate names that address.
  sameServer,

  /// Nothing answered in time.
  noAnswer,

  /// Something answered whose certificate doesn't name the public address.
  otherServer,
}

/// Where the app's requests to its server go: to the server's local address while that answers
/// as the server at its public address, to the public address otherwise. Tells its listeners
/// when that changes.
abstract interface class AddressRoutes implements Listenable {
  /// Whether requests to the public address go to the local one at the moment.
  bool get usesLocal;

  /// Sends requests to [public] by way of [local] while that answers as the same server, and tries
  /// it at once. With either null, every request goes where its URL says.
  void use(Uri? public, Uri? local);

  /// Tries [local] now, beside [public], without changing where requests go.
  Future<LocalAnswer> ask(Uri public, Uri local);

  /// Tries the local address again, as when the app comes back on screen: the device may have
  /// moved to another network meanwhile.
  void tryAgain();
}
