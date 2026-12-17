import Foundation

enum GeminiAdapter {
  /// Fold the official recorder's append-only operations before computing usage.
  static func read(_ records: [Object], into s: JobLiveState, modified: Double) {
    var order = [String]()
    var messages = [String: Object]()
    func patch(_ p: Object) {
      guard let id = p["id"] as? String, var msg = messages[id] else { return }
      if let content = p["content"] { msg["content"] = content }
      var tools = msg["toolCalls"] as? [Object] ?? []
      for change in p["toolCalls"] as? [Object] ?? [] {
        if let tid = change["id"] as? String,
          let i = tools.firstIndex(where: { $0["id"] as? String == tid }),
          let result = change["result"]
        {
          tools[i]["result"] = result
        }
      }
      msg["toolCalls"] = tools
      messages[id] = msg
    }
    func append(_ m: Object) {
      guard let id = m["id"] as? String else { return }
      if messages[id] != nil, !["user", "gemini", "error"].contains(m["type"] as? String ?? "") {
        return
      }
      if messages[id] == nil { order.append(id) }
      messages[id] = m
    }
    for e in records {
      let meta = (e["$set"] as? Object) ?? e
      if let id = meta["sessionId"] as? String { s.jobID = "gemini:" + id }
      if let list = e["messages"] as? [Object] {
        for m in list { append(m) }
      } else if let id = e["$rewindTo"] as? String {
        let i = order.firstIndex(of: id) ?? 0
        for key in order[i...] { messages.removeValue(forKey: key) }
        order.removeSubrange(i...)
      } else if let p = e["$patch"] as? Object {
        patch(p)
        for part in p["updates"] as? [Object] ?? [] { patch(part) }
        for k in p["removeIds"] as? [String] ?? [] {
          messages.removeValue(forKey: k)
          order.removeAll { $0 == k }
        }
        if let ids = p["orderIds"] as? [String] {
          let set = Set(ids)
          order = order.filter { !set.contains($0) } + ids.filter { messages[$0] != nil }
        }
      } else {
        append(e)
      }
    }
    for id in order {
      guard let m = messages[id] else { continue }
      let t = timestamp(m["timestamp"], modified)
      switch m["type"] as? String {
      case "user": s.begin(t, textContent(m["content"]))
      case "error":
        s.event(t)
        s.finish(.failed, t)
      case "gemini":
        s.event(t)
        s.model = m["model"] as? String ?? s.model
        if let n = number((m["tokens"] as? Object)?["total"]) { s.usage[id] = n }
        let tools = m["toolCalls"] as? [Object] ?? []
        for tool in tools {
          let state = (tool["status"] as? String ?? "").lowercased()
          s.tool(
            tool["id"] as? String ?? id, tool["name"] as? String ?? "", tool["args"],
            timestamp(tool["timestamp"], t),
            done: ["success", "error", "cancelled"].contains(state),
            failed: ["error", "cancelled"].contains(state))
        }
        if tools.isEmpty && !textContent(m["content"]).isEmpty {
          s.flow.narrate("flow.reply", id: id, time: t, seconds: nil, tokens: nil, done: true)
          s.finish(.done, t)
        } else {
          s.status = .running
          s.endedAt = nil
        }
      default: break
      }
    }
  }
}

enum AntigravityAdapter {
  static func read(_ e: Object, into s: JobLiveState, at t: Double) {
    guard let index = e["step_index"] as? Int else { return }
    let id = String(index)
    switch e["type"] as? String {
    case "USER_INPUT":
      let raw = textContent(e["content"])
      let title =
        raw.components(separatedBy: "<USER_REQUEST>").last?.components(
          separatedBy: "</USER_REQUEST>"
        ).first ?? raw
      s.begin(t, title.trimmingCharacters(in: .whitespacesAndNewlines))
    case "GENERIC":
      let content = e["content"] as? String ?? ""
      if let task = matches(
        #"Tool is running as a background task with task id:\s*([a-zA-Z0-9_/-]+)"#, content,
        group: 1
      ).first {
        s.backgroundTasks.insert(task)
        s.status = .running
        s.endedAt = nil
        s.event(t)
      }
      if content.contains("Created the following subagent:"),
        let cid = matches(#""conversationId"\s*:\s*"([a-fA-F0-9-]{36})""#, content, group: 1).first,
        UUID(uuidString: cid) != nil
      {
        s.claims["agy:" + cid] = tr("sub.child")
      }
    case "SYSTEM_MESSAGE":
      let content = textContent(e["content"])
      if let task = matches(#"Task id "([^"]+)" finished with result:"#, content, group: 1).first {
        s.backgroundTasks.remove(task)
        s.event(t)
      }
    case "ERROR_MESSAGE":
      if s.status == .running { s.finish(.failed, t) }
    case "PLANNER_RESPONSE":
      s.event(t)
      s.model = e["model"] as? String ?? s.model
      if let input = number(e["input_tokens"]), let output = number(e["output_tokens"]) {
        s.usage[id] = input + output
      }
      if e["status"] as? String == "CANCELED" {
        s.finish(.failed, t)
        return
      }
      let tools = e["tool_calls"] as? [Object] ?? []
      for (i, tool) in tools.enumerated() {
        var args = tool["args"]
        if let raw = args as? String {
          args = try? JSONSerialization.jsonObject(with: Data(raw.utf8))
        }
        s.tool(id + "-" + String(i), tool["name"] as? String ?? "", args, t)
      }
      if !tools.isEmpty {
        s.status = .running
        s.endedAt = nil
      } else if e["status"] as? String == "DONE", !textContent(e["content"]).isEmpty {
        s.flow.narrate("flow.reply", id: id, time: t, seconds: nil, tokens: nil, done: true)
        if s.backgroundTasks.isEmpty { s.finish(.done, t) }
      }
    default: break
    }
    if e["status"] as? String == "ERROR" { s.finish(.failed, t) }
  }
}
