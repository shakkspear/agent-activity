import AppKit

extension AdapterTests {
  static func runDisplay(_ temp: URL) throws {
    let domain = "display-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(true, forKey: "externalImages")
    prefs.set(125, forKey: "thumbnail")
    let now = Date().timeIntervalSince1970 - 60
    let home = temp.appendingPathComponent("display")
    let paths = Locations(home: home, env: [:])
    let day = paths.codex.appendingPathComponent("2025/01/01")
    for dir in [day, paths.live] {
      try files.createDirectory(at: dir, withIntermediateDirectories: true)
      try files.copyItem(at: fixtures.appendingPathComponent("tide-chart.png"),
        to: dir.appendingPathComponent("chart.png"))
    }
    let args = #"{"path":"chart.png"}"#
    let events: [Object] = [
      ["type": "session_meta", "payload": ["id": "sample", "cwd": day.path]],
      ["type": "event_msg", "payload": ["type": "task_started"]],
      ["type": "response_item", "payload": ["type": "function_call", "name": "view_image",
        "arguments": args]],
    ]
    let log = try events.map { try JSONSerialization.data(withJSONObject: $0) + Data([10]) }
    try log.reduce(Data(), +).write(to: day.appendingPathComponent("rollout-sample.jsonl"))
    func publish(_ jobs: [String: Object]) throws {
      try JSONSerialization.data(withJSONObject: ["version": 1, "jobs": jobs])
        .write(to: paths.live.appendingPathComponent("index.json"))
    }
    try publish(["sample": ["started_at": now, "status": "running", "thumbnail": "chart.png"]])
    let m = Monitor(paths)
    func cards() -> [Card] {
      m.poll(now: now, enabled: [.codex, .live], toolsOnly: true, externalImages: true,
        options: DisplayOptions(prefs)).cards
    }
    let old = cards()
    expect(prefs.object(forKey: "showThumbnails") == nil && old.count == 2
      && old.allSatisfy { $0.picture.isEmpty }, "Legacy preferences suppress native and protocol images")
    prefs.set(true, forKey: "showThumbnails")
    let on = cards()
    expect(on.count == 2 && on.allSatisfy { $0.picture.hasSuffix("chart.png") },
      "Opt-in restores both thumbnails without new events")
    prefs.set(false, forKey: "showThumbnails")
    expect(cards().allSatisfy { $0.picture.isEmpty }, "Turning off hides cached images immediately")

    let parent = JobLiveState("p", .live, now)
    parent.begin(now)
    expect(Card(parent, now + 8).elapsed == formatElapsed(8), "Running root keeps own clock")
    parent.finish(.done, now + 10)
    expect(Card(parent, now + 20).elapsed == formatElapsed(10), "Solo completion freezes elapsed")
    let child = JobLiveState("c", .live, now + 2)
    child.begin(now + 2)
    parent.children = [ChildLink(job: child)]
    expect(Card(parent, now + 21).elapsed == formatElapsed(21), "Running child advances parent clock")
    child.finish(.done, now + 25)
    let nested = JobLiveState("n", .live, now + 3)
    nested.begin(now + 3)
    child.children = [ChildLink(job: nested)]
    expect(Card(parent, now + 31).elapsed == formatElapsed(31), "Grandchild keeps group clock moving")
    nested.finish(.failed, now + 32)
    expect(Card(parent, now + 40).elapsed == formatElapsed(32)
      && child.elapsedSeconds(now: now + 40) == 23, "Last descendant freezes group only")
    let group = Monitor(paths)
    func tick(_ t: Double) -> Snapshot {
      group.poll(now: now + t, enabled: [.live], toolsOnly: true)
    }
    let root: Object = ["started_at": now, "status": "done", "ended_at": now + 10]
    var kid: Object = ["started_at": now + 2, "parent_id": "p", "status": "running"]
    try publish(["p": root, "c": kid])
    expect(tick(20).cards.first?.running == true, "No linger while a child runs")
    kid["status"] = "done"
    kid["ended_at"] = now + 21
    try publish(["p": root, "c": kid])
    expect(tick(23).status.contains(tr("board.countdown", 3)), "Late poll counts from group end")
    expect(!tick(26).hasWork, "Close five seconds after actual group end")
  }
}
