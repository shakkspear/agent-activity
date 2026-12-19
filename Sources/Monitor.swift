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
  private var recentCompletions = [String: Double]()
  private var activityTurns = [String: Double]()
  private var missingParents = [String: Double]()
  private var archived = [String: SourceFile]()
  private var searchedGeminiParents = Set<String>()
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
      recentCompletions.removeAll()
      missingParents.removeAll()
      activityTurns.removeAll()
      batch.removeAll()
      lastScan = -.infinity
      ended = nil
      lastLanguage = language
    }
    let changed = enabled != previous || toolsOnly != lastClaudeFilter
    if changed {
      batch.removeAll()
      recentCompletions.removeAll()
      missingParents.removeAll()
      activityTurns.removeAll()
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
      let retained = Set(batch.keys).union(batch.values.flatMap { $0.descendants.map { $0.job.jobID } })
      cursors = cursors.filter {
        available.contains($0.key)
          && (now - $0.value.session.updated < 930 || retained.contains($0.value.session.jobID))
      }
      archived.removeAll(keepingCapacity: true)
      searchedGeminiParents.removeAll(keepingCapacity: true)
      for f in files where cursors[f.url] == nil {
        guard let date = (try? f.url.resourceValues(forKeys: [.contentModificationDateKey]))?
          .contentModificationDate else { continue }
        if now - date.timeIntervalSince1970 <= 905 {
          cursors[f.url] = Cursor(f, date.timeIntervalSince1970)
        } else if f.format != .antigravity {
          archived[f.key] = f
        }
      }
    }
    for c in cursors.values { c.read() }
    var jobs = [String: JobLiveState]()
    for c in cursors.values where c.session.meaningful { jobs[c.session.jobID] = c.session }
    // Resolve only explicit ancestry from live transcripts. The scan already supplied
    // file keys; keep matched cursors for incremental reads and the closing summary.
    for child in Array(jobs.values)
    where child.status == .running && now - child.updated < 900 && !child.parent.isEmpty {
      var id = child.parent
      for _ in 0..<12 {
        guard !id.isEmpty else { break }
        if let known = jobs[id] {
          id = known.parent
          continue
        }
        guard let cursor = archivedParent(id, now: now) else { break }
        cursors[cursor.file.url] = cursor
        jobs[id] = cursor.session
        id = cursor.session.parent
      }
    }
    if enabled.contains(.live) {
      for s in ProtocolAdapter.load(paths.live, now: now, showThumbnails: options.showThumbnails) {
        jobs[s.jobID] = s
      }
    }
    for s in jobs.values {
      s.children = []
      for (id, _) in s.claims { jobs[id]?.parent = s.jobID }
    }
    let horizon = Double(Dial.linger.range.upperBound)
    recentCompletions = recentCompletions.filter { now - $0.value < horizon }
    missingParents = missingParents.filter { now - $0.value < horizon }
    var placeholders = Set<String>()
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
        placeholders.insert(s.parent)
        if s.status == .running || now - (s.endedAt ?? 0) < horizon {
          missingParents[s.parent] = now
        }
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
      if !options.showThumbnails {
        s.preview = ("", 0)
      } else if let url = s.imageRequest {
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
    func visibleRoot(_ job: JobLiveState) -> Bool {
      guard job.parent.isEmpty else { return false }
      guard toolsOnly && job.provider == .claude && !job.toolSeen else { return true }
      // Keep prior usage in the tree without treating a finished agent from an
      // earlier turn as evidence of tool use in a new conversation turn.
      return job.descendants.contains {
        $0.job.status == .running || ($0.job.endedAt ?? $0.job.updated) >= job.startedAt
      }
    }
    let roots = jobs.values.filter(visibleRoot)
    // Completion belongs to a turn, including a child that started and finished
    // between polls. A placeholder is presentation only, never a second turn.
    var active = [JobLiveState](), finished = [JobLiveState]()
    for root in roots {
      let members = ([root] + root.descendants.map(\.job)).filter {
        !placeholders.contains($0.jobID)
      }
      let running = members.contains { $0.status == .running }
      var recent = false, unseen = false
      for job in members {
        guard let end = job.endedAt, now - end < horizon else { continue }
        let key = job.jobID + ":" + String(job.startedAt)
        if now - end < Double(options.linger) {
          recent = true
          // A late transcript for a group already represented by a child
          // enriches that card without restarting its countdown.
          let late = job.startedAt <= (missingParents[job.jobID] ?? -.infinity)
          if recentCompletions[key] == nil && !late { unseen = true }
        }
        recentCompletions[key] = end
      }
      if running {
        active.append(root)
      } else if unseen || (recent && batch[root.jobID] != nil) {
        finished.append(root)
        if unseen { ended = nil }
      }
    }
    // Keep automatic-show identity stable through a placeholder replacement and
    // while older cards are temporarily hidden by other running tasks.
    for s in active + finished {
      let id = s.jobID
      if activityTurns[id] == nil || (!placeholders.contains(id)
        && s.startedAt > (missingParents[id] ?? -.infinity)) {
        activityTurns[id] = s.startedAt
      }
      batch[id] = s
    }
    for (id, prior) in batch {
      if let job = jobs[id] {
        batch[id] = visibleRoot(job) ? job : nil
      } else if prior.status == .running {
        prior.finish(.quiet, now)
      }
    }
    var shown = active.isEmpty ? [] : active + finished
    var status = tr("board.running", active.count)
    if active.isEmpty && !batch.isEmpty {
      // A poll may observe completion several seconds after the last event.
      if ended == nil {
        ended = min(now, batch.values.compactMap(\.groupEndedAt).max() ?? now)
      }
      let left = Double(options.linger) - (now - (ended ?? now))
      // A few milliseconds of timer jitter should not add a sixth one-second tick.
      if left > 0.05 {
        shown = Array(batch.values)
        let failures = shown.filter { $0.status == .failed }.count
        let quiet = shown.filter { $0.status == .quiet }.count
        var parts = [tr("board.done", shown.count - failures - quiet)]
        if failures > 0 { parts.append(tr("board.failed", failures)) }
        if quiet > 0 { parts.append(tr("board.quiet", quiet)) }
        parts.append(tr("board.countdown", Int(ceil(left - 0.05))))
        status = parts.joined(separator: " · ")
      } else {
        batch.removeAll()
        ended = nil
      }
    } else if !active.isEmpty {
      ended = nil
    }
    activityTurns = activityTurns.filter { batch[$0.key] != nil }
    let keys = Set(activityTurns.map { $0.key + ":" + String($0.value) })
    let snapshot = Snapshot(
      cards: shown.sorted { ($0.startedAt, $0.jobID) < ($1.startedAt, $1.jobID) }.map {
        Card($0, now, options)
      }, status: shown.isEmpty ? tr("board.wait") : status, activity: shown.isEmpty ? [] : keys)
    return snapshot
  }

  private func archivedParent(_ id: String, now: Double) -> Cursor? {
    let candidates: [SourceFile]
    if let file = archived.removeValue(forKey: id) {
      candidates = [file]
    } else if id.hasPrefix("gemini:"), searchedGeminiParents.insert(id).inserted {
      // Gemini nests children under the full session ID, but names the main
      // transcript session-<date>[-<collision>]-<first eight characters>.
      // Probe matching filenames once per scan and verify the full ID inside.
      let suffix = "-" + id.dropFirst("gemini:".count).prefix(8)
      candidates = archived.values.filter {
        $0.format == .gemini && $0.parent.isEmpty && $0.key.hasSuffix(suffix)
      }
    } else {
      return nil
    }
    for file in candidates {
      let cursor = Cursor(file, now)
      cursor.read()
      if cursor.session.meaningful && cursor.session.jobID == id {
        archived.removeValue(forKey: file.key)
        return cursor
      }
    }
    return nil
  }
}
