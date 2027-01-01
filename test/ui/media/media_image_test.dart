import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Uint8List> picture(int width, int height) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawPaint(ui.Paint());
    final image = await recorder.endRecording().toImage(width, height);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return bytes!.buffer.asUint8List();
  }

  Future<(int, int)> decoded(Uint8List bytes, {required int width}) {
    final size = Completer<(int, int)>();
    MediaImage(
          server: _OnePicture(bytes),
          recordId: 'bookserver',
          path: '/poster-${bytes.length}',
          width: width,
        )
        .resolve(ImageConfiguration.empty)
        .addListener(
          ImageStreamListener(
            (info, _) => size.complete((info.image.width, info.image.height)),
            onError: size.completeError,
          ),
        );
    return size.future;
  }

  test(
    'a picture wider than asked for is decoded no wider, in its own shape',
    () async {
      expect(await decoded(await picture(800, 1200), width: 200), (200, 300));
    },
  );

  test('a picture narrower than asked for keeps its own size', () async {
    expect(await decoded(await picture(100, 150), width: 200), (100, 150));
  });
}

class _OnePicture implements MediaServer {
  const _OnePicture(this.bytes);

  final Uint8List bytes;

  @override
  Future<Uint8List> image(String path, {required int width}) async => bytes;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
