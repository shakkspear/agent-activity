import CoreServices
import Foundation

/// Watch for new or resumed transcripts. Known open files are already tailed by Monitor.
final class DirectoryChanges {
  private final class Inbox {
    let lock = NSLock()
    var paths = Set<String>()
    var overflow = false
  }
  private let inbox = Inbox()
  private var stream: FSEventStreamRef?
  var isWatching: Bool { stream != nil }

  init(_ roots: [URL]) {
    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(inbox).toOpaque(),
      retain: { pointer in
        guard let pointer else { return nil }
        return UnsafeRawPointer(Unmanaged<Inbox>.fromOpaque(pointer).retain().toOpaque())
      },
      release: { pointer in
        if let pointer { Unmanaged<Inbox>.fromOpaque(pointer).release() }
      }, copyDescription: nil)
    let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
    stream = FSEventStreamCreate(
      nil,
      { _, context, count, rawPaths, flags, _ in
        guard let context else { return }
        let inbox = Unmanaged<Inbox>.fromOpaque(context).takeUnretainedValue()
        let paths = unsafeBitCast(rawPaths, to: NSArray.self)
        inbox.lock.lock()
        defer { inbox.lock.unlock() }
        for i in 0..<count {
          // Moving a populated folder into a watched tree need not emit file events.
          let movedDirectory = UInt32(
            kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagItemRenamed)
          if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0
            || flags[i] & movedDirectory == movedDirectory
          {
            inbox.overflow = true
          }
          guard let path = paths[i] as? String,
            path.hasSuffix(".jsonl") || path.hasSuffix(".json")
          else { continue }
          if inbox.paths.count < 256 { inbox.paths.insert(path) } else { inbox.overflow = true }
        }
      }, &context, roots.map(\.path) as CFArray,
      FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4, flags)
    if let stream {
      FSEventStreamSetDispatchQueue(
        stream, DispatchQueue(label: "activity.directory-events", qos: .utility))
      if !FSEventStreamStart(stream) {
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
      }
    }
  }

  func needsScan(known: Set<String>) -> Bool {
    inbox.lock.lock()
    defer { inbox.lock.unlock() }
    let needed = inbox.overflow || !inbox.paths.isSubset(of: known)
    inbox.paths.removeAll(keepingCapacity: true)
    inbox.overflow = false
    return needed
  }

  deinit {
    if let stream {
      FSEventStreamStop(stream)
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
    }
  }
}
