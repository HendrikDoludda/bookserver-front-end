import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/report_sync.dart';
import 'package:bookserver/data/report_text.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/fake_server.dart';
import '../support/report_server.dart';
import '../support/screens.dart';

/// A device with the report [id] open; what it keeps survives a [restart].
class _Device {
  _Device._(this._server, this._api, this._kept) {
    sync = _start();
  }

  static Future<_Device> on(ReportServer server, int id) async {
    final api = ReportsApi(
      ApiClient(
        FakeServer(
          (request) => server.answer(request)!,
          streamed: server.streamed,
        ).client,
        testOrigin,
      ),
    );
    return _Device._(server, api, ReportCopy.of(await api.report('t', id)));
  }

  final ReportServer _server;
  final ReportsApi _api;
  ReportCopy? _kept;
  late ReportSync sync;

  /// Whether this device alone has no connection.
  var offline = false;
  var _starts = 0;

  ReportCopy? get kept => _kept;

  String get text => sync.text;

  ReportSync _start() {
    final start = ++_starts;
    return ReportSync(
      call: <T>(call) async {
        if (start != _starts) {
          throw const SessionEndedException();
        }
        if (offline) {
          throw ConnectionException(http.ClientException('No network'));
        }
        return call(_api, 't');
      },
      keep: (copy) async {
        if (start == _starts) {
          _kept = copy == null
              ? null
              // As it comes back from the disk.
              : ReportCopy.fromJson(jsonDecode(jsonEncode(copy.toJson())));
        }
      },
      copy: _kept!,
    )..show();
  }

  /// The app is killed and started again.
  void restart() {
    final killed = sync;
    sync = _start();
    unawaited(killed.hide());
  }

  int get openStreams => _server.openStreams;
}

void main() {
  const settled = Duration(minutes: 2);

  late ReportServer server;
  setUp(() => server = ReportServer());

  /// The devices leave the report, so that no timer outlives the test.
  Future<void> leave(WidgetTester tester, List<_Device> devices) async {
    for (final device in devices) {
      await device.sync.hide();
    }
    await tester.pump(settled);
  }

  testWidgets('hears where its file is and whether it holds the edits', (
    tester,
  ) async {
    final id = server.add('Trip', ['one'], 9, 'Trip.md');
    final device = await _Device.on(server, id);
    await tester.pump();
    ReportState state() => device.sync.summary.state;
    expect(state(), (title: 'Trip', file: 'Trip.md', fileFailed: false));

    server
      ..failFile(id, failed: true)
      ..move(id, 'Trips/Rome.md');
    await tester.pump();
    expect(state(), (title: 'Trip', file: 'Trips/Rome.md', fileFailed: true));
    expect(device.kept!.summary.state, state());

    // It works again while the device has no stream.
    server
      ..offline = true
      ..failFile(id, failed: false);
    await tester.pump();
    server.offline = false;
    await tester.pump(settled);
    expect(state().fileFailed, isFalse);
    expect(device.kept!.summary.fileFailed, isFalse);
    await leave(tester, [device]);
  });

  testWidgets('sends what was typed two seconds after the last key', (
    tester,
  ) async {
    final id = server.add('Trip', ['one', 'two']);
    final device = await _Device.on(server, id);

    device.sync.write('one\ntwo!');
    await tester.pump(const Duration(milliseconds: 1500));
    device.sync.write('one\ntwo!!');
    await tester.pump(const Duration(milliseconds: 1500));
    expect(server.batches, isEmpty);
    expect(device.sync.waiting, isTrue);
    await tester.pump(const Duration(milliseconds: 600));

    expect(server.batches, [
      [
        {'type': 'edit', 'line': 'l2', 'text': 'two!!'},
      ],
    ]);
    expect(server.textOf(id), 'one\ntwo!!');
    await tester.pump();
    expect(device.sync.waiting, isFalse);
    expect(device.kept!.waiting, isFalse);
    await leave(tester, [device]);
  });

  testWidgets('a change undone before it was sent sends nothing', (
    tester,
  ) async {
    final id = server.add('Trip', ['one']);
    final device = await _Device.on(server, id);

    device.sync
      ..write('one!')
      ..write('one');
    await tester.pump(settled);

    expect(server.batches, isEmpty);
    expect(device.sync.waiting, isFalse);
    await leave(tester, [device]);
  });

  testWidgets("another device's edits and title come in as they happen", (
    tester,
  ) async {
    final id = server.add('Trip', ['one', 'two']);
    final here = await _Device.on(server, id);
    final there = await _Device.on(server, id);
    await tester.pump();
    final carried = <CarriedText>[];
    there.sync.onCarried = carried.add;

    here.sync.write('zero\none\ntwo');
    await here.sync.send();
    server.retitle(id, 'Journey');
    await tester.pump();

    expect(there.text, 'zero\none\ntwo');
    expect(carried.single.placeOf(4), 9);
    expect(there.sync.summary.title, 'Journey');
    expect(there.sync.waiting, isFalse);
    expect(server.batches, hasLength(1));
    await leave(tester, [here, there]);
  });

  testWidgets('both texts stay when two devices change the same line', (
    tester,
  ) async {
    final id = server.add('Trip', ['one', 'two']);
    final here = await _Device.on(server, id);
    final there = await _Device.on(server, id);
    await tester.pump();

    there.offline = true;
    there.sync.write('one\nthere');
    here.sync.write('one\nhere');
    await here.sync.send();
    // On its way without having heard of the other's edit.
    there.offline = false;
    await there.sync.send();
    await tester.pump(settled);

    expect(server.textOf(id), 'one\nhere\nthere');
    expect(here.text, 'one\nhere\nthere');
    expect(there.text, 'one\nhere\nthere');
    await leave(tester, [here, there]);
  });

  testWidgets('going on typing in a line that was split changes its own half', (
    tester,
  ) async {
    final id = server.add('Trip', ['one']);
    final device = await _Device.on(server, id);
    device.offline = true;
    await tester.pump();
    device.sync.write('mine');
    server.edit(id, [
      {'type': 'edit', 'line': 'l1', 'text': 'theirs'},
    ]);
    device
      ..sync.held = true
      ..offline = false;
    final sent = device.sync.send();
    await tester.pump();
    // Typed while the answer is held.
    device.sync
      ..write('mine and more')
      ..held = false;
    await sent;
    await tester.pump(settled);

    expect(device.text, 'theirs\nmine and more');
    expect(server.textOf(id), 'theirs\nmine and more');
    await leave(tester, [device]);
  });

  testWidgets('an edit whose answer was lost counts once', (tester) async {
    final id = server.add('Trip', ['one']);
    final device = await _Device.on(server, id);
    server.losesAnswers = 1;

    device.sync.write('one\ntwo');
    await device.sync.send();
    expect(server.textOf(id), 'one\ntwo');
    expect(device.sync.problem, ReportProblem.offline);
    expect(device.kept!.sent, hasLength(1));
    device.restart();
    await tester.pump(settled);

    expect(server.batches.length, greaterThan(1));
    expect(server.batches, everyElement(server.batches.first));
    expect(server.textOf(id), 'one\ntwo');
    expect(device.text, 'one\ntwo');
    expect(device.sync.waiting, isFalse);
    await leave(tester, [device]);
  });

  testWidgets('what was typed offline survives a restart, then goes out', (
    tester,
  ) async {
    final id = server.add('Trip', ['one']);
    final device = await _Device.on(server, id);
    server.offline = true;
    await tester.pump();
    device.sync.write('one\noffline');
    await tester.pump(const Duration(seconds: 5));
    expect(device.sync.problem, ReportProblem.offline);

    device.restart();
    expect(device.text, 'one\noffline');
    device.sync.write('one\noffline\nmore');
    await tester.pump(const Duration(seconds: 5));
    server.offline = false;
    await tester.pump(settled);

    expect(server.textOf(id), 'one\noffline\nmore');
    expect(device.sync.problem, isNull);
    expect(device.sync.waiting, isFalse);
    await leave(tester, [device]);
  });

  testWidgets('tries a server out of reach less and less often', (
    tester,
  ) async {
    final id = server.add('Trip');
    final device = await _Device.on(server, id);
    await tester.pump();
    server.offline = true;
    server.requests.clear();

    await tester.pump(const Duration(minutes: 5));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(seconds: 10));
    }

    expect(server.requests.length, inInclusiveRange(18, 26));
    await leave(tester, [device]);
    server.requests.clear();
    await tester.pump(const Duration(minutes: 5));
    expect(server.requests, isEmpty);
    expect(device.openStreams, 0);
  });

  testWidgets(
    'an edit of a line the server forgot is made on the report as it is now',
    (tester) async {
      final id = server.add('Trip', ['one', 'two']);
      final device = await _Device.on(server, id);
      device.offline = true;
      await tester.pump();
      device.sync.write('one\ntwo!');
      await device.sync.send();
      server
        ..edit(id, [
          {'type': 'delete', 'line': 'l2'},
        ])
        ..forgetDeleted(id);
      device.offline = false;
      await device.sync.send();
      await tester.pump(settled);

      expect(server.batches, hasLength(2));
      expect(server.textOf(id), 'one\ntwo!');
      expect(device.sync.problem, isNull);
      expect(device.sync.waiting, isFalse);
      await leave(tester, [device]);
    },
  );

  testWidgets('edits refused twice wait for the next one', (tester) async {
    final id = server.add('Trip', ['one']);
    final device = await _Device.on(server, id);
    server.refusal = (400, 'invalid_request');

    device.sync.write('one!');
    await tester.pump(settled);
    expect(server.batches, hasLength(2));
    expect(device.sync.problem, ReportProblem.refused);
    expect(device.kept!.text, 'one!');

    server.refusal = null;
    device.sync.write('one!!');
    await tester.pump(settled);
    expect(server.textOf(id), 'one!!');
    expect(device.sync.problem, isNull);
    await leave(tester, [device]);
  });

  testWidgets('a full report keeps the text here and tries at the next edit', (
    tester,
  ) async {
    final id = server.add('Trip', ['one']);
    final device = await _Device.on(server, id);
    server.refusal = (409, 'report_full');

    device.sync.write('one\nmore');
    await tester.pump(settled);
    expect(device.sync.problem, ReportProblem.full);
    expect(server.batches, hasLength(1));
    expect(device.kept!.text, 'one\nmore');

    server.refusal = null;
    device.sync.write('one\nles');
    expect(device.sync.problem, isNull);
    await tester.pump(settled);
    expect(server.textOf(id), 'one\nles');
    await leave(tester, [device]);
  });

  testWidgets('a line too long for the server is said, not sent', (
    tester,
  ) async {
    final id = server.add('Trip');
    final device = await _Device.on(server, id);

    // Each counts as one character, and takes two units here.
    device.sync.write('😀' * 10000);
    await tester.pump(settled);
    expect(server.batches, hasLength(1));
    device.sync.write('😀' * 10001);
    await tester.pump(settled);

    expect(device.sync.problem, ReportProblem.lineTooLong);
    expect(server.batches, hasLength(1));
    expect(device.sync.waiting, isTrue);
    await leave(tester, [device]);
  });

  testWidgets('a long text goes out in batches the server takes', (
    tester,
  ) async {
    final id = server.add('Trip');
    final device = await _Device.on(server, id);
    final text = [for (var i = 0; i < 1201; i++) 'line $i'].join('\n');

    device.sync.write(text);
    await tester.pump(settled);
    expect([for (final batch in server.batches) batch.length], [500, 500, 201]);
    expect(server.textOf(id), text);

    server.batches.clear();
    final long = [for (var i = 0; i < 150; i++) '$i${'x' * 9990}'].join('\n');
    device.sync.write(long);
    await tester.pump(settled);
    expect(server.textOf(id), long);
    for (final batch in server.batches) {
      expect(jsonEncode(batch).length, lessThan(1100000));
    }
    await leave(tester, [device]);
  });

  testWidgets('reads the report anew when its log starts later', (
    tester,
  ) async {
    final id = server.add('Trip', ['one', 'two']);
    final device = await _Device.on(server, id);
    device.offline = true;
    await tester.pump();
    device.sync.write('mine\ntwo');
    server
      ..edit(id, [
        {'type': 'edit', 'line': 'l2', 'text': 'theirs'},
      ])
      ..edit(id, [
        {'type': 'insert', 'line': 'x', 'after': 'l2', 'text': 'more'},
      ])
      ..logStart = 3;
    device.offline = false;
    await tester.pump(settled);

    expect(device.text, 'mine\ntheirs\nmore');
    expect(server.textOf(id), 'mine\ntheirs\nmore');
    await leave(tester, [device]);
  });

  testWidgets('holds other devices edits back while told to', (tester) async {
    final id = server.add('Trip', ['one', 'two']);
    final device = await _Device.on(server, id);
    await tester.pump();

    device.sync.held = true;
    server.edit(id, [
      {'type': 'edit', 'line': 'l2', 'text': 'theirs'},
    ]);
    await tester.pump();
    expect(device.text, 'one\ntwo');
    device.sync.write('one, typed\ntwo');
    device.sync.held = false;
    await tester.pump();

    expect(device.text, 'one, typed\ntheirs');
    await tester.pump(settled);
    expect(server.textOf(id), 'one, typed\ntheirs');
    await leave(tester, [device]);
  });

  testWidgets('a report deleted elsewhere is over and leaves the device', (
    tester,
  ) async {
    final id = server.add('Trip', ['one']);
    final device = await _Device.on(server, id);
    await tester.pump();

    server.delete(id);
    await tester.pump(settled);
    expect(device.sync.deleted, isTrue);
    expect(device.kept, isNull);
    device.sync.write('more');
    await tester.pump(settled);

    expect(device.text, 'one');
    expect(device.kept, isNull);
    expect(server.batches, isEmpty);
    await leave(tester, [device]);
  });

  testWidgets('a report the server does not know stays on the device', (
    tester,
  ) async {
    final id = server.add('Trip', ['one']);
    final device = await _Device.on(server, id);
    server.off = true;

    device.sync.write('one!');
    await tester.pump(settled);
    expect(device.sync.problem, ReportProblem.missing);
    expect(device.kept!.text, 'one!');

    server.off = false;
    await device.sync.hide();
    device.sync.show();
    await tester.pump(settled);
    expect(server.textOf(id), 'one!');
    await leave(tester, [device]);
  });

  testWidgets('a version comes back, and what waited before it is kept', (
    tester,
  ) async {
    final id = server.add('Trip', ['one', 'two']);
    final device = await _Device.on(server, id);
    await tester.pump();
    device.sync.write('one\nchanged');

    await device.sync.restore(1);
    expect(device.text, 'one');
    expect(server.textOf(id), 'one');
    await device.sync.restore(3);
    expect(device.text, 'one\nchanged');

    device.offline = true;
    device.sync.write('waits');
    await expectLater(
      device.sync.restore(1),
      throwsA(isA<ConnectionException>()),
    );
    expect(device.text, 'waits');
    await leave(tester, [device]);
  });

  testWidgets('shown again while leaving, it follows by one stream', (
    tester,
  ) async {
    final id = server.add('Trip');
    final device = await _Device.on(server, id);
    await tester.pump();

    final left = device.sync.hide();
    device.sync.show();
    await left;
    await tester.pump(settled);

    expect(server.openStreams, 1);
    await leave(tester, [device]);
    expect(server.openStreams, 0);
  });

  testWidgets(
    'devices that drop out, restart and lose answers end with the same text, '
    'no line lost or doubled',
    (tester) async {
      for (var seed = 0; seed < 40; seed++) {
        server = ReportServer();
        final random = Random(seed);
        final id = server.add('Trip', ['start']);
        final devices = [
          for (var i = 0; i < 3; i++) await _Device.on(server, id),
        ];
        final typed = <String>[];
        for (var step = 0; step < 60; step++) {
          final device = devices[random.nextInt(3)];
          switch (random.nextInt(10)) {
            case 0:
              device.offline = !device.offline;
            case 1:
              device.restart();
            case 2:
              server.losesAnswers = 1;
            case 3:
              device.sync.held = random.nextBool();
            default:
              // Stored at once, as a restart loses what was typed since the last save.
              final lines = device.text.split('\n');
              final line = 'seed $seed step $step';
              typed.add(line);
              lines.insert(random.nextInt(lines.length + 1), line);
              device.sync.write(lines.join('\n'));
              final sent = device.sync.send();
              if (random.nextBool()) {
                await tester.pump();
              }
              sent.ignore();
          }
          await tester.pump(Duration(milliseconds: random.nextInt(3000)));
        }
        for (final device in devices) {
          device
            ..offline = false
            ..sync.held = false;
        }
        await tester.pump(settled);
        await tester.pump(settled);

        final text = server.textOf(id);
        for (final device in devices) {
          expect(device.text, text, reason: 'seed $seed');
          expect(device.sync.waiting, isFalse, reason: 'seed $seed');
        }
        expect(
          text.split('\n').toList()..sort(),
          ['start', ...typed]..sort(),
          reason: 'seed $seed',
        );
        await leave(tester, devices);
      }
    },
  );

  testWidgets('devices that change and delete the same lines still agree', (
    tester,
  ) async {
    for (var seed = 0; seed < 40; seed++) {
      server = ReportServer();
      final random = Random(1000 + seed);
      final id = server.add('Trip', ['a', 'b', 'c', 'd']);
      final devices = [
        for (var i = 0; i < 3; i++) await _Device.on(server, id),
      ];
      for (var step = 0; step < 60; step++) {
        final device = devices[random.nextInt(3)];
        final lines = device.text.split('\n');
        final at = random.nextInt(lines.length);
        switch (random.nextInt(8)) {
          case 0:
            device.offline = !device.offline;
          case 1:
            server.losesAnswers = 1;
          case 2 || 3:
            lines.removeAt(at);
          case 4:
            lines.insert(at, 'n$step');
          default:
            lines[at] = '${lines[at]}$step';
        }
        device.sync.write(lines.join('\n'));
        await tester.pump(Duration(milliseconds: random.nextInt(3000)));
      }
      for (final device in devices) {
        device.offline = false;
      }
      await tester.pump(settled);
      await tester.pump(settled);

      for (final device in devices) {
        expect(device.text, server.textOf(id), reason: 'seed $seed');
        expect(device.sync.waiting, isFalse, reason: 'seed $seed');
      }
      await leave(tester, devices);
    }
  });
}
