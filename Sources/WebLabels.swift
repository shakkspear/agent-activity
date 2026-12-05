import Foundation

private func field(_ d: [String: Any], _ keys: String...) -> String {
  for k in keys { if let s = d[k] as? String, !s.isEmpty { return s } }
  return ""
}

private func pageName(_ raw: String) -> String {
  if let u = URL(string: raw), u.isFileURL { return u.lastPathComponent }
  if let h = URLComponents(string: raw)?.host { return h }
  return raw.hasPrefix("turn") ? tr("web.reference") : tr("web.page")
}

func searchAction(_ d: [String: Any]) -> [String] {
  if let queries = d["queries"] as? [String], !queries.isEmpty {
    return queries.map { tr("act.search", singleLineTrim($0)) }
  }
  let query = field(d, "query", "q", "Query")
  if !query.isEmpty { return [tr("act.search", singleLineTrim(query))] }
  if let url = d["url"] as? String { return [tr("act.open", pageName(url))] }
  return [tr("web.search")]
}

private func shellWeb(_ source: String) -> [String] {
  // Literal source written by a shell heredoc is not an executed browser command.
  var commands: [String] = []
  var delimiter: String?
  for line in source.components(separatedBy: .newlines) {
    if let end = delimiter {
      if line.trimmingCharacters(in: .whitespaces) == end { delimiter = nil }
      continue
    }
    let header = line.components(separatedBy: "<<")[0]
    commands.append(header)
    delimiter = matches(#"<<-?\s*['"]?([a-zA-Z_][a-zA-Z_0-9]*)"#, line, group: 1).first
  }
  let cmd = commands.joined(separator: "\n")
  let c = cmd.lowercased()
  let browser = [
    "osascript", "safari", "curl ", "--headless", "playwright", "document.queryselector",
  ].contains { c.contains($0) }
  guard browser else { return [] }
  if c.range(
    of: #"\.fill\(|\.type\(|\.value\s*=|keystroke|inserttext|type_text|--data|\s-d\s"#,
    options: .regularExpression) != nil
  {
    return [tr("web.mask")]
  }
  if c.contains(".click(") || c.contains("click button") || c.contains("click link") {
    let selector = matches(
      #"(?i)(?:querySelector|getElementById|click)\(\s*['"]([^'"]{1,50})"#, cmd, group: 1
    ).first
    return [tr("act.click", (selector ?? tr("web.element")))]
  }
  let links = matches(#"(?:https?://|file:///)[^\s<>\"'\\\x60)]+"#, cmd)
  var out = links.prefix(3).map { tr("act.open", pageName($0)) }
  if c.contains("--screenshot") || c.contains(".screenshot(") { out.append(tr("web.saveShot")) }
  if out.isEmpty && (c.contains("safari") || c.contains("playwright")) {
    out.append(tr("web.background"))
  }
  return out
}

private func inputLabel(_ params: [String: Any]) -> String {
  let context = [
    "type", "input_type", "autocomplete", "selector", "Selector", "ElementDescription",
    "ElementName", "placeholder", "label", "name", "role",
  ].compactMap { params[$0] as? String }.joined(separator: " ").lowercased()
  let value = field(params, "Text", "text", "Value", "value", "input", "InputText")
  let sensitive =
    #"(?i)password|passwd|otp|one.?time|verification|auth|secret|token|pin\b|密码|口令|验证码|密钥"#
  let safeField = #"(?i)search|query|filter|搜索|检索|筛选"#
  guard !value.isEmpty, context.range(of: safeField, options: .regularExpression) != nil,
    context.range(of: sensitive, options: .regularExpression) == nil,
    value.range(of: sensitive + "|[0-9]{4,8}|[A-Za-z0-9_+/=-]{18,}", options: .regularExpression)
      == nil
  else { return tr("web.mask") }
  return tr("act.type", singleLineTrim(value, limit: 36))
}

func webLabels(_ raw: String, _ d: [String: Any]) -> [String] {
  let name = raw.lowercased().replacingOccurrences(of: "functions.", with: "")
  let url = field(d, "Url", "URL", "url", "PageUrl", "page_url", "ref_id")
  let target = singleLineTrim(
    field(
      d, "ElementDescription", "ElementName", "element", "selector", "name", "label", "Selector",
      "description"), limit: 40)
  if ["exec_command", "run_command"].contains(name) {
    return shellWeb(field(d, "cmd", "CommandLine", "command"))
  }
  if ["web__run", "web.run"].contains(name) {
    var out: [String] = []
    for q in d["search_query"] as? [[String: Any]] ?? [] { out += searchAction(q) }
    for o in d["open"] as? [[String: Any]] ?? [] {
      out.append(tr("act.open", pageName(field(o, "ref_id", "url"))))
    }
    for c in d["click"] as? [[String: Any]] ?? [] {
      out.append(
        tr("act.click", (c["id"].map { tr("act.link", String(describing: $0)) } ?? tr("web.link"))))
    }
    if d["screenshot"] != nil { out.append(tr("web.viewShot")) }
    return out.isEmpty ? [tr("web.lookup")] : out
  }
  if name.contains("search_web") || name == "web_search" || name.contains("search_query") {
    return searchAction(d)
  }
  if name.contains("cua_repl") || name == "js" {
    let code = field(d, "code", "script")
    if code.range(of: #"(?i)\.(?:fill|type|press|typeText)\("#, options: .regularExpression) != nil
    {
      return [tr("web.mask")]
    }
    if code.contains(".click(") {
      let label = matches(#"(?:getByText\(|name:\s*)['"]([^'"]{1,45})['"]"#, code, group: 1).last
      return [tr("act.click", (label ?? tr("web.element")))]
    }
    if code.contains(".goto(") || code.contains("createBrowserTab(") {
      return urls(code).map { tr("act.open", pageName($0)) }
    }
  }
  if name.contains("browser_input") || name.contains("browser_type")
    || name.contains("browser_fill") || name.contains("browser_press_key")
  {
    return [inputLabel(d)]
  }
  if name.contains("browser_click") || name.contains("click_browser") {
    let id = d["ElementIndex"] ?? d["element_index"] ?? d["index"]
    return [
      tr(
        "act.click",
        (!target.isEmpty
          ? target : id.map { tr("act.element", String(describing: $0)) } ?? tr("web.element")))
    ]
  }
  if name.contains("browser_screenshot") { return [tr("web.saveShot")] }
  if name.contains("browser_javascript") {
    let js = field(d, "JavascriptSource", "JavaScript", "Script", "script", "code")
    return shellWeb("Safari " + js)
  }
  if name.contains("open_browser") || name.contains("browser_navigate") || name.contains("read_url")
    || name.contains("read_browser_page")
  {
    return [
      tr("act.open", (url.isEmpty ? (target.isEmpty ? tr("web.page") : target) : pageName(url)))
    ]
  }
  if name.contains("browser_scroll") { return [tr("web.scroll")] }
  if name.contains("browser_get_dom") { return [tr("web.dom")] }
  return []
}
