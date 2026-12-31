import 'package:bookserver/ui/player/video_engine.dart';

/// Tells whether the device is too slow for what it plays, from the frames it dropped, asked for
/// once a second: when [seconds] of them in a row each lost at least [share] of their frames. A
/// device that keeps up loses a few now and then, at the start and after a jump.
class SlowPlayback {
  static const share = 0.1;
  static const seconds = 5;

  int? _dropped;
  var _slow = 0;

  /// Takes in the count a second after the last one; true once the device is too slow.
  bool add(FrameCount frames) {
    final before = _dropped;
    final rate = frames.perSecond;
    _dropped = frames.dropped;
    // A count below the last one is a new stream's.
    final slow =
        before != null &&
        rate != null &&
        rate > 0 &&
        frames.dropped >= before &&
        frames.dropped - before >= rate * share;
    _slow = slow ? _slow + 1 : 0;
    return _slow >= seconds;
  }

  /// Starts over, after a time whose frames say nothing about the device.
  void reset() {
    _dropped = null;
    _slow = 0;
  }
}
