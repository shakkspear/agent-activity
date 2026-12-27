// Standalone runner because test.sh compiles an explicit list of test files.
// mkdir -p build && swiftc -D APP_TEST -D ENGINE_TEST -swift-version 5 -target "$(uname -m)-apple-macos26.0" Sources/*.swift Tests/EngineTests.swift -o build/engine-tests
// ACTIVITY_RESOURCES="$PWD/Resources" build/engine-tests -AppleLanguages '(en)'
#if ENGINE_TEST
import Foundation

@main
enum EngineTests {
  static var failures = 0
  static var checks = 0

  static func check(_ ok: Bool, _ description: String) {
    checks += 1
    if !ok { failures += 1 }
    print(ok ? "PASS" : "FAIL", description)
  }

  static func main() throws {
    codexUsage()
    codexFailure()
    try claudeInterruptions()
    claudeCompactSummary()
    claudeWake()
    try codexFork()
    try codexPartialClock()
    print("\(checks) checks, \(failures) failures")
    if failures != 0 { exit(1) }
  }

  static func codexUsage() {
    let s = JobLiveState("codex:sample", .codex, 1)
    func count(_ n: Int) {
      CodexAdapter.read(["type": "event_msg", "payload": [
        "type": "token_count", "info": ["total_token_usage": ["total_tokens": n]],
      ]], into: s, at: 2)
    }
    count(10)
    check(s.reportedTokens == 10, "Legacy Codex usage works without thread records")
    CodexAdapter.read(["type": "token_usage_record", "payload": [
      "thread_id": "sample", "thread_token_usage": ["total_tokens": 70],
    ]], into: s, at: 3)
    count(50)
    check(s.reportedTokens == 70, "Lower token_count cannot undo cumulative thread usage")
    count(80)
    check(s.reportedTokens == 80, "A newer higher usage snapshot still advances the counter")
  }

  static func codexFailure() {
    let s = JobLiveState("codex:sample", .codex, 1)
    s.begin(1)
    CodexAdapter.read(["type": "event_msg", "payload": [
      "type": "task_complete", "error": ["message": "Sample", "codex_error_info": "test"],
    ]], into: s, at: 3)
    check(Card(s, 4).failed && s.endedAt == 3, "Codex completion with an error is a failure")
    s.begin(5)
    CodexAdapter.read(["type": "event_msg", "payload": [
      "type": "task_complete", "error": NSNull(),
    ]], into: s, at: 7)
    check(s.status == .done, "A null error on the next turn still means success")
  }

  static func claudeInterruptions() throws {
    let sid = UUID().uuidString
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent(sid)
    let paths = Locations(home: home, env: [:])
    let project = paths.claude.appendingPathComponent("example")
    let agents = project.appendingPathComponent(sid + "/subagents")
    try files.createDirectory(at: agents, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: home) }
    let start = Date().timeIntervalSince1970 - 60
    let tool: Object = ["type": "assistant", "sessionId": sid, "timestamp": start,
      "message": ["content": [["type": "tool_use", "name": "Read", "id": "x"]]]]
    let done: Object = ["type": "assistant", "sessionId": sid, "timestamp": start + 2,
      "message": ["stop_reason": "end_turn"]]
    func line(_ e: Object) throws -> Data { try JSONSerialization.data(withJSONObject: e) + Data([10]) }
    try (line(tool) + line(done)).write(to: project.appendingPathComponent(sid + ".jsonl"))
    let url = agents.appendingPathComponent("agent-kid.jsonl")
    try line(tool).write(to: url)
    let m = Monitor(paths)
    func tick(_ t: Double) -> Snapshot {
      m.poll(now: start + t, enabled: [.claude], toolsOnly: true)
    }
    check(tick(3).cards.first?.running == true, "Claude child outlives the finished root")
    let interruption: Object = ["type": "user", "sessionId": sid, "rowSource": "harness",
      "interruptedBySystem": true, "timestamp": start + 4,
      "message": ["content": [["type": "text", "text": "[Request interrupted by user]"]]]]
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: line(interruption))
    try handle.close()
    let card = tick(6).cards.first
    check(card?.running == false && card?.children.first?.status == .failed
      && card?.elapsed == formatElapsed(4), "Interrupted Claude child stops the group clock")
    check(!tick(9).hasWork, "Interruption ends the summary without waiting for silence")
    for key in ["interruptedByCancel", "interruptedMessageId"] {
      let job = JobLiveState("claude:" + sid, .claude, start)
      ClaudeAdapter.read(tool, into: job, at: start)
      var event = interruption
      event["interruptedBySystem"] = nil
      event[key] = key == "interruptedMessageId" ? "msg" as Any : true
      ClaudeAdapter.read(event, into: job, at: start + 3)
      check(job.status == .failed && job.toolSeen && job.startedAt == start,
        "Claude \(key) terminates the original tool turn")
      ClaudeAdapter.read(["sessionId": sid, "type": "user", "message": event["message"]!],
        into: job, at: start + 4)
      check(job.status == .running && job.startedAt == start + 4,
        "Matching text in a real user prompt starts a new turn")
    }
  }

  static func claudeCompactSummary() {
    let job = JobLiveState("claude:sample", .claude, 1)
    job.begin(1)
    job.tool("x", "Read", nil, 2)
    let summary: Object = ["type": "user", "sessionId": "sample", "isCompactSummary": true,
      "message": ["content": "Synthetic history"]]
    ClaudeAdapter.read(summary, into: job, at: 3)
    check(job.startedAt == 1 && job.toolSeen && job.turn == 1,
      "Claude compaction preserves the running tool turn")
    job.finish(.done, 4)
    ClaudeAdapter.read(summary, into: job, at: 5)
    check(job.status == .done && job.endedAt == 4 && job.turn == 1,
      "Claude compaction cannot reopen a finished task")
  }

  /// Peer messages and task notices are meta rows. They start a turn only when Claude answers.
  static func claudeWake() {
    let job = JobLiveState("claude:sample", .claude, 1)
    func read(_ type: String, _ t: Double, _ message: Object, _ extra: Object = [:]) {
      var row: Object = ["type": type, "sessionId": "sample", "message": message]
      row.merge(extra) { $1 }
      ClaudeAdapter.read(row, into: job, at: t)
    }
    let meta: Object = ["isMeta": true, "promptSource": "system"]
    let tool: Object = ["content": [["type": "tool_use", "name": "Read", "id": "x"]]]
    let end: Object = ["stop_reason": "end_turn"]
    read("user", 1, ["content": "Sample task"])
    read("assistant", 2, tool)
    read("user", 3, ["content": "Queued notice"], meta)
    read("assistant", 4, tool)
    check(job.startedAt == 1 && job.turn == 1, "A notice during a running turn keeps its clock")
    read("assistant", 10, end)
    read("user", 100, ["content": "Reminder"], meta)
    check(job.status == .done && job.endedAt == 10, "An unanswered notice leaves the job finished")
    read("user", 5000, ["content": "Peer message"], meta)
    read("assistant", 5002, end)
    check(job.status == .done && job.startedAt == 5000 && !job.toolSeen,
      "A text answer to a peer is a short plain turn")
    read("user", 9000, ["content": "Peer message"], meta)
    read("assistant", 9003, tool)
    check(job.status == .running && job.elapsedSeconds(now: 9010) == 10
      && job.briefTitle == "Sample task", "A peer message starts the clock of the turn it wakes")
    read("assistant", 9020, end)
    read("user", 12000, ["content": "Synthetic history"], ["isCompactSummary": true])
    check(job.status == .done && job.endedAt == 9020, "Idle compaction leaves the job finished")
    read("assistant", 15000, tool)
    check(job.status == .running && job.startedAt == 15000,
      "Work resumed after idle compaction starts a new clock")
  }

  static func codexFork() throws {
    let files = FileManager.default
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: url) }
    let f = SourceFile(url: url, format: .codex, key: "codex:kid", parent: "")
    let cursor = Cursor(f, 1)
    let history = """
      {"type":"session_meta","payload":{"id":"kid","parent_thread_id":"root","agent_path":"/root/kid","subagent_history_start_ordinal":6}}
      {"type":"session_meta","payload":{"id":"root"}}
      {"type":"event_msg","payload":{"type":"task_started"}}
      {"type":"response_item","payload":{"type":"message","role":"user","content":"Parent task"}}
      {"type":"response_item","payload":{"type":"function_call","call_id":"p","name":"Read"}}
      {"type":"event_msg","payload":{"type":"turn_aborted"}}
      """ + "\n"
    let own = """
      {"type":"event_msg","payload":{"type":"thread_settings_applied","thread_id":"kid"}}
      {"type":"event_msg","payload":{"type":"task_started"}}
      {"type":"response_item","payload":{"type":"agent_message","recipient":"/root/other","content":[{"type":"input_text","text":"Other task"}]}}
      {"type":"response_item","payload":{"type":"agent_message","recipient":"/root/kid","content":[{"type":"input_text","text":"Child task"}]}}
      """ + "\n"
    try Data(history.utf8).write(to: url)
    cursor.read()
    check(!cursor.session.meaningful, "A copied turn is not a failed child before dispatch")
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(own.utf8))
    try handle.close()
    cursor.read()
    let child = cursor.session
    check(child.briefTitle == "Child task" && child.turn == 1 && child.flow.rows.isEmpty,
      "Codex child displays its own assignment and no inherited tools")
    var big = Data(history.prefix(while: { !$0.isNewline }).utf8)
    big.append(Data("\n{}\n{}\n{}\n{}\n".utf8))
    big.append(Data(repeating: 32, count: 9 * 1024 * 1024))
    big.append(Data(("{}\n" + own).utf8))
    try big.write(to: url, options: .atomic)
    cursor.read()
    check(cursor.session.partial && cursor.session.briefTitle == "Child task"
      && cursor.session.status == .running, "A bounded read still recognizes child assignments")

    // The current recorder can put the first assignment just beyond 256 KiB.
    var fork = Data(history.prefix(while: { !$0.isNewline }).utf8)
    fork.append(Data("\n{}\n{}\n{}\n{}\n".utf8))
    fork.append(Data(repeating: 32, count: 300 * 1024))
    fork.append(Data(("{}\n" + own).utf8))
    fork.append(Data(repeating: 32, count: 9 * 1024 * 1024))
    let followUp = """
      {"type":"response_item","payload":{"type":"agent_message","recipient":"/root/kid","content":[{"type":"input_text","text":"Follow-up"}]}}
      """
    fork.append(Data(("{}\n" + followUp + "\n").utf8))
    try fork.write(to: url, options: .atomic)
    cursor.read()
    check(cursor.session.partial && cursor.session.briefTitle == "Child task",
      "Large fork keeps the original assignment instead of a later message")
  }

  static func codexPartialClock() throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let paths = Locations(home: home, env: [:])
    let day = paths.codex.appendingPathComponent("2026/01/01")
    try files.createDirectory(at: day, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: home) }
    let url = day.appendingPathComponent("rollout-large.jsonl")
    let t = Int(Date().timeIntervalSince1970) - 30
    func event(_ kind: String, _ when: Int, extra: String = "") -> Data {
      Data("{\"timestamp\":\(when),\"type\":\"event_msg\",\"payload\":{\"type\":\"\(kind)\"\(extra)}}\n".utf8)
    }
    var bytes = event("task_started", t - 2000)
    bytes.append(Data(repeating: 32, count: 1024 * 1024))
    bytes.append(event("task_complete", t - 1900))
    bytes.append(event("task_started", t - 645))
    bytes.append(Data(repeating: 32, count: 8 * 1024 * 1024))
    bytes.append(Data("{}\n".utf8))
    bytes.append(event("token_count", t - 1))
    try bytes.write(to: url)
    let monitor = Monitor(paths)
    func read(_ offset: Int) -> Snapshot {
      monitor.poll(now: Double(t + offset), enabled: [.codex], toolsOnly: true)
    }
    let live = read(-1)
    check(live.cards.first?.running == true, "The tail contains a complete live usage event")
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: event("task_complete", t, extra: ",\"duration_ms\":645200"))
    let done = read(1)
    check(done.cards.first?.elapsed == formatElapsed(645) && done.activity == live.activity,
      "Large Codex log uses the actual turn duration without announcing a new task")
    try handle.write(contentsOf: event("task_started", t + 2))
    check(read(4).cards.first?.elapsed == formatElapsed(2), "New turn clears the duration correction")
  }
}
#endif
