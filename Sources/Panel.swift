import AppKit
import SwiftUI

func option(_ key: String) -> String? {
  let args = CommandLine.arguments
  guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
  return args[i + 1]
}
final class PassivePanel: NSPanel {
  var contextMenu: (() -> NSMenu?)?
  private weak var handle: PanelHandle?
  override func sendEvent(_ event: NSEvent) {
    if event.type == .rightMouseDown
      || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
    {
      if let menu = contextMenu?(), let view = contentView {
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        return
      }
    }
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
  static func region(in rect: NSRect) -> NSRect {
    // Leave room for the page counter and both arrows, even on double-digit pages.
    NSRect(x: rect.minX + 8, y: rect.maxY - 47, width: max(12, rect.width - 200), height: 43)
  }
  override func mouseDragged(with event: NSEvent) {
    guard let window else { return }
    let p = window.convertPoint(toScreen: event.locationInWindow)
    window.setFrameOrigin(
      NSPoint(
        x: frameAtStart.minX + p.x - pointAtStart.x, y: frameAtStart.minY + p.y - pointAtStart.y))
  }
  override func mouseUp(with event: NSEvent) {
    // Drag freely between displays, then recover if the strip is out of reach.
    (window?.delegate as? AppDelegate)?.rehome()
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
  private var lockControl: LockControl?
  private var hideLock: DispatchWorkItem?
  func installLock(target: AnyObject, action: Selector) {
    let control = LockControl(label: tr("menu.lock"), target: target, action: action)
    lockControl = control
    control.frame = LockControl.frame(in: bounds)
    control.isHidden = true
    addSubview(control)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self,
        userInfo: nil))
  }
  func localizeLock() {
    if let b = lockControl?.contentView as? NSButton {
      b.toolTip = tr("menu.lock")
      b.setAccessibilityLabel(tr("menu.lock"))
    }
  }
  private weak var lockHint: NSView?
  func hint(_ message: String) {
    lockHint?.removeFromSuperview()
    let label = NSTextField(wrappingLabelWithString: message)
    label.font = .systemFont(ofSize: 12, weight: .semibold)
    label.textColor = .white
    label.alignment = .center
    let width = min(bounds.width - 24, label.intrinsicContentSize.width + 28)
    let height =
      ceil(
        label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width - 28, height: 200)).height
          ?? 18) + 12
    let glass = NSGlassEffectView(
      frame: NSRect(x: (bounds.width - width) / 2, y: 10, width: width, height: height))
    glass.cornerRadius = 15
    glass.style = .clear
    let container = NSView(frame: glass.bounds)
    label.frame = container.bounds.insetBy(dx: 14, dy: 6)
    container.addSubview(label)
    glass.contentView = container
    addSubview(glass)
    lockHint = glass
    glass.alphaValue = 0
    NSAnimationContext.runAnimationGroup {
      $0.duration = 0.18
      glass.animator().alphaValue = 1
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak glass] in
      NSAnimationContext.runAnimationGroup({
        $0.duration = 0.25
        glass?.animator().alphaValue = 0
      }) { glass?.removeFromSuperview() }
    }
  }
  func clearHint() { lockHint?.removeFromSuperview() }
  func displayLock(_ visible: Bool, delay: Double = 0) {
    hideLock?.cancel()
    guard let control = lockControl else { return }
    if visible {
      if control.isHidden {
        control.alphaValue = 0
        control.isHidden = false
      }
      NSAnimationContext.runAnimationGroup {
        $0.duration = 0.18
        control.animator().alphaValue = 1
      }
    } else {
      let work = DispatchWorkItem { [weak control] in
        guard let control else { return }
        NSAnimationContext.runAnimationGroup({
          $0.duration = 0.25
          control.animator().alphaValue = 0
        }) {
          if control.alphaValue == 0 { control.isHidden = true }
        }
      }
      hideLock = work
      if delay > 0 {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
      } else {
        work.perform()
      }
    }
  }
  override func mouseEntered(with event: NSEvent) {
    if window?.ignoresMouseEvents == false { displayLock(true) }
  }
  override func mouseExited(with event: NSEvent) { displayLock(false, delay: 1) }
  init(board: Board) {
    host = NSHostingView(rootView: BoardView(board: board))
    if #available(macOS 26, *) {
      let g = NSGlassEffectView()
      g.style = .clear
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
    lockControl?.frame = LockControl.frame(in: bounds)
    material.frame = bounds
    host.frame = bounds
    drag.frame = DragStrip.region(in: bounds)
    grip.frame = NSRect(x: bounds.width - 23, y: 2, width: 21, height: 19)
  }
}
