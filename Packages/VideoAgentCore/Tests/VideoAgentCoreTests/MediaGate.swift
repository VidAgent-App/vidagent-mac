import Foundation
import Testing

/// The tests run at once (plain `swift test`), except the ones that read, render or encode media: those carry
/// `.media` and go through one gate, a few at a time, whichever suite they're in.
///
/// Why a gate and not `.serialized`: `.serialized` only stops a suite's own tests running beside each other. With
/// every suite started at once there were still dozens of readers and encoders open together, each holding one of
/// Swift's shared threads while AVFoundation worked, until none was left for AVFoundation to finish on: the run hung
/// at 0% CPU. The gate counts across suites.
///
/// Put `.media` on a suite (each of its tests waits its turn) or on a single `@Test`. A suite that is also
/// `.serialized` takes one place for all of its tests, one after another, so it isn't sent to the back of the line
/// after each. A test that only works on the edit's numbers doesn't need it. `VA_TEST_MEDIA_WIDTH=<n>` changes how
/// many run at once (1 is one at a time).
struct MediaTrait: TestTrait, SuiteTrait, TestScoping {
  var isRecursive: Bool { true }

  /// Set for the tests of a one-at-a-time suite that already holds a place.
  @TaskLocal static var hasAPlace = false

  func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
    if test.isSuite { return test.traits.contains { $0 is ParallelizationTrait } ? self : nil }
    return testCase == nil ? nil : self
  }

  func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
    if Self.hasAPlace { return try await function() }
    await MediaGate.shared.enter()
    do { try await Self.$hasAPlace.withValue(true) { try await function() } } catch { await MediaGate.shared.leave(); throw error }
    await MediaGate.shared.leave()
  }
}

extension Trait where Self == MediaTrait {
  /// Reads, renders or encodes media: runs a few at a time across the whole suite (MediaGate.swift).
  static var media: Self { MediaTrait() }
}

/// A counting gate, first come first served.
actor MediaGate {
  /// A quarter of the cores, between 2 and 6: each media test reads, draws and encodes on several threads of its own.
  static let shared = MediaGate(width: ProcessInfo.processInfo.environment["VA_TEST_MEDIA_WIDTH"].flatMap { Int($0) }
                                  ?? min(6, max(2, ProcessInfo.processInfo.activeProcessorCount / 4)))

  private var free: Int
  private var waiting: [CheckedContinuation<Void, Never>] = []

  init(width: Int) { free = max(1, width) }

  func enter() async {
    if free > 0 { free -= 1; return }
    await withCheckedContinuation { waiting.append($0) }
  }

  func leave() {
    if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
  }
}
