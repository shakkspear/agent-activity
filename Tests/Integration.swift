import AppKit

extension AdapterTests {
  static func runIntegration(_ temp: URL) throws {
    let home = temp.appendingPathComponent("integration")
    let paths = Locations(home: home, env: [:])
    let day = paths.codex.appendingPathComponent("2025/01/02")
    try files.createDirectory(at: day, withIntermediateDirectories: true)
    let now = Date().timeIntervalSince1970 - 60
    let start = #"{"type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
    let prompt = #"{"type":"event_msg","payload":{"type":"user_message","message":"Parent"}}"# + "\n"
    let usage = #"{"type":"token_usage_record","payload":{"thread_token_usage":{"total_tokens":10}}}"# + "\n"
    let done = #"{"type":"event_msg","payload":{"type":"task_complete"}}"# + "\n"
    func write(_ id: String, _ body: String, _ offset: Double) throws {
      let url = day.appendingPathComponent("rollout-" + id + ".jsonl")
      try Data(body.utf8).write(to: url)
      try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: now + offset)],
        ofItemAtPath: url.path)
    }
    let child = #"{"type":"session_meta","payload":{"id":"kid","parent_thread_id":"parent"}}"# + "\n"
    try write("parent", start + prompt + usage + done, -1000)
    try write("kid", child + start + usage, 0)
    try write("other", start + usage, -1000)
    let native = Monitor(paths)
    func read(_ time: Double) -> Snapshot {
      native.poll(now: now + time, enabled: [.codex], toolsOnly: true, force: true)
    }
    let cold = read(0)
    expect(cold.cards.count == 1 && cold.cards.first?.title == "Parent"
      && cold.cards.first?.children.count == 1 && cold.cards.first?.tokens == tokenDisplay(20),
      "Cold start restores only active child's old parent and both token counts")
    expect(read(1).cards.first?.tokens == tokenDisplay(20), "Rescan keeps old parent")
    try write("kid", child + start + usage + done, 2)
    expect(read(2).cards.first?.title == "Parent", "Child summary retains known parent")
    expect(!read(7).hasWork, "Child summary closes on time")
    let fresh = Monitor(paths).poll(now: now + 2, enabled: [.codex], toolsOnly: true)
    expect(fresh.cards.first?.title == tr("task.parent"), "Finished child does not fetch old log")

    try write("kid", child + start + usage, 0)
    let expired = Monitor(paths).poll(now: now + 901, enabled: [.codex], toolsOnly: true)
    expect(expired.cards.first?.title == tr("task.parent") && expired.cards.first?.running == false,
      "Quiet child cannot fetch an archived root")
    let wrong = #"{"type":"session_meta","payload":{"id":"unrelated"}}"# + "\n"
    try write("parent", wrong + start + prompt + usage + done, -1000)
    let mismatch = Monitor(paths).poll(now: now, enabled: [.codex], toolsOnly: true)
    expect(mismatch.cards.count == 1 && mismatch.cards.first?.title == tr("task.parent"),
      "Reject archived parent whose metadata does not match the requested ID")
    let job = JobLiveState("test", .codex, now)
    job.cwd = home.path
    func image(_ arg: String) -> URL? {
      job.imageRequest = nil
      job.recordImage(tool: "exec_command", args: ["cmd": "browser --screenshot" + arg])
      return job.imageRequest
    }
    for arg in [#"="sample image.png""#, " 'sample image.png'", #"=sample\ image.png"#,
      "=sample image.png --full-page", " sample.png"] {
      expect(image(arg)?.lastPathComponent == (arg == " sample.png" ? "sample.png" : "sample image.png"),
        "Screenshot path " + arg)
    }
    expect(image("='https://example.org/a b.jpg'") == nil, "Remote screenshot rejected")
    expect(image("=../outside image.png").map { !JobLiveState.inPreviewScope($0, roots: [home]) } == true,
      "Spaced traversal remains outside preview scope")
    let outside = temp.appendingPathComponent("outside image.png")
    try Data([1]).write(to: outside)
    try files.createSymbolicLink(at: home.appendingPathComponent("link image.png"),
      withDestinationURL: outside)
    expect(image("='link image.png'").map { !JobLiveState.inPreviewScope($0, roots: [home]) } == true,
      "Spaced symlink cannot escape preview scope")
    expect(image("=ignored --output photo.png") == nil, "Stop before another option")
    expect(image("=ignored; echo photo.png") == nil, "Stop at command boundary")
    if let screen = NSScreen.main?.visibleFrame {
      let domain = "frame-" + UUID().uuidString
      let prefs = UserDefaults(suiteName: domain)!
      defer { prefs.removePersistentDomain(forName: domain) }
      let app = AppDelegate(defaults: prefs, monitor: native)
      let panel = PassivePanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 270),
        styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
      panel.minSize = NSSize(width: 330, height: 270)
      app.panel = panel
      for width in [300, 319, 320, 330] {
        let frame = NSRect(x: screen.minX + 25, y: screen.minY + 20, width: CGFloat(width), height: 300)
        prefs.set(NSStringFromRect(frame), forKey: app.frameKey)
        let restored = app.restoredFrame(on: screen)
        expect(restored.origin == frame.origin && restored.width == 330,
          "Restore saved width \(width) at original position")
        panel.setFrame(restored, display: false)
        app.rehome()
        app.rehome()
        expect(panel.frame == restored && DragStrip.region(in: panel.frame).width == 130,
          "Repeated screen checks preserve restored width \(width)")
      }
    }

    try files.createDirectory(at: paths.live, withIntermediateDirectories: true)
    let monitor = Monitor(paths)
    func poll(_ t: Double, _ jobs: Object, _ linger: Int = 5) throws -> Snapshot {
      let data = try JSONSerialization.data(withJSONObject: ["version": 1, "jobs": jobs])
      try data.write(to: paths.live.appendingPathComponent("index.json"))
      var options = DisplayOptions()
      options.linger = linger
      return monitor.poll(now: now + t, enabled: [.live], toolsOnly: true, options: options)
    }
    let parent: Object = ["started_at": now - 20, "status": "done", "ended_at": now + 1, "title": "Real"]
    var kid: Object = ["started_at": now, "parent_id": "p", "status": "running"]
    let first = try poll(0, ["c": kid])
    kid["status"] = "done"
    kid["ended_at"] = now + 2
    let summary = try poll(2, ["c": kid])
    expect(summary.activity == first.activity && summary.hasWork, "Child starts one summary")
    let pair = ["p": parent, "c": kid]
    let late = try poll(4, pair)
    expect(late.activity == first.activity && late.cards.first?.title == "Real"
      && late.status.contains(tr("board.countdown", 3)), "Late parent updates without reopening or extending")
    let closed = try poll(7, pair)
    expect(!closed.hasWork && closed.activity.isEmpty, "Original group deadline is respected")
    _ = try poll(8, [:])
    let replay = try poll(9, pair, 30)
    expect(!replay.hasWork, "Missing index tick cannot replay closed group")
    let old: Object = ["started_at": now - 100, "status": "done"]
    let short: Object = ["started_at": now + 10, "ended_at": now + 11, "status": "done", "parent_id": "p"]
    let next = try poll(11, ["p": old, "c": short])
    expect(next.hasWork && !next.activity.isEmpty, "Short child under old finished root opens summary")
    let repeated = try poll(14, ["p": old, "c": short])
    expect(repeated.status.contains(tr("board.countdown", 2)), "Same child never resets linger")
    let newChild: Object = ["started_at": now + 14, "ended_at": now + 15, "status": "done",
      "parent_id": "p"]
    let renewed = try poll(15, ["p": old, "c": newChild])
    expect(renewed.cards.count == 1 && renewed.status.contains(tr("board.countdown", 5)),
      "A new child turn during linger gets a full countdown")
    let cleared = try poll(20, ["p": old, "c": newChild])
    expect(!cleared.hasWork && cleared.activity.isEmpty, "Child turn closes once")
    let running: Object = ["started_at": now + 21, "status": "running", "parent_id": "root"]
    let active = try poll(21, ["kid": running])
    let attached = try poll(22, ["root": old, "kid": running])
    expect(active.activity == attached.activity && attached.cards.first?.running == true,
      "Late parent of a running child keeps the same popup identity")
    let finalChild: Object = ["started_at": now + 21, "status": "done", "ended_at": now + 23,
      "parent_id": "root"]
    let last = try poll(23, ["root": old, "kid": finalChild])
    expect(last.activity == attached.activity && last.status.contains(tr("board.countdown", 5)),
      "End of active child gets full summary under stale parent")
    let hidden = try poll(28, ["kid": finalChild])
    expect(!hidden.hasWork, "Parent disappearance cannot prolong the summary")
    let returned = try poll(29, ["root": old, "kid": finalChild], 30)
    expect(!returned.hasWork && returned.activity.isEmpty, "Parent return cannot replay closed summary")
  }
}
