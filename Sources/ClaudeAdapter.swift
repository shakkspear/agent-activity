import Foundation

enum ClaudeAdapter {
  static func read(_ e: Object, into s: JobLiveState, at t: Double) {
    guard let sid = e["sessionId"] as? String else { return }
    s.cwd = e["cwd"] as? String ?? s.cwd
    let parent = "claude:" + sid
    if let aid = e["agentId"] as? String {
      s.jobID = parent + "/" + aid
      s.parent = parent
    }
    let msg = e["message"] as? Object ?? [:]
    let content = msg["content"] as? [Object] ?? []
    switch e["type"] as? String {
    case "user":
      // Claude writes cancellation markers as synthetic user messages.
      if e["rowSource"] as? String == "harness",
        e["interruptedBySystem"] as? Bool == true || e["interruptedByCancel"] as? Bool == true
          || e["interruptedMessageId"] is String
      {
        s.event(t)
        s.finish(.failed, t)
        return
      }
      let results = content.filter { $0["type"] as? String == "tool_result" }
      if results.isEmpty {
        let finished = s.status == .done || s.status == .failed
        // Peer messages and task notices wake a finished session without a user prompt. Reminders
        // look the same but get no answer, so only remember when the next turn may have begun.
        if e["isMeta"] as? Bool == true {
          if finished { s.wake = .at(t) }
          return
        }
        if e["isCompactSummary"] as? Bool == true {
          if finished, s.wake == nil { s.wake = .nextEvent }
          return
        }
        let title = textContent(msg["content"])
        guard !title.isEmpty else { return }
        s.begin(t, title)
        s.toolSeen = false
      } else {
        s.event(t)
        for r in results {
          s.result(
            r["tool_use_id"] as? String ?? "", r["content"], t,
            failed: r["is_error"] as? Bool == true)
        }
      }
    case "assistant":
      if let wake = s.wake, s.status == .done || s.status == .failed {
        if case .at(let start) = wake { s.begin(start) } else { s.begin(t) }
        s.toolSeen = false
      }
      s.event(t)
      s.model = msg["model"] as? String ?? s.model
      s.effort = e["perTurnEffort"] as? String ?? e["effort"] as? String ?? s.effort
      if let id = msg["id"] as? String, let u = msg["usage"] as? Object {
        let values = [
          "input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens", "output_tokens",
        ].compactMap { number(u[$0]) }
        if !values.isEmpty { s.usage[id] = max(s.usage[id] ?? 0, values.reduce(0, +)) }
      }
      for block in content {
        let id = block["id"] as? String ?? msg["id"] as? String ?? s.flow.unique()
        switch block["type"] as? String {
        case "tool_use":
          s.status = .running
          s.endedAt = nil
          s.tool(id, block["name"] as? String ?? "", block["input"], t)
        case "thinking":
          s.flow.narrate("flow.think", id: id, time: t, seconds: nil, tokens: nil, done: true)
        case "text":
          s.flow.narrate("flow.reply", id: id, time: t, seconds: nil, tokens: nil, done: true)
        default: break
        }
      }
      if e["isApiErrorMessage"] as? Bool == true {
        s.finish(.failed, t)
      } else if ["end_turn", "stop_sequence", "max_tokens"].contains(
        msg["stop_reason"] as? String ?? "")
      {
        s.finish(.done, t)
      }
    case "system" where e["subtype"] as? String == "turn_duration" && s.meaningful:
      if s.status != .failed { s.finish(.done, t) }
    default: break
    }
  }
}
