import 'dart:io';

import 'package:bookserver/data/heic_support.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/images.dart';

/// Holds [bytes] in place of every asset; none without.
class _Bundle extends CachingAssetBundle {
  _Bundle(this.bytes);

  final Uint8List? bytes;
  var loads = 0;

  @override
  Future<ByteData> load(String key) async {
    loads++;
    return switch (bytes) {
      final bytes? => ByteData.sublistView(bytes),
      null => throw FlutterError('No asset $key.'),
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => HeicSupport.forTests = null);

  test('says yes to a picture that decodes', () async {
    expect(await HeicSupport.decodes(_Bundle(onePixelPng)), isTrue);
  });

  test('says no to one that does not, and to a missing one', () async {
    final broken = Uint8List.fromList([1, 2, 3, 4]);
    expect(await HeicSupport.decodes(_Bundle(broken)), isFalse);
    expect(await HeicSupport.decodes(_Bundle(null)), isFalse);
  });

  test('ships a HEIC to try', () async {
    final data = await rootBundle.load(HeicSupport.asset);
    expect(String.fromCharCodes(data.buffer.asUint8List(4, 8)), 'ftypheic');
    expect(data.lengthInBytes, await File(HeicSupport.asset).length());
  });

  test('tries once and keeps the answer', () async {
    var asked = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (_) async {
      asked++;
      return ByteData.sublistView(onePixelPng);
    });
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));

    expect(await Future.wait([HeicSupport.check(), HeicSupport.check()]), [
      true,
      true,
    ]);
    expect(await HeicSupport.check(), isTrue);
    expect(asked, 1);
  });
}
