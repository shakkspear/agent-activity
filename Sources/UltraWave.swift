import AppKit
import QuartzCore
import SwiftUI

/// Core Animation composites the wave; the activity polling timer never redraws its frames.
struct UltraWave: NSViewRepresentable {
  let moving: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeNSView(context: Context) -> WaveSurface { WaveSurface() }
  func updateNSView(_ view: WaveSurface, context: Context) {
    view.setMotion(
      moving && !reduceMotion && !CommandLine.arguments.contains("--qa-reduce-motion")
        && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
  }
  static func dismantleNSView(_ view: WaveSurface, coordinator: ()) { view.setMotion(false) }
}

final class WaveSurface: NSView {
  private let track = CAGradientLayer()
  private let crest = CAGradientLayer()
  private var dots: [CALayer] = []
  private var observer: NSObjectProtocol?
  private var requested = false
  private var animating = false
  private var lastSize = CGSize.zero

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    track.startPoint = CGPoint(x: 0, y: 0.25)
    track.endPoint = CGPoint(x: 1, y: 0.75)
    track.colors = [
      NSColor(srgbRed: 0.20, green: 0.35, blue: 0.95, alpha: 1).cgColor,
      NSColor(srgbRed: 0.47, green: 0.20, blue: 0.86, alpha: 1).cgColor,
      NSColor(srgbRed: 0.47, green: 0.35, blue: 0.97, alpha: 1).cgColor,
    ]
    track.masksToBounds = true
    track.borderWidth = 0.5
    track.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
    layer?.addSublayer(track)
    let glow = NSColor(srgbRed: 0.78, green: 0.63, blue: 1, alpha: 1)
    crest.colors = [
      glow.withAlphaComponent(0).cgColor, glow.withAlphaComponent(0.66).cgColor,
      glow.withAlphaComponent(0).cgColor,
    ]
    crest.startPoint = CGPoint(x: 0, y: 0.2)
    crest.endPoint = CGPoint(x: 1, y: 0.8)
    track.addSublayer(crest)
    for i in 0..<15 {
      let dot = CALayer()
      let radius = CGFloat(0.42 + Double(i * 7 % 9) / 15)
      dot.bounds.size = CGSize(width: 2 * radius, height: 2 * radius)
      dot.cornerRadius = radius
      dot.backgroundColor = NSColor.white.cgColor
      dot.opacity = Float(0.35 + Double(i * 3 % 7) / 17)
      track.addSublayer(dot)
      dots.append(dot)
    }
    setAccessibilityElement(false)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let observer {
      NotificationCenter.default.removeObserver(observer)
      self.observer = nil
    }
    if let window {
      observer = NotificationCenter.default.addObserver(
        forName: NSWindow.didChangeOcclusionStateNotification,
        object: window, queue: .main
      ) { [weak self] _ in self?.syncMotion() }
    }
    syncMotion()
  }
  override func layout() {
    super.layout()
    guard bounds.size != lastSize else { return }
    lastSize = bounds.size
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    track.frame = bounds
    track.cornerRadius = bounds.height / 2
    crest.bounds.size = CGSize(width: bounds.width * 0.72, height: bounds.height)
    crest.position = CGPoint(x: bounds.width * 0.53, y: bounds.midY)
    for (i, dot) in dots.enumerated() {
      let x = 0.035 + 0.93 * Double((i * 37 + 3) % 97) / 96
      let y = 0.22 + 0.56 * Double((i * 29 + 1) % 89) / 88
      dot.position = CGPoint(x: bounds.width * x, y: bounds.height * y)
    }
    CATransaction.commit()
    syncMotion()
  }
  func setMotion(_ enabled: Bool) {
    requested = enabled
    syncMotion()
  }
  private func syncMotion() {
    let enabled = requested && window?.occlusionState.contains(.visible) == true && bounds.width > 0
    guard enabled != animating else { return }
    animating = enabled
    if CommandLine.arguments.contains("--qa-wave-state") {
      print("WAVE " + (enabled ? "on" : "off"))
      fflush(stdout)
    }
    crest.removeAllAnimations()
    for dot in dots { dot.removeAllAnimations() }
    guard enabled else { return }
    func oscillate(
      _ layer: CALayer, _ key: String, _ low: Double, _ high: Double, _ duration: Double,
      _ phase: Double = 0
    ) {
      let anim = CABasicAnimation(keyPath: key)
      anim.fromValue = low
      anim.toValue = high
      anim.duration = duration
      anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      anim.autoreverses = true
      anim.repeatCount = .infinity
      anim.timeOffset = phase
      layer.add(anim, forKey: key)
    }
    oscillate(crest, "transform.translation.x", bounds.width * 0.42, -bounds.width * 0.42, 4.5)
    for (i, dot) in dots.enumerated() {
      let phase = Double(i * 13 % 17) / 4
      oscillate(dot, "transform.translation.x", -2, 2.5, 3.2 + Double(i % 4) / 3, phase)
      oscillate(dot, "transform.translation.y", -1, 1, 2.8 + Double(i % 5) / 3, phase)
      oscillate(dot, "opacity", 0.25, 0.85, 1.8 + Double(i % 6) / 3, phase)
    }
  }
}
