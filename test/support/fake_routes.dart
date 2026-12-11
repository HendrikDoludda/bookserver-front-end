import 'package:bookserver/data/address_routes.dart';
import 'package:flutter/foundation.dart';

/// Stands in for the routes: the local address answers [answer], and every address the routes
/// are told or asked about is kept.
class FakeRoutes extends ChangeNotifier implements AddressRoutes {
  FakeRoutes({this.answer = LocalAnswer.sameServer});

  LocalAnswer answer;

  /// Each pair [use] was given, in order.
  final used = <(Uri?, Uri?)>[];

  /// Each pair [ask] was given, in order.
  final asked = <(Uri, Uri)>[];
  var triedAgain = 0;
  var _usesLocal = false;

  @override
  bool get usesLocal => _usesLocal;

  set usesLocal(bool value) {
    _usesLocal = value;
    notifyListeners();
  }

  /// Told of each [use] as it happens.
  void Function(Uri? public, Uri? local)? onUse;

  @override
  void use(Uri? public, Uri? local) {
    used.add((public, local));
    onUse?.call(public, local);
  }

  @override
  Future<LocalAnswer> ask(Uri public, Uri local) async {
    asked.add((public, local));
    return answer;
  }

  @override
  void tryAgain() => triedAgain++;
}
