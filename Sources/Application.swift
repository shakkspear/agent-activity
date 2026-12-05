import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let board = Board()
  let monitor: Monitor
  let worker = DispatchQueue(label: "activity.file-reader", qos: .utility)
  var panel: PassivePanel!, item: NSStatusItem!, timer: Timer?
  var busy = false, revision = 0, forceNext = false, seen = Set<String>(), hadWork = false
  private var hover: LockedHover?, shortcut: LockShortcut?
  var locked: Bool { defaults.bool(forKey: "locked") }
  var pinned: Bool { defaults.object(forKey: "keepOnTop") as? Bool ?? true }
  let frameKey = option("--frame-key") ?? "OpenActivityFrame"
  let defaults: UserDefaults
  init(defaults: UserDefaults = .standard, monitor: Monitor = Monitor()) {
    self.defaults = defaults
    self.monitor = monitor
    super.init()
  }
  var providers: Set<Provider> {
    Set(Provider.allCases.filter { !defaults.bool(forKey: "off." + $0.rawValue) })
  }
  func applicationDidFinishLaunching(_ note: Notification) {
    NSApp.setActivationPolicy(.accessory)
    let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
    var frame = NSRect(x: screen.maxX - 620, y: screen.maxY - 380, width: 600, height: 354)
    if let s = defaults.string(forKey: frameKey) {
      let old = NSRectFromString(s)
      if NSScreen.screens.contains(where: {
        $0.visibleFrame.intersection(old).width >= 120
          && $0.visibleFrame.intersection(old).height >= 40
      }) {
        frame = old
      }
    }
    frame.size.width = max(330, frame.width)
    frame.size.height = max(270, frame.height)
    panel = PassivePanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable],
      backing: .buffered, defer: false)
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.title = tr("app.title")
    applyLevel()
    panel.becomesKeyOnlyIfNeeded = true
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
    ]
    panel.minSize = NSSize(width: 330, height: 270)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.isReleasedWhenClosed = false
    panel.hasShadow = true
    panel.delegate = self
    let surface = Surface(board: board)
    panel.contentView = surface
    surface.installLock(target: self, action: #selector(toggleLock))
    hover = LockedHover(panel: panel, target: self, action: #selector(toggleLock))
    panel.ignoresMouseEvents = locked
    shortcut = LockShortcut { [weak self] in self?.toggleLock() }
    panel.contextMenu = { [weak self] in self?.item.menu?.copy() as? NSMenu }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(rehome), name: NSApplication.didChangeScreenParametersNotification,
      object: nil)
    board.close = { [weak self] in self?.hide() }
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(
      systemSymbolName: "waveform.path.ecg", accessibilityDescription: tr("app.title"))
    item.button?.toolTip = tr("app.title")
    rebuildMenu()
    refresh()
    timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    RunLoop.main.add(timer!, forMode: .common)
  }
  func refresh() {
    guard !busy else { return }
    busy = true
    let selected = providers
    let filtered = !defaults.bool(forKey: "showChat")
    let externalImages = defaults.bool(forKey: "externalImages")
    let version = revision
    let force = forceNext
    forceNext = false
    worker.async { [weak self] in
      guard let self else { return }
      let frame = self.monitor.poll(
        now: Date().timeIntervalSince1970, enabled: selected, toolsOnly: filtered, force: force,
        externalImages: externalImages)
      DispatchQueue.main.async {
        self.busy = false
        guard self.revision == version else {
          self.refresh()
          return
        }
        if self.board.cards != frame.cards { self.board.cards = frame.cards }
        if self.board.status != frame.status { self.board.status = frame.status }
        if !frame.activity.subtracting(self.seen).isEmpty && !self.defaults.bool(forKey: "paused") {
          self.show()
        }
        if self.hadWork && !frame.hasWork { self.hide() }
        self.seen = frame.activity
        self.hadWork = frame.hasWork
      }
    }
  }
  func rebuildMenu() {
    let menu = NSMenu()
    @discardableResult func add(_ title: String, _ sel: Selector, _ check: Bool? = nil)
      -> NSMenuItem
    {
      let i = menu.addItem(withTitle: title, action: sel, keyEquivalent: "")
      i.target = self
      if let check { i.state = check ? .on : .off }
      return i
    }
    add(tr("menu.show"), #selector(show))
    add(tr("menu.hide"), #selector(hide))
    let lockItem = add(tr(locked ? "menu.unlock" : "menu.lock"), #selector(toggleLock))
    if shortcut != nil {
      lockItem.title += "  ⌃⌥J"
    } else {
      lockItem.toolTip = tr("menu.shortcutBusy")
    }
    add(tr("menu.pin"), #selector(togglePin), pinned)
    add(tr("menu.pause"), #selector(pause), defaults.bool(forKey: "paused"))
    menu.addItem(.separator())
    for p in Provider.allCases {
      add(
        p == .live ? tr("menu.protocol") : p.rawValue, #selector(toggleSource(_:)),
        providers.contains(p)
      ).representedObject = p.rawValue
    }
    add(tr("menu.quiet"), #selector(quiet), !defaults.bool(forKey: "showChat"))
    menu.addItem(.separator())
    add(tr("menu.images"), #selector(images), defaults.bool(forKey: "externalImages"))
    add(tr("menu.login"), #selector(login), SMAppService.mainApp.status == .enabled)
    add(tr("menu.about"), #selector(about))
    add(tr("menu.quit"), #selector(quit))
    item.menu = menu
  }
  private func applyLevel() {
    panel.isFloatingPanel = pinned
    panel.level = pinned ? .floating : .normal
  }
  @objc func toggleLock() {
    defaults.set(!locked, forKey: "locked")
    panel.ignoresMouseEvents = locked
    let surface = panel.contentView as? Surface
    if locked && panel.isVisible && !defaults.bool(forKey: "lockHintSeen") {
      surface?.hint(tr(shortcut == nil ? "lock.hintMenu" : "lock.hint"))
      defaults.set(true, forKey: "lockHintSeen")
    } else {
      surface?.clearHint()
    }
    (panel.contentView as? Surface)?.displayLock(
      !locked && panel.frame.contains(NSEvent.mouseLocation))
    if locked { hover?.start() } else { hover?.stop() }
    rebuildMenu()
  }
  @objc func togglePin() {
    hover?.stop()
    defaults.set(!pinned, forKey: "keepOnTop")
    applyLevel()
    if locked { hover?.start() }
    rebuildMenu()
  }
  @objc func show() {
    if pinned { panel.orderFrontRegardless() } else { panel.orderFront(nil) }
    if locked { hover?.start() }
  }
  @objc func hide() {
    hover?.stop()
    panel.orderOut(nil)
  }
  @objc func about() {
    NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Agent Activity"])
  }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func pause() {
    defaults.set(!defaults.bool(forKey: "paused"), forKey: "paused")
    rebuildMenu()
  }
  @objc func images() {
    defaults.set(!defaults.bool(forKey: "externalImages"), forKey: "externalImages")
    settingsChanged()
  }
  @objc func quiet() {
    defaults.set(!defaults.bool(forKey: "showChat"), forKey: "showChat")
    settingsChanged()
  }
  @objc func toggleSource(_ i: NSMenuItem) {
    guard let name = i.representedObject as? String else { return }
    let key = "off." + name
    defaults.set(!defaults.bool(forKey: key), forKey: key)
    settingsChanged()
  }
  func settingsChanged() {
    revision += 1
    forceNext = true
    rebuildMenu()
    refresh()
  }
  @objc func login() {
    do {
      if SMAppService.mainApp.status == .enabled {
        try SMAppService.mainApp.unregister()
      } else if SMAppService.mainApp.status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
      } else {
        try SMAppService.mainApp.register()
      }
    } catch {
      let alert = NSAlert(error: error)
      alert.runModal()
    }
    rebuildMenu()
  }
  @objc func woke() {
    rehome()
    forceNext = true
    refresh()
  }
  @objc func rehome() {
    guard let p = panel, let main = NSScreen.main else { return }
    if NSScreen.screens.contains(where: {
      $0.visibleFrame.intersection(p.frame).width >= 120
        && $0.visibleFrame.intersection(p.frame).height >= 40
    }) {
      return
    }
    let r = main.visibleFrame
    let size = NSSize(width: min(p.frame.width, r.width), height: min(p.frame.height, r.height))
    p.setFrame(
      NSRect(
        x: r.maxX - size.width - 8, y: r.maxY - size.height - 8, width: size.width,
        height: size.height), display: true)
  }
  func saveFrame() {
    if let panel { defaults.set(NSStringFromRect(panel.frame), forKey: frameKey) }
  }
  func windowDidMove(_ note: Notification) { saveFrame() }
  func windowDidResize(_ note: Notification) { saveFrame() }

  func applicationWillTerminate(_ note: Notification) {
    hover?.stop()
    shortcut = nil
    timer?.invalidate()
    saveFrame()
  }
}
#if !APP_TEST
  @main struct AgentActivity {
    static func main() {
      let app = NSApplication.shared
      let delegate = AppDelegate()
      app.delegate = delegate
      withExtendedLifetime(delegate) { app.run() }
    }
  }
#endif
