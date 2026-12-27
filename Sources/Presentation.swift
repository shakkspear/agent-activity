import Foundation

enum UIStrings {
  static var language: String {
    if let chosen = UserDefaults.standard.string(forKey: "displayLanguage"),
      ["zh-Hans", "en"].contains(chosen)
    {
      return chosen
    }
    return systemLanguage
  }
  static let systemLanguage: String = {
    let requested =
      (UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first
      ?? Locale.preferredLanguages.first ?? "en").lowercased().replacingOccurrences(
        of: "_", with: "-")
    guard requested == "zh" || requested.hasPrefix("zh-") else { return "en" }
    return ["hant", "hk", "tw", "mo"].contains(
      where: requested.components(separatedBy: "-").contains) ? "zh-Hant" : "zh-Hans"
  }()
  static let bundles: [String: Bundle] = {
    let base =
      ProcessInfo.processInfo.environment["ACTIVITY_RESOURCES"].map { URL(fileURLWithPath: $0) }
      ?? Bundle.main.resourceURL!
    return Dictionary(
      uniqueKeysWithValues: ["en", "zh-Hans", "zh-Hant"].map {
        ($0, Bundle(url: base.appendingPathComponent($0 + ".lproj")) ?? .main)
      })
  }()
  static var bundle: Bundle { bundles[language] ?? .main }
}

func tr(_ key: String, _ values: CVarArg...) -> String {
  let singularKeys: Set<String> = [
    "flow.matches", "flow.results", "flow.lines", "sub.count", "sub.summary",
  ]
  let localizedKey =
    UIStrings.language == "en" && singularKeys.contains(key) && (values.first as? Int) == 1
    ? key + ".one" : key
  let pattern = UIStrings.bundle.localizedString(
    forKey: localizedKey, value: key, table: "Localizable")
  return values.isEmpty
    ? pattern
    : String(format: pattern, locale: Locale(identifier: "en_US_POSIX"), arguments: values)
}

func modelDisplayName(_ id: String) -> String {
  let raw = id.trimmingCharacters(in: .whitespacesAndNewlines)
  if raw.isEmpty { return tr("model.unknown") }
  var parts = raw.split(whereSeparator: { $0 == "-" || $0 == "_" || $0.isWhitespace }).map {
    $0.prefix(1).uppercased() + $0.dropFirst()
  }
  let families = ["gpt", "haiku", "opus", "sonnet", "fable", "gemini", "claude"]
  if let family = parts.indices.first(where: {
    families.contains(parts[$0].lowercased()) && $0 + 2 < parts.count
      && parts[$0 + 1].first?.isNumber == true
  }),
    parts.count > family + 2
  {
    let major = parts[family + 1]
    let minor = parts[family + 2]
    if major.count <= 2 && minor.count <= 2 && major.allSatisfy(\.isNumber)
      && minor.allSatisfy(\.isNumber)
    {
      parts.replaceSubrange(family + 1...family + 2, with: [major + "." + minor])
    }
  }
  if parts.first?.lowercased() == "gpt" {
    parts[0] = "GPT"
    if parts.count > 1, parts[1].first?.isNumber == true {
      let version = parts.remove(at: 1)
      parts[0] += "-" + version
    }
  }
  return parts.joined(separator: " ")
}

/// Command-line names in every interface language. Unknown levels are shown as written.
func effortDisplayName(_ raw: String) -> String {
  let level = raw.trimmingCharacters(in: .whitespacesAndNewlines)
  let names = [
    "low": "Low", "medium": "Medium", "high": "High", "xhigh": "xHigh", "max": "Max",
    "ultra": "Ultra",
  ]
  return names[level.lowercased()] ?? level
}

func tokenDisplay(_ raw: Int?) -> String {
  guard let n = raw, n >= 0 else { return tr("token.count", "—") }
  func compact(_ scale: Int, _ digits: Int, _ suffix: String) -> String {
    let factor = digits == 1 ? 10 : 100
    let step = scale / factor
    let rounded = n / step + (n % step >= step / 2 ? 1 : 0)
    let fraction = rounded % factor
    var result = String(rounded / factor)
    if fraction > 0 {
      var tail = String(format: "%0*d", digits, fraction)
      if tail.hasSuffix("0") { tail.removeLast() }
      result += "." + tail
    }
    return result + suffix
  }
  let number: String
  switch n {
  case ..<1_000: number = String(n)
  case ..<999_950: number = compact(1_000, 1, "k")
  case ..<999_995_000: number = compact(1_000_000, 2, "M")
  default: number = compact(1_000_000_000, 2, "B")
  }
  return tr("token.count", number)
}
