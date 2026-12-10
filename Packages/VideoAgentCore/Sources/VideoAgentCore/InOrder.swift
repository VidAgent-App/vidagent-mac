import Foundation

/// Work done side by side, handed on in order.
public enum InOrder {
  /// `work` done for each of `items`, `width` at a time, each result handed to `each` (with its place) in the items'
  /// order as soon as it and every one before it are done: picks copied side by side still join in the order picked.
  /// Every item is handed on, cancelled or not: `work` checks for cancelling itself (and gives its "nothing" then).
  @MainActor public static func run<T: Sendable, R: Sendable>(_ items: [T], width: Int = 4, _ work: @escaping @MainActor @Sendable (T) async -> R,
                                                            each: @MainActor (Int, R) -> Void) async {
    guard !items.isEmpty else { return }
    let width = max(1, width)
    await withTaskGroup(of: (Int, R).self) { g in
      var started = 0, handed = 0, done: [Int: R] = [:]
      while started < min(width, items.count) {
        let k = started, item = items[k]
        g.addTask { @MainActor in (k, await work(item)) }
        started += 1
      }
      for await (k, r) in g {
        done[k] = r
        while let r = done.removeValue(forKey: handed) { each(handed, r); handed += 1 }
        if started < items.count {
          let k = started, item = items[k]
          g.addTask { @MainActor in (k, await work(item)) }
          started += 1
        }
      }
    }
  }
}
