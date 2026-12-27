// Standalone runner because test.sh compiles an explicit list of test files.
// mkdir -p build && swiftc -D APP_TEST -D ENGINE_TEST -swift-version 5 -target "$(uname -m)-apple-macos26.0" Sources/*.swift Tests/EngineTests.swift -o build/engine-tests
// ACTIVITY_RESOURCES="$PWD/Resources" build/engine-tests -AppleLanguages '(en)'
#if ENGINE_TEST
import Foundation

@main
enum EngineTests {
  static var failures = 0
  static var checks = 0

  static func check(_ ok: Bool, _ description: String) {
    checks += 1
    if !ok { failures += 1 }
    print(ok ? "PASS" : "FAIL", description)
  }

  static func main() throws {
    codexUsage()
    codexFailure()
    print("\(checks) checks, \(failures) failures")
    if failures != 0 { exit(1) }
  }

  static func codexUsage() {
    let s = JobLiveState("codex:sample", .codex, 1)
    func count(_ n: Int) {
      CodexAdapter.read(["type": "event_msg", "payload": [
        "type": "token_count", "info": ["total_token_usage": ["total_tokens": n]],
      ]], into: s, at: 2)
    }
    count(10)
    check(s.reportedTokens == 10, "Legacy Codex usage works without thread records")
    CodexAdapter.read(["type": "token_usage_record", "payload": [
      "thread_id": "sample", "thread_token_usage": ["total_tokens": 70],
    ]], into: s, at: 3)
    count(50)
    check(s.reportedTokens == 70, "Lower token_count cannot undo cumulative thread usage")
    count(80)
    check(s.reportedTokens == 80, "A newer higher usage snapshot still advances the counter")
  }

  static func codexFailure() {
    let s = JobLiveState("codex:sample", .codex, 1)
    s.begin(1)
    CodexAdapter.read(["type": "event_msg", "payload": [
      "type": "task_complete", "error": ["message": "Sample", "codex_error_info": "test"],
    ]], into: s, at: 3)
    check(Card(s, 4).failed && s.endedAt == 3, "Codex completion with an error is a failure")
    s.begin(5)
    CodexAdapter.read(["type": "event_msg", "payload": [
      "type": "task_complete", "error": NSNull(),
    ]], into: s, at: 7)
    check(s.status == .done, "A null error on the next turn still means success")
  }
}
#endif
