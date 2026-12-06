import Foundation

struct Snapshot {
  var cards: [Card] = [], status = tr("board.wait"), activity = Set<String>()
  var hasWork: Bool { !cards.isEmpty }
}
final class Monitor {
  let paths: Locations
  private var lastLanguage = UIStrings.language
  private var cursors = [URL: Cursor](), batch = [String: JobLiveState](), ended: Double?
  private var lastScan = -Double.infinity
  private var watcher: DirectoryChanges?
  private var previous = Set<Provider>(), lastClaudeFilter = true
  init(_ paths: Locations = Locations()) { self.paths = paths }
  func poll(
    now: Double, enabled: Set<Provider>, toolsOnly: Bool, force: Bool = false,
    externalImages: Bool = false, options: DisplayOptions = .init()
  ) -> Snapshot {
    let language = UIStrings.language
    if lastLanguage != language {
      cursors.removeAll()
      batch.removeAll()
      lastScan = -.infinity
      ended = nil
      lastLanguage = language
    }
    let changed = enabled != previous || toolsOnly != lastClaudeFilter
    if changed {
      batch.removeAll()
      ended = nil
    }
    if changed || lastScan == -Double.infinity {
      let roots: [(Provider, URL)] = [
        (.codex, paths.codex), (.claude, paths.claude), (.gemini, paths.gemini),
      ]
      let selected = roots.filter { enabled.contains($0.0) }.map { $0.1 }
      watcher = selected.isEmpty ? nil : DirectoryChanges(selected)
    }
    let notified = watcher?.needsScan(known: Set(cursors.keys.map { $0.path })) ?? false
    if force || changed || notified || now - lastScan >= (watcher?.isWatching == true ? 30 : 3) {
      previous = enabled
      lastClaudeFilter = toolsOnly
      lastScan = now
      let files = paths.files(enabled)
      let available = Set(files.map(\.url))
      cursors = cursors.filter {
        available.contains($0.key) && now - $0.value.session.updated < 930
      }
      for f in files where cursors[f.url] == nil {
        guard
          let date = (try? f.url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate, now - date.timeIntervalSince1970 <= 905
        else { continue }
        cursors[f.url] = Cursor(f, date.timeIntervalSince1970)
      }
    }
    for c in cursors.values { c.read() }
    var jobs = [String: JobLiveState]()
    for c in cursors.values where c.session.meaningful { jobs[c.session.jobID] = c.session }
    if enabled.contains(.live) {
      for s in ProtocolAdapter.load(paths.live, now: now) { jobs[s.jobID] = s }
    }
    for s in jobs.values {
      s.children = []
      for (id, _) in s.claims { jobs[id]?.parent = s.jobID }
    }
    for s in Array(jobs.values) where !s.parent.isEmpty {
      if jobs[s.parent] == nil {
        let host = JobLiveState(s.parent, s.provider, s.startedAt)
        host.begin(s.startedAt)
        host.updated = s.updated
        host.meaningful = true
        host.status = s.status
        host.endedAt = s.endedAt
        host.briefTitle = tr("task.parent")
        jobs[s.parent] = host
      }
      var seen: Set<String> = [s.jobID]
      var key = s.parent
      while let ancestor = jobs[key], !seen.contains(key), seen.count <= 12 {
        seen.insert(key)
        key = ancestor.parent
      }
      guard key.isEmpty else {
        s.parent = ""
        continue
      }
      jobs[s.parent]?.children.append(ChildLink(job: s))
    }
    for s in jobs.values {
      if let url = s.imageRequest {
        if externalImages
          || JobLiveState.inPreviewScope(
            url,
            roots: [
              paths.codex, paths.claude, paths.gemini, paths.live,
              FileManager.default.temporaryDirectory,
            ])
        {
          s.acceptImage(url)
        } else {
          s.preview = ("", 0)
        }
      }
      s.children.sort { $0.job.startedAt < $1.job.startedAt }
      if s.status == .running, now - s.updated >= 900 { s.finish(.quiet, s.updated + 900) }
    }
    let roots = jobs.values.filter {
      $0.parent.isEmpty
        && ($0.provider != .claude || !toolsOnly || $0.toolSeen || !$0.children.isEmpty)
    }
    let active = roots.filter {
      $0.status == .running || $0.descendants.contains { $0.job.status == .running }
    }
    let finished = roots.filter {
      $0.status != .running && now - ($0.endedAt ?? 0) < Double(options.linger)
    }
    let keys = Set((active + finished).map { $0.jobID + ":" + String($0.startedAt) })
    for s in active + finished { batch[s.jobID] = s }
    for (id, prior) in batch {
      if let job = jobs[id] {
        batch[id] = job
      } else if prior.status == .running {
        prior.finish(.quiet, now)
      }
    }
    var shown =
      active
      + (active.isEmpty
        ? [] : finished.filter { done in !active.contains { $0.jobID == done.jobID } })
    var status = tr("board.running", active.count)
    if active.isEmpty && !batch.isEmpty {
      if ended == nil { ended = now }
      let left = Double(options.linger) - (now - (ended ?? now))
      // A few milliseconds of timer jitter should not add a sixth one-second tick.
      if left > 0.05 {
        shown = Array(batch.values)
        let failures = shown.filter { $0.status == .failed }.count
        let quiet = shown.filter { $0.status == .quiet }.count
        var parts = [tr("board.done", shown.count - failures - quiet)]
        if failures > 0 { parts.append(tr("board.failed", failures)) }
        if quiet > 0 { parts.append(tr("board.quiet", quiet)) }
        parts.append(tr("board.countdown", Int(ceil(left))))
        status = parts.joined(separator: " · ")
      } else {
        batch.removeAll()
        ended = nil
      }
    } else if !active.isEmpty {
      ended = nil
    }
    let snapshot = Snapshot(
      cards: shown.sorted { ($0.startedAt, $0.jobID) < ($1.startedAt, $1.jobID) }.map {
        Card($0, now, options)
      }, status: shown.isEmpty ? tr("board.wait") : status, activity: keys)
    return snapshot
  }
}
