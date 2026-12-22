import 'package:bookserver/data/auth_api.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:flutter/foundation.dart';

/// The server API version this app was built for; the backend's ARCHITECTURE.md says when it
/// rises.
// A debug build takes another from `--dart-define=API_VERSION=<n>`, so a hand check can see both
// mismatches; a release build never does.
const apiVersion = kDebugMode
    ? int.fromEnvironment('API_VERSION', defaultValue: _builtFor)
    : _builtFor;

const _builtFor = 17;

/// What keeps an app built for API version [app] from using [server]; null when nothing does.
AddressProblem? serverProblem(ServerKind server, {int app = apiVersion}) =>
    switch (server) {
      NotABookserver() => AddressProblem.notABookserver,
      OldBookserver() => AddressProblem.serverTooOld,
      Bookserver(:final current) when app > current =>
        AddressProblem.serverTooOld,
      Bookserver(:final oldest) when app < oldest => AddressProblem.appTooOld,
      Bookserver() => null,
    };
