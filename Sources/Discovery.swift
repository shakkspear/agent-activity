import Foundation

enum Format { case codex, claude, gemini, antigravity }
struct SourceFile {
  let url: URL, format: Format, key: String, parent: String
  var provider: Provider {
    switch format {
    case .codex: return .codex
    case .claude: return .claude
    default: return .gemini
    }
  }
}
struct Locations {
  let codex, claude, gemini, live: URL
  init(
    home: URL = FileManager.default.homeDirectoryForCurrentUser,
    env: [String: String] = ProcessInfo.processInfo.environment
  ) {
    func root(_ key: String, _ relative: String) -> URL {
      if let value = env[key], !value.isEmpty {
        return URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
      }
      return home.appendingPathComponent(relative)
    }
    codex = root("CODEX_HOME", ".codex").appendingPathComponent("sessions")
    claude = root("CLAUDE_CONFIG_DIR", ".claude").appendingPathComponent("projects")
    gemini = root("ACTIVITY_GEMINI_HOME", ".gemini")
    live = root("AGENT_ACTIVITY_LIVE_DIR", ".agent-activity/live")
  }
  func files(_ providers: Set<Provider>) -> [SourceFile] {
    func entries(_ dir: URL) -> [URL] {
      (try? FileManager.default.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: [
          .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey,
          .fileSizeKey,
        ], options: [.skipsHiddenFiles])) ?? []
    }
    func dirs(_ dir: URL) -> [URL] {
      entries(dir).filter {
        let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return v?.isDirectory == true && v?.isSymbolicLink != true
      }
    }
    var out = [SourceFile]()
    if providers.contains(.codex) {
      for year in dirs(codex) {
        for month in dirs(year) {
          for day in dirs(month) {
            for f in entries(day)
            where f.lastPathComponent.hasPrefix("rollout-") && f.pathExtension == "jsonl" {
              let id = String(f.deletingPathExtension().lastPathComponent.dropFirst("rollout-".count).suffix(36))
              out.append(SourceFile(url: f, format: .codex, key: "codex:" + id, parent: ""))
            }
          }
        }
      }
    }
    if providers.contains(.claude) {
      for project in dirs(claude) {
        for f in entries(project) {
          let sid = f.deletingPathExtension().lastPathComponent
          if f.pathExtension == "jsonl", UUID(uuidString: sid) != nil {
            out.append(SourceFile(url: f, format: .claude, key: "claude:" + sid, parent: ""))
          } else if UUID(uuidString: f.lastPathComponent) != nil {
            let base = f.appendingPathComponent("subagents")
            func children(_ dir: URL, _ depth: Int) {
              for a in entries(dir) {
                let name = a.deletingPathExtension().lastPathComponent
                if name.hasPrefix("agent-"), a.pathExtension == "jsonl" {
                  out.append(
                    SourceFile(
                      url: a, format: .claude, key: "claude:" + sid + "/" + name.dropFirst(6),
                      parent: "claude:" + sid))
                } else if depth < 2,
                  let v = try? a.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  v.isDirectory == true, v.isSymbolicLink != true
                {
                  children(a, depth + 1)
                }
              }
            }
            children(base, 0)
          }
        }
      }
    }
    if providers.contains(.gemini) {
      for project in dirs(gemini.appendingPathComponent("tmp")) {
        let chats = project.appendingPathComponent("chats")
        for f in entries(chats)
        where ["json", "jsonl"].contains(f.pathExtension)
          && f.lastPathComponent.hasPrefix("session-")
        {
          out.append(
            SourceFile(
              url: f, format: .gemini, key: "gemini:" + f.deletingPathExtension().lastPathComponent,
              parent: ""))
        }
        for group in dirs(chats) {
          for f in entries(group) where f.pathExtension == "jsonl" {
            out.append(
              SourceFile(
                url: f, format: .gemini,
                key: "gemini:" + f.deletingPathExtension().lastPathComponent,
                parent: "gemini:" + group.lastPathComponent))
          }
        }
      }
      for root in ["antigravity-cli", "antigravity"] {
        for dir in dirs(gemini.appendingPathComponent(root + "/brain"))
        where UUID(uuidString: dir.lastPathComponent) != nil {
          out.append(
            SourceFile(
              url: dir.appendingPathComponent(".system_generated/logs/transcript.jsonl"),
              format: .antigravity, key: "agy:" + dir.lastPathComponent, parent: ""))
        }
      }
    }
    return out
  }
}

final class Cursor {
  let file: SourceFile
  var session: JobLiveState
  private var offset: UInt64 = 0, inode: UInt64 = 0, modified = -1.0
  private var carry = Data(), checkpoint = Data(), skipping = false
  init(_ file: SourceFile, _ time: Double) {
    self.file = file
    session = JobLiveState(file.key, file.provider, time)
    session.parent = file.parent
  }
  func read() {
    let url = file.url
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
      attrs[.type] as? FileAttributeType == .typeRegular,
      let size = (attrs[.size] as? NSNumber)?.uint64Value,
      let stamp = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970,
      let node = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
    else { return }
    if size == offset, stamp == modified, node == inode { return }
    var reset = node != inode || size < offset || (size == offset && stamp != modified)
    guard let handle = try? FileHandle(forReadingFrom: url) else { return }
    defer { try? handle.close() }
    // A writer can truncate and regrow the same inode between polls.
    if !reset, !checkpoint.isEmpty {
      do {
        try handle.seek(toOffset: offset - UInt64(checkpoint.count))
        reset = try handle.read(upToCount: checkpoint.count) != checkpoint
      } catch { return }
    }
    if reset || file.format == .gemini {
      session = JobLiveState(file.key, file.provider, stamp)
      session.parent = file.parent
      offset = 0
      checkpoint = Data()
      carry = Data()
      skipping = false
    }
    inode = node
    modified = stamp
    if file.format == .gemini {
      guard size <= 64 * 1024 * 1024, let data = try? handle.readToEnd() else { return }
      let records: [Object]
      if url.pathExtension == "json" {
        guard let record = (try? JSONSerialization.jsonObject(with: data)) as? Object else {
          return
        }
        records = [record]
      } else {
        records = data.split(separator: 10, omittingEmptySubsequences: false).dropLast().compactMap
        {
          (try? JSONSerialization.jsonObject(with: $0)) as? Object
        }
      }
      GeminiAdapter.read(records, into: session, modified: stamp)
      offset = size
      return
    }
    func parse(_ data: Data) {
      if session.codexHistoryRemaining > 0 {
        session.codexHistoryRemaining -= 1
        return
      }
      guard let e = (try? JSONSerialization.jsonObject(with: data)) as? Object else { return }
      let t = timestamp(e["timestamp"] ?? e["created_at"], stamp)
      switch file.format {
      case .codex: CodexAdapter.read(e, into: session, at: t)
      case .claude: ClaudeAdapter.read(e, into: session, at: t)
      case .antigravity: AntigravityAdapter.read(e, into: session, at: t)
      case .gemini: break
      }
    }
    // Keep startup bounded for multi-gigabyte transcripts. Preserve identity and the first prompt.
    if offset == 0, size > 8 * 1024 * 1024 {
      let header = 256 * 1024
      // Codex may place the first child assignment after several hundred KiB of copied history.
      if let head = try? handle.read(upToCount: file.format == .codex ? 2 * header : header) {
        for line in head.split(separator: 10, omittingEmptySubsequences: false).dropLast() {
          if line.endIndex >= header,
            session.codexAgentPath.isEmpty || !session.briefTitle.isEmpty { break }
          parse(Data(line))
        }
      }
      session.partial = true
      // The gap breaks ordinal counting. Never discard the tail using a header-relative count.
      session.codexHistoryRemaining = 0
      offset = size - 4 * 1024 * 1024
      skipping = true
    }
    try? handle.seek(toOffset: offset)
    while let chunk = try? handle.read(upToCount: 262144), !chunk.isEmpty {
      offset += UInt64(chunk.count)
      checkpoint.append(chunk.suffix(128))
      checkpoint = Data(checkpoint.suffix(128))
      var start = chunk.startIndex
      while start < chunk.endIndex {
        let end = chunk[start...].firstIndex(of: 10) ?? chunk.endIndex
        if !skipping {
          if carry.count + (end - start) > 8 * 1024 * 1024 {
            carry = Data()
            skipping = true
            session.partial = true
            if session.codexHistoryRemaining > 0 { session.codexHistoryRemaining -= 1 }
          } else {
            carry.append(chunk[start..<end])
          }
        }
        guard end < chunk.endIndex else { break }
        if !skipping { parse(carry) }
        carry = Data()
        skipping = false
        start = end + 1
      }
    }
  }
}
