import AppKit

extension AdapterTests {
  static func runDebugUI(_ root: URL) throws {
    let home = root.appendingPathComponent("ui")
    try files.createDirectory(at: home, withIntermediateDirectories: true)
    let paths = Locations(home: home, env: ["AGENT_ACTIVITY_LIVE_DIR": home.path])
    let start = Date().timeIntervalSince1970 - 60
    let monitor = Monitor(paths)
    func publish(_ times: [String: Double]) throws {
      let jobs = times.mapValues { t -> Object in
        ["started_at": start + t - 1, "last_event_at": start + t, "status": "done"]
      }
      let data = try JSONSerialization.data(withJSONObject: ["version": 1, "jobs": jobs])
      try data.write(to: home.appendingPathComponent("index.json"), options: .atomic)
    }
    func poll(_ time: Double, linger: Int = 5) -> Snapshot {
      var options = DisplayOptions()
      options.linger = linger
      return monitor.poll(now: start + time, enabled: [.live], toolsOnly: true, options: options)
    }
    try publish(["first": 0])
    expect(poll(0).hasWork, "A short job first seen at completion opens a summary")
    expect(
      poll(3.97).status.contains(tr("board.countdown", 1)),
      "Countdown and close use the same timer tolerance")
    try publish(["first": 0, "second": 4])
    let next = poll(4)
    expect(
      next.cards.count == 2 && next.status.contains(tr("board.countdown", 5)),
      "A second short job gets a full countdown")
    expect(poll(5).cards.count == 2, "Old deadline cannot close a newer summary")
    let closed = poll(8.98)
    expect(!closed.hasWork && closed.activity.isEmpty, "No automatic popup on the closing tick")
    expect(!poll(10, linger: 30).hasWork, "Increasing linger cannot replay a closed summary")
    try publish(["first": 0, "second": 12])
    expect(poll(12).cards.count == 1, "A new turn with the same ID can still open")
    expect(!poll(13, linger: 1).hasWork, "Reducing linger closes a current summary immediately")

    let parent = JobLiveState("parent", .live, start)
    parent.begin(start)
    let child = JobLiveState("child", .live, start + 1)
    child.begin(start + 1)
    parent.children = [ChildLink(job: child)]
    let board = Board()
    board.cards = [Card(parent, start + 179)]
    expect(board.cards[0].warning == .normal, "No early warning")
    expect(
      Card(parent, start + 180).action == tr("stall.warn", formatStallDuration(180)),
      "Amber badge shows time since the last event")
    parent.finish(.done, start + 200)
    let stalled = Card(parent, start + 481)
    expect(
      stalled.running && stalled.childWarning == .critical
        && stalled.action == tr("stall.red", formatStallDuration(480)),
      "A live child can supply the stalled badge after its parent completes")
    child.event(start + 482)
    expect(Card(parent, start + 483).warning == .normal, "Activity clears the stalled badge")
    board.page = 9
    board.cards = []
    expect(board.page == 0, "The next batch starts on the first page")

    let panel = PassivePanel(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 354),
      styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    let surface = Surface(board: board)
    panel.contentView = surface
    surface.layoutSubtreeIfNeeded()
    expect(
      !(surface.hitTest(NSPoint(x: 449, y: 326)) is DragStrip),
      "The previous arrow at page 10 of 13 is clear of the drag strip")
    expect(surface.hitTest(NSPoint(x: 40, y: 326)) is DragStrip, "Title stays draggable")
    let domain = "activity-ui-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    let app = AppDelegate(defaults: prefs, monitor: Monitor(paths))
    app.panel = panel
    app.togglePin()
    expect(
      panel.collectionBehavior.contains(.canJoinAllSpaces)
        && panel.collectionBehavior.contains(.fullScreenNone)
        && !panel.collectionBehavior.contains(.fullScreenAuxiliary),
      "Ordinary panel joins desktops and refuses full-screen spaces")
    app.toggleLock()
    app.togglePin()
    expect(
      panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenNone])
        && !panel.collectionBehavior.contains(.fullScreenAuxiliary)
        && panel.level == .floating && panel.ignoresMouseEvents,
      "Pinning floats on desktops only and preserves locking")
    if let screen = NSScreen.main?.visibleFrame {
      let frame = NSRect(x: screen.minX, y: screen.maxY - 75, width: 600, height: 354)
      panel.setFrame(frame, display: false)
      app.rehome()
      expect(
        NSScreen.screens.contains { $0.visibleFrame.contains(DragStrip.region(in: panel.frame)) },
        "Recover when the body is visible but the drag strip is offscreen")
      let recovered = panel.frame
      app.rehome()
      expect(panel.frame == recovered, "A reachable panel stays in place")

      // Use in-process events and a transparent, nonactivating panel. Never move the pointer.
      panel.alphaValue = 0
      panel.delegate = app
      app.toggleLock()
      func reachable() -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.contains(DragStrip.region(in: panel.frame)) }
      }
      func mouse(_ type: NSEvent.EventType, at point: NSPoint) {
        let event = NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
          modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
          eventNumber: 1, clickCount: 1, pressure: 1)!
        panel.sendEvent(event)
      }
      let edge = NSScreen.screens.map(\.visibleFrame).max { $0.maxX < $1.maxX }!
      let startPoint = NSPoint(x: panel.frame.minX + 9, y: panel.frame.maxY - 20)
      let endPoint = NSPoint(x: edge.maxX - 1, y: edge.midY)
      mouse(.leftMouseDown, at: startPoint)
      mouse(.leftMouseDragged, at: endPoint)
      expect(!reachable(), "Dragging to a display edge can leave the drag strip unreachable")
      mouse(.leftMouseUp, at: endPoint)
      expect(reachable(), "Releasing a stranded drag restores the panel")
      let missing = NSPoint(x: edge.maxX + 100, y: edge.midY)
      panel.setFrameOrigin(missing)
      app.toggleLock()
      app.show()
      expect(reachable() && panel.ignoresMouseEvents && !panel.isKeyWindow,
        "Show recovers an offscreen locked panel without taking focus")
      app.hide()
      app.togglePin()
      panel.setFrameOrigin(missing)
      app.showAutomatically()
      expect(reachable() && panel.level == .normal && panel.ignoresMouseEvents,
        "Automatic opening recovers an offscreen ordinary panel without pinning it")
      app.hide()
    }
  }
}
