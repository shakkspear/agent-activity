import AppKit

/// When may the panel appear? Drives the real refresh path with a real job feed and a
/// transparent panel. Never launches the app, so no menu bar item is created.
extension AdapterTests {
  static func runWindow(_ temp: URL) throws {
    let home = temp.appendingPathComponent("window")
    try files.createDirectory(at: home, withIntermediateDirectories: true)
    let paths = Locations(home: home, env: ["AGENT_ACTIVITY_LIVE_DIR": home.path])
    var jobs = [String: Object]()
    func publish() throws {
      try JSONSerialization.data(withJSONObject: ["version": 1, "jobs": jobs])
        .write(to: home.appendingPathComponent("index.json"), options: .atomic)
    }
    func start(_ name: String) throws {
      let now = Date().timeIntervalSince1970
      jobs[name] = ["started_at": now, "last_event_at": now, "status": "running"]
      try publish()
    }
    /// Ends every job long enough ago that no summary is due.
    func finishAll() throws {
      let now = Date().timeIntervalSince1970
      for name in jobs.keys {
        jobs[name] = [
          "started_at": now - 60, "last_event_at": now - 40, "ended_at": now - 40, "status": "done",
        ]
      }
      try publish()
    }
    var domains = [String]()
    defer { domains.forEach { UserDefaults().removePersistentDomain(forName: $0) } }
    func launch(_ settings: [String: Any] = [:]) throws -> AppDelegate {
      jobs = [:]
      try publish()
      let domain = "activity-window-" + UUID().uuidString
      domains.append(domain)
      let prefs = UserDefaults(suiteName: domain)!
      for (key, value) in settings { prefs.set(value, forKey: key) }
      let app = AppDelegate(defaults: prefs, monitor: Monitor(paths))
      app.panel = PassivePanel(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 354),
        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
      app.panel.isReleasedWhenClosed = false
      app.panel.alphaValue = 0
      app.panel.contentView = Surface(board: app.board)
      app.rebuildMenu()
      return app
    }
    func settle(_ app: AppDelegate) {
      while app.busy { RunLoop.main.run(mode: .default, before: Date() + 0.01) }
    }
    func tick(_ app: AppDelegate) {
      settle(app)
      app.refresh()
      settle(app)
    }
    let auto = ["openForNewJobs": true]

    // Launch and the default.
    var app = try launch(["paused": false])
    tick(app)
    try start("a")
    tick(app)
    expect(app.board.cards.count == 1 && !app.panel.isVisible,
      "A new job stays in the menu bar by default, even with the old paused=0")
    app.hide()
    app = try launch(auto)
    try start("a")
    tick(app)
    expect(app.board.cards.count == 1 && !app.panel.isVisible,
      "Launching during a running job opens nothing, even with automatic opening on")
    try start("b")
    tick(app)
    expect(app.panel.isVisible, "With the switch on, a job that starts later opens the panel")
    try finishAll()
    tick(app)
    expect(app.board.cards.isEmpty && !app.panel.isVisible,
      "An automatically opened panel closes with its batch")
    app.hide()

    // The real panel and the settings window, built but not shown.
    app.makePanel()
    expect(!app.panel.isVisible && !app.panel.isRestorable,
      "Building the panel does not show it or offer it for state restoration")
    app.settingsPanel = SettingsPanel(delegate: app)
    let settingsWindows = NSApplication.shared.windows.filter { $0.title == tr("set.title") }
    expect(
      !settingsWindows.isEmpty
        && settingsWindows.allSatisfy {
          !$0.isVisible && !$0.isRestorable && $0.collectionBehavior.contains(.fullScreenNone)
            && !$0.collectionBehavior.contains(.fullScreenAuxiliary)
        }, "Settings stay out of full-screen spaces")

    // A panel the user opened.
    for settings in [[:], auto] as [[String: Any]] {
      let label = settings.isEmpty ? " (switch off)" : " (switch on)"
      app = try launch(settings)
      tick(app)
      app.show()
      try start("a")
      tick(app)
      try finishAll()
      tick(app)
      expect(app.board.cards.isEmpty && app.panel.isVisible,
        "A panel the user opened outlives the batch" + label)
      app.preview()
      app.setDial(.linger, 1)
      try start("b")
      tick(app)
      try finishAll()
      tick(app)
      expect(app.panel.isVisible, "A preview does not take over the user's open panel" + label)
      app.hide()
      expect(!app.panel.isVisible, "The user can close it" + label)
    }

    // A panel the user closed.
    app = try launch(auto)
    tick(app)
    try start("a")
    tick(app)
    expect(app.panel.isVisible, "First job of a batch opens the panel")
    app.hide()
    try start("b")
    tick(app)
    expect(app.board.cards.count == 2 && !app.panel.isVisible,
      "Closing the panel holds for later jobs in the same batch")
    app.woke()
    tick(app)
    app.rehome()
    expect(!app.panel.isVisible, "Wake and display changes do not reopen it")
    app.setLanguage("en")
    tick(app)
    app.togglePin()
    app.toggleLock()
    app.toggleLock()
    app.quiet()
    tick(app)
    app.toggleProvider(.live)
    tick(app)
    app.toggleProvider(.live)
    tick(app)
    expect(app.board.cards.count == 2 && !app.panel.isVisible,
      "Language, window and source settings do not reopen it")
    app.resetSettings()
    tick(app)
    expect(!app.panel.isVisible, "Restore defaults does not reopen it")
    app.defaults.set(true, forKey: "openForNewJobs")
    try finishAll()
    tick(app)
    expect(app.board.cards.isEmpty, "The batch is over")
    try start("c")
    tick(app)
    expect(app.panel.isVisible, "The next batch may open the panel again")
    app.show()
    try finishAll()
    tick(app)
    expect(app.panel.isVisible, "Choosing Show turns an automatic panel into the user's own")
    app.hide()

    // Waking and changed sources reveal old jobs, not new ones.
    app = try launch(auto)
    tick(app)
    try start("a")
    app.woke()
    tick(app)
    expect(app.board.cards.count == 1 && !app.panel.isVisible,
      "A job first seen on wake does not open the panel")
    app.hide()

    // Preview.
    app = try launch()
    tick(app)
    app.preview()
    expect(app.panel.isVisible, "Preview opens the panel")
    app.hide()
    tick(app)
    tick(app)
    expect(!app.panel.isVisible, "A closed preview stays closed")
    app.preview()
    try start("a")
    tick(app)
    try finishAll()
    tick(app)
    expect(app.board.cards.isEmpty && app.panel.isVisible,
      "Real work that replaces a preview stays until the user closes it")
    app.hide()

    let delegate: NSApplicationDelegate = app
    expect(
      delegate.applicationShouldHandleReopen?(NSApplication.shared, hasVisibleWindows: false)
        == false, "Opening a running copy reveals nothing")

    // One switch, in the menu and in settings.
    app = try launch(["paused": false])
    func switches() -> [NSMenuItem] {
      app.commands.items.filter { $0.title == tr("menu.auto") }
    }
    expect(switches().count == 1 && switches()[0].state == .off,
      "The menu has one automatic-opening switch and it starts off")
    _ = app.perform(switches()[0].action)
    expect(switches()[0].state == .on && app.defaults.bool(forKey: "openForNewJobs"),
      "The switch turns on and is saved")
    app.resetSettings()
    settle(app)
    expect(switches()[0].state == .off, "Restore defaults turns it off")
    for language in ["en", "zh-Hans", "zh-Hant"] {
      let text = UIStrings.bundles[language]!.localizedString(
        forKey: "menu.auto", value: "missing", table: "Localizable")
      expect(text != "missing", "Automatic opening is labelled in " + language)
    }
  }
}
