import Foundation

typealias Object = [String: Any]
enum JobStatus: String { case running, done, failed, quiet }
enum StallLevel: Int { case normal, warning, critical }
enum Provider: String, CaseIterable {
  case codex = "Codex"
  case claude = "Claude"
  case gemini = "Gemini"
  case live = "Protocol"
}
struct ChildLink {
  let job: JobLiveState
  var name: String { job.briefTitle.isEmpty ? tr("sub.child") : job.briefTitle }
  var finishedAt: Double? { job.endedAt }
}
func textContent(_ value: Any?) -> String {
  if let text = value as? String { return text }
  if let parts = value as? [Object] {
    return parts.compactMap { $0["text"] as? String }.joined(separator: " ")
  }
  return ""
}
func number(_ value: Any?) -> Int? {
  guard let raw = value as? NSNumber, CFGetTypeID(raw) != CFBooleanGetTypeID(),
    let n = value as? Int, n >= 0, n <= Int.max / 1024
  else { return nil }
  return n
}
func timestamp(_ value: Any?, _ fallback: Double) -> Double {
  let t = (value as? Double) ?? stamp(value as? String)?.timeIntervalSince1970 ?? fallback
  return t.isFinite && t > 0 ? min(t, Date().timeIntervalSince1970 + 1) : fallback
}
final class JobLiveState {
  enum Wake { case at(Double), nextEvent }
  /// Set once a finished session may be woken. Its next answer begins a new turn.
  var wake: Wake?
  var jobID: String
  let provider: Provider
  var source: String, tier = "", model = "", account = "", briefTitle = "", nickname = "",
    parent = "", effort = ""
  var status: JobStatus = .running
  var startedAt: Double, updated: Double, endedAt: Double?, failReason: String?
  private var measuredStart: Double?
  var flow = ActivityFlow()
  var preview = (path: "", modified: 0.0)
  var total: Int?, usage: [String: Int] = [:], partial = false
  var backgroundTasks = Set<String>()
  var toolSeen = false, meaningful = false, turn = 0
  var children: [ChildLink] = [], claims: [String: String] = [:]
  var hasSessionMeta = false
  var codexAgentPath = "", codexHistoryRemaining = 0
  var cwd = "", imageRequest: URL?
  var currentAction: String { flow.rows.last?.text ?? tr("job.thinking") }
  var reportedTokens: Int? {
    total ?? (usage.isEmpty ? nil : usage.values.reduce(0) { a, b in min(Int.max / 1024, a + b) })
  }
  var descendants: [ChildLink] { children.flatMap { [$0] + $0.job.descendants } }
  /// Antigravity records the level only as a suffix of the model ID. Max and Ultra are left out
  /// because they can be part of a model's own name.
  private var modelParts: (name: String, effort: String) {
    guard provider == .gemini, effort.isEmpty, let dash = model.lastIndex(of: "-") else {
      return (model, effort)
    }
    let level = String(model[model.index(after: dash)...])
    guard ["low", "medium", "high", "xhigh"].contains(level.lowercased()) else {
      return (model, effort)
    }
    return (String(model[..<dash]), level)
  }
  var modelName: String { modelDisplayName(modelParts.name) }
  /// The level the log reports, or an empty string when it reports none.
  var effortName: String { effortDisplayName(modelParts.effort) }
  var hasWave: Bool { ["xhigh", "max", "ultra"].contains(effortName.lowercased()) }
  init(_ key: String, _ provider: Provider, _ time: Double) {
    jobID = key
    self.provider = provider
    source = provider.rawValue
    startedAt = time
    updated = time
  }
  func event(_ t: Double) {
    if !meaningful {
      startedAt = t
      updated = t
    }
    if status == .quiet {
      status = .running
      endedAt = nil
    }
    meaningful = true
    updated = max(updated, t)
  }
  func begin(_ t: Double, _ title: String = "") {
    turn += 1
    startedAt = t
    measuredStart = nil
    wake = nil
    updated = t
    meaningful = true
    endedAt = nil
    failReason = nil
    status = .running
    if briefTitle.isEmpty && !title.isEmpty { briefTitle = singleLineTrim(title, limit: 110) }
  }
  func finish(_ result: JobStatus, _ t: Double, durationMS: Int? = nil) {
    // A bounded read can miss the latest turn start. Keep startedAt stable for popup identity.
    if partial, let ms = durationMS, Double(ms) <= t * 1000 {
      measuredStart = t - Double(ms) / 1000
    }
    status = result
    endedAt = t
    updated = t
  }
  func stallLevel(now: Double, options: DisplayOptions = .init()) -> StallLevel {
    guard status == .running else { return .normal }
    return now - updated >= Double(options.red * 60)
      ? .critical : now - updated >= Double(options.yellow * 60) ? .warning : .normal
  }
  func stallBadge(now: Double, options: DisplayOptions = .init()) -> String? {
    let level = stallLevel(now: now, options: options)
    guard level != .normal else { return nil }
    return tr(
      level == .critical ? "stall.red" : "stall.warn",
      formatStallDuration(Int(max(0, now - updated))))
  }
  // A group finishes only when the root and every descendant have stopped.
  var groupEndedAt: Double? {
    guard status != .running, var end = endedAt else { return nil }
    for child in children {
      guard let childEnd = child.job.groupEndedAt else { return nil }
      end = max(end, childEnd)
    }
    return end
  }
  func elapsedSeconds(now: Double, includingChildren: Bool = false) -> Int {
    let end = includingChildren ? groupEndedAt : endedAt
    return Int(max(0, (end ?? now) - (measuredStart ?? startedAt)))
  }
  func tool(
    _ id: String, _ name: String, _ args: Any?, _ time: Double, done: Bool = false,
    failed: Bool = false
  ) {
    if let args = args as? Object { recordImage(tool: name, args: args) }
    toolSeen = true
    var row = toolRow(name, args, id, time)
    row.done = done
    row.failed = failed
    flow.put(row)
  }
  func result(_ id: String, _ value: Any?, _ time: Double, failed: Bool = false) {
    guard var r = flow.rows.first(where: { $0.id == id }) else { return }
    outputFacts(value, &r)
    r.done = true
    r.failed = r.failed || failed
    if let start = r.time, r.seconds == nil { r.seconds = max(0, time - start) }
    flow.put(r)
  }
}
