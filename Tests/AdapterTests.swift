import AppKit
import Foundation

@main
enum AdapterTests {
  static let files = FileManager.default
  static let fixtures = URL(fileURLWithPath: "Tests/Fixtures", isDirectory: true)
  static var checks = 0

  static func expect(_ value: @autoclosure () -> Bool, _ description: String) {
    guard value() else { fatalError(description) }
    checks += 1
    print("PASS", description)
  }

  static func fixture(_ file: String, _ format: Format) -> JobLiveState {
    let input = SourceFile(
      url: fixtures.appendingPathComponent(file), format: format, key: "test", parent: "")
    let cursor = Cursor(input, 0)
    cursor.read()
    return cursor.session
  }

  static func runNativeAdapters() {
    let codex = fixture("codex.jsonl", .codex)
    expect(
      codex.jobID == "codex:sample-rollout" && codex.briefTitle == "Check the tide table",
      "Codex identity and title")
    expect(
      codex.reportedTokens == 54 && codex.effortName == "High" && !codex.flow.rows.isEmpty,
      "Codex cumulative tokens, reasoning and action")
    CodexAdapter.read(
      ["type": "token_usage_record", "payload": ["thread_token_usage": ["total_tokens": 70]]],
      into: codex, at: codex.updated)
    expect(codex.reportedTokens == 70, "Codex thread usage replaces the cumulative counter")
    let claude = fixture("claude.jsonl", .claude)
    expect(
      claude.reportedTokens == 16 && claude.flow.rows.last?.done == true,
      "Claude result pairing and duplicate usage")
    let child = fixture("claude-child.jsonl", .claude)
    expect(
      child.parent == "claude:sample-session" && child.status == .done && child.reportedTokens == 3,
      "Claude child and end turn")
    let google = fixture("gemini.jsonl", .gemini)
    expect(
      google.reportedTokens == 26 && google.status == .done && google.toolSeen,
      "Gemini append, tool, patch and rewind")
    expect(fixture("gemini-legacy.json", .gemini).reportedTokens == 9, "Gemini legacy snapshot")
    let ag = fixture("antigravity.jsonl", .antigravity)
    expect(
      ag.claims.count == 1 && ag.briefTitle == "Inspect the sample",
      "Antigravity structured parent link and request")
    expect(
      ag.reportedTokens == 14 && ag.status == .done, "Antigravity step deduplication and completion"
    )
  }

  static func runBackgroundTask() {
    let session = JobLiveState("sample", .gemini, 1)
    AntigravityAdapter.read(
      [
        "type": "GENERIC", "step_index": 1,
        "content": "Tool is running as a background task with task id: example/task-2",
      ], into: session, at: 2)
    let reply: Object = [
      "type": "PLANNER_RESPONSE", "status": "DONE", "step_index": 2,
      "content": "Waiting for the chart.",
    ]
    AntigravityAdapter.read(reply, into: session, at: 3)
    expect(session.status == .running, "Antigravity background work survives an interim reply")
    AntigravityAdapter.read(
      [
        "type": "SYSTEM_MESSAGE", "step_index": 3,
        "content": "Task id \"example/task-2\" finished with result:",
      ], into: session, at: 4)
    AntigravityAdapter.read(reply, into: session, at: 5)
    expect(session.status == .done, "Antigravity final reply closes the background task")
  }

  static func runCursor(_ root: URL) throws {
    let url = root.appendingPathComponent("incremental.jsonl")
    try files.copyItem(at: fixtures.appendingPathComponent("codex.jsonl"), to: url)
    let cursor = Cursor(SourceFile(url: url, format: .codex, key: "sample", parent: ""), 0)
    cursor.read()
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(
      contentsOf: Data(#"{"type":"event_msg","payload":{"type":"task_complete""#.utf8))
    cursor.read()
    expect(cursor.session.status == .running, "Incomplete line deferred")
    try handle.write(contentsOf: Data("}}\n".utf8))
    try handle.close()
    cursor.read()
    expect(cursor.session.status == .done, "Append completes the same line")
    try Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_started\"}}\n".utf8).write(
      to: url, options: .atomic)
    cursor.read()
    expect(
      cursor.session.status == .running && cursor.session.reportedTokens == nil,
      "Rotated file resets the cursor")
  }

  static func runBoard(_ root: URL) throws {
    let image = fixtures.appendingPathComponent("tide-chart.png")
    expect(JobLiveState.inPreviewScope(image, roots: [fixtures]), "Allow a local fixture thumbnail")
    expect(
      !JobLiveState.inPreviewScope(image, roots: [root]),
      "Skip project thumbnail before requesting file access")
    let now = Date().timeIntervalSince1970
    let job: Object = [
      "started_at": now - 600, "last_event_at": now - 180, "status": "running",
      "title": "Plot tides", "tokens": 120,
    ]
    var child = job
    child["parent_id"] = "tides"
    child["tokens"] = 30
    child["last_event_at"] = now - 480
    var rows: [String: Object] = ["tides": job, "reader": child]
    let index = root.appendingPathComponent("index.json")
    func write(_ version: Int = 1) throws {
      let data = try JSONSerialization.data(withJSONObject: ["version": version, "jobs": rows])
      try data.write(to: index, options: .atomic)
    }
    try write(2)
    expect(ProtocolAdapter.load(root, now: now).isEmpty, "Unknown protocol version ignored")
    try write()
    let paths = Locations(home: root, env: ["AGENT_ACTIVITY_LIVE_DIR": root.path])
    let monitor = Monitor(paths)
    let first = monitor.poll(now: now, enabled: [.live], toolsOnly: true)
    let card = first.cards.first
    expect(
      first.cards.count == 1 && card?.children.count == 1, "Protocol child grouped under one card")
    expect(
      card?.warning == .warning && card?.childWarning == .critical,
      "Three- and eight-minute boundaries")
    expect(card?.tokens == tokenDisplay(150), "Parent and child token breakdown")
    expect(localFile(root, "../other.png") == nil, "External thumbnail traversal rejected")
    var longSummary = DisplayOptions()
    longSummary.linger = 12
    let longer = Monitor(paths)
    _ = longer.poll(now: now, enabled: [.live], toolsOnly: true, options: longSummary)
    for key in rows.keys {
      rows[key]?["status"] = key == "tides" ? "failed" : "done"
      rows[key]?["ended_at"] = now + 1
    }
    try write()
    expect(
      monitor.poll(now: now + 1, enabled: [.live], toolsOnly: true).cards.first?.failed == true,
      "Failure displayed during summary")
    expect(
      !monitor.poll(now: now + 6.1, enabled: [.live], toolsOnly: true).hasWork,
      "Summary closes after five seconds")
    _ = longer.poll(now: now + 1, enabled: [.live], toolsOnly: true, options: longSummary)
    expect(
      longer.poll(now: now + 9, enabled: [.live], toolsOnly: true, options: longSummary).hasWork,
      "Custom summary remains visible after default timeout")
    expect(
      !longer.poll(now: now + 13.1, enabled: [.live], toolsOnly: true, options: longSummary)
        .hasWork,
      "Custom summary ends at configured timeout")
    expect(
      !monitor.poll(now: now, enabled: [], toolsOnly: true).hasWork, "Source switch takes effect")
    let sid = "00000000-1111-4000-8000-000000000000"
    let dir = paths.claude.appendingPathComponent("chart")
    try files.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent(sid + ".jsonl")
    let chat =
      "{\"sessionId\":\"" + sid
      + "\",\"type\":\"user\",\"message\":{\"content\":\"Review the tide chart\"}}\n"
    try Data(chat.utf8).write(to: url)
    expect(
      !monitor.poll(now: now, enabled: [.claude], toolsOnly: true).hasWork,
      "Plain Claude chat stays quiet by default")
    expect(
      monitor.poll(now: now, enabled: [.claude], toolsOnly: false).hasWork,
      "User can include plain Claude chats")
    let quiet = JobLiveState("sample", .codex, now)
    quiet.begin(now)
    quiet.finish(.quiet, now + 900)
    quiet.event(now + 901)
    expect(
      quiet.status == .running && quiet.endedAt == nil, "A quiet session can become active again")

    _ = NSApplication.shared
    let board = Board()
    board.cards = first.cards
    board.status = first.status
    let panel = PassivePanel(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 350),
      styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    let surface = Surface(board: board)
    panel.contentView = surface
    surface.layoutSubtreeIfNeeded()
    expect(!panel.canBecomeKey && !panel.canBecomeMain, "Panel cannot take keyboard focus")
    expect(
      surface.material is NSGlassEffectView && surface.host.frame.width == 720,
      "Native glass and SwiftUI layout")
    expect(surface.drag.frame.width > 0 && surface.grip.frame.width > 0, "Drag and resize targets")
    let domain = "activity-test-" + UUID().uuidString
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let delegate = AppDelegate(
      defaults: preferences, monitor: Monitor(Locations(home: root, env: [:])))
    delegate.panel = panel
    delegate.rebuildMenu()
    let settings = SettingsPanel(delegate: delegate)
    expect(
      settings.containsScreenPoint(NSPoint(x: 100, y: 100)),
      "Settings interaction stays open inside the panel")
    expect(
      !settings.containsScreenPoint(NSPoint(x: -1, y: 100)), "Outside click can dismiss settings")
    expect(
      delegate.providers.count == 4 && !delegate.commands.items.isEmpty,
      "Four sources enabled in the menu"
    )
    expect(delegate.pinned && !delegate.locked, "Initial window settings")
    delegate.toggleLock()
    delegate.togglePin()
    expect(
      delegate.locked && !delegate.pinned && panel.ignoresMouseEvents && panel.level == .normal,
      "Locked normal panel")
    let reopened = AppDelegate(defaults: preferences)
    expect(reopened.locked && !reopened.pinned, "Reopen restores both preferences")
    delegate.togglePin()
    expect(panel.level == .floating && panel.ignoresMouseEvents, "Locked floating panel")
    delegate.toggleLock()
    expect(!panel.ignoresMouseEvents && panel.level == .floating, "Unlocked floating panel")
    delegate.togglePin()
    expect(!panel.ignoresMouseEvents && panel.level == .normal, "Unlocked normal panel")
    delegate.toggleAutoOpen()
    expect(delegate.autoOpen, "Automatic opening is opt-in")
    panel.alphaValue = 0
    delegate.show()
    expect(panel.isVisible && !panel.isKeyWindow, "Menu show preserves keyboard focus")
    delegate.hide()
    expect(!panel.isVisible, "Menu hide dismisses the panel")
    let switchItem = delegate.commands.items.first {
      $0.representedObject as? String == Provider.codex.rawValue
    }!
    delegate.toggleSource(switchItem)
    expect(
      !delegate.providers.contains(.codex) && delegate.providers.count == 3,
      "Menu source switch persisted")
    delegate.setDial(.yellow, 10)
    expect(
      delegate.board.options.yellow == 10 && delegate.board.options.red == 11,
      "Raising amber preserves warning order")
    delegate.setDial(.red, 5)
    expect(
      delegate.board.options.red == 5 && delegate.board.options.yellow == 4,
      "Lowering red preserves warning order")
    delegate.setDial(.typeSize, 99)
    expect(DisplayOptions(preferences).typeSize == 20, "Reading size clamped and persisted")
    delegate.setDial(.rows, 3)
    delegate.updateFlag("wavesOff")
    expect(
      !DisplayOptions(preferences).waves && delegate.board.options.rows == 3,
      "Action limit and motion option persist")
    let sample = JobLiveState("sample", .codex, now - 250)
    expect(
      sample.stallLevel(now: now, options: delegate.board.options) == .warning,
      "New idle thresholds apply to a running job")
    expect(!delegate.commands.items.contains { $0.action == #selector(AppDelegate.images) },
      "Project image menu hidden by default")
    delegate.toggleThumbnails()
    expect(delegate.board.options.showThumbnails
      && DisplayOptions(UserDefaults(suiteName: domain)!).showThumbnails
      && delegate.commands.items.contains { $0.action == #selector(AppDelegate.images) },
      "Thumbnail toggle persists and reveals project menu")
    delegate.preview()
    expect(
      delegate.board.cards.count == 2 && delegate.board.cards[0].flow.count == 12,
      "Preview shows two synthetic jobs and a full history")
    expect(!panel.isKeyWindow, "Preview preserves keyboard focus")
    delegate.resetSettings()
    expect(
      delegate.board.options == DisplayOptions() && delegate.providers.count == 4 && delegate.pinned
        && !delegate.locked, "Restore defaults resets panel and source settings")
    expect(!DisplayOptions(preferences).showThumbnails
      && !delegate.commands.items.contains { $0.action == #selector(AppDelegate.images) },
      "Reset disables thumbnail access and hides project menu")
    delegate.quiet()
    expect(preferences.bool(forKey: "showChat"), "Menu changes Claude tools-only policy")
  }

  static func main() throws {
    let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: temp) }
    let models = [
      "claude-haiku-5-5": "Claude Haiku 5.5", "claude-opus-5-5": "Claude Opus 5.5",
      "claude-sonnet-5-5": "Claude Sonnet 5.5", "claude-fable-5-2": "Claude Fable 5.2",
      "claude-3-5-sonnet-20241022": "Claude 3.5 Sonnet 20241022",
      "gpt-6.2": "GPT-6.2", "gpt-6-2-astra": "GPT-6.2 Astra",
      "gemini-2-5-flash": "Gemini 2.5 Flash",
      "claude-sonnet-4-20250514": "Claude Sonnet 4 20250514",
      "gemini-4-hydrogen-low": "Gemini 4 Hydrogen Low",
    ]
    for (id, name) in models { expect(modelDisplayName(id) == name, "Model label " + name) }
    runNativeAdapters()
    runBackgroundTask()
    try runCursor(temp)
    try runBoard(temp)
    try runDebugUI(temp)
    try runWindow(temp)
    runEffort()
    try runDebugData(temp)
    try runIntegration(temp)
    try runDisplay(temp)
    print("\(checks) checks passed")
  }
}
