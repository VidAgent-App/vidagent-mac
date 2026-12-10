import Testing
@testable import VideoAgentCore

/// How the free voice makes one piece: a failed try is never read, the model is dropped and loaded afresh, and a
/// making that keeps failing ends with a plain sentence.
@Suite struct FreeVoicePieceTests {
  struct ModelError: Error {}          // stands in for MLX's error (MLXError in the app)
  struct OtherError: Error {}
  struct AwayError: Error {}           // the graphics chip refused while the app was off screen

  /// Everything the rules did, in order, and the model each try got (a new number each time it's loaded).
  final class Record: @unchecked Sendable {
    var steps: [String] = []
    var loaded = 0, current: Int?
    func load() -> Int {
      if let current { steps.append("reuse \(current)"); return current }
      loaded += 1; current = loaded; steps.append("load \(loaded)"); return loaded
    }
    func unload() { steps.append("unload"); current = nil }
  }

  private func run(_ r: Record, _ attempt: @escaping (Int) async throws -> String) async throws -> String {
    try await FreeVoicePiece.make(
      waitOnScreen: { r.steps.append("wait") },
      load: { r.load() },
      attempt: { model in r.steps.append("try with \(model)"); return try await attempt(model) },
      unload: { r.unload() },
      again: { $0 is ModelError ? .freshModel : $0 is AwayError ? .sameModel : nil },
      log: { r.steps.append("log: \($0.prefix(21))") })
  }

  @Test func aPieceThatWorksIsMadeOnceWithTheLoadedModel() async throws {
    let r = Record()
    #expect(try await run(r) { _ in "samples" } == "samples")
    #expect(r.steps == ["wait", "load 1", "try with 1"])
  }

  @Test func aFailedTryIsDroppedAndMadeAgainWithAFreshModel() async throws {
    let r = Record()
    let made = try await run(r) { model in
      if model == 1 { throw ModelError() }
      return "samples from model \(model)"
    }
    #expect(made == "samples from model 2")
    #expect(r.steps == ["wait", "load 1", "try with 1", "log: FreeVoice: try 1 of 3", "unload",
                        "wait", "load 2", "try with 2"])
  }

  @Test func aPieceThatKeepsFailingEndsWithAPlainSentence() async {
    let r = Record()
    await #expect(throws: FreeVoicePiece.Failure()) { try await run(r) { _ in throw ModelError() } }
    #expect(r.loaded == 3)
    #expect(r.steps.filter { $0 == "unload" }.count == 3)
    #expect(FreeVoicePiece.Failure().localizedDescription == "Ivy couldn't make this. Try again.")
  }

  @Test func anErrorAnotherTryCantFixEndsAtOnce() async {
    let r = Record()
    await #expect(throws: FreeVoicePiece.Failure()) { try await run(r) { _ in throw OtherError() } }
    #expect(r.loaded == 1)
    #expect(r.steps.last == "unload")
  }

  @Test func aModelThatWontLoadCountsAsATry() async {
    let r = Record()
    await #expect(throws: FreeVoicePiece.Failure()) {
      try await FreeVoicePiece.make(waitOnScreen: {}, load: { () async throws -> Int in r.loaded += 1; throw ModelError() },
                                    attempt: { (_: Int) in "never" }, unload: { r.unload() }, again: { _ in .freshModel }, log: { _ in })
    }
    #expect(r.loaded == 3)
  }

  @Test func cancellingStopsAtOnceWithoutAnotherTry() async {
    let r = Record()
    await #expect(throws: CancellationError.self) { try await run(r) { _ in throw CancellationError() } }
    #expect(r.loaded == 1)
    #expect(!r.steps.contains("unload"))
  }

  @Test func aMakingCancelledWhileItWaitsDoesntStartATry() async {
    let r = Record()
    let making = Task {                   // (its own task, cancelled from inside its wait: × while the app was away)
      try await FreeVoicePiece.make(waitOnScreen: { withUnsafeCurrentTask { $0?.cancel() } },
                                    load: { r.load() }, attempt: { _ in "samples" }, unload: { r.unload() },
                                    again: { _ in .freshModel }, log: { _ in })
    }
    await #expect(throws: CancellationError.self) { try await making.value }
    #expect(r.loaded == 0)
  }

  @Test func aTryRefusedBecauseTheAppLeftKeepsTheModel() async throws {
    let r = Record()
    let made = try await run(r) { model in
      if r.steps.filter({ $0.hasPrefix("try") }).count == 1 { throw AwayError() }
      return "samples from model \(model)"
    }
    #expect(made == "samples from model 1")
    #expect(r.steps == ["wait", "load 1", "try with 1", "log: FreeVoice: try 1 of 3", "wait", "reuse 1", "try with 1"])
  }

  @Test func aTryThatFailsAsTheMakingIsCancelledIsntTriedAgain() async {
    let r = Record()
    let making = Task {
      try await FreeVoicePiece.make(waitOnScreen: {}, load: { r.load() },
                                    attempt: { (_: Int) -> String in withUnsafeCurrentTask { $0?.cancel() }; throw ModelError() },
                                    unload: { r.unload() }, again: { _ in .freshModel }, log: { _ in })
    }
    await #expect(throws: CancellationError.self) { try await making.value }
    #expect(r.loaded == 1)
    #expect(!r.steps.contains("unload"))
  }
}
