import Foundation
import Testing

/// Which tests run when.
///
/// - **Quick**, plain `swift test`: everything except the slow tests. What a pull request runs.
/// - **Full**, `VA_FULL_TESTS=1 swift test`: the slow ones too.
/// - **Quarantined**: a test that fails without the code changing. In neither set until it's fixed, so it can't hold
///   anyone up; `VA_QUARANTINED_TESTS=1` runs them.
enum TestSets {
  static let full = on("VA_FULL_TESTS")
  static let quarantined = on("VA_QUARANTINED_TESTS")

  private static func on(_ name: String) -> Bool {
    guard let value = ProcessInfo.processInfo.environment[name] else { return false }
    return !value.isEmpty && value != "0"
  }
}

extension Trait where Self == ConditionTrait {
  /// Takes ten seconds or more on its own: in the full set only. When you change what it covers, run it yourself:
  /// `VA_FULL_TESTS=1 swift test --filter <its suite>`.
  static var slow: Self { .enabled(if: TestSets.full, "slow: runs in the full set (VA_FULL_TESTS=1)") }

  /// Fails without the code changing: left out until it's fixed. Say what was seen and when.
  static func quarantined(_ why: Comment) -> Self { .enabled(if: TestSets.quarantined, why) }
}
