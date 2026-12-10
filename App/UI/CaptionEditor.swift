// What the timeline's caption inspector shows for a caption's font weight and keyword highlights.
import Foundation

enum CaptionEditor {
  static func weightName(_ w: Int) -> String {
    [100: "Thin", 200: "Extra light", 300: "Light", 400: "Regular", 500: "Medium", 600: "Semibold", 700: "Bold", 800: "Extra bold", 900: "Black"][w] ?? "\(w)"
  }

  /// The keyword highlight colours a caption starts with.
  static let keywordPalette = ["#2BF82A", "#FDFA14", "#F01916"]
}
