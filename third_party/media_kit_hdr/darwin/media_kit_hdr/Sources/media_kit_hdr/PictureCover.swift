import QuartzCore

/// Black over a host view's picture until it is drawn in the source's colours.
///
/// mpv names a source's colours only with its first decoded frame, which it has drawn as SDR by
/// then. Main only.
final class PictureCover {
  let layer = CALayer()

  /// How many ticks a picture drawn in colours that never settle stays covered.
  static let patience = 20

  private enum State {
    case covering
    /// The source is HDR; the layer isn't yet.
    case awaitingHdr
    /// The layer is HDR; the frame shown may still be the last SDR one.
    case hdrCommitted
    case lifted
  }

  private var state = State.lifted
  private var drawnTicks = 0

  var isLifted: Bool { state == .lifted }

  init() {
    layer.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    // Over mpv's own view, which it adds later.
    layer.zPosition = 1
    layer.isHidden = true
  }

  /// Covers the picture of a newly attached player.
  func cover() {
    drawnTicks = 0
    enter(.covering)
  }

  /// The source's colours are known.
  func settle(hdr: Bool) {
    guard state == .covering else { return }
    enter(hdr ? .awaitingHdr : .lifted)
  }

  /// Runs after each commit of the layer's state: `drawn` once the layer has a colorspace, `hdr`
  /// once that is an HDR one.
  func tick(drawn: Bool, hdr: Bool) {
    if state == .lifted { return }
    if drawn { drawnTicks += 1 }
    if state == .hdrCommitted || drawnTicks > Self.patience {
      enter(.lifted)
    } else if state == .awaitingHdr && hdr {
      enter(.hdrCommitted)
    }
  }

  private func enter(_ next: State) {
    state = next
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.isHidden = next == .lifted
    CATransaction.commit()
  }
}

extension CAMetalLayer {
  /// Whether the picture is in one of the two HDR colorspaces.
  var isHdr: Bool {
    let name = colorspace?.name as String? ?? ""
    return name.contains("PQ") || name.contains("HLG")
  }
}
