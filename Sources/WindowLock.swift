import AppKit
import Carbon.HIToolbox

extension NSWindow.CollectionBehavior {
  /// Every desktop, never another app's full-screen space, whatever the window level.
  /// Leaving out fullScreenAuxiliary is not enough: an accessory app's canJoinAllSpaces window
  /// still joins full-screen spaces unless fullScreenNone is set. fullScreenPrimary joins them too.
  static let everyDesktop: Self = [.canJoinAllSpaces, .fullScreenNone, .stationary, .ignoresCycle]
}

/// Only the registered chord is delivered. No keyboard monitor or Accessibility access is needed.
final class LockShortcut {
  private var registration: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private let toggle: () -> Void
  private static let signature: OSType = 0x4141_4C4B

  init?(_ toggle: @escaping () -> Void) {
    self.toggle = toggle
    var kind = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let installed = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        var id = EventHotKeyID()
        guard let context,
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
          id.signature == LockShortcut.signature, id.id == 1
        else { return OSStatus(eventNotHandledErr) }
        Unmanaged<LockShortcut>.fromOpaque(context).takeUnretainedValue().toggle()
        return noErr
      }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard installed == noErr,
      RegisterEventHotKey(
        UInt32(kVK_ANSI_J), UInt32(controlKey | optionKey),
        EventHotKeyID(signature: Self.signature, id: 1),
        GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &registration) == noErr
    else { return nil }
  }
  deinit {
    if let registration { UnregisterEventHotKey(registration) }
    if let handler { RemoveEventHandler(handler) }
  }
}

private final class FirstClickButton: NSButton {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var needsPanelToBecomeKey: Bool { false }
}

final class LockControl: NSGlassEffectView {
  static let side: CGFloat = 28
  static func frame(in rect: NSRect) -> NSRect {
    NSRect(x: (rect.maxX - 45).rounded(), y: (rect.maxY - 39).rounded(), width: side, height: side)
  }
  init(label: String, target: AnyObject, action: Selector) {
    super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
    style = .clear
    cornerRadius = Self.side / 2
    let glyph = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: label)?
      .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
    let button = FirstClickButton(image: glyph ?? NSImage(), target: target, action: action)
    button.frame = bounds
    button.autoresizingMask = [.width, .height]
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.contentTintColor = .white
    button.toolTip = label
    button.setAccessibilityLabel(label)
    contentView = button
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard !isHidden, alphaValue > 0.01, bounds.contains(convert(point, from: superview)) else {
      return nil
    }
    return contentView
  }
  required init?(coder: NSCoder) { fatalError() }
}

private final class UnlockPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  init(control: LockControl) {
    super.init(
      contentRect: control.bounds, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    appearance = NSAppearance(named: .darkAqua)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    hidesOnDeactivate = false
    becomesKeyOnlyIfNeeded = true
    isReleasedWhenClosed = false
    contentView = control
  }
}

/// A child window supplies the single clickable target above a click-through panel.
final class LockedHover {
  private weak var panel: PassivePanel?
  private let badge: UnlockPanel
  private var timer: Timer?
  private var entered: TimeInterval?, left: TimeInterval?
  private var shown = false
  init(panel: PassivePanel, target: AnyObject, action: Selector) {
    self.panel = panel
    badge = UnlockPanel(
      control: LockControl(label: tr("menu.unlock"), target: target, action: action))
  }
  func start() {
    guard timer == nil, panel?.isVisible == true else { return }
    let poll = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
    timer = poll
    RunLoop.main.add(poll, forMode: .common)
  }
  func stop() {
    timer?.invalidate()
    timer = nil
    entered = nil
    left = nil
    shown = false
    detach()
  }
  deinit { timer?.invalidate() }
  private func detach() {
    badge.parent?.removeChildWindow(badge)
    badge.orderOut(nil)
  }
  private func tick() {
    guard let panel, panel.isVisible, panel.ignoresMouseEvents else {
      stop()
      return
    }
    let point = NSEvent.mouseLocation
    let now = ProcessInfo.processInfo.systemUptime
    let rect = LockControl.frame(in: panel.frame)
    // While a full-screen space is active the panel is elsewhere, so the pointer is not over it.
    if panel.isOnActiveSpace,
      panel.frame.contains(point) || (shown && rect.insetBy(dx: -6, dy: -6).contains(point))
    {
      left = nil
      if entered == nil { entered = now }
      if shown {
        if badge.frame != rect { badge.setFrame(rect, display: false) }
      } else if now - (entered ?? now) >= 0.4
        && (panel.level == .floating || !covered(point, panel: panel))
      {
        shown = true
        badge.setFrame(rect, display: false)
        badge.collectionBehavior = panel.collectionBehavior
        badge.level = panel.level
        badge.alphaValue = 0
        if badge.parent == nil { panel.addChildWindow(badge, ordered: .above) }
        NSAnimationContext.runAnimationGroup {
          $0.duration = 0.18
          badge.animator().alphaValue = 1
        }
      }
    } else {
      entered = nil
      guard shown else { return }
      if left == nil { left = now }
      if now - (left ?? now) >= 0.35 {
        shown = false
        NSAnimationContext.runAnimationGroup({
          $0.duration = 0.25
          badge.animator().alphaValue = 0
        }) { [weak self] in
          guard let self, !self.shown else { return }
          self.detach()
        }
      }
    }
  }
  private func covered(_ point: NSPoint, panel: NSPanel) -> Bool {
    guard let top = NSScreen.screens.first?.frame.maxY,
      let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenAboveWindow, .excludeDesktopElements], CGWindowID(panel.windowNumber))
        as? [[String: Any]]
    else { return true }
    let quartzPoint = CGPoint(x: point.x, y: top - point.y)
    return list.contains { entry in
      // Only ordinary app windows can hide the panel. System overlays at the menu bar level and
      // above (the pointer, screencaptureui's invisible full-screen window) are not occluders.
      guard
        (entry[kCGWindowLayer as String] as? Int ?? 0) < Int(CGWindowLevelForKey(.mainMenuWindow)),
        (entry[kCGWindowNumber as String] as? Int) != badge.windowNumber,
        (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
        let bounds = entry[kCGWindowBounds as String] as? [String: Any],
        let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary)
      else { return false }
      return rect.contains(quartzPoint)
    }
  }
}
