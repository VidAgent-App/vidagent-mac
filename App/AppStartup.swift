import Foundation

/// Restored Mac windows share one library and one startup. A window disappearing must not cancel
/// imports or reconnect everything again in the next window.
@MainActor
final class AppStartup {
  private var task: Task<Void, Never>?

  func run(_ action: @escaping @MainActor () async -> Void) async {
    if task == nil { task = Task { await action() } }
    await task?.value
  }
}
