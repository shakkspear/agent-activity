import AppKit
import SwiftUI

func option(_ key: String) -> String? {
  let args = CommandLine.arguments
  guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
  return args[i + 1]
}
final class PassivePanel: NSPanel {
  private weak var handle: PanelHandle?
  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown, let root = contentView,
      let target = root.hitTest(root.convert(event.locationInWindow, from: nil)) as? PanelHandle
    {
      handle = target
      target.mouseDown(with: event)
      return
    }
    if let handle, event.type == .leftMouseDragged {
      handle.mouseDragged(with: event)
      return
    }
    if let handle, event.type == .leftMouseUp {
      self.handle = nil
      handle.mouseUp(with: event)
      return
    }
    super.sendEvent(event)
  }
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}
class PanelHandle: NSView {
  var frameAtStart = NSRect.zero, pointAtStart = NSPoint.zero
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    frameAtStart = window.frame
    pointAtStart = window.convertPoint(toScreen: event.locationInWindow)
  }
}
final class DragStrip: PanelHandle {
  override func mouseDragged(with event: NSEvent) {
    guard let window else { return }
    let p = window.convertPoint(toScreen: event.locationInWindow)
    window.setFrameOrigin(
      NSPoint(
        x: frameAtStart.minX + p.x - pointAtStart.x, y: frameAtStart.minY + p.y - pointAtStart.y))
  }
}
final class ResizeGrip: PanelHandle {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.secondaryLabelColor.setStroke()
    for n in [5, 9] {
      let p = NSBezierPath()
      p.move(to: NSPoint(x: bounds.maxX - CGFloat(n) - 4, y: 4))
      p.line(to: NSPoint(x: bounds.maxX - 4, y: CGFloat(n) + 4))
      p.stroke()
    }
  }
  override func mouseDragged(with event: NSEvent) {
    guard let window else { return }
    let p = window.convertPoint(toScreen: event.locationInWindow)
    let w = max(window.minSize.width, frameAtStart.width + p.x - pointAtStart.x)
    let h = max(window.minSize.height, frameAtStart.height - p.y + pointAtStart.y)
    window.setFrame(
      NSRect(x: frameAtStart.minX, y: frameAtStart.maxY - h, width: w, height: h), display: true)
  }
}
final class Surface: NSView {
  let material: NSView
  private var displayObserver: NSObjectProtocol?
  let host: NSHostingView<BoardView>
  let drag = DragStrip(), grip = ResizeGrip()
  init(board: Board) {
    host = NSHostingView(rootView: BoardView(board: board))
    if #available(macOS 26, *) {
      let g = NSGlassEffectView()
      g.style = .regular
      g.cornerRadius = 26
      g.tintColor = nil
      if g.responds(to: NSSelectorFromString("setEffectIsInteractive:")) {
        g.setValue(false, forKey: "effectIsInteractive")
      }
      g.contentView = NSView()
      material = g
    } else {
      let g = NSVisualEffectView()
      g.state = .active
      g.blendingMode = .behindWindow
      material = g
    }
    super.init(frame: .zero)
    appearance = NSAppearance(named: .darkAqua)
    wantsLayer = true
    // Untinted regular glass samples the desktop behind the panel.
    if let fallback = material as? NSVisualEffectView {
      fallback.material = .hudWindow
      fallback.wantsLayer = true
      fallback.layer?.cornerRadius = 26
      fallback.layer?.masksToBounds = true
    }
    [material, host, drag, grip].forEach { addSubview($0) }
    updateMaterial()
    displayObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
      queue: .main
    ) { [weak self] _ in self?.updateMaterial() }
  }
  deinit {
    if let observer = displayObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
  }
  private func updateMaterial() {
    let opaque =
      NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
      || CommandLine.arguments.contains("--qa-opaque")
    material.isHidden = opaque
    layer?.backgroundColor =
      opaque
      ? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1).cgColor : NSColor.clear.cgColor
    layer?.cornerRadius = opaque ? 26 : 0
    layer?.masksToBounds = opaque
  }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() {
    super.layout()
    material.frame = bounds
    host.frame = bounds
    drag.frame = NSRect(x: 8, y: bounds.height - 47, width: max(12, bounds.width - 150), height: 43)
    grip.frame = NSRect(x: bounds.width - 23, y: 2, width: 21, height: 19)
  }
}
