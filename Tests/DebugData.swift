import Foundation

extension AdapterTests {
  static func runDebugData(_ temp: URL) throws {
    let root = temp.appendingPathComponent("data")
    let paths = Locations(home: root, env: [:])
    func directory(_ url: URL) throws {
      try files.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func append(_ text: String, to url: URL) throws {
      let h = try FileHandle(forWritingTo: url)
      defer { try? h.close() }
      try h.seekToEnd()
      try h.write(contentsOf: Data(text.utf8))
    }
    // FSEvents requires a local filesystem and a running event service.
    if CommandLine.arguments.contains("--watch") {
      let watched = root.appendingPathComponent("watched")
      let staged = root.appendingPathComponent("staged")
      try directory(watched)
      try directory(staged)
      try Data("{}\n".utf8).write(to: staged.appendingPathComponent("session.jsonl"))
      let changes = DirectoryChanges([watched.resolvingSymlinksInPath()])
      expect(changes.isWatching, "Directory event stream starts")
      try files.moveItem(at: staged, to: watched.appendingPathComponent("incoming"))
      var detected = false
      for _ in 0..<50 {
        if changes.needsScan(known: []) {
          detected = true
          break
        }
        Thread.sleep(forTimeInterval: 0.1)
      }
      expect(detected, "Moving a populated folder triggers rediscovery")
    }
    let now = Date().timeIntervalSince1970
    let day = paths.codex.appendingPathComponent("2025/01/02")
    try directory(day)
    let meta = #"{"type":"session_meta","payload":{"id":"root"}}"# + "\n"
    let start = #"{"type":"event_msg","payload":{"type":"task_started"}}"# + "\n"
    let child =
      #"{"type":"session_meta","payload":{"id":"kid","parent_thread_id":"root","agent_nickname":"Scout"}}"#
      + "\n"
    let usage =
      #"{"type":"token_usage_record","payload":{"thread_token_usage":{"total_tokens":7}}}"# + "\n"
    let url = day.appendingPathComponent("rollout-kid.jsonl")
    try Data((child + meta + start + usage).utf8).write(to: url)
    try Data((meta + start + usage).utf8).write(
      to: day.appendingPathComponent("rollout-root.jsonl"))
    let c = Cursor(SourceFile(url: url, format: .codex, key: "sample", parent: ""), now)
    c.read()
    expect(
      c.session.jobID == "codex:kid" && c.session.parent == "codex:root"
        && c.session.nickname == "Scout", "Fork retains child identity across inherited metadata")
    let cards = Monitor(paths).poll(now: now, enabled: [.codex], toolsOnly: true).cards
    expect(
      cards.count == 1 && cards.first?.children.count == 1
        && cards.first?.tokens == tokenDisplay(14), "Fork counts parent and child once")
    let h = try FileHandle(forWritingTo: url)
    try h.truncate(atOffset: 0)
    try h.write(contentsOf: Data((start + String(repeating: " ", count: 512) + "\n").utf8))
    try h.close()
    c.read()
    expect(
      c.session.reportedTokens == nil && c.session.parent.isEmpty && c.session.meaningful,
      "Truncate and regrow beyond cursor discards previous identity and tokens")
    try append(String(repeating: "x", count: 9 * 1024 * 1024) + "\n" + usage, to: url)
    c.read()
    expect(
      c.session.partial && c.session.reportedTokens == 7, "Oversized append resumes at newline")

    let large = day.appendingPathComponent("rollout-large.jsonl")
    var bytes = Data(repeating: 32, count: 256 * 1024 - meta.utf8.count)
    bytes.append(Data(meta.utf8))
    bytes.append(Data(repeating: 32, count: 9 * 1024 * 1024))
    bytes.append(Data(("\n" + start).utf8))
    try bytes.write(to: large)
    let big = Cursor(SourceFile(url: large, format: .codex, key: "fallback", parent: ""), now)
    big.read()
    expect(
      big.session.jobID == "codex:root" && big.session.partial && big.session.meaningful,
      "Large transcript preserves metadata ending at the header boundary")

    let sid = UUID().uuidString
    let folder = paths.claude.appendingPathComponent("sample/\(sid)/subagents/group")
    try directory(folder)
    let sub = folder.appendingPathComponent("agent-scout.jsonl")
    let line = #"{"type":"user","sessionId":"\#(sid)","message":{"content":"Check"}}"#
    try Data(
      (line + "\n"
        + #"{"type":"assistant","sessionId":"\#(sid)","message":{"id":"x","usage":{"input_tokens":5},"stop_reason":"end_turn"}"#)
        .utf8
    ).write(to: sub)
    guard let source = paths.files([.claude]).first(where: { $0.key == "claude:" + sid + "/scout" })
    else { throw CocoaError(.fileNoSuchFile) }
    let cc = Cursor(source, now)
    cc.read()
    expect(
      cc.session.parent == "claude:" + sid && cc.session.status == .running,
      "Nested Claude child defers partial reply")
    try append("}\n" + #"{"type":"future","sessionId":"\#(sid)"}"# + "\n", to: sub)
    cc.read()
    expect(
      cc.session.status == .done && cc.session.reportedTokens == 5,
      "Claude completes split reply and ignores unknown event")
    try Data((line + "\n").utf8).write(to: sub, options: .atomic)
    cc.read()
    expect(
      cc.session.status == .running && cc.session.reportedTokens == nil,
      "Claude rotation resets usage")

    let chat = paths.gemini.appendingPathComponent("tmp/example/chats")
    try directory(chat)
    let g = chat.appendingPathComponent("session-demo.jsonl")
    let question = #"{"type":"user","id":"q","content":"Example"}"# + "\n"
    let answer = #"{"type":"gemini","id":"a","content":"Answer","tokens":{"total":8}}"#
    try Data((question + answer).utf8).write(to: g)
    guard let gemini = paths.files([.gemini]).first(where: { $0.key == "gemini:session-demo" })
    else { throw CocoaError(.fileNoSuchFile) }
    let gc = Cursor(gemini, now)
    gc.read()
    expect(
      gc.session.status == .running && gc.session.reportedTokens == nil,
      "Gemini waits for newline before accepting a reply")
    try append("\n", to: g)
    gc.read()
    expect(
      gc.session.status == .done && gc.session.reportedTokens == 8, "Gemini commits full reply")
    try append(#"{"type":"future","id":"a"}"# + "\n", to: g)
    gc.read()
    expect(
      gc.session.status == .done && gc.session.reportedTokens == 8,
      "Unknown Gemini operation cannot replace a reply")
    for event: Object in [
      ["type": "PLANNER_RESPONSE", "status": "CANCELED", "step_index": 1],
      ["type": "ERROR_MESSAGE", "status": "DONE", "step_index": 2],
    ] {
      let job = JobLiveState("example", .gemini, now)
      job.begin(now)
      AntigravityAdapter.read(event, into: job, at: now + 1)
      expect(
        job.status == .failed && job.endedAt == now + 1,
        "Antigravity ends on " + (event["type"] as! String))
    }
    try directory(paths.live)
    let index = paths.live.appendingPathComponent("index.json")
    func publish(_ jobs: Object, version: Any = 1) throws {
      try JSONSerialization.data(withJSONObject: ["version": version, "jobs": jobs]).write(
        to: index, options: .atomic)
    }
    let valid: Object = ["status": "running", "started_at": now, "tokens": true]
    try publish(["good": valid, "bad": "broken"])
    expect(
      ProtocolAdapter.load(paths.live, now: now).count == 1, "Invalid job leaves valid siblings")
    try publish(["good": valid], version: true)
    expect(ProtocolAdapter.load(paths.live, now: now).isEmpty, "Boolean is not a protocol version")
    try publish(["good": valid])
    expect(
      ProtocolAdapter.load(paths.live, now: now).first?.reportedTokens == nil,
      "Boolean is not a token count")
    try publish([
      "bad\n": valid, "time": ["started_at": true, "status": "running", "last_event_at": now],
    ])
    expect(
      ProtocolAdapter.load(paths.live, now: now).isEmpty,
      "Protocol rejects newline IDs and boolean start times")
    try publish(["good": valid])
    let stream = paths.live.appendingPathComponent("good.ndjson")
    let action = #"{"action":"Read","id":"x"}"# + "\n"
    var tail = Data("ignored\n".utf8)
    tail.append(Data(action.utf8))
    tail.append(Data(repeating: 32, count: 524288 - action.utf8.count))
    try tail.write(to: stream)
    expect(
      ProtocolAdapter.load(paths.live, now: now).first?.flow.rows.first?.verb == "Read",
      "Protocol keeps complete action at tail boundary")
    try Data(
      (String(repeating: "x", count: 530000) + "\n" + action + #"{"action":"Write","id":"x"}"#).utf8
    ).write(to: stream, options: .atomic)
    expect(
      ProtocolAdapter.load(paths.live, now: now).first?.flow.rows.first?.verb == "Read",
      "Protocol defers unfinished line after oversized action")
    try append("\n", to: stream)
    expect(
      ProtocolAdapter.load(paths.live, now: now).first?.flow.rows.first?.verb == "Write",
      "Protocol updates existing action after newline")
    try Data("{}\n".utf8).write(to: stream)
    expect(
      ProtocolAdapter.load(paths.live, now: now).first?.flow.rows.isEmpty == true,
      "Protocol forgets truncated actions")
    let old: Object = ["started_at": now - 1000, "status": "done", "tokens": 40, "title": "Parent"]
    let active: Object = ["started_at": now, "status": "running", "parent_id": "old", "tokens": 2]
    try publish(["old": old, "child": active, "unrelated": old])
    let snapshot = Monitor(paths).poll(now: now, enabled: [.live], toolsOnly: true)
    expect(
      snapshot.cards.count == 1 && snapshot.cards.first?.title == "Parent"
        && snapshot.cards.first?.tokens == tokenDisplay(42),
      "Active child retains old protocol parent")
    let outside = root.appendingPathComponent("outside.png")
    try Data([1]).write(to: outside)
    try files.createSymbolicLink(
      at: paths.live.appendingPathComponent("escape.png"),
      withDestinationURL: outside)
    expect(localFile(paths.live, "escape.png") == nil, "Thumbnail symlink cannot escape live root")
  }
}
