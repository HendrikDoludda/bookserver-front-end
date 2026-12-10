import 'package:bookserver/data/api_version.dart';
import 'package:bookserver/data/auth_api.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const served = Bookserver(current: 5, oldest: 3);

  test('an app built for a version the server serves may use it', () {
    for (final app in [3, 4, 5]) {
      expect(serverProblem(served, app: app), isNull, reason: '$app');
    }
  });

  test('an app built for a newer version than the server serves', () {
    expect(serverProblem(served, app: 6), AddressProblem.serverTooOld);
    expect(serverProblem(served, app: 60), AddressProblem.serverTooOld);
  });

  test('an app built for an older version than the server serves', () {
    expect(serverProblem(served, app: 2), AddressProblem.appTooOld);
    expect(serverProblem(served, app: 0), AddressProblem.appTooOld);
  });

  test('a server from before the versions is too old for any app', () {
    expect(
      serverProblem(const OldBookserver(), app: 1),
      AddressProblem.serverTooOld,
    );
  });

  test('something that is no book server', () {
    expect(
      serverProblem(const NotABookserver(), app: 1),
      AddressProblem.notABookserver,
    );
  });

  test("the app's own version, when none is given", () {
    expect(apiVersion, greaterThanOrEqualTo(1));
    expect(
      serverProblem(const Bookserver(current: apiVersion, oldest: apiVersion)),
      isNull,
    );
    expect(
      serverProblem(
        const Bookserver(current: apiVersion - 1, oldest: apiVersion - 1),
      ),
      AddressProblem.serverTooOld,
    );
    expect(
      serverProblem(
        const Bookserver(current: apiVersion + 1, oldest: apiVersion + 1),
      ),
      AddressProblem.appTooOld,
    );
  });
}
