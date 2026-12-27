import AppKit

/// Cards name the level the log reports. Only xhigh and above have the particle wave.
extension AdapterTests {
  static func runEffort() {
    let board = Board()
    let surface = Surface(board: board)
    surface.frame = NSRect(x: 0, y: 0, width: 600, height: 354)
    let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    func waves(_ job: JobLiveState, on: Bool = true) -> Int {
      board.options.waves = on
      board.cards = [Card(job, 2, board.options)]
      RunLoop.main.run(until: Date() + 0.05)
      surface.layoutSubtreeIfNeeded()
      func count(_ view: NSView) -> Int {
        (view is WaveSurface ? 1 : 0) + view.subviews.reduce(0) { $0 + count($1) }
      }
      return count(surface)
    }
    func protocolJob(_ level: String) -> JobLiveState {
      let job = JobLiveState("live:x", .live, 1)
      job.begin(1, "Sample")
      job.effort = level
      return job
    }
    let levels: [(raw: String, name: String, wave: Bool)] = [
      ("low", "Low", false), ("medium", "Medium", false), ("high", "High", false),
      ("xhigh", "xHigh", true), ("max", "Max", true), ("ultra", "Ultra", true),
      ("HIGH", "High", false), ("XHigh", "xHigh", true), ("Turbo-2", "Turbo-2", false),
      ("", "", false),
    ]
    for level in levels {
      let job = protocolJob(level.raw)
      let card = Card(job, 2)
      expect(card.effort == level.name && card.hasWave == level.wave,
        "Effort '\(level.raw)' reads '\(level.name)', wave \(level.wave)")
      expect(waves(job) == (level.wave && !still ? 1 : 0),
        "The card for '\(level.raw)' draws \(level.wave ? "a wave" : "no wave")")
    }
    expect(waves(protocolJob("max"), on: false) == 0, "The wave switch still turns it off")

    let codex = JobLiveState("codex:x", .codex, 1)
    func turn(_ level: String) {
      CodexAdapter.read(["type": "turn_context", "payload": ["model": "gpt-6.2", "effort": level]],
        into: codex, at: 1)
    }
    turn("xhigh")
    expect(Card(codex, 2).effort == "xHigh" && Card(codex, 2).hasWave, "Codex level from its log")
    turn("medium")
    expect(Card(codex, 2).effort == "Medium" && !Card(codex, 2).hasWave,
      "A Codex card follows a level change")

    let claude = JobLiveState("claude:x", .claude, 1)
    func answer(_ fields: Object) {
      var row: Object = ["type": "assistant", "sessionId": "x", "message": Object()]
      row.merge(fields) { $1 }
      ClaudeAdapter.read(row, into: claude, at: 1)
    }
    answer([:])
    expect(Card(claude, 2).effort.isEmpty, "No reported level means no label")
    answer(["effort": "high", "perTurnEffort": "max"])
    expect(Card(claude, 2).effort == "Max" && Card(claude, 2).hasWave, "Claude per-turn level wins")
    answer(["effort": "high", "perTurnEffort": NSNull()])
    expect(Card(claude, 2).effort == "High" && !Card(claude, 2).hasWave,
      "A Claude card follows a level change")

    let gemini = JobLiveState("agy:x", .gemini, 1)
    gemini.model = "gemini-4-neon-xhigh"
    expect(Card(gemini, 2).effort == "xHigh" && Card(gemini, 2).hasWave
      && Card(gemini, 2).model == "Gemini 4 Neon", "Antigravity level from the model ID suffix")
    gemini.model = "gemini-4-neon-high"
    expect(Card(gemini, 2).effort == "High" && !Card(gemini, 2).hasWave,
      "An Antigravity card follows a level change")
    gemini.model = "gemini-2-5-flash"
    expect(Card(gemini, 2).effort.isEmpty && Card(gemini, 2).model == "Gemini 2.5 Flash",
      "A model ID without a level is left alone")

    let labelled = protocolJob("high")
    labelled.tier = "work"
    expect(Card(labelled, 2).tier == "WORK" && Card(labelled, 2).effort == "High",
      "A protocol label stays next to the level")
    labelled.tier = "High"
    expect(Card(labelled, 2).tier.isEmpty, "A protocol label that repeats the level is dropped")
  }
}
