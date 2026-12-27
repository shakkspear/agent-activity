import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let board = Board()
  let monitor: Monitor
  let worker = DispatchQueue(label: "activity.file-reader", qos: .utility)
  var panel: PassivePanel!, item: NSStatusItem!, timer: Timer?
  var busy = false, revision = 0, forceNext = false, seen = Set<String>(), hadWork = false
  private var hover: LockedHover?, shortcut: LockShortcut?
  var commands = NSMenu()
  var settingsPanel: SettingsPanel?
  private var previewStarted: Double?
  /// Who opened the panel. Only a job or preview window may close by itself.
  private enum Opener { case user, preview, job }
  private var opener: Opener?
  /// The user closed the panel during the current batch, so jobs may not reopen it.
  private var dismissed = false
  private var closedAt = -Double.infinity
  /// Only a job that starts later may open the panel. Launch, wake, closing it and changed
  /// settings move this forward, so a job that was already running never counts as new, however
  /// late it is discovered and whichever poll was in flight.
  private var opensAfter = Date().timeIntervalSince1970
  /// Changed settings can hide a batch that is still running. Its empty snapshot is not an end.
  private var filterChanged = false
  static let autoOpenKey = "openForNewJobs"
  var autoOpen: Bool { defaults.bool(forKey: Self.autoOpenKey) }
  var shortcutAvailable: Bool { shortcut != nil }
  var loginEnabled: Bool { SMAppService.mainApp.status == .enabled }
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
  private let minimumPanelSize = NSSize(width: 330, height: 270)
  func restoredFrame(on screen: NSRect) -> NSRect {
    var frame = NSRect(x: screen.maxX - 620, y: screen.maxY - 380, width: 600, height: 354)
    if let s = defaults.string(forKey: frameKey) {
      var old = NSRectFromString(s)
      old.size.width = max(minimumPanelSize.width, old.width)
      old.size.height = max(minimumPanelSize.height, old.height)
      if canDrag(old) {
        frame = old
      }
    }
    return frame
  }
  func applicationWillFinishLaunching(_ note: Notification) {
    // Quit means quit. Only Open at Login may start the app again.
    NSApp.disableRelaunchOnLogin()
  }
  /// Opening an already running copy must not reveal any window.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    false
  }
  /// Builds the panel without showing it.
  func makePanel() {
    let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
    let frame = restoredFrame(on: screen)
    panel = PassivePanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable],
      backing: .buffered, defer: false)
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.title = tr("app.title")
    applyLevel()
    panel.becomesKeyOnlyIfNeeded = true
    panel.hidesOnDeactivate = false
    panel.minSize = minimumPanelSize
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.isReleasedWhenClosed = false
    panel.isRestorable = false
    panel.hasShadow = true
    panel.delegate = self
    let surface = Surface(board: board)
    panel.contentView = surface
    surface.installLock(target: self, action: #selector(toggleLock))
    hover = LockedHover(panel: panel, target: self, action: #selector(toggleLock))
    panel.ignoresMouseEvents = locked
  }
  func applicationDidFinishLaunching(_ note: Notification) {
    board.options = DisplayOptions(defaults)
    NSApp.setActivationPolicy(.accessory)
    makePanel()
    shortcut = LockShortcut { [weak self] in self?.toggleLock() }
    panel.contextMenu = { [weak self] in self?.commands.copy() as? NSMenu }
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
    item.button?.target = self
    item.button?.action = #selector(statusClick)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    rebuildMenu()
    if CommandLine.arguments.contains("--show") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.preview() }
    }
    if CommandLine.arguments.contains("--qa-settings-open") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
        guard let self, let button = self.item.button else { return }
        self.settingsPanel = SettingsPanel(delegate: self)
        self.settingsPanel?.toggle(at: button, keyboard: false)
      }
    }
    refresh()
    timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    RunLoop.main.add(timer!, forMode: .common)
  }
  func refresh() {
    guard !busy else { return }
    busy = true
    let options = board.options
    let selected = providers
    let filtered = !defaults.bool(forKey: "showChat")
    let externalImages = defaults.bool(forKey: "externalImages")
    let version = revision
    let force = forceNext
    forceNext = false
    let refiltered = filterChanged
    filterChanged = false
    worker.async { [weak self] in
      guard let self else { return }
      let frame = self.monitor.poll(
        now: Date().timeIntervalSince1970, enabled: selected, toolsOnly: filtered, force: force,
        externalImages: externalImages, options: options)
      DispatchQueue.main.async {
        self.busy = false
        guard self.revision == version else {
          if refiltered { self.filterChanged = true }
          self.refresh()
          return
        }
        self.accept(frame, refiltered: refiltered)
      }
    }
  }
  private func accept(_ frame: Snapshot, refiltered: Bool) {
    if let started = previewStarted {
      if !frame.hasWork, drawPreview(started) { return }
      previewStarted = nil
      if opener == .preview {
        // Real work takes over a window the user opened, so it is now theirs to close.
        if frame.hasWork { opener = .user } else { conceal() }
      }
    }
    if board.cards != frame.cards { board.cards = frame.cards }
    if board.status != frame.status { board.status = frame.status }
    // Activity keys end in the start time of the turn.
    func start(_ key: String) -> Double {
      Double(key[(key.lastIndex(of: ":").map(key.index(after:)) ?? key.startIndex)...]) ?? 0
    }
    // The job behind a closed panel may only be discovered afterwards.
    if frame.activity.contains(where: { start($0) <= closedAt }) { dismissed = true }
    let isNew = frame.activity.subtracting(seen).contains { start($0) > opensAfter }
    if isNew && autoOpen && !dismissed { showAutomatically() }
    if !frame.hasWork {
      if hadWork && !refiltered { dismissed = false }
      if opener == .job { conceal() }
    }
    seen = frame.activity
    hadWork = frame.hasWork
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
    add(tr("set.title"), #selector(keyboardSettings))
    add(tr("menu.show"), #selector(show))
    add(tr("menu.hide"), #selector(hide))
    let lockItem = add(tr(locked ? "menu.unlock" : "menu.lock"), #selector(toggleLock))
    if shortcut != nil {
      lockItem.title += "  ⌃⌥J"
    } else {
      lockItem.toolTip = tr("menu.shortcutBusy")
    }
    add(tr("menu.pin"), #selector(togglePin), pinned)
    add(tr("menu.auto"), #selector(toggleAutoOpen), autoOpen)
    menu.addItem(.separator())
    for p in Provider.allCases {
      add(
        p == .live ? tr("menu.protocol") : p.rawValue, #selector(toggleSource(_:)),
        providers.contains(p)
      ).representedObject = p.rawValue
    }
    add(tr("menu.quiet"), #selector(quiet), !defaults.bool(forKey: "showChat"))
    menu.addItem(.separator())
    add(tr("menu.thumbnails"), #selector(toggleThumbnails), board.options.showThumbnails)
    if board.options.showThumbnails {
      add(tr("menu.images"), #selector(images), defaults.bool(forKey: "externalImages"))
    }
    add(tr("menu.login"), #selector(login), SMAppService.mainApp.status == .enabled)
    add(tr("menu.about"), #selector(about))
    add(tr("menu.quit"), #selector(quit))
    commands = menu
    board.settingsRevision &+= 1
  }
  private func applyLevel() {
    panel.isFloatingPanel = pinned
    panel.level = pinned ? .floating : .normal
    panel.collectionBehavior = .everyDesktop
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
    let visible = panel.isVisible
    if visible { panel.orderOut(nil) }
    applyLevel()
    if visible { panel.orderFront(nil) }
    if locked { hover?.start() }
    rebuildMenu()
  }
  func showAutomatically() {
    rehome()
    // A new job should not raise a visible panel or take over one the user opened.
    guard !panel.isVisible else { return }
    opener = .job
    if pinned { panel.orderFrontRegardless() } else { panel.orderFront(nil) }
    if locked { hover?.start() }
  }
  @objc func show() {
    // Explicit menu and preview requests also need to work while this app is inactive.
    opener = .user
    dismissed = false
    closedAt = -.infinity
    rehome()
    panel.orderFrontRegardless()
    if locked { hover?.start() }
  }
  /// The user closes the panel. It stays closed for the rest of the current batch.
  @objc func hide() {
    if hadWork { dismissed = true }
    closedAt = Date().timeIntervalSince1970
    opensAfter = closedAt
    conceal()
  }
  private func conceal() {
    previewStarted = nil
    opener = nil
    hover?.stop()
    panel.orderOut(nil)
  }
  @objc func about() {
    NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Agent Activity"])
  }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func toggleAutoOpen() {
    defaults.set(!autoOpen, forKey: Self.autoOpenKey)
    opensAfter = Date().timeIntervalSince1970
    rebuildMenu()
  }
  @objc func toggleThumbnails() {
    updateFlag("showThumbnails")
    if let start = previewStarted { drawPreview(start) }
    settingsChanged()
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
    guard let provider = Provider(rawValue: name) else { return }
    toggleProvider(provider)
  }
  func toggleProvider(_ provider: Provider) {
    let key = "off." + provider.rawValue
    defaults.set(!defaults.bool(forKey: key), forKey: key)
    settingsChanged()
  }
  @objc func keyboardSettings() {
    guard let button = item.button else { return }
    if settingsPanel == nil { settingsPanel = SettingsPanel(delegate: self) }
    settingsPanel?.close()
    settingsPanel?.toggle(at: button, keyboard: true)
  }
  @objc func statusClick() {
    guard let button = item.button else { return }
    if NSApp.currentEvent?.type == .rightMouseUp {
      settingsPanel?.close()
      popUpMenu(at: button)
      return
    }
    if settingsPanel == nil { settingsPanel = SettingsPanel(delegate: self) }
    let keyboard = NSApp.currentEvent?.type != .leftMouseUp
    // Settings stay out of full-screen spaces, so the icon offers its menu there instead.
    settingsPanel?.toggle(at: button, keyboard: keyboard) { [weak self] in
      self?.popUpMenu(at: button)
    }
  }
  private func popUpMenu(at button: NSStatusBarButton) {
    commands.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
  }
  func preview() {
    let alreadyOpen = opener == .user || opener == .job
    if !hadWork {
      let start = Date().timeIntervalSince1970
      previewStarted = start
      _ = drawPreview(start)
    }
    show()
    if previewStarted != nil && !alreadyOpen { opener = .preview }
  }
  @discardableResult private func drawPreview(_ start: Double) -> Bool {
    let now = Date().timeIntervalSince1970
    let finished = now >= start + 20
    let left = Int(ceil(start + 20 + Double(board.options.linger) - now))
    guard left > 0 else { return false }
    let job = JobLiveState("chart", .codex, start - 48)
    job.begin(start - 48, tr("set.sample"))
    job.model = "Atlas Coder"
    job.effort = "high"
    job.total = 1240
    let files = [
      "tides.csv", "units.json", "legend.txt", "notes.md", "bounds.csv", "axis.json",
      "grid.csv", "palette.json", "labels.csv", "layout.json", "scale.csv", "chart.svg",
    ]
    for (i, file) in files.enumerated() {
      job.tool(
        file, "read_file", ["path": file], start - Double(files.count - i),
        done: i < files.count - 1)
    }
    if board.options.showThumbnails, let url = Bundle.main.url(forResource: "PreviewChart", withExtension: "png") {
      job.preview = (url.path, 0)
    }
    let other = JobLiveState("notes", .gemini, start - 250)
    other.begin(start - 250, tr("set.sampleNotes"))
    other.model = "Coast Flash"
    other.total = 580
    other.tool("notes", "read_file", ["path": "field-notes.md"], start - 245)
    if finished {
      job.finish(.done, start + 20)
      other.finish(.done, start + 20)
    }
    board.cards = [Card(job, now, board.options), Card(other, now, board.options)]
    board.status =
      tr("set.previewStatus") + " · "
      + (finished ? tr("board.countdown", left) : tr("board.running", 2))
    return true
  }
  func setDial(_ dial: Dial, _ value: Int) {
    let clipped = min(dial.range.upperBound, max(dial.range.lowerBound, value))
    defaults.set(clipped, forKey: dial.rawValue)
    if dial == .yellow && Dial.red.read(defaults) <= clipped {
      defaults.set(clipped + 1, forKey: "red")
    }
    if dial == .red && Dial.yellow.read(defaults) >= clipped {
      defaults.set(clipped - 1, forKey: "yellow")
    }
    board.options = DisplayOptions(defaults)
    revision += 1
    refresh()
  }
  func updateFlag(_ key: String) {
    defaults.set(!defaults.bool(forKey: key), forKey: key)
    board.options = DisplayOptions(defaults)
  }
  func setLanguage(_ language: String) {
    defaults.set(language, forKey: "displayLanguage")
    settingsPanel?.localize()
    if let start = previewStarted { drawPreview(start) }
    (panel.contentView as? Surface)?.localizeLock()
    hover?.stop()
    hover = LockedHover(panel: panel, target: self, action: #selector(toggleLock))
    if locked { hover?.start() }
    settingsChanged()
  }
  func resetSettings() {
    if locked { toggleLock() }
    if !pinned { togglePin() }
    for key in Dial.allCases.map(\.rawValue) + Provider.allCases.map({ "off." + $0.rawValue })
      + [
        // "paused" is the switch from 0.6. It is never read, only cleaned up here.
        Self.autoOpenKey, "paused", "keepOnTop", "locked", "wavesOff", "showChat",
        "externalImages", "showThumbnails", "displayLanguage",
      ]
    {
      defaults.removeObject(forKey: key)
    }
    board.options = DisplayOptions(defaults)
    setLanguage("system")
  }
  func settingsChanged() {
    revision += 1
    forceNext = true
    filterChanged = true
    opensAfter = Date().timeIntervalSince1970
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
    opensAfter = Date().timeIntervalSince1970
    refresh()
  }
  private func canDrag(_ frame: NSRect) -> Bool {
    NSScreen.screens.contains {
      let visible = $0.visibleFrame.intersection(DragStrip.region(in: frame))
      return visible.width >= 120 && visible.height >= 24
    }
  }
  @objc func rehome() {
    guard let p = panel, let main = NSScreen.main, !canDrag(p.frame) else { return }
    let r = main.visibleFrame
    let size = NSSize(
      width: min(p.frame.width, r.width - 16), height: min(p.frame.height, r.height - 16))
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
