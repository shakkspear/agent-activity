import Foundation

func localFile(_ root: URL, _ name: String) -> URL? {
  guard !name.isEmpty, !name.hasPrefix("/"), !name.split(separator: "/").contains("..") else {
    return nil
  }
  let realRoot = root.resolvingSymlinksInPath().standardizedFileURL
  let url = realRoot.appendingPathComponent(name).resolvingSymlinksInPath().standardizedFileURL
  guard url.path.hasPrefix(realRoot.path + "/"),
    (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
  else { return nil }
  return url
}
enum ProtocolAdapter {
  static func load(_ root: URL, now: Double, showThumbnails: Bool = false) -> [JobLiveState] {
    guard let url = localFile(root, "index.json"), let data = try? Data(contentsOf: url),
      let index = (try? JSONSerialization.jsonObject(with: data)) as? Object,
      number(index["version"]) == 1, let jobs = index["jobs"] as? Object
    else { return [] }
    var valid = [String: (Object, Double, Double, JobStatus)]()
    var recent = Set<String>()
    for (id, value) in jobs {
      guard let r = value as? Object,
        id.range(of: #"^[A-Za-z0-9_-]{1,128}\z"#, options: .regularExpression) != nil,
        let raw = r["started_at"] as? NSNumber, CFGetTypeID(raw) != CFBooleanGetTypeID(),
        let start = r["started_at"] as? Double, start.isFinite, start > 0,
        let state = JobStatus(rawValue: r["status"] as? String ?? "")
      else { continue }
      let last = timestamp(r["last_event_at"], start)
      valid[id] = (r, start, last, state)
      if now - last <= 905 || (r["ended_at"] as? Double ?? 0) > now - 6 { recent.insert(id) }
    }
    // Keep ancestors while their children run, without reading every old action stream.
    for id in recent {
      var key = id
      while let parent = valid[key]?.0["parent_id"] as? String, recent.insert(parent).inserted {
        key = parent
      }
    }
    return recent.compactMap { id in
      guard let (r, start, last, state) = valid[id] else { return nil }
      let s = JobLiveState("live:" + id, .live, start)
      s.begin(start, r["title"] as? String ?? r["brief_title"] as? String ?? "")
      s.source = r["source"] as? String ?? "Protocol"
      s.model = r["model"] as? String ?? ""
      s.tier = r["tier"] as? String ?? ""
      s.account = r["account"] as? String ?? ""
      s.effort = r["effort"] as? String ?? ""
      if let parent = r["parent_id"] as? String { s.parent = "live:" + parent }
      if let f = localFile(root, id + ".ndjson"), let h = try? FileHandle(forReadingFrom: f) {
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        let offset = end > 524288 ? end - 524288 : 0
        // Include the preceding byte so a newline at the boundary keeps the first full event.
        let extra = offset > 0 ? 1 : 0
        try? h.seek(toOffset: offset - UInt64(extra))
        let tail = (try? h.read(upToCount: 524288 + extra)) ?? Data()
        var lines = tail.split(separator: 10, omittingEmptySubsequences: false)
        if offset > 0 && !lines.isEmpty { lines.removeFirst() }
        if !lines.isEmpty { lines.removeLast() }
        for line in lines {
          guard let e = (try? JSONSerialization.jsonObject(with: line)) as? Object else { continue }
          let time = timestamp(e["at"], last)
          if let step = e["step_update"] as? Object { s.flow.gemini(step, time: time) }
          if let action = e["action"] as? String {
            s.flow.put(
              FlowLine(
                id: e["id"] as? String ?? s.flow.unique(), verb: singleLineTrim(action),
                object: singleLineTrim(e["object"] as? String, limit: 200), time: time,
                done: e["done"] as? Bool ?? false, failed: e["failed"] as? Bool ?? false))
          }
        }
      }
      s.total = number(r["tokens"])
      s.updated = last
      s.status = state
      s.failReason = r["error"] as? String
      if state != .running { s.endedAt = timestamp(r["ended_at"], last) }
      if showThumbnails, let name = r["thumbnail"] as? String, let url = localFile(root, name),
        ["png", "jpg", "jpeg", "webp"].contains(url.pathExtension.lowercased()),
        let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
        (v.fileSize ?? Int.max) < 40_000_000
      {
        s.preview = (url.path, v.contentModificationDate?.timeIntervalSince1970 ?? last)
      }
      return s
    }
  }
}
