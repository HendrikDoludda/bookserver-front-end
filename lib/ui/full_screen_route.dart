import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// A page that fills the window with what it shows — a reader, a player — so the mini player stays
/// out of its way.
class FullScreenRoute<T> extends MaterialPageRoute<T> {
  FullScreenRoute({required super.builder});
}

/// Watches the pages on the app's navigator: [full] holds while the one on top is a
/// [FullScreenRoute]. A dialog or a panel over a page leaves it as the page has it.
class FullScreenWatch extends NavigatorObserver {
  final _full = ValueNotifier(false);
  final _pages = <Route<Object?>>[];
  var _disposed = false;

  ValueListenable<bool> get full => _full;

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) {
    if (route is PageRoute) {
      _pages.add(route);
    }
    _update();
  }

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) {
    _pages.remove(route);
    _update();
  }

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) {
    _pages.remove(route);
    _update();
  }

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    final at = oldRoute == null ? -1 : _pages.indexOf(oldRoute);
    if (at >= 0) {
      _pages.removeAt(at);
    }
    if (newRoute is PageRoute) {
      _pages.insert(at >= 0 ? at : _pages.length, newRoute);
    }
    _update();
  }

  void _update() {
    if (_disposed) {
      return;
    }
    final scheduler = SchedulerBinding.instance;
    // The navigator tells of its first page while it builds, when what listens can't rebuild.
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      scheduler.addPostFrameCallback((_) => _update());
      return;
    }
    _full.value = _pages.lastOrNull is FullScreenRoute;
  }

  void dispose() {
    _disposed = true;
    _full.dispose();
  }
}
