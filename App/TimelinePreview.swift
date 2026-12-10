// The timeline editor's preview and filmstrip. The preview plays the cut's footage straight from the clips (an
// AVComposition rebuilt after every change, a sped-up piece scaled with its pitch kept, or with Change audio pitch on its
// sound on a second track whose pitch follows the speed), each frame drawn in Core Image as the render draws it: framed
// (Framing: its crop or a centred fill, bars, its tilt), its Video quality, and graded (the edit's grade with the
// piece's own and its Adjust, live from PreviewLook), so trims, splits, speeds and colour show at once. The
// transitions set by hand at the cuts are drawn as the render draws them (the outgoing shot's last frame kept as it
// plays past). Captions and graphics aren't drawn here; the saved edit renders them.
// Photos play as gaps the editor covers with the picture, drawn by the same steps (drawnPhoto). The audio lane's
// tracks (music, voice-over, a clip's extracted sound, a built-in sound effect) play on a sound track per row of the lane, with their volume and fades (mix).
// A video with Reduce noise plays its cleaned sound (CleanVoice), as the render cleans it.
import AVFoundation
import MediaToolbox
import CryptoKit
import CoreImage
import ImageIO
import UIKit
import VideoAgentCore

@MainActor
enum TimelinePreview {
  /// A photo piece the view draws over its gap: how it's placed, its file, how far it pushes in over the shot (0: it
  /// holds still).
  struct PhotoShot {
    let span: PreviewLook.Span
    let file: URL
    let frozen: EditDocument.Frozen?
    var pushIn: Double
    var from: Double { span.from }
    var to: Double { span.to }

    init(_ p: TimelineCut.Piece, index: Int, from: Double, file: URL, editWidth: Double) {
      span = .init(from: from, to: from + p.length, index: index, clip: p.clip, natural: PhotoLoader.size(file) ?? .zero, transform: .identity,
                   rotate: 0, crop: p.crop?.cg, tilt: p.tilt, start: p.a, rate: p.speed, whole: true, editWidth: editWidth, curve: p.curve, span: p.b - p.a)
      self.file = file
      frozen = p.frozen.flatMap { $0.still == p.clip && p.changeBG == nil ? $0 : nil }
      pushIn = Self.pushIn(p)
    }
    /// How far a photo piece pushes in over its shot: 0 while a Combo moves it in the push-in's place.
    static func pushIn(_ p: TimelineCut.Piece) -> Double { ClipAnimations.isCombo(p.combo) ? 0 : p.pushIn ?? 0.07 }
    /// How far it has pushed in at timeline time t.
    func scale(at t: Double) -> Double { 1 + pushIn * (t - from) / max(to - from, 0.001) }
  }

  /// What the player plays, and the photos the view draws over their gaps.
  struct Built {
    let item: AVPlayerItem
    let photos: [PhotoShot]
    /// The size each frame is drawn at.
    let render: CGSize
    /// False when the cut is only photos: the item has nothing to play, so the editor keeps time itself.
    let footage: Bool
    /// The composition's sound and where each piece with sound starts on it, so the volumes can change live (mix);
    /// `pitched` holds the pieces whose pitch follows their speed (Change audio pitch), `voiced` saying which is which.
    let audio: AVAssetTrack?
    let pitched: AVAssetTrack?
    let voiced: [(index: Int, at: CMTime, pitched: Bool)]
    /// Each audio lane track's own sound track.
    /// Each sound track and the lane's tracks on it (they don't overlap).
    let lanes: [(indices: [Int], track: AVAssetTrack)]
    /// Each sound track of the overlay lane's videos and the overlays on it (a row's don't overlap).
    let overlayLanes: [(indices: [Int], track: AVAssetTrack)]
    /// How each frame is drawn (framed and graded).
    let videoComposition: AVVideoComposition
    /// Whether the picture is HDR: asked for (an HDR save's preview) and the cut shows HDR footage.
    var hdr = false
    var smoothed = 0
  }

  /// `doc` gives the frame size and each clip's extra rotation; the cut has each piece's crop; `look` its grade; `voices`
  /// a cleaned sound file for a video with Reduce noise (CleanVoice), played in place of its own; `filtered` the part of
  /// a clip a track uses through its voice filter (FilteredVoice), by FilteredVoice.key. `size`: the picture's (half the
  /// edit's when nil); `still`: for one picture (the cover's), so the hand-set transitions, which blend from frames the
  /// playing preview keeps, are left out. `hdr`: the preview of an HDR save. Where the cut shows HDR footage the picture
  /// is then HLG, each clip's frames are as they were filmed and everything is drawn as the render draws an HDR save
  /// (HDRPicture); never for one picture, a cover or a kept frame, which are ordinary. `copies`: a smaller working copy
  /// of a clip's picture (PreviewCopies), by clip, played in its place (never for one picture): each of its frames is
  /// brought to the footage's own size before anything else, so it's placed as the original's is. `smoothed`: Smooth
  /// slow-mo's copy of a slowed piece (SmoothedFootage), by piece, laid over its picture at 1x (never for one picture);
  /// `smeared`: the pieces among them whose copy is a sped-up piece's with its Motion blur in it, which the preview
  /// doesn't smear again.
  static func build(cut: TimelineCut, media: [String: URL], doc: EditDocument, look: PreviewLook, voices: [String: URL] = [:],
                    filtered: [String: URL] = [:], size: CGSize? = nil, still: Bool = false, bare: Bool = false, hdr asksHDR: Bool = false,
                    copies: [String: URL] = [:], smoothed: [Int: URL] = [:], smeared: Set<Int> = [], splitShapes: Bool? = nil) async -> Built? {
    let comp = AVMutableComposition()
    // Smooth slow-mo's copies, by piece: each its footage as the timeline plays it, its in-between frames made
    // (SmoothedFootage), laid over the piece's picture at 1x once the rest is in (below)
    var smoothCopies: [Int: (asset: AVURLAsset, track: AVAssetTrack, size: CGSize, seconds: Double, shape: String)] = [:]
    if !still {
      for (i, url) in smoothed where cut.pieces.indices.contains(i) {
        let asset = AVURLAsset(url: url)
        guard let v = try? await asset.loadTracks(withMediaType: .video).first, let (size, turn) = try? await v.load(.naturalSize, .preferredTransform),
              let seconds = try? await asset.load(.duration).seconds, seconds >= cut.pieces[i].length - 0.05 else { continue }
        smoothCopies[i] = (asset, v, CGSize(width: abs(size.width), height: abs(size.height)), seconds,
                           "\(Int(size.width))x\(Int(size.height)) \(turn.a) \(turn.b) \(turn.c) \(turn.d)")
      }
    }
    var smoothOn: [Int: (track: AVMutableCompositionTrack, at: CMTime, length: CMTime)] = [:]
    guard let video = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
          let audio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
          let pitched = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
    // half the edit's size: plenty for the preview
    let render = size.map { CGSize(width: ($0.width / 2).rounded() * 2, height: ($0.height / 2).rounded() * 2) }
      ?? CGSize(width: (Double(doc.format.width) / 4).rounded() * 2, height: (Double(doc.format.height) / 4).rounded() * 2)
    var spans: [PreviewLook.Span] = []
    // Each piece's timeline stretch and the picture track holding its frames (nil in a photo or gap), so FrameCompositor
    // gives each stretch an instruction requiring only its own track (never an ended track whose last frame AVFoundation
    // holds past its end).
    var trackSpans: [(piece: Int, timeRange: CMTimeRange, trackID: CMPersistentTrackID?)] = []
    var voiced: [(Int, CMTime, Bool)] = []
    var photos: [PhotoShot] = []
    var heard = false, seen = false, pitchHeard = false
    // HDR clips (an iPhone's HLG and Dolby Vision, PQ), by piece. A cut with any is drawn by a compositor of our own,
    // which is handed every frame as stored and tone-maps the HDR ones as the render reads them (FrameCompositor):
    // left to the system, the first frame after a player is handed a composition, and every still, came through
    // un-mapped (pale).
    var hdrFiles: [String: HDRToneMap.Transfer?] = [:], hdrPieces: [Int: HDRToneMap.Transfer] = [:]
    // a clip tagged with the sRGB curve: drawn by the preview's own compositor, which takes its values as coded as the
    // saved video does (SRGBVideo); the system's composition would darken it
    var srgbFiles: [String: Bool] = [:], srgbSeen = false
    // a track only works while its asset is alive (inserting one whose asset has gone fails, -12780): kept together
    var tracks: [String: (assets: [AVURLAsset], video: AVAssetTrack?, shape: (CGSize, CGAffineTransform)?, audio: AVAssetTrack?)] = [:]
    // the working copies' frame sizes, by clip, where a copy's picture plays (PreviewCopies)
    var copied: [String: CGSize] = [:]
    var at = CMTime.zero
    // a picture track for each shape of footage (its size and how it's stored turned), each keeping time with the others
    // (an empty range wherever another's clip plays). On one track, a clip of another shape than the track's first was
    // conformed by the system to a size of its own choosing, and a phone drew the first clip's footage where the next
    // clip plays once the video was square (the saved video was right).
    var pictureTracks: [String: AVMutableCompositionTrack] = [:]
    var pictureShape: [String: String] = [:]
    var allPictures: [AVMutableCompositionTrack] {
      var all = Array(pictureTracks.values)
      if !all.contains(where: { $0 === video }) { all.append(video) }
      return all
    }
    func pictureTrack(_ shape: String) -> AVMutableCompositionTrack {
      if let t = pictureTracks[shape] { return t }
      if pictureTracks.isEmpty { pictureTracks[shape] = video; return video }
      guard let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return video }
      if at > .zero { t.insertEmptyTimeRange(CMTimeRange(start: .zero, duration: at)) }
      pictureTracks[shape] = t
      return t
    }
    func emptyPictures(_ range: CMTimeRange, but used: AVMutableCompositionTrack? = nil) {
      for t in allPictures where t !== used { t.insertEmptyTimeRange(range) }
    }
    // Pre-load unique main-track clip tracks concurrently so a 60-piece timeline doesn't stall with serial metadata awaits.
    let uniqueMainClips = Set(cut.pieces.filter { !$0.disabled && !$0.photo }.map(\.clip))
    var preloadedMain: [String: (assets: [AVURLAsset], video: AVAssetTrack?, shape: (CGSize, CGAffineTransform)?, audio: AVAssetTrack?, copySize: CGSize?)] = [:]
    if uniqueMainClips.count > 1 {
      let clipInputs: [(clip: String, file: URL, voice: URL?, copy: URL?)] = uniqueMainClips.compactMap { clip in
        guard let file = media[clip] else { return nil }
        return (clip, file, voices[clip], still ? nil : copies[clip])
      }
      await withTaskGroup(of: (String, [AVURLAsset], AVAssetTrack?, (CGSize, CGAffineTransform)?, AVAssetTrack?, CGSize?).self) { group in
        for item in clipInputs {
          group.addTask {
            let asset = AVURLAsset(url: item.file)
            let v = try? await asset.loadTracks(withMediaType: .video).first
            let sound = item.voice.map { AVURLAsset(url: $0) } ?? asset
            let shape = try? await v?.load(.naturalSize, .preferredTransform)
            let copy = item.copy.map { AVURLAsset(url: $0) }
            let copyTrack = try? await copy?.loadTracks(withMediaType: .video).first
            var copySize: CGSize? = nil
            if let copyTrack, let sz = try? await copyTrack.load(.naturalSize) {
              copySize = CGSize(width: abs(sz.width), height: abs(sz.height))
            }
            let a = try? await sound.loadTracks(withMediaType: .audio).first
            return (item.clip, [asset, sound] + (copy.map { [$0] } ?? []), copySize != nil ? copyTrack : v, shape, a, copySize)
          }
        }
        for await (clip, assets, videoTrack, shape, audioTrack, copySize) in group {
          preloadedMain[clip] = (assets, videoTrack, shape, audioTrack, copySize)
        }
      }
    }
    for (clip, entry) in preloadedMain {
      tracks[clip] = (entry.assets, entry.video, entry.shape, entry.audio)
      if let cs = entry.copySize { copied[clip] = cs }
    }
    for (i, p) in cut.pieces.enumerated() {
      let length = CMTime(seconds: p.length, preferredTimescale: 600)
      // its source seconds go in first, then (at another speed) get squeezed or stretched to its length
      let span = CMTime(seconds: p.b - p.a, preferredTimescale: 600)
      let here = CMTimeRange(start: at, duration: span)
      defer {
        if p.curve == nil, p.speed != 1, !Self.madeSpeed(p) { comp.scaleTimeRange(here, toDuration: length) }
        at = at + length
      }
      guard !p.disabled, !p.photo, let file = media[p.clip] else {
        emptyPictures(here); audio.insertEmptyTimeRange(here); pitched.insertEmptyTimeRange(here)
        trackSpans.append((i, CMTimeRange(start: at, duration: length), nil))
        if !p.disabled, p.photo, let file = media[p.clip] { photos.append(PhotoShot(p, index: i, from: at.seconds, file: file, editWidth: Double(doc.format.width))) }
        continue
      }
      // a reversed piece: its picture from its reversed copy (ReversedFootage), read forwards from the mirror of its
      // footage, and its sound the clip's own (or its cleaned) reversed into a file (reversedSound); no copy yet (the
      // editor makes it before it plays): black, never the footage forwards
      let reversedCopy = p.reversed ? ReversedFootage.copy(clip: p.clip, a: p.a, b: p.b, media: media) : nil
      let key = reversedCopy?.key ?? p.clip
      let reversedSoundFile = p.reversed ? await reversedSound(voices[p.clip] ?? file, p) : nil
      // each clip's file and tracks once, however many pieces it has (a long video: many pieces, few files)
      if tracks[p.clip] == nil {
        let asset = AVURLAsset(url: file)
        let v = try? await asset.loadTracks(withMediaType: .video).first
        let sound = voices[p.clip].map { AVURLAsset(url: $0) } ?? asset
        let shape = try? await v?.load(.naturalSize, .preferredTransform)
        // its picture from its working copy when there's one (its shape stays the original's: the copy's frames are
        // brought to it), its sound from its own file
        let copy = still ? nil : copies[p.clip].map { AVURLAsset(url: $0) }
        let copyTrack = try? await copy?.loadTracks(withMediaType: .video).first
        if let copyTrack, let size = try? await copyTrack.load(.naturalSize) { copied[p.clip] = CGSize(width: abs(size.width), height: abs(size.height)) }
        tracks[p.clip] = ([asset, sound] + (copy.map { [$0] } ?? []), copied[p.clip] != nil ? copyTrack : v, shape,
                          try? await sound.loadTracks(withMediaType: .audio).first)
      }
      if let reversedCopy, tracks[key] == nil, let copyFile = media[reversedCopy.key] {
        let asset = AVURLAsset(url: copyFile)
        let v = try? await asset.loadTracks(withMediaType: .video).first
        tracks[key] = ([asset], v, try? await v?.load(.naturalSize, .preferredTransform), nil)
      }
      if p.reversed, reversedCopy == nil { tracks[key + "#none"] = ([], nil, nil, nil) }
      let pictureKey = p.reversed && reversedCopy == nil ? key + "#none" : key
      if pictureShape[pictureKey] == nil {
        let shown = try? await tracks[pictureKey]?.video?.load(.naturalSize, .preferredTransform)
        pictureShape[pictureKey] = shown.map { s, t in "\(Int(s.width))x\(Int(s.height)) \(t.a) \(t.b) \(t.c) \(t.d)" } ?? ""
      }
      // (no picture to show yet, a reversed piece before its copy, say: no track of its own, only empty ranges below)
      let picture = (pictureShape[pictureKey] ?? "").isEmpty ? (pictureTracks.values.first ?? video) : pictureTrack(pictureShape[pictureKey] ?? "")
      // (a reversed piece's only when it's its smeared copy, made from its reversed copy and played forwards)
      if smoothCopies[i] != nil, !p.reversed || smeared.contains(i) { smoothOn[i] = (picture, at, length) }
      if let v = tracks[pictureKey]?.video {
        if hdrFiles[pictureKey] == nil { hdrFiles[pictureKey] = .some(await HDRToneMap.transfer(of: v)) }
        if let transfer = hdrFiles[pictureKey] ?? nil { hdrPieces[i] = transfer }
        if srgbFiles[pictureKey] == nil { srgbFiles[pictureKey] = await SRGBVideo.tagged(v) }
        if srgbFiles[pictureKey] == true { srgbSeen = true }
      }
      // (a reversed piece ending past its copy's last frame holds that frame first, as the render's clamped reads do:
      // Copy.placement; a start before the copy's would fail the whole piece, -12780)
      let placed = reversedCopy?.placement(a: p.a, b: p.b)
      let hold = CMTime(seconds: placed?.hold ?? 0, preferredTimescale: 600)
      let source = CMTimeRange(start: CMTime(seconds: placed?.start ?? p.a, preferredTimescale: 600), duration: span)
      // (a reversed piece's sound made at a speed or along a curve is made from its reversed sound, as the render does it)
      let rawPieceFile = reversedSoundFile?.url ?? voices[p.clip] ?? file
      let pieceChannelFile: URL? = if let mode = p.channelMode, mode == .fillRightWithLeft || mode == .fillLeftWithRight {
        await Self.channelRoutedFile(rawPieceFile, mode: mode)
      } else { nil }
      // its sound: the clip's at its footage, or a reversed piece's from the start of its reversed sound (or channel-routed WAV)
      let soundTrack: AVAssetTrack?
      if let pieceChannelFile {
        let chAsset = AVURLAsset(url: pieceChannelFile)
        soundTrack = try? await chAsset.loadTracks(withMediaType: .audio).first
        if let soundTrack { tracks[p.clip + "#ch\(i)"] = ([chAsset], nil, nil, soundTrack) }
      } else if p.reversed, let reversedSoundFile {
        soundTrack = try? await reversedSoundFile.loadTracks(withMediaType: .audio).first
        if let soundTrack { tracks[p.clip + "#reversed\(i)"] = ([reversedSoundFile], nil, nil, soundTrack) }      // (kept alive with the rest)
      } else { soundTrack = p.reversed ? nil : tracks[p.clip]?.audio }
      let soundSource = p.reversed ? CMTimeRange(start: .zero, duration: span) : source
      // a reversed piece's sound made at a speed or along a curve is made from its reversed sound, as the render does it
      let soundPiece: TimelineCut.Piece = { var q = p; if p.reversed { q.a = 0; q.b = p.b - p.a; q.reversed = false }; return q }()
      // a speed curve: the picture squeezed and stretched along it on the video track alone, and the sound the render's
      // own (CurvedSound, made once and kept), laid in as it is
      if let c = p.curve {
        let full = CMTimeRange(start: at, duration: length)
        if let v = tracks[pictureKey]?.video, let shape = tracks[pictureKey]?.shape, (try? ReversedFootage.insertPicture(picture, v, source, hold: hold, at: at)) != nil {
          curveScale(picture, c, span: p.b - p.a, inserted: span, at: at, length: length)
          emptyPictures(full, but: picture)
          seen = true
          trackSpans.append((i, full, picture.trackID))
          spans.append(.init(from: at.seconds, to: (at + length).seconds, index: i, clip: p.clip, natural: shape.0, transform: shape.1,
                             rotate: doc.clips[p.clip]?.rotate ?? 0, crop: p.crop?.cg, tilt: p.tilt, start: p.a, rate: p.speed,
                             editWidth: Double(doc.format.width), curve: c, span: p.b - p.a, reversed: p.reversed, copied: smoothCopies[i]?.size ?? copied[pictureKey]))
        } else {
          emptyPictures(full)
          trackSpans.append((i, full, nil))
        }
        let sound = reversedSoundFile?.url ?? voices[p.clip] ?? file
        if !still, !p.reversed || reversedSoundFile != nil, let warped = await curvedSound(sound, soundPiece), let a = try? await warped.loadTracks(withMediaType: .audio).first,
           (try? withExtendedLifetime(warped) { try audio.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: a, at: at) }) != nil {
          tracks[p.clip + "#curve\(i)"] = ([warped], nil, nil, a)                 // (kept alive with the rest)
          voiced.append((i, at, false))
          heard = true
        } else {
          audio.insertEmptyTimeRange(full)
        }
        pitched.insertEmptyTimeRange(full)
        continue
      }
      // past 10x (Speed › Normal goes to 100x): the picture squeezed on the video track alone, and the sound the
      // render's own (made once into a file, as a curve's), since the player's time-pitch stops at 32x and garbles
      // before it
      if Self.madeSpeed(p) {
        let full = CMTimeRange(start: at, duration: length)
        if let v = tracks[pictureKey]?.video, let shape = tracks[pictureKey]?.shape, (try? ReversedFootage.insertPicture(picture, v, source, hold: hold, at: at)) != nil {
          picture.scaleTimeRange(here, toDuration: length)
          emptyPictures(full, but: picture)
          seen = true
          trackSpans.append((i, full, picture.trackID))
          spans.append(.init(from: at.seconds, to: (at + length).seconds, index: i, clip: p.clip, natural: shape.0, transform: shape.1,
                             rotate: doc.clips[p.clip]?.rotate ?? 0, crop: p.crop?.cg, tilt: p.tilt, start: p.a, rate: p.speed,
                             editWidth: Double(doc.format.width), curve: nil, span: p.b - p.a, reversed: p.reversed, copied: smoothCopies[i]?.size ?? copied[pictureKey]))
        } else {
          emptyPictures(full)
          trackSpans.append((i, full, nil))
        }
        let sound = reversedSoundFile?.url ?? voices[p.clip] ?? file
        if !still, !p.reversed || reversedSoundFile != nil, let made = await madeSound(sound, soundPiece), let a = try? await made.loadTracks(withMediaType: .audio).first,
           (try? withExtendedLifetime(made) { try audio.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: a, at: at) }) != nil {
          tracks[p.clip + "#speed\(i)"] = ([made], nil, nil, a)                  // (kept alive with the rest)
          voiced.append((i, at, false))
          heard = true
        } else {
          audio.insertEmptyTimeRange(full)
        }
        pitched.insertEmptyTimeRange(full)
        continue
      }
      if let v = tracks[pictureKey]?.video, let shape = tracks[pictureKey]?.shape,
         (try? ReversedFootage.insertPicture(picture, v, source, hold: hold, at: at)) != nil {
        emptyPictures(here, but: picture)
        seen = true
        trackSpans.append((i, CMTimeRange(start: at, duration: length), picture.trackID))
        spans.append(.init(from: at.seconds, to: (at + length).seconds, index: i, clip: p.clip, natural: shape.0, transform: shape.1,
                           rotate: doc.clips[p.clip]?.rotate ?? 0, crop: p.crop?.cg, tilt: p.tilt, start: p.a, rate: p.speed,
                           editWidth: Double(doc.format.width), curve: p.curve, span: p.b - p.a, reversed: p.reversed, copied: smoothCopies[i]?.size ?? copied[pictureKey]))
      } else {
        emptyPictures(here)
        trackSpans.append((i, CMTimeRange(start: at, duration: length), nil))
      }
      // its sound on the track that keeps the pitch, or (Change audio pitch, at another speed) the one whose pitch
      // follows the speed; a gap on the other
      let follows = p.changePitch && !p.normalSpeed
      let (into, other) = follows ? (pitched, audio) : (audio, pitched)
      if let a = soundTrack, (try? into.insertTimeRange(soundSource, of: a, at: at)) != nil {
        voiced.append((i, at, follows))
        if follows { pitchHeard = true } else { heard = true }
      } else {
        into.insertEmptyTimeRange(here)
      }
      other.insertEmptyTimeRange(here)
    }
    // each smoothed piece's picture from its copy, at 1x over the piece's length (its speed is in the copy), on the track
    // its footage went on (the frames brought to the footage's size by the span's `copied`, as a working copy's); its
    // sound and every other track as they are
    var smoothedIn = 0
    for (i, on) in smoothOn {
      guard let c = smoothCopies[i] else { continue }
      let shown = CMTime(seconds: min(on.length.seconds, c.seconds), preferredTimescale: 600)
      // (on the picture track for the copy's own shape, as every shape has one: on a track of another shape's the system
      // conforms it as it likes, and a phone drew another clip's frames; a track
      // made for it here is empty up to where the pictures end)
      let own: AVMutableCompositionTrack
      if pictureTracks[c.shape] === on.track { own = on.track } else if let t = pictureTracks[c.shape] { own = t } else {
        guard let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
        t.insertEmptyTimeRange(CMTimeRange(start: .zero, duration: at))
        pictureTracks[c.shape] = t
        own = t
      }
      // (the copy in first, then what it covers taken out: a copy that won't go in leaves the footage as it was)
      guard (try? own.insertTimeRange(CMTimeRange(start: .zero, duration: shown), of: c.track, at: on.at)) != nil else { continue }
      own.removeTimeRange(CMTimeRange(start: on.at + shown, duration: on.length))
      if shown < on.length { own.insertEmptyTimeRange(CMTimeRange(start: on.at + shown, duration: on.length - shown)) }
      if own !== on.track {                                  // (its footage on its own track: an empty range there now)
        on.track.removeTimeRange(CMTimeRange(start: on.at, duration: on.length))
        on.track.insertEmptyTimeRange(CMTimeRange(start: on.at, duration: on.length))
      }
      tracks["smoothed#\(i)"] = ([c.asset], nil, nil, nil)          // (kept alive with the rest)
      smoothedIn += 1
      if let k = trackSpans.firstIndex(where: { $0.piece == i }) { trackSpans[k].trackID = own.trackID }
      // (a sped-up piece's copy has the save's Motion blur in it: not smeared again on screen)
      if smeared.contains(i) { for k in spans.indices where spans[k].index == i { spans[k].smeared = true } }
    }
    // An overlay past the main track's end: the picture goes on to the video's end, the edit's background behind the
    // overlay there. (AVFoundation keeps no empty range at a track's end: the composition is as long as its longest
    // sound, an overlay's running on, and the video composition below is made after that sound is in, so its
    // instruction reaches there too.)
    let tail = cut.videoLength - at.seconds
    if tail > 0.001 { emptyPictures(CMTimeRange(start: at, duration: CMTime(seconds: tail, preferredTimescale: 600))) }
    // every frame through Core Image: framed and graded as the render does it
    let frame = CGRect(origin: .zero, size: render)
    let black = CIImage(color: groundColor(doc)).cropped(to: frame)   // the edit's background, as the render fills it
    let shown = spans
    // the picture at a time, from the track's frame there (upright or as the track holds it)
    // (`stored`: the frame is as the track's buffer holds it, from the compositor of our own)
    let picture: (Double, CIImage?, Bool) -> CIImage = { t, sourceImage, stored in
      if !still { look.prefetchEdges(t) }              // (the cuts' edge frames ahead: a photo's span comes here too)
      guard let span = shown.last(where: { t >= $0.from - 0.0005 }), t < span.to + 0.0005 else { return black }
      // no picture here (past the end of the clip's footage): black, never a frame Core Image can't draw (finishing
      // with one throws and ends the app)
      guard var img = sourceImage, !img.extent.isEmpty, !img.extent.isInfinite, img.extent.width.isFinite else { return black }
      // (a working copy's frame, PreviewCopies: brought to the footage's own size first, as stored or upright, so all
      // that follows places it as it places the original's)
      if let c = span.copied {
        let s = img.extent.size
        if abs(s.width - c.width) < 1.5, abs(s.height - c.height) < 1.5 {
          img = img.transformed(by: CGAffineTransform(scaleX: span.natural.width / c.width, y: span.natural.height / c.height))
        } else if abs(s.width - c.height) < 1.5, abs(s.height - c.width) < 1.5 {
          img = img.transformed(by: CGAffineTransform(scaleX: span.natural.height / c.height, y: span.natural.width / c.width))
        }
      }
      // (a frame stored at another size than the track shows it at, non-square pixels: brought to the track's size)
      if stored, abs(img.extent.width - span.natural.width) >= 1 || abs(img.extent.height - span.natural.height) >= 1 {
        img = img.transformed(by: CGAffineTransform(scaleX: span.natural.width / img.extent.width, y: span.natural.height / img.extent.height))
      }
      // the frame as the track gives it, or already upright: either way upright (Core Image's y up), then placed in
      // the render's frame as Framing says
      let size = img.extent.size
      let raw = abs(size.width - span.natural.width) < 1 && abs(size.height - span.natural.height) < 1
      let (up, upSize) = upright(size: raw ? span.natural : size, transform: raw ? span.transform : .identity, rotate: raw ? span.rotate : 0)
      let flip = { (h: CGFloat) in CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h) }
      let source = img.transformed(by: flip(img.extent.maxY).concatenating(up).concatenating(flip(upSize.height)))
      let plain = drawn(source, upSize, span: span, look: look, at: t, render: render, ground: black)
      img = plain
      if !still, let x = look.compare(span.index) {        // (the editor's own view: never in a saved cover or a kept frame)
        img = compared(before: drawn(source, upSize, span: span, look: look, at: t, render: render, ground: black, before: true), after: plain, at: x, frame: frame)
      }
      // The cut's transition: the shot's last frames kept for the next one to blend from, its first for the one before
      // to blend into (a blending transition straddles its cut)
      if !still, let tr = look.transitionRenderer() {
        // (a clip of few frames a second draws its last one well before the cut)
        if t > span.to - 0.4 { look.keepLastFrame(span.index, plain) }
        if t < span.from + 0.04, look.firstFrame(span.index) == nil, tr.transitionSide(span.from + 0.001) != nil { look.keepFirstFrame(span.index, plain) }
        if tr.inTransition(t) { img = tr.transitionPreview(img, at: t, prev: look.transitionOther(span.index, at: t, tr), frame: frame).cropped(to: frame) }
      }
      // (`bare`: a transition's edge frame, which has them laid over the blend instead)
      guard !bare else { return img }
      // the main video's effects, the filter lane's blocks over the picture and its bars, then the effects on every video
      // (the editor's own preview only: a saved cover or a kept frame has no timeline texts in it)
      img = look.drawLanes(img, at: t, still: still).cropped(to: frame)
      return img
    }
    // an audio track that's only gaps stops the whole item from playing
    if !heard { comp.removeTrack(audio) }
    if !pitchHeard { comp.removeTrack(pitched) }
    // Cache audio-lane & overlay-lane AVURLAssets by file URL (seeded from main-track assets) and pre-load unique files
    // concurrently so rebuilding a 60-clip / 20-overlay timeline never repeats sequential `loadTracks` calls per segment.
    var audioFileCache: [URL: (asset: AVURLAsset, track: AVAssetTrack?)] = [:]
    for (clip, entry) in tracks {
      if let u = voices[clip] ?? media[clip], let soundAsset = entry.assets.count > 1 ? entry.assets[1] : entry.assets.first {
        audioFileCache[u] = (soundAsset, entry.audio)
      }
    }
    var uncachedAudioURLs = Set<URL>()
    for t in cut.tracks where !t.disabled {
      let filteredFile = FilteredVoice.key(t, heard: FilteredVoice.heard(t, videoLength: cut.videoLength)).flatMap { filtered[$0] }
      if let u = filteredFile ?? voices[t.clip] ?? media[t.clip] ?? t.sound.flatMap(SoundLibrary.url),
         t.channelMode != .fillRightWithLeft && t.channelMode != .fillLeftWithRight,
         audioFileCache[u] == nil {
        uncachedAudioURLs.insert(u)
      }
    }
    for o in cut.clipOverlays where !o.disabled && !o.photo && !o.reversed && !Self.madeSound(o) {
      if let u = voices[o.clip] ?? media[o.clip],
         o.channelMode != .fillRightWithLeft && o.channelMode != .fillLeftWithRight,
         audioFileCache[u] == nil {
        uncachedAudioURLs.insert(u)
      }
    }
    if !uncachedAudioURLs.isEmpty {
      let urls = Array(uncachedAudioURLs)
      await withTaskGroup(of: (URL, AVURLAsset, AVAssetTrack?).self) { group in
        for u in urls {
          group.addTask {
            let asset = AVURLAsset(url: u)
            let a = try? await asset.loadTracks(withMediaType: .audio).first
            return (u, asset, a)
          }
        }
        for await (u, asset, a) in group {
          audioFileCache[u] = (asset, a)
        }
      }
    }
    func cachedAudio(for file: URL) async -> (asset: AVURLAsset, track: AVAssetTrack?) {
      if let hit = audioFileCache[file] { return hit }
      let asset = AVURLAsset(url: file)
      let track = try? await asset.loadTracks(withMediaType: .audio).first
      audioFileCache[file] = (asset, track)
      return (asset, track)
    }

    // the audio lane: a sound track per row (the tracks in a row don't overlap; an edit may have dozens of sound
    // effects), each track only as far as the video goes (the render's too: past the main track's end while an overlay
    // runs on)
    var rows: [Int: (indices: [Int], track: AVMutableCompositionTrack)] = [:]
    let rowOf = cut.trackRows
    // in time order: inserting into a sound track pushes along what's after
    for j in cut.tracks.indices.sorted(by: { cut.tracks[$0].from < cut.tracks[$1].from }) {
      let t = cut.tracks[j], start = max(0, t.from), end = min(t.to, cut.videoLength)
      guard !t.disabled else { continue }
      // holds just the part of the clip the track uses, at its speed (timeline seconds from its start)
      let filteredFile = FilteredVoice.key(t, heard: FilteredVoice.heard(t, videoLength: cut.videoLength)).flatMap { filtered[$0] }
      let rawFile = filteredFile ?? voices[t.clip] ?? media[t.clip] ?? t.sound.flatMap(SoundLibrary.url)
      let chFile: URL? = if let rawFile, let mode = t.channelMode, mode == .fillRightWithLeft || mode == .fillLeftWithRight {
        await Self.channelRoutedFile(rawFile, mode: mode)
      } else { nil }
      guard end - start > 0.01, let file = chFile ?? rawFile else { continue }
      let loaded = await cachedAudio(for: file)
      let asset = loaded.asset
      guard let a = loaded.track,
            let lane = rows[rowOf[j]]?.track ?? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
      // at a speed and not made yet (the editor's making it): its own sound squeezed or stretched to fit meanwhile, the
      // pitch kept (the item's), so the block's length is heard right away
      let scaled = filteredFile == nil && t.speed != 1
      let source = filteredFile != nil
        ? CMTimeRange(start: CMTime(seconds: start - t.from, preferredTimescale: 600), duration: CMTime(seconds: end - start, preferredTimescale: 600))
        : CMTimeRange(start: CMTime(seconds: t.source(at: start), preferredTimescale: 600), duration: CMTime(seconds: (end - start) * t.speed, preferredTimescale: 600))
      let at = CMTime(seconds: start, preferredTimescale: 600)
      // as the clips' tracks: its asset kept alive until the track is in
      if (try? withExtendedLifetime(asset) { try lane.insertTimeRange(source, of: a, at: at) }) != nil {
        if scaled { lane.scaleTimeRange(CMTimeRange(start: at, duration: source.duration), toDuration: CMTime(seconds: end - start, preferredTimescale: 600)) }
        rows[rowOf[j], default: ([], lane)].indices.append(j)
      }
    }
    for (_, r) in rows where r.indices.isEmpty { comp.removeTrack(r.track) }
    let lanes = rows.keys.sorted().compactMap { rows[$0] }.filter { !$0.indices.isEmpty }.map { (indices: $0.indices, track: $0.track as AVAssetTrack) }
    // the overlay lane's videos are heard too: a sound track per row of the lane, each overlay's own sound where it sits
    // (its picture is the editor's own view over the player: TimelineClipOverlays)
    var overlayRows: [Int: (indices: [Int], track: AVMutableCompositionTrack)] = [:]
    let overlayRowOf = cut.clipOverlayRows
    for j in cut.clipOverlays.indices.sorted(by: { cut.clipOverlays[$0].from < cut.clipOverlays[$1].from }) {
      let o = cut.clipOverlays[j], start = max(0, o.from), end = o.to          // (all of it: past the main track's end too)
      guard !o.disabled else { continue }
      // its Audio effects' voice filter: its made sound, as a sound's on the lane (FilteredVoice), from its start
      var made = cut.clipOverlaySound(j).flatMap { t in FilteredVoice.key(t, heard: FilteredVoice.heard(t, videoLength: cut.videoLength)).flatMap { filtered[$0] } }
      // Along a speed curve, or past 10x: its sound the render's own, made once into a file as a curved piece's is (its
      // voice filter put on there, after its speed, as the render puts it on), laid in as it is
      if !o.photo, end - start > 0.01, made == nil, Self.madeSound(o), let source = voices[o.clip] ?? media[o.clip] {
        guard let file = await overlaySound(source, o) else { continue }       // (no sound there: none to lay)
        made = file
      }
      // Reversed: its sound backwards, the clip's own reversed into a file as a reversed piece's is (reversedSound), from
      // its start (its voice filter isn't put on it in the preview yet)
      var reversedFile: URL?
      if !o.photo, o.reversed, let source = voices[o.clip] ?? media[o.clip] {
        guard let sound = await reversedSound(source, o.timing) else { continue }
        reversedFile = sound.url; made = nil
      }
      let rawOverlayFile = reversedFile ?? made ?? voices[o.clip] ?? media[o.clip]
      let chOverlayFile: URL? = if let rawOverlayFile, let mode = o.channelMode, mode == .fillRightWithLeft || mode == .fillLeftWithRight {
        await Self.channelRoutedFile(rawOverlayFile, mode: mode)
      } else { nil }
      guard !o.photo, end - start > 0.01, let file = chOverlayFile ?? rawOverlayFile else { continue }
      let loaded = await cachedAudio(for: file)
      let asset = loaded.asset
      // (one whose pitch follows its speed, Change audio pitch, on a sound track of its row's own, played as a record is:
      // mix sets that track's pitch, as the pieces' pitched track's)
      let row = overlayRowOf[j] * 2 + (Self.pitchFollows(o) ? 1 : 0)
      guard let a = loaded.track,
            let lane = overlayRows[row]?.track ?? comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
      // its footage at its Speed: that much of its sound, fitted to the time it plays (the item keeps the pitch)
      let at = CMTime(seconds: start, preferredTimescale: 600)
      let endCM = CMTime(seconds: end, preferredTimescale: 600)
      let targetDuration = CMTimeSubtract(endCM, at)
      guard targetDuration > .zero else { continue }
      let sourceDuration = (made == nil && o.speed != 1)
        ? CMTime(seconds: (end - start) * o.speed, preferredTimescale: 600)
        : targetDuration
      let source = made != nil
        ? CMTimeRange(start: CMTime(seconds: start - o.from, preferredTimescale: 600), duration: targetDuration)
        : reversedFile != nil
        ? CMTimeRange(start: CMTime(seconds: (start - o.from) * o.speed, preferredTimescale: 600), duration: sourceDuration)
        : CMTimeRange(start: CMTime(seconds: o.source(at: start), preferredTimescale: 600), duration: sourceDuration)
      // Avoid sub-tick rounding overlap pushing a split neighbor's tail past `at` on the same audio lane
      let slop = CMTimeSubtract(lane.timeRange.end, at)
      if slop > .zero && slop <= CMTime(value: 2, timescale: 600) {
        lane.removeTimeRange(CMTimeRange(start: at, duration: slop))
      }
      if (try? withExtendedLifetime(asset) { try lane.insertTimeRange(source, of: a, at: at) }) != nil {
        if o.speed != 1, made == nil { lane.scaleTimeRange(CMTimeRange(start: at, duration: source.duration), toDuration: targetDuration) }
        overlayRows[row, default: ([], lane)].indices.append(j)
      } else if overlayRows[row] == nil { comp.removeTrack(lane) }
    }
    let overlayLanes = overlayRows.keys.sorted().compactMap { overlayRows[$0] }.filter { !$0.indices.isEmpty }.map { (indices: $0.indices, track: $0.track as AVAssetTrack) }
    // The picture's composition, made once every track is in: its instruction covers the composition as long as it is
    // now. Made before the sound lanes and the overlays' sound went in, an overlay's sound running on past the main
    // track's end made the composition longer than its instruction (an empty range at a track's end isn't kept, so the
    // video track stops with the last clip): not a valid composition, and a phone's player drew nothing at all, the
    // whole preview black from 0 s. Past the last clip it draws the edit's background.
    let showsHDR = asksHDR && !still && !hdrPieces.isEmpty
    // Our own compositor draws every preview: each frame carries explicit Rec. 709 tags (the system's Core Image
    // composition hands back untagged buffers, which over-saturate on a P3 display and shift against freeze frames).
    if !showsHDR { await HDRToneMap.prepare(Set(hdrPieces.values)) }  // (the table made before the first frame asks)
    let vc = FrameCompositor.composition(renderSize: render, hdr: showsHDR)   // (its instruction goes in once the cut's length is known)
    let draw: (FrameCompositor.Frame) -> CIImage? = { frame in
      HDRPicture.$drawing.withValue(showsHDR) {
        let drawn = picture(frame.time.seconds, frame.source, true)
        return still ? drawn : look.singleLined(drawn, at: frame.time.seconds)
      }
    }
    vc.instructions = FrameCompositor.instructions(for: trackSpans.map { .init(timeRange: $0.timeRange, trackID: $0.trackID) }, duration: comp.duration, draw: draw)
    let item = AVPlayerItem(asset: comp)
    // A sound sped up or slowed with its pitch kept is drawn with the best way of keeping it (spectral), as the render
    // keeps it; with none (at 1x nothing is stretched) the lighter way (timeDomain), which starts the player's sound
    // about 50 ms sooner on an iPhone 15 Pro. Mix sets a pitch that follows the speed per track.
    item.audioTimePitchAlgorithm = stretchesKeepingPitch(cut) ? .spectral : .timeDomain
    item.videoComposition = vc     // each frame framed and graded
    item.audioMix = mix(cut: cut, audio: heard ? audio : nil, pitched: pitchHeard ? pitched : nil, voiced: voiced, lanes: lanes, overlays: overlayLanes)
    return Built(item: item, photos: photos, render: render, footage: seen || heard || pitchHeard || !lanes.isEmpty || !overlayLanes.isEmpty, audio: heard ? audio : nil,
                 pitched: pitchHeard ? pitched : nil, voiced: voiced, lanes: lanes, overlayLanes: overlayLanes, videoComposition: vc, hdr: showsHDR, smoothed: smoothedIn)
  }

  /// A curved piece's sound as the render makes it, as a file (made once for the same clip, footage, curve, its timing and
  /// Change audio pitch, in the caches), or nil when the clip has no sound there.
  nonisolated static func curvedSound(_ file: URL, _ p: TimelineCut.Piece) async -> AVURLAsset? {
    guard let c = p.curve else { return nil }
    let filter = VoiceFilters.named(p.voiceFilter)
    return await made(file, key: "\(p.a)|\(p.b)|\(c.points)|\(c.timing ?? "footage")|\(p.changePitch)" + (filter.map { "|\($0.id)" } ?? "")) {
      try await CurvedSound.write(AVURLAsset(url: file), in: p.a, out: p.b, curve: c, changePitch: p.changePitch, filter: filter, to: $0)
    }
  }

  /// Whether a piece's sound is made into a file rather than played scaled: one speed past 10x (the player's time-pitch
  /// garbles past there and stops at 32x), or with Audio effects (its voice filter in the made sound, as the render
  /// puts it on).
  nonisolated static func madeSpeed(_ p: TimelineCut.Piece) -> Bool {
    // (a muted piece's filter is never heard: not made)
    p.curve == nil && !p.photo && (p.speed > 10 || VoiceFilters.named(p.voiceFilter) != nil && (p.gainDb ?? 0) > TimelineCut.muted)
  }

  /// A piece's sound past 10x as the render makes it, as a file (made once for the same clip, footage, speed and Change
  /// audio pitch, in the caches), or nil when the clip has no sound there.
  nonisolated static func madeSound(_ file: URL, _ p: TimelineCut.Piece) async -> AVURLAsset? {
    guard madeSpeed(p) else { return nil }
    let filter = VoiceFilters.named(p.voiceFilter)
    return await made(file, key: "\(p.a)|\(p.b)|speed \(p.speed)|\(p.changePitch)" + (filter.map { "|\($0.id)" } ?? "")) {
      try await CurvedSound.write(AVURLAsset(url: file), in: p.a, out: p.b, rate: p.speed, changePitch: p.changePitch, filter: filter, to: $0)
    }
  }

  /// Whether an overlay's sound is made into a file rather than played scaled: along a speed curve, or at one speed
  /// past 10x, as a piece's (its Change audio pitch is then in the made sound).
  nonisolated static func madeSound(_ o: TimelineCut.ClipOverlayItem) -> Bool { !o.photo && (o.curve != nil || o.speed > 10) }

  /// Such an overlay's sound as the render makes it, as a file: its footage along its curve or at its speed, then its
  /// voice filter (made once for the same clip, footage, timing, Change audio pitch and filter, in the caches); nil when
  /// the clip has no sound there.
  nonisolated static func overlaySound(_ file: URL, _ o: TimelineCut.ClipOverlayItem) async -> URL? {
    guard madeSound(o) else { return nil }
    let filter = VoiceFilters.named(o.voiceFilter)                   // (its voice filter)
    let key = "overlay|\(o.a)|\(o.b)|" + (o.curve.map { "\($0.points)|\($0.timing ?? "footage")" } ?? "speed \(o.speed)") + "|\(o.changePitch)|\(filter?.id ?? "")"
    return await made(file, key: key) { out in
      if let c = o.curve { return try await CurvedSound.write(AVURLAsset(url: file), in: o.a, out: o.b, curve: c, changePitch: o.changePitch, filter: filter, to: out) }
      return try await CurvedSound.write(AVURLAsset(url: file), in: o.a, out: o.b, rate: o.speed, changePitch: o.changePitch, filter: filter, to: out)
    }?.url
  }

  /// A video overlay's footage as its own player plays it when its speed changes along a curve or is past 10x: its
  /// footage a…b on a track of its own, squeezed and stretched to the time it plays (along its curve as a curved
  /// piece's is: curveScale), so the player plays it at 1x, second for second with the timeline from the overlay's
  /// start. Nil when the file has no picture there.
  static func overlayItem(_ file: URL, _ o: TimelineCut.ClipOverlayItem, sourceStart: Double? = nil) async -> AVPlayerItem? {
    let asset = AVURLAsset(url: file), comp = AVMutableComposition()
    guard let v = try? await asset.loadTracks(withMediaType: .video).first,
          let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
    let span = CMTime(seconds: o.b - o.a, preferredTimescale: 600), length = CMTime(seconds: o.length, preferredTimescale: 600)
    let source = CMTimeRange(start: CMTime(seconds: sourceStart ?? o.a, preferredTimescale: 600), duration: span)
    guard span > .zero, length > .zero, (try? withExtendedLifetime(asset) { try track.insertTimeRange(source, of: v, at: .zero) }) != nil else { return nil }
    if let turn = try? await v.load(.preferredTransform) { track.preferredTransform = turn }
    // (what went in: a clip shorter than the edit says plays what it has, over the same time)
    let inserted = track.timeRange.duration
    if let c = o.curve { curveScale(track, c, span: o.b - o.a, inserted: inserted, at: .zero, length: length) }
    else { track.scaleTimeRange(CMTimeRange(start: .zero, duration: inserted), toDuration: length) }
    return AVPlayerItem(asset: comp)
  }

  /// A reversed piece's sound (Reverse): footage a…b of `file` (the clip, or its cleaned sound) backwards, sample by
  /// sample, as a file (made once for the same file and footage, in the caches), as the render reverses it; nil when the
  /// clip has no sound there.
  nonisolated static func reversedSound(_ file: URL, _ p: TimelineCut.Piece) async -> AVURLAsset? {
    guard p.reversed, p.b > p.a else { return nil }
    return await made(file, key: "reversed|\(p.a)|\(p.b)") { out in
      let asset = AVURLAsset(url: file)
      guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return false }
      let rate = try await track.load(.naturalTimeScale)
      let sr = Double(rate > 8000 ? rate : 48_000)
      // only the stretch it plays (a long clip's whole sound isn't held in memory for each reversed piece)
      let range = CMTimeRange(start: CMTime(seconds: p.a, preferredTimescale: 48_000), end: CMTime(seconds: p.b, preferredTimescale: 48_000))
      let part = try await AudioDecoder.decodeMonoOwnLevel(asset, sampleRate: sr, timeRange: range).samples   // (as the save reads it)
      let j = min(part.count, Int(((p.b - p.a) * sr).rounded()))
      guard j > 0 else { return false }
      let seg = Array(part[0..<j].reversed())
      let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
      guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seg.count)) else { return false }
      buffer.frameLength = buffer.frameCapacity
      seg.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: seg.count) }
      try AVAudioFile(forWriting: out, settings: format.settings).write(from: buffer)
      return true
    }
  }

  /// A made sound for `file`, kept in the caches by `key` (with the file and when it last changed).
  nonisolated private static func made(_ file: URL, key: String, write: (URL) async throws -> Bool) async -> AVURLAsset? {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("curved-sound", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let key = "\(file.path)|\((try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0)|own|" + key
    let name = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    let url = dir.appendingPathComponent(name + ".wav")
    if !FileManager.default.fileExists(atPath: url.path) {
      // made beside it and moved in, so two rebuilds at once never read a half-written file
      let part = dir.appendingPathComponent(name + "-" + UUID().uuidString + ".wav")
      guard (try? await write(part)) == true else { try? FileManager.default.removeItem(at: part); return nil }
      if (try? FileManager.default.moveItem(at: part, to: url)) == nil { try? FileManager.default.removeItem(at: part) }
    }
    return AVURLAsset(url: url)
  }

  /// A curved piece's footage, just put in at `at` at its own speed, squeezed and stretched along its curve: in steps
  /// of about a frame, each step's ends exactly where the curve puts them (SpeedCurve, as the render times it), so
  /// picture and sound follow the varying speed and the whole lasts `length`.
  static func curveScale(_ comp: AVMutableCompositionTrack, _ c: SpeedCurve, span: Double, inserted: CMTime, at: CMTime, length: CMTime) {
    let total = c.length(span: span), steps = max(8, Int((total * 30).rounded(.up)))
    func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 48_000) }
    var done = at                                          // the timeline so far: steps before here are already scaled
    for k in 0..<steps {
      let t0 = total * Double(k) / Double(steps), t1 = total * Double(k + 1) / Double(steps)
      let s0 = c.source(at: t0, span: span), s1 = c.source(at: t1, span: span)
      let end = k == steps - 1 ? at + length : at + time(t1)
      // (the last step takes what's left of the footage as it went in)
      let footage = k == steps - 1 ? inserted - (time(s0) - time(0)) : time(s1) - time(s0)
      guard footage > .zero, end > done else { continue }
      comp.scaleTimeRange(CMTimeRange(start: done, duration: footage), toDuration: end - done)
      done = end
    }
  }

  /// An upright picture at timeline time t as the render draws it, on a frame of `render`: its Remove BG on the whole
  /// picture (once its masks are made), framed as Framing says, its Video quality at its source time (Optical flow's
  /// blending is the render's only) and its grade, over `ground`. Core Image's y up. `before`: as it was before Video
  /// quality (its tools and Auto adjust), for the Before/After split.
  nonisolated static func drawn(_ upright: CIImage, _ upSize: CGSize, span: PreviewLook.Span, look: PreviewLook, at t: Double,
                                render: CGSize, ground: CIImage, before: Bool = false, push: Double = 1) -> CIImage {
    // Motion blur first, on the upright footage with the movement kept for this frame, as the render (Renderer.footage);
    // none on a sped-up piece's copy, which has the save's smear in it already (SmearedFootage)
    var img = upright
    if !span.smeared, let m = look.motionBlur(span.index), let file = m.file {
      let st = span.source(at: t)
      let shownBox = span.crop ?? (span.whole ? CGRect(origin: .zero, size: upSize) : Framing.centred(upSize, aspect: render.width / render.height))
      img = MotionBlurs.applied(upright, m.blur, field: MotionFields.field(file, rotate: m.rotate, at: m.copy?.time(st) ?? st),
                                outputScale: shownBox.width > 0 ? render.width / shownBox.width : 1, rate: span.speed(atSource: st))
    }
    // Chroma key, before Remove BG, as the render (its keyframes' sliders at this moment)
    img = look.chroma(span.index, at: span.source(at: t)).map { ChromaKey.applied(img, $0, hdr: HDRPicture.drawing) } ?? img
    let frame = CGRect(origin: .zero, size: render)
    let flip = { (h: CGFloat) in CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h) }
    let st = span.source(at: t)
    if let cut = look.cutout(span.index, clip: span.clip, at: st, backwards: span.reversed, aspect: upSize.height / max(1, upSize.width)) {
      let picture = cut.look.image.flatMap { look.picture($0) }
      img = Cutout.composite(img, mask: cut.mask, look: cut.look, scale: upSize.width / 1080, picture: picture)
    }
    // Auto reframe's panel shows the picture whole; an Auto reframe moves the crop along its path (AutoReframe, as the render)
    let open = look.showsWhole(span.index)
    let whole = span.whole || open ? CGRect(origin: .zero, size: upSize) : nil
    let crop = open ? nil : look.reframe(span.index).map { AutoReframe.crop($0, at: st, frame: upSize, aspect: render.width / render.height) } ?? span.crop
    let box = crop ?? whole ?? Framing.centred(upSize, aspect: render.width / render.height)
    let shown = (crop ?? whole).map { Framing.shown($0, render) } ?? frame
    img = img.transformed(by: flip(upSize.height).concatenating(Framing.transform(box, tilt: open ? 0 : span.tilt, render)).concatenating(flip(render.height)))
      .cropped(to: CGRect(x: shown.minX, y: render.height - shown.maxY, width: shown.width, height: shown.height))
    if !before, let q = look.quality(span.index), !q.isEmpty { img = q.applied(img, at: st, frame: frame, scale: render.width / 1080, backwards: span.reversed) }
    let shape = open ? nil : look.mask(span.index, at: st)        // (its keyframes' at this moment, as the render)
    img = ShapeMasks.applied(img, shape, shownDown: shown, height: render.height)   // its Mask, as the render
    let place = open ? nil : look.place(span.index, at: st)        // (its keyframes' at this moment, as the render)
    let pxScale = render.width / max(1, span.editWidth)
    img = Framing.apply(place, to: img, shown: shown, output: render, scale: pxScale)
    var placeSmeared = false
    if !open, let mb = look.motionBlur(span.index)?.blur {
      if MotionBlurs.hasDirectional(mb) {
        let hasAlpha = look.hasCutoutOrChroma(span.index) || shape != nil || !Framing.fills(box, render) || (place.map { !$0.isEmpty } ?? false)
        img = MotionBlurs.directionalSmeared(img, mb, canvas: frame, scale: pxScale, clampEdges: !hasAlpha)
        placeSmeared = true
      }
      if MotionBlurs.drawn(mb), look.hasKeyframedMove(span.index) {
        let rate = (span.reversed ? -1.0 : 1.0) * span.speed(atSource: st)
        let r = MotionBlurs.transformSmeared(img, mb, canvas: frame, fps: 30) { dt in
          let stSample = min(span.start + span.span, max(span.start, st + rate * dt))
          return Framing.ciPlacement(look.place(span.index, at: stSample), shown: shown, output: render, scale: pxScale)
        }
        img = r.image
        if r.smeared { placeSmeared = true }
      }
    }
    if let g = look.grade(span.index, at: st, before: before) {      // (its Adjust as its keyframes have it now, as the render)
      img = g.applied(to: img, t: t, frame: frame)       // (a vignette on the frame's edges, as the render)
      // its Mask again over its look, as the render (a glow doesn't spread into what it hides)
      if !placeSmeared {
        img = HDRPicture.upToWhite(img) { ShapeMasks.recut($0, shape, shownDown: shown, transform: place, output: render, scale: pxScale) }
      }
    }
    // a photo's push-in: the picture alone, its backdrop stays put, as the render (and under its In or Out)
    if push != 1 {
      img = img.transformed(by: CGAffineTransform(translationX: -frame.midX, y: -frame.midY).concatenating(CGAffineTransform(scaleX: push, y: push))
        .concatenating(CGAffineTransform(translationX: frame.midX, y: frame.midY)))
    }
    // a photo's label marks, in its pixels through its crop, tilt, Transform now and push-in, as the render (LabelMarks)
    if span.whole, !open {
      let marks = look.marks(span.index)
      if !marks.isEmpty {
        let toFrame = LabelMarks.photoPlace(still: upSize, crop: crop, tilt: span.tilt, transform: place, output: render, scale: pxScale, push: push)
        img = LabelMarks.drawn(marks, over: img, at: t - span.from, start: 0, end: span.to - span.from, place: toFrame, frame: render, colors: look.markColors)
      }
    }
    // its velocity effect's look on the beat (Velocity), as the render draws it: its beats placed through its curve
    if let v = look.velocity(span.index) {
      let x = span.span > 0 ? span.playedOffset(st) / span.span : 0, length = span.to - span.from
      let m = Velocity.moment(v, x: x, t: t - span.from) { f in
        Velocity.beatTime(f, v, span: span.span, length: length) { span.curve?.timeline(of: $0, span: span.span) ?? $0 / max(0.01, span.rate) }
      }
      img = HDRPicture.upToWhite(img) { Velocity.applied($0, v, at: m, scale: render.width / 1080) }
    }
    let moved = ClipAnimations.state(enter: look.enter(span.index), exit: look.exit(span.index), combo: look.combo(span.index), at: t - span.from, length: span.to - span.from)
    if let moved { img = ClipAnimations.applied(img, moved, output: render) }
    // a named In preset (Rose puff, Tape frame…), drawn on the picture as the render draws it
    if let pre = ClipAnimations.presetIn(enter: look.enter(span.index), exit: look.exit(span.index), combo: look.combo(span.index), at: t - span.from, length: span.to - span.from) {
      img = look.presetDrawer().presetDrawn(img, kind: pre.kind, elapsed: pre.elapsed, dur: pre.dur, frame: frame, scale: render.width / max(1, span.editWidth))
    }
    // its Opacity in light, its In's or Out's fade as a screen mixes it, as the render lays it (Renderer.onFrame)
    img = Framing.faded(img, look.opacity(span.index, at: st))
    return Framing.laid(img, at: moved?.opacity ?? 1, over: backdrop(span, source: upright, ground: ground, frame: frame, look: look, t: t)).cropped(to: frame)
  }

  /// How near a cut the playhead is when its edge and moving frames are fetched and kept: half the longest transition
  /// (`TimelineCut.longestTransition`, 5 s) and a second and a half more, so a long one's frames are on their way before
  /// its window starts (2.5 s when the longest was 2 s).
  static let edgeReach = TimelineCut.longestTransition / 2 + 1.5
  /// Sets `look` to fetch, ahead of the playhead, the frames a blending transition blends with on either side of its
  /// cut: the incoming shot's first frame, shown before the cut, and the outgoing shot's last, shown after it, each drawn
  /// as the preview draws it (`still`, bare: the filter lane and effects go over the blend). Within `edgeReach` of a cut,
  /// once per piece and place. Set by the editor for each preview it plays, which drops the edge frames kept for the cut
  /// before (an edit may have changed how a piece looks).
  static func prefetchesEdges(cut: TimelineCut, media: [String: URL], doc: EditDocument, look: PreviewLook, render: CGSize) {
    let starts = cut.starts
    let generation = look.resetEdges()
    look.setEdgePrefetch { [weak look] t in
      guard let look, let tr = look.transitionRenderer() else { return }
      for i in starts.indices.dropFirst() where abs(t - starts[i]) < TimelinePreview.edgeReach && i < cut.pieces.count && tr.transitionSide(starts[i]) != nil {
        for (index, moment, first) in [(i, starts[i] + 0.001, true), (i - 1, starts[i] - 1.0 / Double(max(1, doc.format.fps)), false)] {
          let p = cut.pieces[index]
          let key = "\(p.clip)|\(p.a)|\(p.b)|\(p.speed)|\(starts[index])|\(Int(render.width))x\(Int(render.height))"
          guard look.wantsEdge("\(first ? "first" : "last")|\(index)", key: key) else { continue }
          Task { @MainActor in
            guard let cg = await still(cut: cut, media: media, doc: doc, look: look, at: moment, size: render, bare: true) else { return }
            // (a fetch from a preview the editor has since replaced is dropped: its frame is the old cut's)
            guard look.edgeGeneration == generation else { return }
            // (always written: the old preview's player may have kept a frame of its own pieces under this number since)
            if first { look.keepFirstFrame(index, CIImage(cgImage: cg)) } else { look.keepLastFrame(index, CIImage(cgImage: cg)) }
          }
        }
        // Then the other shot moving through the blend's window, 15 frames a second, as the saved video draws it: where
        // the render reads it (`TimelineCut.transitionPartner`: the incoming shot's footage from before its in point for
        // the half before the cut, the outgoing's past its out point for the half after, at its speed by the cut, held at
        // its file's start and end, a reversed one held still), each drawn by a copy of the cut with that piece's footage
        // moved along its file. The window and the times come from the live renderer, so a transition just picked or made
        // longer is fetched for (the cut here is the last rebuild's, before it). One at a time behind the edge frames,
        // dropped when the playhead leaves; the system's composition draws the preview as before, so nothing outside a
        // transition's window costs more
        let cutAt = starts[i], step = 1.0 / 15, place = "moving|\(i)"
        let whole = stride(from: cutAt - TimelineCut.longestTransition / 2, to: cutAt + TimelineCut.longestTransition / 2, by: step)
          .map { $0 + step / 2 }.filter { m in tr.transitionSide(m).map { abs($0.at - cutAt) < 1e-6 } ?? false }
        // (one longer than 2 s, up to 5, every other one, 7.5 a second: no more frames kept than a 2 s one's 30, about,
        // and still within `movingFrame`'s reach of every moment)
        let window = whole.count > 31 ? whole.enumerated().filter { $0.offset % 2 == 0 }.map(\.element) : whole
        guard let first = window.first, let last = window.last else { continue }
        let key = "\(cut.pieces[i - 1].clip)|\(cut.pieces[i].clip)|\(cut.pieces[i].a)|\(cut.pieces[i - 1].b)|\(first)|\(last)|\(cutAt)|\(Int(render.width))"
        guard look.wantsEdge(place, key: key) else { continue }
        look.dropMovingFrames(keeping: Set(starts.indices.filter { abs(t - starts[$0]) < TimelinePreview.edgeReach }.flatMap { [$0, $0 - 1] }))
        // (ahead of the playhead first, nearest first, then behind it: a play started just before the window gets its
        // frames before it gets there)
        let fps = Double(doc.format.fps), ticket = look.movingTicket(place)
        let moments = window.sorted { a, b in (a < t) == (b < t) ? abs(a - t) < abs(b - t) : a >= t }
        Task(priority: .utility) { @MainActor in
          for m in moments {
            guard look.edgeGeneration == generation, look.movingStill(place, ticket) else { return }
            // (the playhead gone from this cut: stopped, and fetched again if it comes back)
            guard abs(look.edgeAskedAt - cutAt) < TimelinePreview.edgeReach else { look.forgetEdge(place); return }
            guard let q = cut.transitionPartnerStill(cut: i, at: m, fps: fps) else { continue }
            let index = q.index, p = cut.pieces[index]
            // (a reversed shot is held still, as the render holds it: its edge frame is right)
            guard !p.reversed, !look.hasMovingFrame(index, at: m) else { continue }
            // (its footage moved so that, drawn next to the cut where the render reads its own piece, it's the frame
            // the render reads at m, its look as it stands there)
            guard let cg = await still(cut: q.cut, media: media, doc: doc, look: look, at: q.at, size: render, bare: true),
                  look.edgeGeneration == generation, look.movingStill(place, ticket) else { continue }
            look.keepMovingFrame(index, at: m, CIImage(cgImage: cg))
          }
        }
      }
    }
  }

  /// What shows round a piece: its Background, or `ground`, the edit's.
  nonisolated static func backdrop(_ span: PreviewLook.Span, source: CIImage, ground: CIImage, frame: CGRect, look: PreviewLook, t: Double) -> CIImage {
    guard let g = look.ground(span.index), g.off != true else { return ground }
    if let id = g.image { return look.picture(id).map { Cutout.covering($0, frame: frame) } ?? ground }
    guard g.background != nil else { return ground }
    return Cutout.ground(g, footage: source, frame: frame, scale: frame.width / 1080, t: t)
  }

  /// Video quality's Before/After: `before` left of x (a share of the frame's width), `after` to the right.
  nonisolated static func compared(before: CIImage, after: CIImage, at x: Double, frame: CGRect) -> CIImage {
    before.cropped(to: CGRect(x: frame.minX, y: frame.minY, width: frame.width * x, height: frame.height)).composited(over: after).cropped(to: frame)
  }

  private static let photoContext: CIContext = {
    let opts: [CIContextOption: Any] = [
      .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
      .cacheIntermediates: false,
    ]
    return MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: opts) } ?? CIContext(options: opts)
  }()

  /// A photo piece at timeline time t as the render draws it, `render` pixels, the frame's own shape with what's round
  /// it, `decoded` being the photo (any size, upright). `scale` pushes it in; the editor's preview leaves that to the view
  /// (which can move it without drawing it again), except through a transition or the Before/After split, where the photo
  /// moves under the blend or the line. `still`: for one picture, so the cuts' transitions and the split are left out.
  static func drawnPhoto(_ shot: PhotoShot, decoded: CGImage, look: PreviewLook, at t: Double, render: CGSize, ground: CIColor,
                         still: Bool, scale: Double = 1, bare: Bool = false, hdrSource: CIImage? = nil) -> CGImage? {
    return HDRPicture.$drawing.withValue(hdrSource != nil) {
      drawnPhotoImage(shot, decoded: decoded, look: look, at: t, render: render, ground: ground, still: still,
                      scale: scale, bare: bare, hdrSource: hdrSource)
    }
  }

  private static func drawnPhotoImage(_ shot: PhotoShot, decoded: CGImage, look: PreviewLook, at t: Double, render: CGSize,
                                      ground: CIColor, still: Bool, scale: Double, bare: Bool, hdrSource: CIImage?) -> CGImage? {
    let up = shot.span.natural
    guard up.width > 0, up.height > 0, decoded.width > 0, decoded.height > 0 else { return nil }
    let frame = CGRect(origin: .zero, size: render)
    let backdrop = CIImage(color: ground).cropped(to: frame)
    let picture = hdrSource ?? CIImage(cgImage: decoded).transformed(by: CGAffineTransform(scaleX: up.width / CGFloat(decoded.width), y: up.height / CGFloat(decoded.height)))
    look.readMarks(shot.span.index, decoded, natural: up)     // (marks by words with no place yet: read off the photo once)
    var img = drawn(picture, up, span: shot.span, look: look, at: t, render: render, ground: backdrop, push: scale)
    if !still, let x = look.compare(shot.span.index) {
      img = compared(before: drawn(picture, up, span: shot.span, look: look, at: t, render: render, ground: backdrop, before: true, push: scale), after: img, at: x, frame: frame)
    }
    if !still, let tr = look.transitionRenderer() {
      look.prefetchEdges(t)
      let moving = tr.inTransition(t)
      // kept for the next shot's transition to blend from, as it stands at the end of its push-in, and for the one
      // before to blend into, as it starts
      if !moving || look.lastFrame(shot.span.index) == nil {
        look.keepLastFrame(shot.span.index, drawn(picture, up, span: shot.span, look: look, at: t, render: render, ground: backdrop, push: 1 + shot.pushIn))
      }
      if look.firstFrame(shot.span.index) == nil, tr.transitionSide(shot.span.from + 0.001) != nil {
        look.keepFirstFrame(shot.span.index, drawn(picture, up, span: shot.span, look: look, at: t, render: render, ground: backdrop, push: 1))
      }
      if moving { img = tr.transitionPreview(img, at: t, prev: look.transitionOther(shot.span.index, at: t, tr), frame: frame).cropped(to: frame) }
    }
    if !bare {
      img = look.drawLanes(img, at: t, still: still).cropped(to: frame)
    }
    if !still { img = look.singleLined(img, at: t) }      // (Single Line's word over a photo too, as over footage)
    if hdrSource != nil {
      return photoContext.createCGImage(img, from: frame, format: .RGBAh, colorSpace: CGColorSpace(name: CGColorSpace.itur_2100_HLG)!)
    }
    return photoContext.createCGImage(img, from: frame, format: .RGBA8, colorSpace: SDRComposition.deliveryColorSpace)
  }

  /// The cut's picture at timeline time `t`, `size` pixels, as the preview draws it (framed, its Remove BG, Video
  /// quality and grade), a photo as well.
  /// `bare`: without the filter lane and the video effects (a transition's edge frame: they go over the blend).
  static func still(cut: TimelineCut, media: [String: URL], doc: EditDocument, look: PreviewLook, at t: Double, size: CGSize, bare: Bool = false) async -> CGImage? {
    guard cut.duration > 0 else { return nil }
    let t = min(max(0, t), cut.duration - 0.01)
    if let i = cut.index(at: t), cut.pieces[i].photo {
      guard let file = media[cut.pieces[i].clip], let decoded = photo(file, side: Int(max(size.width, size.height)))?.cgImage else { return nil }
      let shot = PhotoShot(cut.pieces[i], index: i, from: cut.starts[i], file: file, editWidth: Double(doc.format.width))
      return drawnPhoto(shot, decoded: decoded, look: look, at: t, render: size, ground: groundColor(doc), still: true, scale: shot.scale(at: t), bare: bare)
    }
    guard let built = await build(cut: cut, media: media, doc: doc, look: look, size: size, still: true, bare: bare) else { return nil }
    let at = CMTime(seconds: t, preferredTimescale: 600)
    func image(_ framed: Bool) async -> CGImage? {
      let g = AVAssetImageGenerator(asset: built.item.asset)
      if framed { g.videoComposition = built.videoComposition }
      g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
      return try? await g.image(at: at).image
    }
    // drawn as the render frames it, or where the composition fails the footage as it is
    if let framed = await image(true) { return framed }
    return await image(false)
  }

  /// Whether anything in the cut has its sound stretched by the player with its pitch kept, which the item's own pitch
  /// algorithm does: a piece at another speed (not on a curve or past 10x, whose sound is made into a file at its length,
  /// and not with Change audio pitch, which plays on the pitched track as a record does), a sound on the lane at another
  /// speed (squeezed by the player until its made sound is ready), a video overlay at another speed or on a curve. Those
  /// two are taken as stretched whatever their Change audio pitch: the spectral way only costs the start, never the sound.
  nonisolated static func stretchesKeepingPitch(_ cut: TimelineCut) -> Bool {
    cut.pieces.contains { !$0.photo && $0.curve == nil && $0.speed != 1 && !madeSpeed($0) && !$0.changePitch }
      || cut.tracks.contains { $0.speed != 1 }
      || cut.clipOverlays.contains { !$0.photo && ($0.speed != 1 || $0.curve != nil) }
  }

  /// Whether an overlay's sound plays as a record does: its pitch following its speed.
  static func pitchFollows(_ o: TimelineCut.ClipOverlayItem) -> Bool { o.changePitch && !o.photo && o.speed != 1 && !madeSound(o) }

  /// Each piece's volume (none with Mute clip audio), and each lane track's with its fades. A player can't go over 100 %,
  /// so when a piece or track is set louder (or Normalize loudness turns it up) its level is handed over that much lower
  /// and each track's PreviewBoost turns it back up after, through a limiter at the saved video's ceiling, so the preview
  /// plays what the saved video does.
  static func mix(cut: TimelineCut, audio: AVAssetTrack?, pitched: AVAssetTrack? = nil, voiced: [(index: Int, at: CMTime, pitched: Bool)],
                  lanes: [(indices: [Int], track: AVAssetTrack)], overlays: [(indices: [Int], track: AVAssetTrack)] = []) -> AVAudioMix {
    let clips = cut.muteClips ? 0 : 1.0
    func keyedMost(_ list: [EditDocument.Keyframe]) -> Double { list.compactMap(\.volume).map(Keyframes.factor).max() ?? 0 }
    let loudest = max(1, (voiced.map { max(cut.volume($0.index), cut.pieces.indices.contains($0.index) ? keyedMost(cut.pieces[$0.index].keyframes) : 0) * cut.normalizeFactor($0.index) * clips }
                          + lanes.flatMap(\.indices).map { max(cut.trackVolume($0), cut.tracks.indices.contains($0) ? keyedMost(cut.tracks[$0].keyframes) : 0) * cut.trackNormalizeFactor($0) }
                          + overlays.flatMap(\.indices).map { cut.clipOverlayVolume($0) * cut.clipOverlayNormalizeFactor($0) }).max() ?? 1)
    func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
    func whole(_ t: Int64) -> CMTime { CMTime(value: t, timescale: CMTimeScale(VolumeRamps.scale)) }
    /// A level that changes along a stretch (keyframes, fades on top) as the player's ramps: one each 50 ms, straight
    /// between, from `start` (where its sound is placed on the track) for `length` seconds, `level` the factor `t`
    /// seconds in. `plan` keeps the track's ramps from overlapping (VolumeRamps: the player throws on two that do, and
    /// on a level set inside one). Each track's clips and sounds are worked out in time order into `steps`, which
    /// hands them to the player latest first (VolumeRamps.Steps: earliest first, thousands of ramps take a second).
    func ramps(_ steps: inout VolumeRamps.Steps, _ plan: inout VolumeRamps, at start: CMTime, length: Double, _ level: (Double) -> Double) {
      let made = plan.ramps(at: start.convertScale(CMTimeScale(VolumeRamps.scale), method: .default).value, length: length, level)
      steps.level(made.level, at: whole(made.at))
      for r in made.ramps { steps.ramp(r) }
    }
    var inputs: [AVAudioMixInputParameters] = []
    for (track, follows) in [(audio, false), (pitched, true)] {
      guard let track else { continue }
      let params = AVMutableAudioMixInputParameters(track: track)
      var plan = VolumeRamps(), steps = VolumeRamps.Steps()
      for v in voiced where v.pitched == follows {
        if cut.pieces.indices.contains(v.index), cut.pieces[v.index].keyframes.contains(where: { $0.volume != nil }) {
          let p = cut.pieces[v.index]
          let nf = cut.normalizeFactor(v.index)
          ramps(&steps, &plan, at: v.at, length: p.length) { t in Keyframes.factor(Keyframes.volumeDb(p.keyframes, at: p.source(at: t)) ?? p.gainDb ?? 0) * nf * clips / loudest }
        } else { steps.level(Float(cut.volume(v.index) * cut.normalizeFactor(v.index) * clips / loudest), at: CMTimeMaximum(v.at, whole(plan.ended))) }
      }
      steps.hand(to: params)
      // Change audio pitch: this track's pieces play faster or slower as a record does, the pitch following the speed
      if follows { params.audioTimePitchAlgorithm = .varispeed }
      inputs.append(params)
    }
    for lane in lanes {
      let params = AVMutableAudioMixInputParameters(track: lane.track)
      var plan = VolumeRamps(), steps = VolumeRamps.Steps()
      // the row's tracks in time order: each one's level from its start, its fades on top
      for j in lane.indices.filter(cut.tracks.indices.contains).sorted(by: { cut.tracks[$0].from < cut.tracks[$1].from }) {
        let t = cut.tracks[j], nf = cut.trackNormalizeFactor(j), v = Float(cut.trackVolume(j) * nf / loudest), start = max(0, t.from)
        let end = min(t.to, cut.videoLength), fi = min(t.fadeInMs / 1000, (end - start) / 2), fo = min(t.fadeOutMs / 1000, (end - start) / 2)
        if t.keyframes.contains(where: { $0.volume != nil }), end > start {
          ramps(&steps, &plan, at: time(start), length: end - start) { o in
            let fade = min(fi > 0 ? FadeCurve.gain(o / fi) : 1, fo > 0 ? FadeCurve.gain((end - start - o) / fo) : 1)
            return Keyframes.factor(t.volumeDb(atSource: t.source(at: start + o))) * max(0, fade) * nf / loudest
          }
          continue
        }
        // (from where the sound itself is placed: `time(start)`, as TimelinePreview.build inserts it)
        let at = time(start).value
        // its fades on a quarter-sine curve (FadeCurve), handed over as short straight ramps (each fade takes at most
        // half of a short sound, so they touch in its middle: the plan keeps them from overlapping)
        if fi > 0 { ramps(&steps, &plan, at: time(start), length: fi) { o in Double(v) * FadeCurve.gain(o / fi) } }
        else { steps.level(v, at: whole(plan.held(at))) }
        // (the fade-out's length on the player's own clock, from its start to the sound's end, so it reaches 0 there)
        if fo > 0 {
          let from = time(end - fo), scale = CMTimeScale(VolumeRamps.scale)
          let length = Double(time(end).convertScale(scale, method: .default).value - from.convertScale(scale, method: .default).value) / Double(scale)
          if length > 0 { ramps(&steps, &plan, at: from, length: length) { o in Double(v) * FadeCurve.gain((length - o) / length) } }
        }
      }
      steps.hand(to: params)
      inputs.append(params)
    }
    // the overlay lane's videos: each at its own volume from where it starts
    for lane in overlays {
      let params = AVMutableAudioMixInputParameters(track: lane.track)
      // a row's own track of overlays whose pitch follows their speed (Change audio pitch), as the pieces' pitched one
      if lane.indices.allSatisfy({ cut.clipOverlays.indices.contains($0) && pitchFollows(cut.clipOverlays[$0]) }) { params.audioTimePitchAlgorithm = .varispeed }
      for j in lane.indices.filter(cut.clipOverlays.indices.contains).sorted(by: { cut.clipOverlays[$0].from < cut.clipOverlays[$1].from }) {
        params.setVolume(Float(cut.clipOverlayVolume(j) * cut.clipOverlayNormalizeFactor(j) / loudest), at: time(max(0, cut.clipOverlays[j].from)))
      }
      inputs.append(params)
    }
    if loudest > 1 { for case let params as AVMutableAudioMixInputParameters in inputs { params.audioTapProcessor = PreviewBoost.tap(gain: Float(loudest)) } }
    let mix = AVMutableAudioMix()
    mix.inputParameters = inputs
    return mix
  }

  /// A track's sound turned up by `gain` after its levels (the mix's volumes, which can't go over 100 %), through a
  /// limiter at the saved video's ceiling (VoiceBuilder.overCeiling) that turns all of its channels down together, so a
  /// sound set louder than full scale plays as loud as the saved video has it and isn't clipped. Its gain drops at once
  /// on a peak and comes back over 60 ms, as the render's limiter (which also looks ahead 1 ms).
  nonisolated final class PreviewBoost {
    let gain: Float
    static let ceiling = Float(pow(10, -1.5 / 20))
    /// The limiter's gain now, and how much of the way back to 1 it comes each sample.
    private(set) var held: Float = 1
    private var release: Float = 1
    private var floats = true
    init(gain: Float, sampleRate: Double = 48_000) { self.gain = gain; prepare(sampleRate: sampleRate, floats: true) }

    func prepare(sampleRate: Double, floats: Bool) {
      release = Float(exp(-1 / (0.06 * max(1, sampleRate))))
      self.floats = floats
    }

    /// `frames` frames of `channels` (each `stride` floats apart: 1 for one buffer a channel), turned up and limited.
    func process(_ channels: [UnsafeMutablePointer<Float>], stride: Int, frames: Int) {
      guard floats, !channels.isEmpty else { return }
      for f in 0..<frames {
        var peak: Float = 0
        for ch in channels { peak = max(peak, abs(ch[f * stride] * gain)) }
        let need = peak > Self.ceiling ? Self.ceiling / peak : 1
        held = need < held ? need : min(need, 1 - (1 - held) * release)
        let k = gain * held
        for ch in channels { ch[f * stride] *= k }
      }
    }

    /// The tap that does it on a track of the player's mix (after the mix's own volumes: PostEffects).
    static func tap(gain: Float) -> MTAudioProcessingTap? {
      let box = PreviewBoost(gain: gain)
      var callbacks = MTAudioProcessingTapCallbacks(
        version: kMTAudioProcessingTapCallbacksVersion_0,
        clientInfo: Unmanaged.passRetained(box).toOpaque(),
        init: { _, clientInfo, storage in storage.pointee = clientInfo },
        finalize: { tap in Unmanaged<PreviewBoost>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
        prepare: { tap, _, format in
          let f = format.pointee
          Unmanaged<PreviewBoost>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
            .prepare(sampleRate: f.mSampleRate, floats: f.mFormatID == kAudioFormatLinearPCM && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32)
        },
        unprepare: nil,
        process: { tap, frames, _, buffers, framesOut, flagsOut in
          guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
          let box = Unmanaged<PreviewBoost>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
          // (the list's buffers read by hand: UnsafeMutableAudioBufferListPointer isn't there on the Mac's Catalyst build)
          let count = Int(buffers.pointee.mNumberBuffers)
          let first = (UnsafeMutableRawPointer(buffers) + MemoryLayout<AudioBufferList>.offset(of: \AudioBufferList.mBuffers)!).assumingMemoryBound(to: AudioBuffer.self)
          let list = (0..<count).map { first[$0] }
          let n = Int(framesOut.pointee)
          if list.count == 1, let data = list[0].mData {
            // (one buffer, its channels side by side)
            let k = max(1, Int(list[0].mNumberChannels)), base = data.assumingMemoryBound(to: Float.self)
            box.process((0..<k).map { base + $0 }, stride: k, frames: n)
          } else {
            box.process(list.compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }, stride: 1, frames: n)
          }
        })
      var made: MTAudioProcessingTap?
      guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &made) == noErr else {
        Unmanaged.passUnretained(box).release()
        return nil
      }
      return made
    }
  }

  /// The clip upright (its own orientation, then the edit's extra rotation), then placed as Framing says: its crop
  /// (or the centred one) filling the render size or fitted in it, the picture turned by `tilt`. Pixels y down.
  static func place(size: CGSize, transform xf: CGAffineTransform, rotate: Int, crop: CGRect?, tilt: Double = 0, in render: CGSize) -> CGAffineTransform {
    let (up, upSize) = upright(size: size, transform: xf, rotate: rotate)
    let from = crop ?? Framing.centred(upSize, aspect: render.width / render.height)
    return up.concatenating(Framing.transform(from, tilt: tilt, render))
  }

  /// The clip upright (its own orientation, then the edit's extra rotation), pixels y down, and its upright size.
  static func upright(size: CGSize, transform xf: CGAffineTransform, rotate: Int) -> (CGAffineTransform, CGSize) {
    let t = xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180))
    let r = CGRect(origin: .zero, size: size).applying(t)
    return (t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY)), CGSize(width: abs(r.width), height: abs(r.height)))
  }

  /// What shows around a picture that doesn't fill the frame: the edit's background colour, or black.
  static func groundColor(_ doc: EditDocument) -> CIColor {
    guard let c = LookMath.color(doc.background), c.alpha >= 1 else { return .black }
    return c
  }

  /// Builds (or returns cached) a routed WAV file for stereo channel modes (`Fill right with left` / `Fill left with right`)
  /// so live preview plays single-ear lav/shotgun recordings cleanly in both ears matching export. The file has two
  /// channels, the chosen one on both at full level, as the export writes it: a one-channel file would be placed by
  /// the player's own rule, about 3 dB under the export. Nil for a one-channel file, which plays as it is, as the
  /// export reads it.
  static func channelRoutedFile(_ file: URL, mode: EditDocument.AudioChannelMode) async -> URL? {
    guard mode == .fillRightWithLeft || mode == .fillLeftWithRight else { return nil }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-channel-audio", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
    let sig = "\(file.path)|\(Int(mtime))|\(mode.rawValue)|2ch"   // (never a one-channel file an older build left)
    var h: UInt64 = 14695981039346656037
    for b in sig.utf8 { h ^= UInt64(b); h &*= 1099511628211 }
    let out = dir.appendingPathComponent(String(format: "ch_%016llx.wav", h))
    if FileManager.default.fileExists(atPath: out.path) { return out }
    let asset = AVURLAsset(url: file)
    guard await AudioDecoder.channelCount(asset) >= 2 else { return nil }
    guard let mono = try? await AudioDecoder.decodeMonoOwnLevel(asset, sampleRate: 48_000, channelMode: mode),
          !mono.samples.isEmpty else { return nil }
    do {
      try AudioDecoder.writeWAV(mono, to: out, channels: 2)
      return out
    } catch {
      return nil
    }
  }

  /// A photo, small enough for the preview.
  nonisolated static func photo(_ file: URL, side: Int = 1080) -> UIImage? {
    PhotoLoader.load(file, maxSide: side).map { UIImage(cgImage: $0) }
  }
}

/// The grades the preview draws with, kept up to date by the editor (read on the player's rendering thread): each
/// piece's, by its index in the cut.
final class PreviewLook: @unchecked Sendable {
  struct Span: Sendable {
    let from: Double, to: Double
    let index: Int
    let clip: String
    let natural: CGSize
    let transform: CGAffineTransform
    let rotate: Int
    let crop: CGRect?
    let tilt: Double
    /// Its source time at `from`, and its speed.
    let start: Double, rate: Double
    /// A photo: with no crop it shows whole, rather than the centred crop of the frame's shape.
    var whole = false
    /// The edit's frame width, for Transform's distances.
    var editWidth = 1080.0
    /// Its speed curve (Speed › Curve) over its footage's `span` seconds, in place of `rate`.
    var curve: SpeedCurve? = nil, span = 0.0
    /// Reverse: its footage plays from `start + span` back to `start`.
    var reversed = false
    /// Its picture comes from a working copy of this frame size (PreviewCopies; `natural` is the original's).
    var copied: CGSize? = nil
    /// Its picture is its sped-up copy with the save's Motion blur in it (SmearedFootage): the preview's own isn't drawn.
    var smeared = false
    /// How far into its footage, as it plays, source time `s` is.
    func playedOffset(_ s: Double) -> Double { reversed ? start + span - s : s - start }
    /// Its speed at source time `s` (its curve's there), for Motion blur's smear on screen (MotionBlurs.applied's rate).
    func speed(atSource s: Double) -> Double { curve.map { $0.speed(atSource: playedOffset(s), span: span) } ?? rate }
    /// Its source time at timeline time t.
    func source(at t: Double) -> Double {
      let g = curve.map { $0.source(at: t - from, span: span) } ?? (t - from) * rate
      return reversed ? start + span - g : start + g
    }
  }
  private let lock = NSLock()
  private var grades: [EditDocument.Grade?] = []
  private var qualities: [EditDocument.Quality?] = []
  private var backgrounds: [EditDocument.ClipBackground?] = []
  /// Remove BG's masks made ahead, by "clip:kind" (CutoutFiles).
  private var masks: [String: [MaskFile]] = [:]

  func set(_ g: [EditDocument.Grade?], qualities q: [EditDocument.Quality?] = [], backgrounds b: [EditDocument.ClipBackground?] = [],
           before: [EditDocument.Grade?] = [], places: [EditDocument.PieceTransform?] = [],
           grounds: [EditDocument.ClipBackground?] = [], opacities: [Double?] = [], chromas: [EditDocument.Chroma?] = [],
           motions: [(enter: EditDocument.ClipMotion?, exit: EditDocument.ClipMotion?, combo: String?)] = [], velocities: [VelocityEffect?] = [],
           masks shapes: [EditDocument.ShapeMask?] = [], reframes: [EditDocument.AutoReframe?] = [], keyframes: [[EditDocument.Keyframe]] = [],
           edit: EditDocument.Grade? = nil, filtered: [Bool] = []) {
    lock.lock()
    // A clip's look changed (Adjust, a Filter, Opacity, a Mask, its place…): the moving frames of a blending transition's
    // other shot were drawn with the old one, so they're fetched again
    if g != grades || q != qualities || b != backgrounds || before != gradesBefore || places != self.places || keyframes != self.keyframes
        || edit != editGrade || filtered != self.filtered || grounds != self.grounds || opacities != self.opacities || chromas != self.chromas
        || velocities != self.velocities || shapes != self.shapes || reframes != self.reframes
        || !motions.elementsEqual(self.motions, by: { $0.enter == $1.enter && $0.exit == $1.exit && $0.combo == $1.combo }) {
      clearMoving()
    }
    grades = g; qualities = q; backgrounds = b; gradesBefore = before; self.places = places; self.keyframes = keyframes; editGrade = edit
    self.filtered = filtered
    self.grounds = grounds; self.opacities = opacities; self.chromas = chromas; self.motions = motions; self.velocities = velocities
    self.shapes = shapes; self.reframes = reframes; lock.unlock()
  }
  func updatePhotoPlacement(_ placement: EditDocument.PieceTransform?, at i: Int) {
    lock.lock()
    defer { lock.unlock() }
    guard places.indices.contains(i), places[i] != placement else { return }
    places[i] = placement
    clearMoving()
  }

  /// Each piece's Motion blur with its footage file and that clip's rotation (where its kept movement is; file nil on a photo), nil for none.
  /// (A reversed piece's file is its reversed copy, `copy` mapping its source times to the copy's.)
  private var blurs: [(blur: EditDocument.MotionBlur, file: URL?, rotate: Int, copy: ReversedFootage.Copy?)?] = []
  func setMotionBlurs(_ b: [(blur: EditDocument.MotionBlur, file: URL?, rotate: Int, copy: ReversedFootage.Copy?)?]) {
    lock.lock()
    // (a Motion blur changed: the transitions' moving frames were drawn with the old one, so they're fetched again)
    if !b.elementsEqual(blurs, by: { $0?.blur == $1?.blur && $0?.file == $1?.file && $0?.rotate == $1?.rotate }) { clearMoving() }
    blurs = b; lock.unlock()
  }
  func motionBlur(_ i: Int) -> (blur: EditDocument.MotionBlur, file: URL?, rotate: Int, copy: ReversedFootage.Copy?)? {
    lock.lock(); defer { lock.unlock() }; return blurs.indices.contains(i) ? blurs[i] : nil
  }
  func hasKeyframedMove(_ i: Int) -> Bool { MotionBlurs.hasKeyframedMove(frames(i)) }
  func hasCutoutOrChroma(_ i: Int) -> Bool {
    lock.lock(); defer { lock.unlock() }
    let hasBg = backgrounds.indices.contains(i) && backgrounds[i]?.off != true && backgrounds[i] != nil
    let hasKey = chromas.indices.contains(i) && chromas[i] != nil
    return hasBg || hasKey
  }
  private var reframes: [EditDocument.AutoReframe?] = []
  /// Piece i's Auto reframe.
  func reframe(_ i: Int) -> EditDocument.AutoReframe? { lock.lock(); defer { lock.unlock() }; return reframes.indices.contains(i) ? reframes[i] : nil }
  /// While Auto reframe's panel is open: the piece drawn whole (its picture fitted in the frame, nothing cut away).
  private var wholePiece: Int?
  func setWhole(_ i: Int?) { lock.lock(); wholePiece = i; lock.unlock() }
  /// Piece i no longer drawn whole (another panel's piece left as it is).
  func clearWhole(_ i: Int) { lock.lock(); if wholePiece == i { wholePiece = nil }; lock.unlock() }
  func showsWhole(_ i: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return wholePiece == i }
  // Label marks on photo pieces (LabelMarks): each piece's, and the edit's colours for them.
  private var markLists: [[EditDocument.Highlight]] = []
  private var colorsOfMarks: EditDocument.MarkColors?
  /// A piece's marks with the words that had no place read off its photo here, by piece, kept with the marks they
  /// were read for; and the reads under way.
  private var markReads: [Int: (key: String, marks: [EditDocument.Highlight])] = [:]
  private var markReading: Set<String> = []
  /// Counts changes to the marks (a read arriving too), so a picture kept with the old ones is drawn again.
  private var markGeneration = 0
  func setMarks(_ m: [[EditDocument.Highlight]], colors: EditDocument.MarkColors?) {
    lock.lock(); defer { lock.unlock() }
    guard m != markLists || colors != colorsOfMarks else { return }
    markLists = m; colorsOfMarks = colors; markGeneration += 1
    clearMoving()
  }
  var markColors: EditDocument.MarkColors? { lock.lock(); defer { lock.unlock() }; return colorsOfMarks }
  private static func marksKey(_ m: [EditDocument.Highlight]) -> String {
    (try? JSONEncoder().encode(m)).map { String(decoding: $0, as: UTF8.self) } ?? ""
  }
  /// Piece i's marks, with any read off its photo.
  func marks(_ i: Int) -> [EditDocument.Highlight] {
    lock.lock(); defer { lock.unlock() }
    guard markLists.indices.contains(i) else { return [] }
    let own = markLists[i]
    if let r = markReads[i], r.key == Self.marksKey(own) { return r.marks }
    return own
  }
  /// Which of piece i's marks show `t` seconds into it (a key), and whether one is part way on or off then.
  func marksShowing(_ i: Int, at t: Double, length: Double) -> (key: String, moving: Bool) {
    let m = marks(i), colors = markColors
    guard !m.isEmpty else { return ("", false) }
    lock.lock(); let generation = markGeneration; lock.unlock()
    return (LabelMarks.showing(m, at: t, start: 0, end: length) + "#\(generation)", LabelMarks.moving(m, at: t, start: 0, end: length, colors: colors))
  }
  /// Piece i's marks by words that have no box (nothing had read the photo): read off `photo` once, in the
  /// background, scaled to its `natural` pixels; drawn from the next picture on.
  func readMarks(_ i: Int, _ photo: CGImage, natural: CGSize) {
    lock.lock()
    guard markLists.indices.contains(i), photo.width > 0, photo.height > 0 else { lock.unlock(); return }
    let own = markLists[i], key = Self.marksKey(own)
    guard own.contains(where: { LabelMarks.boxes($0).isEmpty && $0.words != nil }), markReads[i]?.key != key, !markReading.contains("\(i)|\(key)") else { lock.unlock(); return }
    markReading.insert("\(i)|\(key)")
    lock.unlock()
    Task.detached(priority: .utility) { [weak self] in
      let done = LabelMarks.resolved(own, read: LabelReader.ocr(photo), sx: natural.width / Double(photo.width), sy: natural.height / Double(photo.height))
      guard let self else { return }
      self.lock.lock(); self.markReads[i] = (key, done); self.markReading.remove("\(i)|\(key)"); self.markGeneration += 1; self.lock.unlock()
    }
  }
  private var velocities: [VelocityEffect?] = []
  /// Piece i's velocity effect.
  func velocity(_ i: Int) -> VelocityEffect? { lock.lock(); defer { lock.unlock() }; return velocities.indices.contains(i) ? velocities[i] : nil }
  private var shapes: [EditDocument.ShapeMask?] = []
  /// Piece i's Mask.
  func mask(_ i: Int) -> EditDocument.ShapeMask? { lock.lock(); defer { lock.unlock() }; return shapes.indices.contains(i) ? shapes[i] : nil }
  /// Piece i's Mask at its footage second s: its place, size, turn, feather and corners as its keyframes have them
  /// there, as the render.
  func mask(_ i: Int, at s: Double) -> EditDocument.ShapeMask? {
    let k = frames(i)
    return k.isEmpty ? mask(i) : Keyframes.mask(mask(i), k, at: s)
  }
  private var motions: [(enter: EditDocument.ClipMotion?, exit: EditDocument.ClipMotion?, combo: String?)] = []
  /// Piece i's Animations.
  func enter(_ i: Int) -> EditDocument.ClipMotion? { lock.lock(); defer { lock.unlock() }; return motions.indices.contains(i) ? motions[i].enter : nil }
  func exit(_ i: Int) -> EditDocument.ClipMotion? { lock.lock(); defer { lock.unlock() }; return motions.indices.contains(i) ? motions[i].exit : nil }
  func combo(_ i: Int) -> String? { lock.lock(); defer { lock.unlock() }; return motions.indices.contains(i) ? motions[i].combo : nil }
  private var chromas: [EditDocument.Chroma?] = []
  /// Piece i's Chroma key.
  func chroma(_ i: Int) -> EditDocument.Chroma? { lock.lock(); defer { lock.unlock() }; return chromas.indices.contains(i) ? chromas[i] : nil }
  func chroma(_ i: Int, at s: Double) -> EditDocument.Chroma? {
    let k = frames(i)
    return k.isEmpty ? chroma(i) : Keyframes.chroma(chroma(i), k, at: s)
  }
  private var grounds: [EditDocument.ClipBackground?] = []
  private var opacities: [Double?] = []
  private var pictures: [String: CIImage] = [:]
  /// Piece i's Background and Opacity.
  func ground(_ i: Int) -> EditDocument.ClipBackground? {
    lock.lock(); defer { lock.unlock() }
    return grounds.indices.contains(i) ? grounds[i] : nil
  }
  func opacity(_ i: Int) -> Double {
    lock.lock(); defer { lock.unlock() }
    return (opacities.indices.contains(i) ? opacities[i] : nil) ?? 1
  }
  /// Piece i's Opacity at its footage second s, as its keyframes have it (Keyframes.swift), as the render.
  func opacity(_ i: Int, at s: Double) -> Double {
    let k = frames(i)
    return k.isEmpty ? opacity(i) : Keyframes.opacity(opacity(i), k, at: s) ?? 1
  }
  private var keyframes: [[EditDocument.Keyframe]] = []
  private func frames(_ i: Int) -> [EditDocument.Keyframe] { lock.lock(); defer { lock.unlock() }; return keyframes.indices.contains(i) ? keyframes[i] : [] }
  /// Piece i's Transform at its footage second s, its keyframes' place, size and turn there.
  func place(_ i: Int, at s: Double) -> EditDocument.PieceTransform? {
    let k = frames(i)
    return k.isEmpty ? place(i) : Keyframes.transform(place(i), k, at: s)
  }
  /// Single Line captions' words: each drawn white on clear at the preview's size (TimelineCaptions, from the page of
  /// those captions alone), and when it shows. Laid on the frame with a difference blend, as the saved video lays its
  /// layer of them, so a word shows the picture behind it inverted. `box`: where its picture sits on the captions'
  /// page (points, y down), whose size is `page`.
  struct Word: @unchecked Sendable { let from: Double, to: Double, image: CIImage, box: CGRect, page: CGSize }
  private var words: [Word] = []
  func setWords(_ w: [Word]) { lock.lock(); words = w; lock.unlock() }
  /// The words handed over, and when each shows (UI tests' probe).
  var wordTimes: [(Double, Double)] { lock.lock(); defer { lock.unlock() }; return words.map { ($0.from, $0.to) } }
  /// Whether a word shows at `t` (a photo's picture is then drawn each tick, not kept).
  func wordShows(at t: Double) -> Bool { lock.lock(); defer { lock.unlock() }; return words.contains { t >= $0.from - 0.0005 && t < $0.to - 0.0005 } }
  /// The frame with the word showing at `t` on it, its picture placed where it sits on the page (as it is without one).
  func singleLined(_ img: CIImage, at t: Double) -> CIImage {
    lock.lock(); let w = words.last { t >= $0.from - 0.0005 && t < $0.to - 0.0005 }; lock.unlock()
    guard let w, w.image.extent.width > 0, w.image.extent.height > 0, w.page.width > 0, !img.extent.isInfinite else { return img }
    let k = img.extent.width / w.page.width
    let place = CGRect(x: img.extent.minX + w.box.minX * k, y: img.extent.maxY - w.box.maxY * k, width: w.box.width * k, height: w.box.height * k)
    let top = w.image.transformed(by: CGAffineTransform(translationX: -w.image.extent.minX, y: -w.image.extent.minY)
      .concatenating(CGAffineTransform(scaleX: place.width / w.image.extent.width, y: place.height / w.image.extent.height))
      .concatenating(CGAffineTransform(translationX: place.minX, y: place.minY)))
    return Renderer.differenced(img, top.cropped(to: img.extent))
  }
  /// A Background's photos, by clip id.
  func setPicture(_ id: String, _ img: CIImage) { lock.lock(); pictures[id] = img; lock.unlock() }
  func picture(_ id: String) -> CIImage? { lock.lock(); defer { lock.unlock() }; return pictures[id] }
  private var places: [EditDocument.PieceTransform?] = []
  /// Piece i's Transform.
  func place(_ i: Int) -> EditDocument.PieceTransform? {
    lock.lock(); defer { lock.unlock() }
    return places.indices.contains(i) ? places[i] : nil
  }
  /// Video quality's Before/After split: which piece, and where the line is (a share of the frame's width).
  private var comparing: (index: Int, x: Double)?
  private var gradesBefore: [EditDocument.Grade?] = []
  func setCompare(_ c: (index: Int, x: Double)?) { lock.lock(); comparing = c; lock.unlock() }
  /// The desktop's Compare, while it's held: the split's 'before' side is the clip with no grade at all (its own Adjust,
  /// screens and filter off too), not only without Video quality's.
  private var gradeBypassed = false
  func setGradeBypassed(_ on: Bool) { lock.lock(); gradeBypassed = on; lock.unlock() }
  func compare(_ i: Int) -> Double? { lock.lock(); defer { lock.unlock() }; return comparing?.index == i ? comparing?.x : nil }
  /// Piece i's grade without what Video quality set (its Auto adjust).
  func gradeBefore(_ i: Int) -> EditDocument.Grade? {
    lock.lock(); defer { lock.unlock() }
    return gradesBefore.indices.contains(i) ? gradesBefore[i] : nil
  }
  /// A photo's Remove BG masks, by "clip:kind": worked out once, off the main thread (Renderer.stillMask).
  private var photoMasks: [String: CIImage] = [:]
  func setPhotoMask(_ key: String, _ m: CIImage) { lock.lock(); photoMasks[key] = m; nothingStandsOut.remove(key); lock.unlock() }
  /// Photos Auto found nothing in, by "clip:kind": their strokes go on nothing, as the render draws them.
  private var nothingStandsOut = Set<String>()
  func setNothingStandsOut(_ key: String) { lock.lock(); nothingStandsOut.insert(key); lock.unlock() }
  func hasPhotoMask(_ key: String) -> Bool { lock.lock(); defer { lock.unlock() }; return photoMasks[key] != nil }
  /// Remove BG's brush strokes' tracks, by "clip:id".
  private var tracks: [String: StrokeTrack] = [:]
  func setMasks(_ m: [String: [MaskFile]], tracks t: [String: StrokeTrack] = [:]) { lock.lock(); masks = m; tracks = t; lock.unlock() }
  /// Piece i's Remove BG at its source time t with its mask (its brush strokes painted over it, as the render does),
  /// nil without one (or before its masks are made). HD's masks still being made: Auto's stand in.
  /// `strokes`: these painted over it in place of the ones it was last given (Quick brush, before the preview catches up).
  /// `backwards`: the piece plays reversed, so the mask made ahead is that of the frame ending at t (MaskFile.ending).
  /// `aspect`: the clip's upright height over its width, for Custom removal alone, which has no mask of its own.
  func cutout(_ i: Int, clip: String, at t: Double, backwards: Bool = false, strokes: [EditDocument.Stroke]?? = nil, aspect: Double? = nil) -> (look: EditDocument.ClipBackground, mask: CIImage)? {
    lock.lock(); let look = backgrounds.indices.contains(i) ? backgrounds[i] : nil; lock.unlock()
    return cutout(look: look, clip: clip, at: t, backwards: backwards, strokes: strokes, aspect: aspect)
  }
  /// The same for a Remove BG given as it is. Custom removal alone needs `aspect` (the picture's height over its width):
  /// its mask is the strokes alone on nothing kept, as the render's (Cutout.customMask); nil without it, or before a
  /// stroke keeps anything.
  func cutout(look given: EditDocument.ClipBackground?, clip: String, at t: Double, backwards: Bool = false, strokes: [EditDocument.Stroke]?? = nil,
              aspect: Double? = nil) -> (look: EditDocument.ClipBackground, mask: CIImage)? {
    lock.lock(); defer { lock.unlock() }
    guard var look = given, look.off != true else { return nil }
    if let strokes { look.strokes = strokes }
    if Cutout.isCustom(look) {
      guard let aspect, aspect > 0, aspect.isFinite else { return nil }
      return Cutout.customMask(look, frame: Cutout.previewFrame(aspect: aspect), at: t) { tracks[clip + ":" + $0] }.map { (look, $0) }
    }
    // a photo's one mask (a photo is cut out with Auto only); one Auto found nothing in: its strokes on nothing
    let photoKey = clip + ":" + Cutout.kind(hd: false, person: look.subject == "person")
    // (each refined by Feather, Expand and Invert before the strokes, as the render: Cutout.refined)
    if let m = photoMasks[photoKey] {
      return (look, Cutout.brushed(Cutout.refined(m, look), strokes: look.strokes, at: t) { tracks[clip + ":" + $0] })
    }
    if nothingStandsOut.contains(photoKey), let aspect, aspect > 0, aspect.isFinite {
      return Cutout.customMask(look, frame: Cutout.previewFrame(aspect: aspect), at: t) { _ in nil }.map { (look, $0) }
    }
    for kind in [Cutout.kind(look), Cutout.kind(hd: false, person: look.subject == "person")] {
      if let m = masks[clip + ":" + kind]?.first(where: { $0.covers(t) })?.image(at: t, backwards: backwards) {
        return (look, Cutout.brushed(Cutout.refined(m, look), strokes: look.strokes, at: t) { tracks[clip + ":" + $0] })
      }
    }
    return nil
  }
  /// The edit's effects, drawn by a renderer of it made ready for them (face tracking, cards); nil when there are none.
  private var effectsDrawer: Renderer?
  /// The effects still on the edit while the next drawer gets ready (nil: all of this one's): one taken off stops showing at
  /// once, and the rest don't blink off in the meantime.
  private var effectsKept: Set<String>?
  func setEffects(_ r: Renderer?) { lock.lock(); effectsDrawer = r; effectsKept = nil; placedFresh = r != nil; lock.unlock() }
  /// Whether the drawer has the edit's texts and stickers as they are: the ones behind an effect placed in front of them
  /// are drawn into the picture by it, their views hidden; while the next drawer gets ready after they changed, neither
  /// (the views show as always).
  private var placedFresh = false
  func placedChanged() { lock.lock(); placedFresh = false; lock.unlock() }
  /// The effects still on while the next drawer gets ready, intersected with desktop per-row/lane visibility (nil: all of the drawer's).
  var keptEffects: Set<String>? {
    lock.lock(); defer { lock.unlock() }
    return effectiveKeptEffectsLocked()
  }
  /// Playing or paused (paused, a text drawn into the picture sits where it settles, as its view does to edit).
  private var playing = false
  func setPlaying(_ p: Bool) { lock.lock(); playing = p; lock.unlock() }
  /// Where the editor draws crop bars over the player (TimelineEditorModel.barSpans): there no text or sticker is drawn into
  /// the picture, as the bars would cover it; their views show as always. True when that changed.
  private var barSpans: [Range<Double>] = []
  func setBars(_ spans: [Range<Double>]) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard spans != barSpans else { return false }
    barSpans = spans; return true
  }
  /// True when that changes what's kept (the frame on screen may need drawing again).
  func keepEffects(_ ids: Set<String>) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard effectsKept != ids else { return false }
    effectsKept = ids
    return true
  }
  /// Desktop track-header "Hide Effects" toggle (lane-wide or per-row): bypasses hidden effect/filter blocks and
  /// hidden text/sticker rows (when placed behind an active effect) in preview.
  private var effectsHidden = false
  private var visibleEffectIDs: Set<String>? = nil
  private var hiddenFilterIDs: Set<String> = []
  private var hiddenTextIndices: Set<Int> = []
  private var hiddenStickerIndices: Set<Int> = []
  func setEffectsHidden(_ hidden: Bool) { lock.lock(); effectsHidden = hidden; lock.unlock() }
  func setHiddenFX(visibleEffects: Set<String>?, hiddenFilters: Set<String>, hiddenTexts: Set<Int> = [], hiddenStickers: Set<Int> = []) {
    lock.lock()
    visibleEffectIDs = visibleEffects
    hiddenFilterIDs = hiddenFilters
    hiddenTextIndices = hiddenTexts
    hiddenStickerIndices = hiddenStickers
    lock.unlock()
  }
  private func effectiveKeptEffectsLocked() -> Set<String>? {
    if effectsHidden { return [] }
    if let vis = visibleEffectIDs {
      return effectsKept.map { $0.intersection(vis) } ?? vis
    }
    return effectsKept
  }
  private func drawer() -> (renderer: Renderer?, kept: Set<String>?) {
    lock.lock(); defer { lock.unlock() }
    if effectsHidden { return (nil, nil) }
    return (effectsDrawer, effectiveKeptEffectsLocked())
  }
  func effectActive(_ t: Double) -> Bool { let d = drawer(); return d.renderer?.effectActive(t, among: d.kept) == true }
  func drawEffects(_ image: CIImage, at t: Double) -> CIImage { let d = drawer(); return d.renderer?.drawEffects(image, at: t, among: d.kept) ?? image }
  /// The same, with the texts and stickers behind an effect placed in front of them drawn in, under it, as the saved video
  /// has them (their views hidden: TimelineEditorModel.drawnBehindEffect). An edit with none placed pays nothing more.
  func drawEffectsOverLayers(_ image: CIImage, at t: Double) -> CIImage {
    let d = drawer()
    guard let r = d.renderer else { return image }
    let (placed, paused, hTexts, hStickers) = {
      lock.lock(); defer { lock.unlock() }
      return (placedFresh && !barSpans.contains { $0.contains(t) }, !playing, hiddenTextIndices, hiddenStickerIndices)
    }()
    if placed, let p = try? r.previewPlacedEffects(image, at: t, among: d.kept, hiddenTexts: hTexts, hiddenStickers: hStickers, still: paused) { return p.image }
    return r.drawEffects(image, at: t, among: d.kept)
  }
  /// The texts and stickers in front of an overlay clip with an effect placed over them, drawn on a see-through picture
  /// of the video's frame with the effects among them, at `scale` of the edit's size unless the picture's texts were
  /// drawn at another; nil when there are none, the drawer isn't fresh, or the crop bars show then (as
  /// drawEffectsOverLayers). Off the main thread.
  private static let overClipsContext = CIContext(options: [.cacheIntermediates: false])
  func drawOverClips(at t: Double, scale: Double) -> (image: CGImage, texts: Set<Int>, stickers: Set<Int>)? {
    let d = drawer()
    guard let r = d.renderer else { return nil }
    let (fresh, paused, hTexts, hStickers) = {
      lock.lock(); defer { lock.unlock() }
      return (placedFresh && !barSpans.contains { $0.contains(t) }, !playing, hiddenTextIndices, hiddenStickerIndices)
    }()
    guard fresh, let p = r.previewOverClips(at: t, scale: scale, among: d.kept, hiddenTexts: hTexts, hiddenStickers: hStickers, still: paused),
          let cg = Self.overClipsContext.createCGImage(p.image, from: p.image.extent) else { return nil }
    return (cg, p.texts, p.stickers)
  }
  func drawOverlayEffects(_ image: CIImage, at t: Double, overlay id: String) -> CIImage {
    let d = drawer(); return d.renderer?.drawEffects(image, at: t, among: d.kept, overlay: id) ?? image
  }
  /// The main picture's layers at t in the saved video's order: the effects on the main video, the filter lane's blocks,
  /// then the effects on every video (with the texts and stickers behind a placed one drawn in, unless `still`: a saved
  /// cover or a kept frame has no timeline texts in it).
  func drawLanes(_ image: CIImage, at t: Double, still: Bool) -> CIImage {
    let blocks = { (img: CIImage) in self.drawFilterBlocks(img, at: t).cropped(to: img.extent) }
    guard effectActive(t) else { return blocks(image) }
    let d = drawer()
    guard let r = d.renderer else { return blocks(image) }
    if !still {
      let (placed, paused, hTexts, hStickers) = {
        lock.lock(); defer { lock.unlock() }
        return (placedFresh && !barSpans.contains { $0.contains(t) }, !playing, hiddenTextIndices, hiddenStickerIndices)
      }()
      if placed, let p = try? r.previewPlacedEffects(image, at: t, among: d.kept, hiddenTexts: hTexts, hiddenStickers: hStickers, still: paused, lanes: blocks) { return p.image }
    }
    let main = r.drawEffects(image, at: t, among: d.kept, allVideos: false)
    return r.drawEffects(blocks(main), at: t, among: d.kept, allVideos: true)
  }
  /// What's laid over one overlay clip's own picture at timeline second t: the filter lane's blocks, then the effects on
  /// every video it lies beneath (the unplaced ones, and `placed`: TimelineCut.effectsPlacedOver), as the saved video
  /// lays them over the picture the overlay is composed into. `place`: where the overlay's picture lies in the video's
  /// frame (ClipOverlayPictures.inFrame): the blocks are laid as the saved video lays them on the composed frame; nil, on
  /// its own. `spill`: a blur may reach past its picture (ClipOverlayPictures.spill: the picture comes back that much
  /// bigger).
  func drawLanesOver(_ image: CIImage, at t: Double, placed: Set<String>, place: ClipOverlayPictures.InFrame? = nil, spill: Bool = false) -> CIImage {
    // (kept to its shape: a grade's lifted blacks or grain don't fill what its cut-out or mask leaves see-through)
    let img = drawFilterBlocksOver(image, at: t, place: place, spill: spill)
    let d = drawer()
    return d.renderer?.drawEffectsOver(overlayPicture: img, at: t, placed: placed, among: d.kept) ?? img
  }
  /// The filter lane's blocks playing at t on an overlay clip's own picture lying at `place` (ClipOverlayPictures.lanesGraded).
  func drawFilterBlocksOver(_ image: CIImage, at t: Double, place: ClipOverlayPictures.InFrame?, spill: Bool) -> CIImage {
    lock.lock(); let hidden = effectsHidden; let hiddenIDs = hiddenFilterIDs; let blocks = filterBlocks; lock.unlock()
    if hidden { return image }
    let grades = blocks.filter { $0.valid && !hiddenIDs.contains($0.id) && t >= $0.from && t < $0.to }.map(\.grade)
    return ClipOverlayPictures.lanesGraded(image, grades: grades, at: t, place: place, spill: spill)
  }
  /// The filter lane's blocks (FilterBlocks.swift), applied over the whole frame as the render applies them.
  private var filterBlocks: [EditDocument.FilterBlock] = []
  func setFilterBlocks(_ b: [EditDocument.FilterBlock]) { lock.lock(); filterBlocks = b; lock.unlock() }
  func drawFilterBlocks(_ image: CIImage, at t: Double) -> CIImage {
    lock.lock(); let hidden = effectsHidden; let hiddenIDs = hiddenFilterIDs; let blocks = filterBlocks; lock.unlock()
    if hidden { return image }
    var out = image
    for b in blocks where b.valid && !hiddenIDs.contains(b.id) && t >= b.from && t < b.to { out = b.grade.applied(to: out, t: t).cropped(to: image.extent) }
    return out
  }
  /// The hand-set transitions, drawn by a renderer of the edit with them on their cuts; nil when there are none.
  private var transitions: Renderer?
  /// Each shot's last frame before its cut (by piece), as drawn, for the next shot's transition to blend from after the cut.
  private var lastFrames: [Int: CIImage] = [:]
  /// Each shot's first frame after its cut (by piece), as drawn, for the previous shot's transition to blend into before
  /// the cut: a blending transition straddles its cut. The preview holds each of these while the
  /// other shot is the one playing (the render keeps both moving).
  private var firstFrames: [Int: CIImage] = [:]
  /// The other shot of a blending transition over its window, moving: by the piece
  /// whose footage it is, its frames at timeline moments, the incoming shot's before the cut, the outgoing's after it.
  private var movingFrames: [Int: [(t: Double, image: CIImage)]] = [:]
  /// What each edge frame was last fetched ahead for ("first|i", "last|i": its piece and place), so an edit fetches it again.
  private var edgeKeys: [String: String] = [:]
  /// Fetches the edge frames of the cuts near a moment ahead of the playhead (set by the playing preview's build).
  private var edgePrefetch: ((Double) -> Void)?
  private let frameContext = CIContext(options: [.cacheIntermediates: false])

  /// Releases all cached transition frames, renderers, masks, and ground pictures when closing an editor.
  func clearAll() {
    lock.lock()
    defer { lock.unlock() }
    transitions = nil
    presets = nil
    effectsDrawer = nil
    lastFrames.removeAll()
    firstFrames.removeAll()
    movingFrames.removeAll()
    pictures.removeAll()
    photoMasks.removeAll()
    edgeKeys.removeAll()
    movingTickets.removeAll()
    edgePrefetch = nil
    edgeCount += 1
  }
  /// (The moving frames are kept: they're the other shot's footage at a moment, whatever the transition's kind or length;
  /// a moment one now needs and doesn't have is fetched.)
  func setTransitions(_ r: Renderer?) {
    lock.lock(); transitions = r; lastFrames = [:]; firstFrames = [:]; edgeKeys = edgeKeys.filter { $0.key.hasPrefix("moving|") }
    for (place, _) in edgeKeys { edgeKeys[place] = nil; movingTickets[place] = nil }; lock.unlock()
  }
  func setEdgePrefetch(_ f: ((Double) -> Void)?) { lock.lock(); edgePrefetch = f; lock.unlock() }
  /// Drops the edge frames kept for the transitions (a new preview: a piece may look different now).
  /// Returns the new preview's number: an edge fetch begun for an older one is dropped (`edgeGeneration`).
  @discardableResult
  func resetEdges() -> Int { lock.lock(); defer { lock.unlock() }; lastFrames = [:]; firstFrames = [:]; movingFrames = [:]; edgeKeys = [:]; movingTickets = [:]; edgeCount += 1; return edgeCount }
  /// Which preview the kept edge frames are for (resetEdges counts them).
  var edgeGeneration: Int { lock.lock(); defer { lock.unlock() }; return edgeCount }
  private var edgeCount = 0
  /// Asks for the edge frames the cuts' transitions near t blend with, ahead of time (once per piece and place).
  func prefetchEdges(_ t: Double) { lock.lock(); let f = edgePrefetch; askedAt = t; lock.unlock(); f?(t) }
  /// Where the playhead last asked for edge frames: a moving fetch stops when it's gone from its cut.
  var edgeAskedAt: Double { lock.lock(); defer { lock.unlock() }; return askedAt }
  private var askedAt = 0.0
  /// How many moving frames are kept (the speed run says, so a run shows they were fetched).
  var movingFrameCount: Int { lock.lock(); defer { lock.unlock() }; return movingFrames.values.reduce(0) { $0 + $1.count } }
  /// Drops every moving frame (a clip's look changed), so they're fetched again with its new look.
  func resetMovingFrames() { lock.lock(); clearMoving(); lock.unlock() }
  private func clearMoving() {                         // (under the lock)
    movingFrames = [:]; movingTickets = [:]
    for (place, _) in edgeKeys where place.hasPrefix("moving|") { edgeKeys[place] = nil }
  }
  /// Each moving fetch's own number, by its slot: a fetch whose slot was dropped or fetched again since stops, and
  /// writes nothing it had on the way.
  private var movingTickets: [String: Int] = [:]
  private var ticketCount = 0
  func movingTicket(_ place: String) -> Int { lock.lock(); defer { lock.unlock() }; ticketCount += 1; movingTickets[place] = ticketCount; return ticketCount }
  func movingStill(_ place: String, _ ticket: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return movingTickets[place] == ticket }
  /// Whether piece i's footage at timeline moment t is kept already (a transition made longer only fetches what it adds).
  func hasMovingFrame(_ i: Int, at t: Double) -> Bool {
    lock.lock(); defer { lock.unlock() }; return movingFrames[i]?.contains { abs($0.t - t) < 1e-6 } ?? false
  }
  /// Forgets that an edge was fetched (a fetch stopped part way), so it's fetched again when asked.
  func forgetEdge(_ place: String) { lock.lock(); edgeKeys[place] = nil; movingTickets[place] = nil; lock.unlock() }
  /// Drops the moving frames of every piece but these (the cuts near the playhead): what's kept stays bounded.
  func dropMovingFrames(keeping pieces: Set<Int>) {
    lock.lock(); defer { lock.unlock() }
    for i in movingFrames.keys where !pieces.contains(i) { movingFrames[i] = nil }
    for (place, _) in edgeKeys where place.hasPrefix("moving|") {
      if let i = Int(place.dropFirst(7)), !pieces.contains(i) || !pieces.contains(i - 1) { edgeKeys[place] = nil; movingTickets[place] = nil }
    }
  }
  /// Whether the edge frame `slot` is still to be fetched for `key`; it's then marked as asked for.
  func wantsEdge(_ slot: String, key: String) -> Bool {
    lock.lock(); defer { lock.unlock() }
    guard edgeKeys[slot] != key else { return false }
    edgeKeys[slot] = key
    return true
  }
  func transitionRenderer() -> Renderer? { lock.lock(); defer { lock.unlock() }; return transitions }
  /// What draws a clip's named In preset (Renderer.presetDrawn: the effect needs only its own span and the scale given).
  private var presets: Renderer?
  func presetDrawer() -> Renderer {
    lock.lock(); defer { lock.unlock() }
    if let presets { return presets }
    let made = Renderer((try? EditDocument.decode(Data(#"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[]}"#.utf8)))!, media: [:])
    presets = made
    return made
  }
  /// Kept as pixels: the player's frame buffers go back to it.
  func keepLastFrame(_ i: Int, _ img: CIImage) {
    guard let kept = pixels(img) else { return }
    lock.lock()
    if lastFrames.count >= 24 && lastFrames[i] == nil { lastFrames.removeAll(keepingCapacity: true) }
    lastFrames[i] = kept
    lock.unlock()
  }
  func lastFrame(_ i: Int) -> CIImage? { lock.lock(); defer { lock.unlock() }; return lastFrames[i] }
  func keepFirstFrame(_ i: Int, _ img: CIImage) {
    guard let kept = pixels(img) else { return }
    lock.lock()
    if firstFrames.count >= 24 && firstFrames[i] == nil { firstFrames.removeAll(keepingCapacity: true) }
    firstFrames[i] = kept
    lock.unlock()
  }
  func firstFrame(_ i: Int) -> CIImage? { lock.lock(); defer { lock.unlock() }; return firstFrames[i] }
  /// Piece i's footage as the other shot of a blending transition at timeline moment t (fetched ahead: TimelinePreview
  /// .prefetchesEdges).
  func keepMovingFrame(_ i: Int, at t: Double, _ img: CIImage) {
    guard let kept = pixels(img) else { return }
    lock.lock()
    var list = movingFrames[i] ?? []
    list.removeAll { abs($0.t - t) < 1e-6 }
    list.append((t, kept))
    list.sort { $0.t < $1.t }
    // Cap per-piece transition moving frames to prevent 250–500MB SDR/HDR bursts per cut.
    if list.count > 20 {
      let dropIdx = abs(list.first!.t - askedAt) >= abs(list.last!.t - askedAt) ? 0 : (list.count - 1)
      list.remove(at: dropIdx)
    }
    movingFrames[i] = list
    lock.unlock()
  }
  /// The fetched frame of piece i's footage nearest timeline moment t, within a frame and a half of the 15 a second fetched.
  func movingFrame(_ i: Int, at t: Double) -> CIImage? {
    lock.lock(); defer { lock.unlock() }
    guard let all = movingFrames[i], let near = all.min(by: { abs($0.t - t) < abs($1.t - t) }), abs(near.t - t) < 0.1 else { return nil }
    return near.image
  }
  /// The other shot for a blending transition at t in piece `i`'s span: the next shot's first frame before the cut, the
  /// previous shot's last frame after it; nil for the kinds that peak on the cut (they draw on the shot showing alone).
  /// Moving where its frames have been fetched: the incoming shot's footage from before
  /// its in point, the outgoing's past its out point, as the saved video draws them; else the held edge frame.
  func transitionOther(_ i: Int, at t: Double, _ tr: Renderer) -> CIImage? {
    tr.transitionSide(t).flatMap { $0.before ? movingFrame(i + 1, at: t) ?? firstFrame(i + 1) : movingFrame(i - 1, at: t) ?? lastFrame(i - 1) }
  }
  private func pixels(_ img: CIImage) -> CIImage? {
    // (an HDR preview: kept at a depth that holds what's brighter than white, as the render keeps it)
    guard let cg = HDRPicture.drawing ? frameContext.createCGImage(img, from: img.extent, format: .RGBAh, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)
                                      : frameContext.createCGImage(img, from: img.extent) else { return nil }
    return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: img.extent.minX, y: img.extent.minY))
  }


  func quality(_ i: Int) -> EditDocument.Quality? {
    lock.lock(); defer { lock.unlock() }
    return qualities.indices.contains(i) ? qualities[i] : nil
  }
  func grade(_ i: Int) -> EditDocument.Grade? {
    lock.lock(); defer { lock.unlock() }
    return grades.indices.contains(i) ? grades[i] : nil
  }
  /// The edit's own grade, under each piece's: what a slider at 0 on a keyframe leaves showing, as the render.
  private var editGrade: EditDocument.Grade?
  /// Whether each piece has a filter of its own (its keyframes' strengths are that filter's).
  private var filtered: [Bool] = []
  /// Piece i's grade at its footage second s (`before`: without what Video quality set): its Adjust and its own filter's
  /// strength as its keyframes have them there, as the render draws it.
  func grade(_ i: Int, at s: Double, before: Bool = false) -> EditDocument.Grade? {
    if before { lock.lock(); let off = gradeBypassed; lock.unlock(); if off { return nil } }   // (the desktop's Compare, held)
    let g = before ? gradeBefore(i) : grade(i), k = frames(i)
    guard !k.isEmpty else { return g }
    lock.lock(); let under = editGrade, own = filtered.indices.contains(i) && filtered[i]; lock.unlock()
    let values = Keyframes.adjust(k, at: s, under: under?.adjustValues, ownTint: g?.tint), amount = own ? Keyframes.filterAmount(k, at: s) : nil
    guard values != nil || amount != nil else { return g }
    var out = g ?? EditDocument.Grade()
    if let values { out = out.adjusted(values, under: under) }
    if let amount { out.filterAmount = amount }
    return out == EditDocument.Grade() ? nil : out
  }
}

/// Filmstrip frames for the timeline: one small picture per clip per half second of source, made on demand. Uses a
/// bounded clip-fair decode queue + nearest-frame fallback + ~22Hz coalesced `revision` bump so every visible clip
/// (main track and overlays) fills edge-to-edge immediately.
@MainActor @Observable
final class Filmstrip {
  static let step = 0.5
  private static let maxCachedFrames = 900
  private static let maxCachedTiles = 400
  private static let maxConcurrentWorkers = 4
  private static let maxCachedAssets = 16
  private static let maxQueuedRequests = 224
  private static let maxRetriesPerKey = 2

  /// Coalesced revision read by `FilmstripTiles` so finishing thumbnails batch view invalidations (~22Hz max).
  private(set) var revision: Int = 0
  @ObservationIgnored private var frames: [String: UIImage] = [:]
  @ObservationIgnored private var frameOrder: [(key: String, clip: String, step: Int)] = []
  @ObservationIgnored private var frameOrderHead = 0
  /// Per-clip index of decoded frames keyed by `stepIndex` for instant nearest-frame fallback (zero dark-grey gaps).
  @ObservationIgnored private var framesByClip: [String: [Int: UIImage]] = [:]
  /// Optional instant poster/thumbnail seed per clip (from `thumbs/*.jpg`), used only until a real frame decodes.
  @ObservationIgnored private var seedFrames: [String: UIImage] = [:]
  @ObservationIgnored private var seedThumbURLs: [String: URL]
  @ObservationIgnored private var seededClips = Set<String>()
  /// Optional lightweight 720p proxy per clip (decodes much faster than raw 4K HDR `.MOV`).
  @ObservationIgnored private var proxies: [String: URL]
  @ObservationIgnored private var asked = Set<String>()
  @ObservationIgnored private var failureCounts: [String: Int] = [:]
  @ObservationIgnored private var assets: [String: AVURLAsset] = [:]
  @ObservationIgnored private var assetOrder: [String] = []
  /// Per-clip pool of idle `AVAssetImageGenerator`s so two workers never call `image(at:)` concurrently on the same instance.
  @ObservationIgnored private var generatorPool: [String: [AVAssetImageGenerator]] = [:]
  @ObservationIgnored private var clipDurations: [String: Double] = [:]
  @ObservationIgnored private var bindingGeneration: [String: Int] = [:]
  @ObservationIgnored private var fileHashes: [String: String] = [:]
  @ObservationIgnored private var media: [String: URL]
  @ObservationIgnored private var photos: Set<String>
  @ObservationIgnored private var fitted: [String: UIImage] = [:]
  @ObservationIgnored private var fittedOrder: [String] = []
  @ObservationIgnored private var fittedOrderHead = 0

  private struct PendingRequest {
    let key: String
    let clip: String
    let file: URL
    let stepIndex: Int
    let seconds: Double
    let photo: Bool
    let generation: Int
  }
  @ObservationIgnored private var pendingQueue: [PendingRequest] = []
  @ObservationIgnored private var inFlightByClip: [String: Int] = [:]
  @ObservationIgnored private var activeWorkers = 0
  @ObservationIgnored private var publishTask: Task<Void, Never>?
  @ObservationIgnored private var tornDown = false

  init(
    media: [String: URL],
    photos: Set<String>,
    proxies: [String: URL] = [:],
    seedThumbs: [String: URL] = [:]
  ) {
    self.media = media
    self.photos = photos
    self.proxies = proxies
    self.seedThumbURLs = seedThumbs
  }

  /// Snapshot check helper for debug stats / tests.
  var cachedFrameCount: Int { frames.count }

  /// Cancels any active image generators and drops in-memory thumbnails/tiles when closing an editor.
  func teardown() {
    tornDown = true
    publishTask?.cancel()
    publishTask = nil
    pendingQueue.removeAll()
    inFlightByClip.removeAll()
    for pool in generatorPool.values {
      for g in pool { g.cancelAllCGImageGeneration() }
    }
    generatorPool.removeAll()
    assets.removeAll()
    assetOrder.removeAll()
    clipDurations.removeAll()
    media.removeAll()
    proxies.removeAll()
    seedThumbURLs.removeAll()
    seedFrames.removeAll()
    seededClips.removeAll()
    photos.removeAll()
    bindingGeneration.removeAll()
    frames.removeAll()
    framesByClip.removeAll()
    frameOrder.removeAll()
    frameOrderHead = 0
    fitted.removeAll()
    fittedOrder.removeAll()
    fittedOrderHead = 0
    asked.removeAll()
    failureCounts.removeAll()
    fileHashes.removeAll()
  }

  /// A clip that joined the video while editing (Replace from Photos, Freeze).
  func add(_ clip: String, file: URL, photo: Bool) {
    guard !tornDown else { return }
    guard media[clip] != file || photos.contains(clip) != photo else { return }
    let prefix = clip + "@"
    bindingGeneration[clip, default: 0] += 1
    if let pool = generatorPool.removeValue(forKey: clip) {
      for g in pool { g.cancelAllCGImageGeneration() }
    }
    assets[clip] = nil
    assetOrder.removeAll { $0 == clip }
    clipDurations[clip] = nil
    proxies[clip] = nil
    seedThumbURLs[clip] = nil
    seedFrames[clip] = nil
    seededClips.remove(clip)
    fileHashes[clip] = nil
    pendingQueue.removeAll { $0.clip == clip }
    asked = asked.filter { !$0.hasPrefix(prefix) }
    failureCounts = failureCounts.filter { !$0.key.hasPrefix(prefix) }
    fitted = fitted.filter { !$0.key.hasPrefix(prefix) }
    fittedOrder.removeAll { $0.hasPrefix(prefix) }
    fittedOrderHead = 0
    frames = frames.filter { !$0.key.hasPrefix(prefix) }
    framesByClip[clip] = nil
    frameOrder.removeAll { $0.clip == clip }
    frameOrderHead = 0
    media[clip] = file
    if photo { photos.insert(clip) } else { photos.remove(clip) }
    revision &+= 1
  }

  private static func key(_ clip: String, _ t: Double) -> String {
    let safeT = t.isFinite ? max(0, t) : 0
    return "\(clip)@\(Int((safeT / step).rounded()))"
  }

  nonisolated private static var diskCacheFolder: URL {
    AppFolders.caches
      .appendingPathComponent("timeline-filmstrip", isDirectory: true)
  }

  nonisolated private static func computeFileHash(_ file: URL) -> String {
    let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    let id = "\(file.path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
    return SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
  }

  nonisolated private static func diskCacheURL(fileHash: String, stepIndex: Int, photo: Bool) -> URL {
    diskCacheFolder
      .appendingPathComponent(fileHash, isDirectory: true)
      .appendingPathComponent(photo ? "photo.jpg" : "\(stepIndex).jpg")
  }

  /// The frame at t (as frame) cut to the middle of it that is `aspect` wide for its height, as a tile shows it: a
  /// picture the tile's own size, rather than a bigger one clipped (which still reached past the tile: its whole size
  /// counted in the block's accessibility frame). Made once per frame and shape.
  func tile(_ clip: String, at t: Double, photo: Bool = false, aspect: CGFloat) -> UIImage? {
    _ = revision
    let lookup = lookupFrame(clip, at: t, photo: photo)
    guard let f = lookup.image, let cg = f.cgImage, aspect > 0 else { return nil }
    let k = (photo || photos.contains(clip) ? "\(clip)@photo" : Self.key(clip, t)) + "|\(Int((aspect * 1000).rounded()))"
    if lookup.exact, let done = fitted[k] { return done }
    let w = CGFloat(cg.width), h = CGFloat(cg.height)
    let box = w / h > aspect ? CGRect(x: ((w - h * aspect) / 2).rounded(), y: 0, width: (h * aspect).rounded(), height: h)
                             : CGRect(x: 0, y: ((h - w / aspect) / 2).rounded(), width: w, height: (w / aspect).rounded())
    let out = cg.cropping(to: box).map { UIImage(cgImage: $0) } ?? f
    if lookup.exact { storeFitted(out, forKey: k) }
    return out
  }

  /// The frame nearest source time t of the clip, immediately falling back to the clip's nearest decoded frame (or seed
  /// thumbnail) while the exact tile decodes so clips never display dark-grey holes.
  func frame(_ clip: String, at t: Double, photo: Bool = false) -> UIImage? {
    lookupFrame(clip, at: t, photo: photo).image
  }

  /// Nearest already-decoded frame for `clip` near `stepIndex`, or its seed thumbnail if none decoded yet.
  func nearestFallbackFrame(for clip: String, near stepIndex: Int) -> UIImage? {
    if let clipMap = framesByClip[clip], !clipMap.isEmpty {
      var bestStep = Int.max
      var bestDist = Int.max
      var bestImage: UIImage?
      for (step, img) in clipMap {
        let d = abs(step - stepIndex)
        if d < bestDist || (d == bestDist && step < bestStep) {
          bestDist = d
          bestStep = step
          bestImage = img
        }
      }
      if let bestImage { return bestImage }
    }
    return seedFrames[clip]
  }

  private func lookupFrame(_ clip: String, at t: Double, photo: Bool) -> (image: UIImage?, exact: Bool) {
    guard !tornDown else { return (nil, false) }
    _ = revision
    let still = photo || photos.contains(clip)
    let safeT = t.isFinite ? max(0, t) : 0
    let stepIndex = still ? 0 : Int((safeT / Self.step).rounded())
    let k = still ? "\(clip)@photo" : "\(clip)@\(stepIndex)"
    if let f = frames[k] { return (f, true) }
    guard let rawFile = media[clip] else { return (nil, false) }
    let file = (!still ? proxies[clip] : nil) ?? rawFile
    let fallback: UIImage? = still ? nil : nearestFallbackFrame(for: clip, near: stepIndex)
    if !still && fallback == nil { loadSeedThumbIfAvailable(for: clip) }
    if asked.contains(k) {
      // Promote already-queued visible tile to the top of the queue so what's on screen decodes first
      if let idx = pendingQueue.firstIndex(where: { $0.key == k }), idx != pendingQueue.count - 1 {
        let req = pendingQueue.remove(at: idx)
        pendingQueue.append(req)
      }
      return (fallback, false)
    }
    if failureCounts[k, default: 0] >= Self.maxRetriesPerKey {
      return (fallback, false)
    }
    let generation = bindingGeneration[clip, default: 0]
    asked.insert(k)
    // Evict oldest unstarted request when sweeping rapidly across a long timeline so stale tiles never backlog
    if pendingQueue.count >= Self.maxQueuedRequests {
      let dropped = pendingQueue.removeFirst()
      asked.remove(dropped.key)
    }
    pendingQueue.append(PendingRequest(
      key: k,
      clip: clip,
      file: file,
      stepIndex: stepIndex,
      seconds: Double(stepIndex) * Self.step,
      photo: still,
      generation: generation
    ))
    pumpWorkers()
    return (fallback, false)
  }

  /// Fast one-shot disk load of an existing 360px JPEG from `thumbs/` so clips prepared earlier show imagery immediately.
  private func loadSeedThumbIfAvailable(for clip: String) {
    guard !seededClips.contains(clip), let url = seedThumbURLs[clip] else { return }
    seededClips.insert(clip)
    let gen = bindingGeneration[clip, default: 0]
    Task { [weak self] in
      let img = await Task.detached(priority: .userInitiated) {
        UIImage(contentsOfFile: url.path)
      }.value
      guard let self, !self.tornDown, self.bindingGeneration[clip, default: 0] == gen, let img else { return }
      self.seedFrames[clip] = img
      self.schedulePublish()
    }
  }

  /// Fair visible-clip scheduling:
  /// 1. Prefer clips with ZERO decoded frames yet (not currently in flight) so every visible clip & overlay fills edge-to-edge immediately.
  /// 2. Next prefer clips not currently in flight so main-track and overlay clips decode in parallel without starving each other.
  /// 3. Finally pop the newest visible request (a single long clip uses multiple dedicated pooled generators in parallel).
  private func popNextRequest() -> PendingRequest? {
    guard !pendingQueue.isEmpty else { return nil }
    if let idx = pendingQueue.lastIndex(where: { req in
      (inFlightByClip[req.clip] ?? 0) == 0 && (framesByClip[req.clip]?.isEmpty != false)
    }) {
      return pendingQueue.remove(at: idx)
    }
    if let idx = pendingQueue.lastIndex(where: { req in
      (inFlightByClip[req.clip] ?? 0) == 0
    }) {
      return pendingQueue.remove(at: idx)
    }
    return pendingQueue.popLast()
  }

  private func pumpWorkers() {
    guard !tornDown else { pendingQueue.removeAll(); return }
    while activeWorkers < Self.maxConcurrentWorkers, let req = popNextRequest() {
      activeWorkers += 1
      inFlightByClip[req.clip, default: 0] += 1
      let knownHash = fileHashes[req.clip]
      if req.photo {
        Task { [weak self] in
          let (hash, picture) = await Task.detached(priority: .userInitiated) { () -> (String, UIImage?) in
            let h = knownHash ?? Self.computeFileHash(req.file)
            let cacheURL = Self.diskCacheURL(fileHash: h, stepIndex: 0, photo: true)
            if let cached = UIImage(contentsOfFile: cacheURL.path) { return (h, cached) }
            guard let img = TimelinePreview.photo(req.file, side: 160) else { return (h, nil) }
            if let data = img.jpegData(compressionQuality: 0.72) {
              try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
              try? data.write(to: cacheURL, options: .atomic)
            }
            return (h, img)
          }.value
          guard let self else { return }
          if !self.tornDown, self.bindingGeneration[req.clip, default: 0] == req.generation { self.fileHashes[req.clip] = hash }
          self.finishRequest(req, image: picture, returnedGenerator: nil, duration: nil)
        }
      } else {
        let asset = cachedAsset(for: req.clip, file: req.file)
        let gen = checkoutGenerator(for: req.clip, asset: asset)
        let knownDuration = clipDurations[req.clip]
        Task { [weak self] in
          let (hash, duration, picture) = await Task.detached(priority: .userInitiated) { () -> (String, Double?, UIImage?) in
            let h = knownHash ?? Self.computeFileHash(req.file)
            let cacheURL = Self.diskCacheURL(fileHash: h, stepIndex: req.stepIndex, photo: false)
            if let cached = UIImage(contentsOfFile: cacheURL.path) { return (h, knownDuration, cached) }
            var dur = knownDuration
            if dur == nil {
              if let loaded = try? await asset.load(.duration).seconds, loaded.isFinite, loaded > 0 {
                dur = loaded
              }
            }
            let clampedSeconds: Double
            if let d = dur, d > 0 {
              clampedSeconds = min(max(0, req.seconds), max(0, d - 0.03))
            } else {
              clampedSeconds = max(0, req.seconds)
            }
            let targetTime = CMTime(seconds: clampedSeconds, preferredTimescale: 600)
            var cg: CGImage? = try? await gen.image(at: targetTime).image
            if cg == nil {
              // Retry once with unbounded keyframe tolerance so clip boundaries / VFR streams never stay blank
              let prevBefore = gen.requestedTimeToleranceBefore
              let prevAfter = gen.requestedTimeToleranceAfter
              gen.requestedTimeToleranceBefore = .positiveInfinity
              gen.requestedTimeToleranceAfter = .positiveInfinity
              cg = try? await gen.image(at: targetTime).image
              if cg == nil && clampedSeconds > 0 {
                cg = try? await gen.image(at: .zero).image
              }
              gen.requestedTimeToleranceBefore = prevBefore
              gen.requestedTimeToleranceAfter = prevAfter
            }
            guard let cg else { return (h, dur, nil) }
            let img = UIImage(cgImage: cg)
            if let data = img.jpegData(compressionQuality: 0.72) {
              try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
              try? data.write(to: cacheURL, options: .atomic)
            }
            return (h, dur, img)
          }.value
          guard let self else { return }
          if !self.tornDown, self.bindingGeneration[req.clip, default: 0] == req.generation {
            self.fileHashes[req.clip] = hash
            if let duration { self.clipDurations[req.clip] = duration }
          }
          self.finishRequest(req, image: picture, returnedGenerator: gen, duration: duration)
        }
      }
    }
  }

  private func cachedAsset(for clip: String, file: URL) -> AVURLAsset {
    if let existing = assets[clip] {
      if assetOrder.last != clip {
        assetOrder.removeAll { $0 == clip }
        assetOrder.append(clip)
      }
      return existing
    }
    let a = AVURLAsset(url: file)
    assets[clip] = a
    assetOrder.append(clip)
    while assetOrder.count > Self.maxCachedAssets {
      let evicted = assetOrder.removeFirst()
      assets.removeValue(forKey: evicted)
      generatorPool.removeValue(forKey: evicted)
    }
    return a
  }

  private func checkoutGenerator(for clip: String, asset: AVURLAsset) -> AVAssetImageGenerator {
    if var pool = generatorPool[clip], let reused = pool.popLast() {
      generatorPool[clip] = pool
      return reused
    }
    let g = AVAssetImageGenerator(asset: asset)
    g.appliesPreferredTrackTransform = true
    g.maximumSize = CGSize(width: 160, height: 160)
    g.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
    g.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
    return g
  }

  private func finishRequest(_ req: PendingRequest, image: UIImage?, returnedGenerator: AVAssetImageGenerator?, duration: Double?) {
    activeWorkers = max(0, activeWorkers - 1)
    let leftInFlight = (inFlightByClip[req.clip] ?? 1) - 1
    if leftInFlight <= 0 { inFlightByClip.removeValue(forKey: req.clip) } else { inFlightByClip[req.clip] = leftInFlight }
    guard !tornDown else { return }
    let sameGen = bindingGeneration[req.clip, default: 0] == req.generation
    if let gen = returnedGenerator, sameGen, assets[req.clip] != nil {
      var pool = generatorPool[req.clip] ?? []
      if pool.count < Self.maxConcurrentWorkers {
        pool.append(gen)
        generatorPool[req.clip] = pool
      }
    }
    if sameGen, let image {
      failureCounts.removeValue(forKey: req.key)
      storeFrame(image, forKey: req.key, clip: req.clip, stepIndex: req.stepIndex)
      schedulePublish()
    } else if image == nil, sameGen {
      let tries = failureCounts[req.key, default: 0] + 1
      failureCounts[req.key] = tries
      asked.remove(req.key)
      // Trigger one coalesced view retry on transient failure instead of leaving a permanent grey hole
      if tries < Self.maxRetriesPerKey { schedulePublish() }
    }
    pumpWorkers()
  }

  private func storeFrame(_ image: UIImage, forKey key: String, clip: String, stepIndex: Int) {
    if frames[key] == nil {
      frameOrder.append((key: key, clip: clip, step: stepIndex))
      while frameOrder.count - frameOrderHead > Self.maxCachedFrames {
        let old = frameOrder[frameOrderHead]
        frameOrderHead += 1
        frames[old.key] = nil
        asked.remove(old.key)
        if var map = framesByClip[old.clip] {
          map.removeValue(forKey: old.step)
          if map.isEmpty { framesByClip.removeValue(forKey: old.clip) } else { framesByClip[old.clip] = map }
        }
      }
      if frameOrderHead >= 256 && frameOrderHead * 2 >= frameOrder.count {
        frameOrder.removeFirst(frameOrderHead)
        frameOrderHead = 0
      }
    }
    frames[key] = image
    framesByClip[clip, default: [:]][stepIndex] = image
  }

  private func storeFitted(_ image: UIImage, forKey key: String) {
    if fitted[key] == nil {
      fittedOrder.append(key)
      while fittedOrder.count - fittedOrderHead > Self.maxCachedTiles {
        let old = fittedOrder[fittedOrderHead]
        fittedOrderHead += 1
        fitted[old] = nil
      }
      if fittedOrderHead >= 256 && fittedOrderHead * 2 >= fittedOrder.count {
        fittedOrder.removeFirst(fittedOrderHead)
        fittedOrderHead = 0
      }
    }
    fitted[key] = image
  }

  private func schedulePublish() {
    guard publishTask == nil else { return }
    publishTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(45))
      guard let self else { return }
      self.publishTask = nil
      self.revision &+= 1
    }
  }
}

/// Reduce noise in the preview: a video's whole sound cleaned as the render cleans it (VoiceEnhancer on the device,
/// mixed back at the strength), written once to the caches as mono 48 kHz from the video's start and kept for next time.
/// The part of a clip a track uses, as it plays: at its Speed and through its voice filter (TrackSound.part, the render's
/// own steps, which it takes in VoiceBuilder), for the preview, kept in the caches. Only that part goes in, so that nothing
/// trimmed off echoes into it. A track at 1x with no filter plays its clip as it is and has none.
enum FilteredVoice {
  private static var folder: URL {
    AppFolders.caches.appendingPathComponent("timeline-voice-filters", isDirectory: true)
  }

  /// How much of the track is heard (timeline seconds from its start): all of it, or up to the video's end. Only that
  /// is made (a song slowed to 0.1x under a short video isn't made forty minutes long).
  static func heard(_ t: TimelineCut.Track, videoLength: Double) -> Double { max(0, min(t.to, videoLength) - t.from) }

  /// What a track's made sound goes by: its clip, its filter, its speed and the part of the clip it plays in `heard`
  /// seconds. nil at 1x with no filter.
  static func key(_ t: TimelineCut.Track, heard: Double) -> String? {
    guard t.filter != nil || t.speed != 1 else { return nil }
    return "\(t.clip)|\(t.filter ?? "")|\(Int((t.srcIn * 1000).rounded()))|\(Int((heard * 1000).rounded()))" + speedKey(t)
  }
  /// (at 1x nothing, so the files made before Speed keep their names)
  private static func speedKey(_ t: TimelineCut.Track) -> String { t.speed == 1 ? "" : "|x\(t.speed)\(t.changePitch ? "p" : "")" }

  /// The made file for this sound and track (`heard` seconds of it), if it's been made.
  static func cached(_ file: URL, _ t: TimelineCut.Track, heard: Double) -> URL? {
    let url = path(file, t, heard)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  /// Made (or the one already made). A filter this build doesn't know is none, as the render has it.
  static func make(_ file: URL, _ t: TimelineCut.Track, heard: Double) async throws -> URL {
    if let done = cached(file, t, heard: heard) { return done }
    let url = path(file, t, heard), filter = VoiceFilters.named(t.filter)
    let (srcIn, length, speed, pitch) = (t.srcIn, heard, t.speed, t.changePitch)
    let work = Task.detached(priority: .userInitiated) {
      let samples = try await TrackSound.part(file, srcIn: srcIn, length: length, speed: speed, changePitch: pitch, filter: filter)
      try Task.checkCancellation()
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let writing = url.deletingPathExtension().appendingPathExtension("part.wav")
      try write(samples, to: writing)
      try? FileManager.default.removeItem(at: url)
      try FileManager.default.moveItem(at: writing, to: url)
      return url
    }
    return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
  }

  /// As floating point, as the render keeps it: a filter that boosts past full scale isn't clipped before the track's volume.
  private static func write(_ samples: [Float], to url: URL) throws {
    guard !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
          let channel = buffer.floatChannelData?[0] else { throw VoiceEnhanceError.invalidAudio }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
  }

  /// Named by the file (its path, size and date), the filter, the part of the file and the speed.
  private static func path(_ file: URL, _ t: TimelineCut.Track, _ heard: Double) -> URL {
    let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    let id = "\(file.path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(t.filter ?? "")|\(Int((t.srcIn * 1000).rounded()))|\(Int((heard * 1000).rounded()))|own" + speedKey(t)
    let hash = SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    return folder.appendingPathComponent(hash + ".wav")
  }
}

enum CleanVoice {
  private static var folder: URL {
    AppFolders.caches.appendingPathComponent("timeline-clean-voice", isDirectory: true)
  }

  /// The cleaned file for this video and cleaning (a strength, or Remove voice), if it's been made.
  static func cached(_ file: URL, _ cleaning: VoiceCleaning) -> URL? {
    let url = path(file, cleaning)
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  /// Made (or the one already made), `progress` 0…1 while the voice is cleaned: the same sound the render makes
  /// (VoiceCleaning.apply), written only once it's whole, so a cancel leaves nothing half made.
  static func make(_ file: URL, _ cleaning: VoiceCleaning, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
    if let done = cached(file, cleaning) { return done }
    let url = path(file, cleaning)
    let work = Task.detached(priority: .userInitiated) {
      let audio = try await AudioDecoder.decodeMonoOwnLevel(AVURLAsset(url: file), sampleRate: 48_000)   // (as the save reads it)
      guard !audio.samples.isEmpty else { throw VoiceEnhanceError.invalidAudio }
      let mixed = try await cleaning.apply(to: audio.samples, progress: progress)
      try Task.checkCancellation()
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let part = url.deletingPathExtension().appendingPathExtension("part.wav")
      try AudioDecoder.writeWAV(MonoAudio(sampleRate: 48_000, samples: mixed), to: part)
      try? FileManager.default.removeItem(at: url)
      try FileManager.default.moveItem(at: part, to: url)
      return url
    }
    // the editor closed: the cleaning stops (VoiceEnhancer checks between hops), so an export isn't left waiting on it
    return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
  }

  /// This video's cleaned sound gone, every strength and Remove voice (the UI tests' fixture, so its cleaning shows again
  /// on each run).
  static func forget(_ file: URL) {
    for s in 1...100 { try? FileManager.default.removeItem(at: path(file, .enhance(Double(s) / 100))) }
    try? FileManager.default.removeItem(at: path(file, .removeVoice))
  }

  /// Named by the file (its path, size and date) and the cleaning's key: the strength (as before Remove voice, so
  /// files already made stay good) or Remove voice's mode and mask version.
  private static func path(_ file: URL, _ cleaning: VoiceCleaning) -> URL {
    let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    let id = "\(file.path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(cleaning.key)|own"
    let hash = SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    return folder.appendingPathComponent(hash + ".wav")
  }
}

/// A player sought to the playhead's place exactly, one seek at a time: while one is under way, the place asked for last
/// waits and is sought the moment it lands (the places passed over meanwhile are skipped). A seek asked for before the
/// last one landed cancels it, so a player sought on every move of a scrub was always starting again and showed nothing
/// new until the scrub slowed: 1.7 pictures a second over a slow scrub of the three-minute stress project on an iPhone
/// 15 Pro, and 0.4 on 4K footage, against 29 a second playing. Where it ends up is the same: the last place asked for,
/// exactly.
@MainActor
final class ExactSeeker {
  private let player: AVPlayer
  /// Where it's to go next, while the seek under way hasn't landed.
  private var next: CMTime?
  private var nextFast = false
  private var going = false
  /// Which seek is the one under way (only its landing sends the next), and when it was asked for.
  private var number = 0, at = 0.0
  /// Where the seek under way is going.
  private var headedTo: CMTime?
  private var unsettledTarget: CMTime?
  private var settleTask: Task<Void, Never>?
  /// Where the player is headed: the place waiting, else the one being sought, else any unsettled fast target.
  var target: CMTime? { next ?? (going ? headedTo : nil) ?? unsettledTarget }

  init(_ player: AVPlayer) { self.player = player }

  /// `fast`: interactive mouse skim/scrub across long GOP footage — allows nearby frame tolerance (~0.18s) while moving
  /// so VideoToolbox hits reference frames in ~3ms instead of decoding 30–60 4K frames per tick, then settles to `.zero`.
  func seek(to t: CMTime, fast: Bool = false) {
    settleTask?.cancel()
    settleTask = nil
    next = t
    nextFast = fast
    unsettledTarget = fast ? t : nil
    if fast {
      settleTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(75))
        guard !Task.isCancelled, let self, self.player.rate == 0 else {
          self?.unsettledTarget = nil
          return
        }
        self.settleTask = nil
        if let exact = self.unsettledTarget {
          self.unsettledTarget = nil
          self.seek(to: exact, fast: false)
        }
      }
    }
    // (and a seek that hasn't landed in a second is gone by: a player that never says so mustn't hold the next back)
    if !going || CACurrentMediaTime() - at > 1 { go() }
  }
  /// The place still waiting goes now, cutting short the seek under way: the player is about to play, from the playhead,
  /// not from a place passed on the way.
  func now() {
    settleTask?.cancel()
    settleTask = nil
    nextFast = false
    if next == nil, let exact = unsettledTarget { next = exact }
    unsettledTarget = nil
    if next != nil { go() }
  }
  /// Straight to `t`, cutting short the seek under way (a player about to play from there).
  func now(_ t: CMTime) { settleTask?.cancel(); settleTask = nil; unsettledTarget = nil; next = t; nextFast = false; go() }

  /// Drops any queued seek, pending fast-scrub settle timer, and invalidates any in-flight seek completion.
  func cancel() {
    settleTask?.cancel()
    settleTask = nil
    unsettledTarget = nil
    next = nil
    nextFast = false
    going = false
    headedTo = nil
    number += 1
  }

  /// Immediately seeks a freshly-installed `AVPlayerItem` to `t`, discarding any stale in-flight seek state from the
  /// replaced item and calling `landed` once the new item decodes `t`.
  func replaceItemSeek(to t: CMTime, landed: (@MainActor () -> Void)? = nil) {
    settleTask?.cancel()
    settleTask = nil
    unsettledTarget = nil
    next = nil
    nextFast = false
    going = true
    headedTo = t
    number += 1
    at = CACurrentMediaTime()
    let mine = number
    player.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
      Task { @MainActor [weak self] in
        guard let self, self.number == mine else { return }
        if finished { landed?() }
        self.go()
      }
    }
  }

  /// The place waiting, sought (a seek that a later one, a new item or a play cut short lands at once, finished or not).
  private func go() {
    guard let t = next else { going = false; headedTo = nil; return }
    let fast = nextFast
    next = nil
    nextFast = false
    going = true
    headedTo = t
    number += 1
    at = CACurrentMediaTime()
    let mine = number
    let tol = fast ? CMTime(seconds: 0.18, preferredTimescale: 600) : .zero
    player.seek(to: t, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
      Task { @MainActor [weak self] in if let self, self.number == mine { self.go() } }
    }
  }
}
