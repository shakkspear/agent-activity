import Foundation

enum CodexAdapter {
  static func read(_ e: Object, into s: JobLiveState, at t: Double) {
    guard let p = e["payload"] as? Object else { return }
    let type = e["type"] as? String
    let kind = p["type"] as? String
    switch type {
    case "session_meta":
      // Forked transcripts include the ancestor's metadata after their own header.
      if let id = p["id"] as? String {
        guard !s.hasSessionMeta || s.jobID == "codex:" + id else { return }
        s.jobID = "codex:" + id
        s.hasSessionMeta = true
      }
      s.cwd = p["cwd"] as? String ?? s.cwd
      let sub = ((p["source"] as? Object)?["subagent"] as? Object)?["thread_spawn"] as? Object
      if let parent = (p["parent_thread_id"] ?? sub?["parent_thread_id"]) as? String {
        s.parent = "codex:" + parent
        s.codexAgentPath = p["agent_path"] as? String ?? ""
        // The child's own header occupies ordinal zero, followed by copied parent records.
        if let first = number(p["subagent_history_start_ordinal"]), first > 0 {
          s.codexHistoryRemaining = first - 1
        }
      }
      s.nickname = p["agent_nickname"] as? String ?? ""
    case "token_usage_record":
      if let total = number((p["thread_token_usage"] as? Object)?["total_tokens"]) {
        s.total = total
      }
      s.model = p["model"] as? String ?? s.model
      if s.meaningful { s.event(t) }
    case "turn_context":
      s.model = p["model"] as? String ?? s.model
      s.effort = p["effort"] as? String ?? s.effort
    case "event_msg":
      if s.meaningful { s.event(t) }
      switch kind {
      case "task_started", "turn_started": s.begin(t)
      case "user_message":
        if s.turn == 0 || s.status != .running { s.begin(t) }
        if s.briefTitle.isEmpty {
          s.briefTitle = singleLineTrim(p["message"] as? String, limit: 110)
        }
      case "task_complete", "turn_complete":
        s.event(t)
        let failed = p["error"] != nil && !(p["error"] is NSNull)
        s.finish(failed ? .failed : .done, t, durationMS: number(p["duration_ms"]))
      case "turn_aborted", "error":
        s.event(t)
        s.finish(.failed, t, durationMS: number(p["duration_ms"]))
      case "token_count":
        let u = (p["info"] as? Object)?["total_token_usage"] as? Object
        // After compaction this snapshot can trail the cumulative thread record.
        if let total = number(u?["total_tokens"]) { s.total = max(s.total ?? 0, total) }
      default: break
      }
      s.flow.codex(e, time: t)
    case "response_item":
      if kind == "agent_message", s.briefTitle.isEmpty, !s.codexAgentPath.isEmpty,
        p["recipient"] as? String == s.codexAgentPath, let parts = p["content"] as? [Object]
      {
        let inputs = parts.filter { $0["type"] as? String == "input_text" }
        s.briefTitle = singleLineTrim(textContent(inputs), limit: 110)
      }
      if kind == "message", p["role"] as? String == "user", s.briefTitle.isEmpty {
        let title = textContent(p["content"])
        if !title.hasPrefix("<") && !title.hasPrefix("# AGENTS.md") {
          s.briefTitle = singleLineTrim(title, limit: 110)
        }
      }
      if ["function_call", "custom_tool_call", "web_search_call"].contains(kind ?? "") {
        s.toolSeen = true
      }
      if ["function_call", "custom_tool_call"].contains(kind ?? ""), let name = p["name"] as? String
      {
        let raw = (p["arguments"] ?? p["input"]) as? String ?? ""
        if let args = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? Object {
          s.recordImage(tool: name, args: args)
        } else if name == "exec" || name == "functions.exec" {
          for (tool, args) in calls(raw) {
            if let args = args as? Object { s.recordImage(tool: tool, args: args) }
          }
        }
      }
      s.event(t)
      s.flow.codex(e, time: t)
    default: break
    }
  }
}
