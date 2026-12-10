// How the free voice makes one piece of speech, apart from the model, so the rules can be tested without it.
//
// Why there are rules: when the graphics chip's work for a piece fails, MLX reports it through an error handler and
// carries on. The model's library then read that piece's samples, which were never made, and the read ended the app
// (EXC_BAD_ACCESS at 0 in MLXArray.asArray). So the app checks for an error before it reads a piece (that check is the
// `attempt` closure's, in the app). A try that reported an error is thrown away unread. The model is dropped, because its
// state after a failure is in doubt, and the piece is made again with a fresh copy (a try refused only because the app
// left the screen keeps the model). After `tries` failed tries the making ends with a plain sentence and the project as
// it was.
import Foundation

public enum FreeVoicePiece {
  /// What the person reads when the free voice can't make a script.
  public static let failure = "Ivy couldn't make this. Try again."
  /// Tries at one piece, the first included.
  public static let tries = 3

  public struct Failure: LocalizedError, Equatable {
    public var errorDescription: String? { FreeVoicePiece.failure }
    public init() {}
  }

  /// How a failed try is tried again.
  public enum Again: Equatable, Sendable {
    /// With the model as it is: the app only left the screen mid-piece, and its graphics-chip work was refused.
    case sameModel
    /// With the model let go of and loaded afresh: MLX reported an error, so its state is in doubt.
    case freshModel
  }

  /// One piece. Before each try it waits until the app may use the graphics chip (`waitOnScreen`) and gets the model
  /// (`load`, which reuses one already loaded). `attempt` makes the piece and throws if MLX reported an error, without
  /// reading anything. A thrown try is logged, and `again` says how to try once more: with the same model, with a fresh
  /// one (`unload` first), or not at all (nil: an error another try can't fix), which ends it with `Failure`. After
  /// `tries` tries in all it ends with `Failure` too. Cancelling the task ends it at once with CancellationError.
  public static func make<Model, Samples>(
    waitOnScreen: () async -> Void,
    load: () async throws -> Model,
    attempt: (Model) async throws -> Samples,
    unload: () async -> Void,
    again: (Error) async -> Again?,
    log: (String) -> Void
  ) async throws -> Samples {
    for n in 1...tries {
      await waitOnScreen()
      try Task.checkCancellation()
      do {
        let model = try await load()
        return try await attempt(model)
      } catch {
        if error is CancellationError || Task.isCancelled { throw CancellationError() }
        log("FreeVoice: try \(n) of \(tries) at a piece failed: \(error)")
        switch await again(error) {
        case .sameModel: break
        case .freshModel: await unload()
        case nil: await unload(); throw Failure()
        }
      }
    }
    throw Failure()
  }
}
