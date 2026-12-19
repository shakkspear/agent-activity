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

    try runClaudeFilter(temp)
    try runGeminiParent(temp)
  }

  static func runClaudeFilter(_ temp: URL) throws {
    let paths = Locations(home: temp.appendingPathComponent("claude-filter"), env: [:])
    let project = paths.claude.appendingPathComponent("project")
    try files.createDirectory(at: project, withIntermediateDirectories: true)
    let sid = UUID().uuidString
    let log = project.appendingPathComponent(sid + ".jsonl")
    let now = Date().timeIntervalSince1970 - 10
    let monitor = Monitor(paths)
    var data = Data()
    func tick(_ t: Double, _ event: Object) throws -> Snapshot {
      var row = event
      row["sessionId"] = sid
      row["timestamp"] = now + t
      data += try JSONSerialization.data(withJSONObject: row) + Data([10])
      try data.write(to: log)
      return monitor.poll(now: now + t, enabled: [.claude], toolsOnly: true, force: true)
    }
    let tool: Object = ["type": "assistant", "message": [
      "id": "m1", "usage": ["input_tokens": 7],
      "content": [["type": "tool_use", "id": "read", "name": "Read"]]]]
    let first = try tick(0, tool)
    expect(first.cards.first?.running == true, "Claude tool turn is visible")
    let summary = try tick(1, ["type": "assistant", "message": ["stop_reason": "end_turn"]])
    expect(summary.hasWork && summary.cards.first?.running == false,
      "Finished Claude tool turn enters summary")
    let chat = try tick(2, ["type": "user", "message": ["content": "A plain chat"]])
    expect(!chat.hasWork && chat.activity.isEmpty,
      "Claude tools-only hides plain chat during a previous summary")
    let reply = try tick(3, ["type": "assistant", "message": [
      "content": [["type": "text", "text": "Hello"]], "stop_reason": "end_turn"]])
    expect(!reply.hasWork, "Claude tools-only keeps the plain reply out of the summary")
    _ = try tick(4, ["type": "user", "message": ["content": "Next task"]])
    let next = try tick(5, tool)
    expect(next.cards.count == 1 && next.activity != first.activity,
      "A subsequent Claude tool call opens the new turn")

    let agents = project.appendingPathComponent(sid + "/subagents")
    try files.createDirectory(at: agents, withIntermediateDirectories: true)
    func agent(_ id: String, _ t: Double, running: Bool) throws {
      var message: Object = ["id": "reply", "usage": ["output_tokens": 3]]
      if !running { message["stop_reason"] = "end_turn" }
      let event: Object = ["type": "assistant", "agentId": id, "sessionId": sid,
        "timestamp": now + t, "message": message]
      try (JSONSerialization.data(withJSONObject: event) + Data([10]))
        .write(to: agents.appendingPathComponent("agent-\(id).jsonl"))
    }
    try agent("old", 5.5, running: false)
    let end = try tick(6, ["type": "assistant", "message": ["stop_reason": "end_turn"]])
    expect(end.cards.first?.tokens == tokenDisplay(10), "Claude includes finished child usage")
    let plain: Object = ["type": "user", "message": ["content": "Another plain chat"]]
    let ordinary = try tick(7, plain)
    expect(!ordinary.hasWork && ordinary.activity.isEmpty,
      "Finished Claude child from an earlier turn does not enable a plain chat")
    let fresh = Monitor(paths).poll(now: now + 7, enabled: [.claude], toolsOnly: true)
    expect(!fresh.hasWork, "Claude tools-only also ignores stale children on cold start")
    let again = try tick(8, tool)
    expect(again.cards.first?.tokens == tokenDisplay(10),
      "Filtering a chat preserves Claude cumulative tokens")
    try agent("active", 8.5, running: true)
    let active = try tick(9, plain)
    expect(active.cards.first?.running == true && active.cards.first?.tokens == tokenDisplay(13),
      "An active Claude child still keeps the new turn visible")
  }

  static func runGeminiParent(_ temp: URL) throws {
    let paths = Locations(home: temp.appendingPathComponent("gemini-parent"), env: [:])
    let chats = paths.gemini.appendingPathComponent("tmp/example/chats")
    let parent = "1234abcd-1111-4000-8000-000000000000"
    let collision = "1234abcd-2222-4000-8000-000000000000"
    let children = chats.appendingPathComponent(parent)
    try files.createDirectory(at: children, withIntermediateDirectories: true)
    let now = Date().timeIntervalSince1970 - 30
    func write(_ url: URL, _ id: String, _ title: String, _ t: Double, _ tokens: Int,
      running: Bool = false) throws {
      let messages: [Object] = [
        ["sessionId": id, "projectHash": "sample"],
        ["type": "user", "id": "q", "timestamp": t - 1, "content": title],
        ["type": "gemini", "id": "a", "timestamp": t, "content": running ? "" : "Finished",
          "tokens": ["total": tokens]],
      ]
      var data = Data()
      for m in messages { data += try JSONSerialization.data(withJSONObject: m) + Data([10]) }
      try data.write(to: url)
      try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: t)],
        ofItemAtPath: url.path)
    }
    let file = chats.appendingPathComponent("session-2025-01-02T08-00-1234abcd.jsonl")
    let alternate = chats.appendingPathComponent("session-2025-01-02T08-00-1-1234abcd.jsonl")
    let child = children.appendingPathComponent("worker.jsonl")
    try write(file, collision, "Wrong parent", now - 1500, 90)
    try write(child, "worker", "Worker", now, 3, running: true)
    let engine = Monitor(paths)
    func poll(_ t: Double) -> Snapshot {
      engine.poll(now: now + t, enabled: [.gemini], toolsOnly: true, force: true)
    }
    expect(poll(0).cards.first?.title == tr("task.parent"),
      "A short Gemini filename collision never supplies an unrelated parent")
    try write(alternate, parent, "Original Gemini task", now - 1200, 10)
    let found = poll(1)
    expect(found.cards.count == 1 && found.cards.first?.title == "Original Gemini task"
      && found.cards.first?.children.count == 1 && found.cards.first?.tokens == tokenDisplay(13),
      "A Gemini child restores its archived parent by full session ID")
    let fresh = Monitor(paths).poll(now: now + 1, enabled: [.gemini], toolsOnly: true)
    expect(fresh.cards.first?.title == "Original Gemini task" && fresh.cards.first?.running == true,
      "Cold start finds an old Gemini parent with a collision suffix")
    try write(child, "worker", "Worker", now + 2, 5)
    let finished = poll(2)
    expect(finished.cards.first?.tokens == tokenDisplay(15)
      && finished.cards.first?.running == false, "Gemini child summary retains both token counts")
    expect(!poll(7).hasWork, "Gemini child summary closes on schedule")
  }
}
