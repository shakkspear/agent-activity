import Foundation

func matches(_ pattern: String, _ text: String, group: Int = 0) -> [String] {
  guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
  return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
    guard let r = Range($0.range(at: group), in: text) else { return nil }
    return String(text[r])
  }
}
func urls(_ text: String) -> [String] {
  matches("https?://[^\\s<>\\\"'`\\\\)\\]\\}]+", text).map {
    $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
  }
}
func host(_ url: String) -> String? {
  URL(string: url)?.host?.lowercased().replacingOccurrences(
    of: "^www\\.", with: "", options: .regularExpression)
}
private let eventISO = ISO8601DateFormatter()
private let eventFractionalISO: ISO8601DateFormatter = {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return formatter
}()
func stamp(_ value: String?) -> Date? {
  guard let value else { return nil }
  return eventFractionalISO.date(from: value) ?? eventISO.date(from: value)
}
// A non-executing JavaScript literal reader. No eval, JavaScriptCore, or shell execution.
// Strings/comments are indivisible, so tool names embedded in quoted code never fire.
struct Lexeme {
  var value: String
  var string: Bool = false
}
func lex(_ source: String) -> [Lexeme] {
  let a = Array(source)
  var i = 0
  var out: [Lexeme] = []
  while i < a.count {
    let c = a[i]
    if c.isWhitespace {
      i += 1
      continue
    }
    if c == "/", i + 1 < a.count, a[i + 1] == "/" {
      while i < a.count && a[i] != "\n" { i += 1 }
      continue
    }
    if c == "/", i + 1 < a.count, a[i + 1] == "*" {
      i += 2
      while i + 1 < a.count && !(a[i] == "*" && a[i + 1] == "/") { i += 1 }
      i = min(i + 2, a.count)
      continue
    }
    if c == "\"" || c == "'" || c == "`" {
      let q = c
      i += 1
      var s = ""
      while i < a.count && a[i] != q {
        if a[i] == "\\", i + 1 < a.count {
          i += 1
          switch a[i] {
          case "n": s += "\n"
          case "r": s += "\r"
          case "t": s += "\t"
          default: s.append(a[i])
          }
        } else {
          s.append(a[i])
        }
        i += 1
      }
      i = min(i + 1, a.count)
      out.append(Lexeme(value: s, string: true))
      continue
    }
    if c.isLetter || c.isNumber || c == "_" || c == "$" {
      let start = i
      i += 1
      while i < a.count && (a[i].isLetter || a[i].isNumber || a[i] == "_" || a[i] == "$") { i += 1 }
      out.append(Lexeme(value: String(a[start..<i])))
      continue
    }
    out.append(Lexeme(value: String(c)))
    i += 1
  }
  return out
}
func literal(_ t: [Lexeme], _ i: inout Int) -> Any? {
  guard i < t.count else { return nil }
  let x = t[i]
  i += 1
  if x.string { return x.value }
  if x.value == "{" {
    var d: [String: Any] = [:]
    while i < t.count && t[i].value != "}" {
      let key = t[i].value
      i += 1
      guard i < t.count, t[i].value == ":" else { break }
      i += 1
      if let v = literal(t, &i) { d[key] = v }
      if i < t.count && t[i].value == "," { i += 1 } else { break }
    }
    if i < t.count && t[i].value == "}" { i += 1 }
    return d
  }
  if x.value == "[" {
    var values: [Any] = []
    while i < t.count && t[i].value != "]" {
      if let v = literal(t, &i) { values.append(v) }
      if i < t.count && t[i].value == "," { i += 1 } else { break }
    }
    if i < t.count && t[i].value == "]" { i += 1 }
    return values
  }
  if let n = Int(x.value) { return n }
  return nil
}
func calls(_ source: String) -> [(String, Any?)] {
  let t = lex(source)
  guard t.count >= 4 else { return [] }
  var result: [(String, Any?)] = []
  for i in 0..<(t.count - 3)
  where !t[i].string && t[i].value == "tools" && t[i + 1].value == "." && t[i + 3].value == "(" {
    var j = i + 4
    result.append((t[i + 2].value, literal(t, &j)))
  }
  return result
}

func singleLineTrim(_ raw: String?, limit: Int = 56) -> String {
  guard let raw else { return "" }
  let first =
    raw.components(separatedBy: .newlines)
    .map { $0.trimmingCharacters(in: .whitespaces) }
    .first(where: { !$0.isEmpty }) ?? ""
  if first.count <= limit { return first }
  return String(first.prefix(max(1, limit - 1))) + "…"
}

func formatStallDuration(_ seconds: Int) -> String {
  let s = max(0, seconds)
  let m = s / 60
  let rem = s % 60
  if m > 0 {
    return tr("time.ms", m, rem)
  }
  return tr("time.s", rem)
}

func formatElapsed(_ seconds: Int) -> String {
  let s = max(0, seconds)
  let h = s / 3600
  let m = (s % 3600) / 60
  let rem = s % 60
  if h > 0 {
    return "\(h):\(String(format: "%02d:%02d", m, rem))"
  }
  return "\(m):\(String(format: "%02d", rem))"
}
