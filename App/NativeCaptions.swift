// Native captions: a caption item's sprites painted by the app (CaptionPainter, Core Text + Core Graphics) instead of
// snapshotted from WebKit. A snapshot costs two animation frames and a screen update (~75 ms on an iPhone 17 Pro) and a
// word's pop is a new picture every frame, so captions were most of a render's captures. WebKit still lays the line
// out: va-native-captions.js reads the item at the sprite's time (no frame wait, no snapshot) as a display list, and
// the painter draws it on the same pixels a snapshot would cover. Only styles checked against WebKit (frame PSNR) are
// painted; an item using anything the painter doesn't draw is captured from WebKit as before.
// Off for now: UserDefaults nativeCaptions = true turns it on.
import Foundation
import CoreGraphics
import UIKit
import WebKit
import CoreText
import VideoAgentCore

@MainActor
enum NativeCaptions {
  /// Off unless UserDefaults nativeCaptions is true: the Mac's captures are drawn at another scale and haven't been
  /// checked against the painter yet.
  static var enabled: Bool { UserDefaults.standard.object(forKey: "nativeCaptions") as? Bool ?? false }

  /// Bumped when the painter's pixels change, so cached sprites and chunks from an older painter aren't reused.
  static let version = "nc2"

  /// The caption styles painted natively: those whose frames match WebKit's capture closely enough (the rest stay
  /// WebKit's). Check a new or changed style against WebKit's capture (nativeCaptionsAllStyles) before adding it.
  static let styles: Set<String> = [
    "hype", "explosive", "vibrant", "default", "fast", "minimalist", "neo-minimal", "retro-gaming",
  ]

  /// Benchmarks: every style painted natively (UserDefaults nativeCaptionsAllStyles), to check new ones against WebKit.
  static var allStyles: Bool {
    #if DEBUG
    UserDefaults.standard.bool(forKey: "nativeCaptionsAllStyles")
    #else
    false
    #endif
  }

  /// The caption items of `m` (a MotionDoc's JSON) to paint natively.
  static func items(_ json: String) -> Set<String> {
    guard enabled, let o = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], let items = o["items"] as? [[String: Any]] else { return [] }
    return Set(items.compactMap { it in
      guard (it["type"] as? String) == "caption", let id = it["id"] as? String,
            let style = (it["fields"] as? [String: Any])?["style"] as? String, styles.contains(style) || allStyles else { return nil }
      return id
    })
  }

  enum Sprite {
    case painted(CGImage, x: Int, y: Int)
    case nothing
    /// the item uses something the painter doesn't draw (why): capture it from WebKit
    case unsupported(String)
  }

  /// Caption item `id` at t, painted: as HFOverlay.sprite returns it (the same rect, on the same pixels).
  static func sprite(on v: HFOverlay, at t: Double, id: String, waitForForeground: Double) async throws -> Sprite {
    let deadline = Date().addingTimeInterval(waitForForeground)
    while !Platform.canDrawGraphics {        // the page still has to lay out, as for a capture
      if Date() > deadline { throw RenderErrorText(Platform.offScreenHint) }
      try await Task.sleep(for: .milliseconds(500))
    }
    let got = try await v.web.callAsyncJavaScript("return window.__vaNative ? await window.__vaNative(id, t) : {unsupported: 'no helper'};",
                                                  arguments: ["t": t, "id": id], contentWorld: .page)
    guard let raw = got as? [String: Any] else { return .nothing }
    if let why = raw["unsupported"] as? String { return .unsupported(why) }
    guard let visual = (raw["visual"] as? [NSNumber])?.map(\.doubleValue), let (x0, y0, x1, y1, _) = v.spriteRect(visual) else { return .nothing }
    let data = try JSONSerialization.data(withJSONObject: raw)
    let z = v.captureZ, dpr = Double(v.web.window?.screen.scale ?? UIScreen.main.scale), rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    #if DEBUG
    if UserDefaults.standard.bool(forKey: "nativeCaptionsDump") {   // with where it's painted, to paint it again on the Mac
      let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("native-dump")
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      var dump = raw; dump["paint"] = ["z": z, "dpr": dpr, "rect": [x0, y0, x1, y1]]
      try? JSONSerialization.data(withJSONObject: dump).write(to: dir.appendingPathComponent(String(format: "%@-%07.3f.json", id.replacingOccurrences(of: ":", with: "_"), t)))
    }
    #endif
    let list: CaptionDisplayList
    do { list = try JSONDecoder().decode(CaptionDisplayList.self, from: data) } catch { return .unsupported("display list: \(error)") }
    var files: [String: URL] = [:]
    for f in list.faces { if let u = fontFile(f.url) { files[f.url] = u } }
    do {
      let img = try await Task.detached(priority: .userInitiated) { [files] in
        try CaptionPainter.paint(list, z: z, dpr: dpr, rect: rect, fontFile: { files[$0] })
      }.value
      return .painted(img, x: Int(x0), y: Int(y0))
    } catch let e as CaptionPaintError { return .unsupported(e.description) }
  }


  /// A face's file, as VAScheme serves va://font/<file>: the app's own, else the motion runtime's, or MyFonts (mine/<file>).
  static func fontFile(_ url: String) -> URL? {
    guard url.hasPrefix("va://font/") else { return nil }
    let name = String(url.dropFirst("va://font/".count)).removingPercentEncoding ?? ""
    if name.hasPrefix("mine/") {
      let file = String(name.dropFirst("mine/".count))
      guard !file.isEmpty, !file.contains("/"), !file.contains("..") else { return nil }
      let local = MyFonts.folder.appendingPathComponent(file)
      return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }
    guard !name.isEmpty, !name.contains("/"), !name.contains("..") else { return nil }      // google/… are WOFF2: WebKit draws those
    if name == "SchibstedGrotesk.ttf" { return Graphics.fontURL }
    return Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: (name as NSString).pathExtension)
      ?? MotionFiles.file("fonts/" + name)
  }
}
