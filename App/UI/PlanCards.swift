// A wrapping row layout, shared by the editor's chip lists (filler words, transcript, caption highlights, searches).
import SwiftUI

/// Lays its children out in rows, wrapping to the next row when one is full.
struct WrapLayout: Layout {
  var spacing: CGFloat = 8
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = arrange(proposal.width ?? .infinity, subviews)
    return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
  }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in arrange(bounds.width, subviews) {
      var x = bounds.minX
      for i in row.items {
        let s = subviews[i].sizeThatFits(.unspecified)
        subviews[i].place(at: CGPoint(x: x, y: y + (row.height - s.height) / 2), proposal: ProposedViewSize(s))
        x += s.width + spacing
      }
      y += row.height + spacing
    }
  }
  private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }
  private func arrange(_ maxWidth: CGFloat, _ subviews: Subviews) -> [Row] {
    var rows = [Row()]
    for i in subviews.indices {
      let s = subviews[i].sizeThatFits(.unspecified)
      if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + s.width > maxWidth { rows.append(Row()) }
      var r = rows[rows.count - 1]
      r.width += (r.items.isEmpty ? 0 : spacing) + s.width
      r.height = max(r.height, s.height)
      r.items.append(i)
      rows[rows.count - 1] = r
    }
    return rows
  }
}
