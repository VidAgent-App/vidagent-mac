// The timeline's filmstrip, one drawing for the main track's clips and the overlay lane's rows: a tile every `tile`
// points along a block, only the ones on screen, each the frame Filmstrip has made (or is making, off the main thread,
// and keeps) for the footage moment the caller says is under the tile's middle. A clip passes its speed and curve; an
// overlay its trim, speed, curve and Reverse (ClipOverlayItem.source); a photo its one picture.
import SwiftUI

struct FilmstripTiles: View {
  let filmstrip: Filmstrip
  let clip: String
  /// A photo (a photo overlay, a Freeze's still): its one picture on every tile.
  var photo = false
  let height: CGFloat, tile: CGFloat
  /// The part of the block on screen, in its own points from its left edge.
  let lo: CGFloat, hi: CGFloat
  /// The footage second under a point this far into the block.
  let source: (CGFloat) -> Double

  var body: some View {
    if hi > lo, tile > 0, height > 0 {
      // Only observe `filmstrip.revision` for clips that actually intersect the visible strip page.
      let _ = filmstrip.revision
      let first = max(0, Int(floor(lo / tile)))
      let last = max(first, Int(floor(max(lo, hi - 0.001) / tile)))
      let originX = CGFloat(first) * tile
      let spanW = CGFloat(last - first + 1) * tile
      let photoImage: UIImage? = photo ? filmstrip.frame(clip, at: 0, photo: true) : nil
      let tileImages: [UIImage?] = photo ? [] : (first...last).map { k in
        filmstrip.frame(clip, at: source(CGFloat(k) * tile + tile / 2), photo: false)
      }
      // Single async Canvas per visible clip draws base 160px frames aspect-filled inside each tile rect,
      // eliminating 3,600+ cg.cropping() backing-store copies and off-main-thread rasterizing on scroll.
      Canvas(rendersAsynchronously: true) { ctx, _ in
        let placeholder = VA.text.opacity(0.08)
        @inline(__always)
        func drawAspectFill(_ resolved: GraphicsContext.ResolvedImage, imgSize: CGSize, in rect: CGRect) {
          guard imgSize.width > 0, imgSize.height > 0 else {
            ctx.draw(resolved, in: rect)
            return
          }
          let scale = max(rect.width / imgSize.width, rect.height / imgSize.height)
          let dw = imgSize.width * scale
          let dh = imgSize.height * scale
          let drawRect = CGRect(x: rect.midX - dw / 2, y: rect.midY - dh / 2, width: dw, height: dh)
          var clipped = ctx
          clipped.clip(to: Path(rect))
          clipped.draw(resolved, in: drawRect)
        }
        if photo {
          let resolved = photoImage.map { ctx.resolve(Image(uiImage: $0)) }
          let sz = photoImage?.size ?? .zero
          for idx in 0...(last - first) {
            let rect = CGRect(x: CGFloat(idx) * tile, y: 0, width: tile, height: height)
            if let resolved {
              drawAspectFill(resolved, imgSize: sz, in: rect)
            } else {
              ctx.fill(Path(rect), with: .color(placeholder))
            }
          }
        } else {
          var resolvedCache: [ObjectIdentifier: GraphicsContext.ResolvedImage] = [:]
          for (idx, img) in tileImages.enumerated() {
            let rect = CGRect(x: CGFloat(idx) * tile, y: 0, width: tile, height: height)
            if let img {
              let id = ObjectIdentifier(img)
              let resolved = resolvedCache[id] ?? {
                let r = ctx.resolve(Image(uiImage: img))
                resolvedCache[id] = r
                return r
              }()
              drawAspectFill(resolved, imgSize: img.size, in: rect)
            } else {
              ctx.fill(Path(rect), with: .color(placeholder))
            }
          }
        }
      }
      .frame(width: spanW, height: height)
      .offset(x: originX)
      // A picture wider than its tile (footage shot sideways) still reaches past it for touches, clipped or not: the
      // first one reached over the clip before, its end handle under it, and took the drag. The block under it takes
      // them (an overlay's row: its tap, its drag, its handles).
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
}
