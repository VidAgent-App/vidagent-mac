// The fingers on the timeline editor's preview moving, pinching and turning the selected clip (App/UI/TimelineKeyframes.swift,
// ClipPlaceGestures), as the shared LayerFingers moves texts and stickers: each part of the gesture (move, size, turn)
// works from the clip as it was when that part began, since each gesture's value (a drag's translation, a pinch's
// magnification, a turn's rotation) counts from that part's own start; a part's start is set once when it begins and
// cleared only when it ends; the one undo step comes when the last part ends, named by what was done. While two fingers
// pinch or turn, the drag one of them makes is left out (the clip doesn't slide under a pinch); a drag still going when
// they lift carries on from where the clip is then, without a jump. Pure bookkeeping, tested on its own.
import Foundation

public struct PlaceFingers: Sendable {
  public enum Part: String, Sendable { case move = "Move", size = "Size", turn = "Turn" }
  /// A clip's place: the edit's pixels from where it sits, its size and its turn (degrees, a plain number).
  public struct Place: Equatable, Sendable {
    public var x: Double, y: Double, zoom: Double, rotate: Double
    public init(x: Double = 0, y: Double = 0, zoom: Double = 1, rotate: Double = 0) { self.x = x; self.y = y; self.zoom = zoom; self.rotate = rotate }
  }
  /// The parts going, each with the place when it began.
  public private(set) var parts: [Part: Place] = [:]
  /// The parts this gesture has had.
  public private(set) var used: Set<Part> = []
  /// The drag was left out while a pinch or turn went on: when it's next counted, it starts again from where the clip is.
  private var dragHeld = false
  public init() {}

  /// Whether a gesture is going (a part has begun and not ended): the first update of one starts its undo step.
  public var going: Bool { !parts.isEmpty }

  /// A drag's update: `dx`, `dy` the edit's pixels from where the drag began. Nil: left out (a pinch or turn is going).
  public mutating func move(dx: Double, dy: Double, now: Place) -> Place? {
    if parts[.size] != nil || parts[.turn] != nil {
      // (also a drag that began under the pinch, two fingers landing together: its translation counts from then, so
      // when it's first counted it must start from where the clip is, less what it has already travelled)
      dragHeld = true
      return nil
    }
    if parts[.move] == nil || dragHeld {
      // its start: where the clip is, less the distance already dragged (so a drag carried on after a pinch doesn't jump)
      parts[.move] = Place(x: now.x - (dragHeld ? dx : 0), y: now.y - (dragHeld ? dy : 0), zoom: now.zoom, rotate: now.rotate)
      dragHeld = false
      used.insert(.move)
    }
    let base = parts[.move]!
    var p = now
    p.x = base.x + dx; p.y = base.y + dy
    return p
  }
  /// A pinch's update: `scale` its magnification from where it began.
  public mutating func size(_ scale: Double, now: Place) -> Place {
    let base = begin(.size, now)
    var p = now
    p.zoom = base.zoom * scale
    return p
  }
  /// A turn's update: `degrees` turned from where it began (on and on, past a full turn).
  public mutating func turn(_ degrees: Double, now: Place) -> Place {
    let base = begin(.turn, now)
    var p = now
    p.rotate = base.rotate + degrees
    return p
  }
  private mutating func begin(_ part: Part, _ now: Place) -> Place {
    if let base = parts[part] { return base }
    parts[part] = now
    used.insert(part)
    return now
  }

  /// A part ended: only that one goes. When none are left, the undo step's name (Size, then Turn, then Move, by what was
  /// done); nil while others are still going, or when the part hadn't begun.
  public mutating func end(_ part: Part) -> String? {
    if part == .move { dragHeld = false }                 // (also a drag that was only ever left out)
    guard parts.removeValue(forKey: part) != nil else { return nil }
    guard parts.isEmpty else { return nil }
    defer { used = [] }
    return (used.contains(.size) ? Part.size : used.contains(.turn) ? .turn : .move).rawValue
  }

  /// Everything dropped (the gesture's step was closed elsewhere, or the view went away): the next update begins anew.
  public mutating func reset() { parts = [:]; used = []; dragHeld = false }
}
