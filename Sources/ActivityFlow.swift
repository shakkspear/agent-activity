import Foundation

func durationLabel(_ seconds: Double) -> String {
  if seconds < 0.1 { return seconds < 0.001 ? "<1ms" : String(format: "%.0fms", seconds * 1000) }
  return String(format: "%.1fs", seconds)
}

struct FlowLine: Identifiable, Equatable {
  var id: String
  var verb: String
  var object = ""
  var metrics = ""
  var time: Double?
  var seconds: Double?
  var done = false
  var failed = false
  var text: String {
    [verb, object, metrics, seconds.map(durationLabel) ?? ""].filter { !$0.isEmpty }.joined(
      separator: " · ")
  }
}
private func pick(_ d: [String: Any], _ keys: [String]) -> String {
  for k in keys { if let v = d[k] as? String, !v.isEmpty { return v } }
  return ""
}
private func webObject(_ raw: String) -> String {
  if let u = URLComponents(string: raw), let h = u.host { return h + u.percentEncodedPath }
  return raw.components(separatedBy: "?")[0]
}
private func safeCommand(_ text: String) -> String {
  let patterns = [
    #"(?i)(?:authorization|bearer|--password|--token|api[_-]?key|password\s*=|passwd\s*=|secret\s*=|access_token|verification_code)"#,
    #"(?i)(?:\.fill\(|keystroke|--data(?:-raw)?\s|\.value\s*=)"#,
  ]
  if patterns.contains(where: { text.range(of: $0, options: .regularExpression) != nil }) {
    return "••••"
  }
  return text
}
func toolRow(_ name: String, _ value: Any?, _ id: String, _ time: Double?) -> FlowLine {
  let d = value as? [String: Any] ?? [:]
  let n = name.components(separatedBy: ".").last?.lowercased() ?? name
  let path = pick(
    d, ["AbsolutePath", "TargetFile", "Path", "path", "file_path", "SearchPath", "DirectoryPath"])
  var row = FlowLine(id: id, verb: tr("flow.call"), object: name, time: time)
  func set(_ key: String, _ object: String) {
    row.verb = tr(key)
    row.object = object
  }
  if ["exec_command", "run_command", "run_shell_command", "bash"].contains(n) {
    let cmd = pick(d, ["cmd", "CommandLine", "command"])
    let words = cmd.split(separator: " ")
    if words.count == 2, words.first == "cat", !cmd.contains("\n"), !cmd.contains("$") {
      set("flow.read", String(words[1]))
    } else if words.first == "rg" && !cmd.contains("|") && !cmd.contains("&&")
      && !cmd.contains("\n")
    {
      set("flow.search", safeCommand(cmd))
    } else {
      set("flow.exec", safeCommand(cmd))
    }
  } else if n == "apply_patch", let patch = value as? String {
    let files = matches(#"\*\*\* (?:Add|Update|Delete) File: ([^\n]+)"#, patch, group: 1)
    set("flow.edit", files.joined(separator: ", "))
    let lines = patch.split(separator: "\n")
    let plus = lines.filter { $0.hasPrefix("+") }.count
    let minus = lines.filter { $0.hasPrefix("-") }.count
    if plus + minus > 0 { row.metrics = "+\(plus) −\(minus)" }
  } else if ["read", "view_file", "read_file", "view_file_outline", "view_code_item"].contains(n) {
    set("flow.read", path)
  } else if [
    "edit", "replace", "edit_file", "replace_file_content", "multi_replace_file_content",
    "sed_file", "notebook_edit",
  ].contains(n) {
    set("flow.edit", path)
  } else if ["write", "write_file", "write_to_file"].contains(n) {
    set("flow.write", path)
  } else if ["grep", "glob", "grep_search", "find_by_name"].contains(n) {
    set("flow.search", pick(d, ["Query", "query", "Pattern", "pattern"]))
  } else if ["agent", "task", "spawn_agent", "invoke_subagent", "browser_subagent"].contains(n) {
    set("flow.spawn", pick(d, ["description", "task_name", "role", "Role", "TypeName"]))
    if let m = d["model"] as? String { row.metrics = modelDisplayName(m) }
  } else if n.contains("search_web") || n == "web_search" {
    set("flow.web", pick(d, ["q", "query", "Query"]))
  } else if ["open_browser_url", "read_url_content", "read_browser_page", "browser_navigate"]
    .contains(n)
  {
    set("flow.open", webObject(pick(d, ["Url", "url", "URL", "PageUrl"])))
  } else if n.contains("browser_click") {
    set("flow.click", pick(d, ["ElementDescription", "ElementName", "selector", "label"]))
  } else if n.contains("browser_input") || n.contains("browser_fill") || n.contains("browser_type")
  {
    set("flow.type", pick(d, ["ElementDescription", "ElementName", "selector", "label"]))
    if let label = webLabels(n, d).first {
      row.metrics = label.contains("••••") ? "••••" : pick(d, ["Text", "text", "Value", "value"])
    }
  } else if let web = webLabels(name, d).first {
    row.verb = web
    row.object = ""
  } else {
    let arg = pick(
      d, ["pattern", "query", "target", "ref_id", "path", "task_name", "session_id", "description"])
    if !arg.isEmpty { row.metrics = safeCommand(arg) }
  }
  return row
}
func outputFacts(_ value: Any?, _ row: inout FlowLine) {
  let pieces = (value as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? []
  let raw = (value as? String) ?? pieces.joined(separator: "\n")
  var data = value as? [String: Any] ?? [:]
  for text in pieces + [raw] where text.first == "{" {
    if let d = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
      d["exit_code"] != nil || d["chunk_id"] != nil
    {
      data = d
      break
    }
  }
  let first = String(raw.prefix(1200))
  let exit =
    (data["exit_code"] as? Int)
    ?? matches(
      #"(?im)^(?:Process exited with code |Command exited with code |Exit code: )(-?\d+)"#, first,
      group: 1
    ).first.flatMap(Int.init)
  var metrics = [row.metrics]
  if let exit {
    metrics.append(tr("flow.exit", exit))
    row.failed = exit != 0
  }
  if let s = data["wall_time_seconds"] as? Double { row.seconds = s }
  if exit == 0, row.verb == tr("flow.read"), data["line_count"] == nil,
    let output = data["output"] as? String,
    !output.contains("truncated"), data["original_token_count"] == nil
  {
    metrics.append(
      tr(
        "flow.lines",
        output.split(separator: "\n", omittingEmptySubsequences: false).count
          - (output.hasSuffix("\n") || output.isEmpty ? 1 : 0)))
  }
  if let n = data["line_count"] as? Int, row.verb == tr("flow.read") {
    metrics.append(tr("flow.lines", n))
  }
  if row.verb == tr("flow.search") {
    if let n = data["match_count"] as? Int {
      metrics.append(tr("flow.matches", n))
    } else if row.object.hasPrefix("rg "), row.object.contains("--json"),
      let output = data["output"] as? String
    {
      for line in output.split(separator: "\n") {
        if let item = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
          item["type"] as? String == "summary",
          let body = item["data"] as? [String: Any], let stats = body["stats"] as? [String: Any],
          let count = stats["matches"] as? Int
        {
          metrics.append(tr("flow.matches", count))
        }
      }
    }
  }
  if let list = data["results"] as? [Any], row.verb == tr("flow.web") {
    metrics.append(tr("flow.results", list.count))
  }
  row.metrics = metrics.filter { !$0.isEmpty }.joined(separator: " · ")
}
final class ActivityFlow {
  var rows: [FlowLine] = []
  private var serial = 0
  private var narrationIDs = [String]()
  func put(_ row: FlowLine) {
    if let i = rows.lastIndex(where: { $0.id == row.id }) {
      rows[i] = row
      return
    }
    rows.append(row)
    if rows.count > 12 { rows.removeFirst(rows.count - 12) }
  }
  func unique() -> String {
    serial += 1
    return "e\(serial)"
  }
  func narrate(_ key: String, id: String, time: Double?, seconds: Double?, tokens: Int?, done: Bool)
  {
    let verb = tr(key)
    if rows.last?.verb != verb { narrationIDs = [] }
    var row = rows.last?.verb == verb ? rows.last! : FlowLine(id: id, verb: verb, time: time)
    // Provider snapshots for the same step are cumulative. Count each completed step once.
    if done && !narrationIDs.contains(id) {
      if let seconds { row.seconds = (row.seconds ?? 0) + seconds }
      if let tokens {
        narrationTokens = (narrationIDs.isEmpty ? 0 : narrationTokens) + tokens
        row.metrics = tokenDisplay(narrationTokens)
      }
      narrationIDs.append(id)
    }
    row.done = done
    put(row)
  }
  private var narrationTokens = 0
  func web(_ a: [String: Any], id: String, time: Double?, done: Bool) {
    let url = pick(a, ["url", "ref_id"])
    let q = (a["queries"] as? [String])?.joined(separator: ", ") ?? pick(a, ["query", "q"])
    var r = FlowLine(
      id: id, verb: tr(url.isEmpty ? "flow.web" : "flow.open"),
      object: url.isEmpty ? q : webObject(url), time: time, done: done)
    if let results = a["results"] as? [Any] { r.metrics = tr("flow.results", results.count) }
    if done,
      let prev = rows.lastIndex(where: { !$0.done && $0.verb == r.verb && $0.object == r.object })
    {
      r.id = rows[prev].id
      r.time = rows[prev].time ?? time
    }
    put(r)
  }
  func codex(_ e: [String: Any], time: Double?) {
    guard let p = e["payload"] as? [String: Any], let k = p["type"] as? String else { return }
    let n = p["name"] as? String ?? ""
    let id = p["call_id"] as? String ?? unique()
    if k == "item_completed", let item = p["item"] as? [String: Any],
      let kind = item["type"] as? String, ["Reasoning", "AgentMessage"].contains(kind)
    {
      let start = p["started_at_ms"] as? Double
      let end = p["completed_at_ms"] as? Double
      let duration = start.flatMap { s in end.map { max(0, ($0 - s) / 1000) } }
      narrate(
        kind == "Reasoning" ? "flow.think" : "flow.reply", id: item["id"] as? String ?? id,
        time: start.map { $0 / 1000 } ?? time, seconds: duration,
        tokens: kind == "AgentMessage" ? p["content_token_count"] as? Int : nil, done: true)
    } else if e["type"] as? String == "response_item" {
      switch k {
      case "function_call", "custom_tool_call":
        let raw = p["input"] as? String ?? p["arguments"] as? String ?? ""
        let args = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) ?? raw
        let tools =
          (k == "custom_tool_call" && ["exec", "functions.exec"].contains(n)) ? calls(raw) : []
        let items: [(String, Any?)] = tools.isEmpty ? [(n, args)] : tools
        for (i, item) in items.enumerated() {
          let key = items.count == 1 ? id : "\(id)/\(i)"
          if ["web__run", "web.run"].contains(item.0), let d = item.1 as? [String: Any] {
            let actions =
              (d["search_query"] as? [[String: Any]] ?? []) + (d["open"] as? [[String: Any]] ?? [])
            if !actions.isEmpty {
              for (j, a) in actions.enumerated() {
                web(a, id: "\(key)/\(j)", time: time, done: false)
              }
              continue
            }
          }
          put(toolRow(item.0, item.1, key, time))
        }
      case "function_call_output", "custom_tool_call_output":
        let indices = rows.indices.filter { rows[$0].id == id || rows[$0].id.hasPrefix(id + "/") }
        for i in indices {
          var r = rows[i]
          r.done = true
          if indices.count == 1 {
            outputFacts(p["output"], &r)
            if r.seconds == nil, let a = r.time, let b = time, b >= a { r.seconds = b - a }
          }
          rows[i] = r
        }
      case "reasoning", "message":
        if k == "message" && p["role"] as? String != "assistant" { return }
        let key = k == "reasoning" ? "flow.think" : "flow.reply"
        if rows.last?.verb != tr(key) {
          narrate(key, id: id, time: time, seconds: nil, tokens: nil, done: false)
        }
      case "web_search_call":
        web(p["action"] as? [String: Any] ?? p, id: id, time: time, done: false)
      default: break
      }
    } else if k == "exec_command_end", let key = p["call_id"] as? String,
      let i = rows.firstIndex(where: { $0.id == key })
    {
      var row = rows[i]
      row.done = true
      if row.metrics.contains(tr("flow.exit", p["exit_code"] as? Int ?? -1)) == false {
        outputFacts(p, &row)
      }
      if let duration = p["duration"] as? [String: Any], let sec = duration["secs"] as? Double {
        row.seconds = sec + (duration["nanos"] as? Double ?? 0) / 1e9
      }
      rows[i] = row
    } else if k == "web_search_end" {
      web(p["action"] as? [String: Any] ?? p, id: id, time: time, done: true)
    }
  }
  func gemini(_ s: [String: Any], time: Double?) {
    let kind = s["step_type"] as? String ?? ""
    let idx = s["step_index"] as? Int
    let id = idx.map { "g\($0)" } ?? unique()
    let done = s["state"] as? String == "DONE"
    let dur = s["duration_seconds"] as? Double
    if kind == "tool" {
      let info = s["tool_info"] as? [String: Any] ?? [:]
      var r = toolRow(s["tool_name"] as? String ?? "tool", info["parameters"], id, time)
      r.time = rows.first(where: { $0.id == id })?.time ?? time
      r.seconds = dur
      r.done = done
      outputFacts(info["output"], &r)
      put(r)
    } else if kind == "subagent", let info = s["subagent_info"] as? [String: Any],
      let list = info["subagents"] as? [[String: Any]]
    {
      for (i, a) in list.enumerated() {
        put(
          FlowLine(
            id: id + "-\(i)", verb: tr("flow.spawn"), object: pick(a, ["role", "type_name"]),
            time: time, seconds: dur, done: done))
      }
    } else if kind == "agent_response" {
      let writing = !(s["text_delta"] as? String ?? "").isEmpty || (replyStep == idx && idx != nil)
      if writing { replyStep = idx }
      narrate(
        writing ? "flow.reply" : "flow.think", id: id, time: time, seconds: dur,
        tokens: writing ? (s["usage"] as? [String: Any])?["output_tokens"] as? Int : nil, done: done
      )
    }
  }
  private var replyStep: Int?
}
