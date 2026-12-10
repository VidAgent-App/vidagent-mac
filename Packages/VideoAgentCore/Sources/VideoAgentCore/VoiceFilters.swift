// Voice filters (the timeline's Audio effects): about thirty presets made with Apple's audio units (pitch, EQ, distortion,
// delay, reverb), applied offline to a voice-over or any audio clip's sound, for the preview and the render alike.
import Foundation
import AVFoundation

public struct VoiceFilter: Sendable, Identifiable, Equatable {
  public enum EQKind: Sendable, Equatable { case lowPass, highPass, bandPass, lowShelf, highShelf, parametric }
  public struct Band: Sendable, Equatable {
    public var kind: EQKind, hz: Float, bandwidth: Float, gain: Float
    public init(_ kind: EQKind, _ hz: Float, bandwidth: Float = 1, gain: Float = 0) { self.kind = kind; self.hz = hz; self.bandwidth = bandwidth; self.gain = gain }
  }
  public struct Delay: Sendable, Equatable { public var seconds: Float, feedback: Float, wet: Float, lowPass: Float = 15000 }
  public struct Reverb: Sendable, Equatable { public var preset: Int, wet: Float }
  public struct Distortion: Sendable, Equatable { public var preset: Int, wet: Float }

  public let id: String
  public let name: String
  /// Semitone cents (a hundred to a semitone); a wobble (Tremble) moves it by `trembleDepth` cents, `trembleRate` times a second.
  public var pitch: Float = 0
  public var trembleDepth: Float = 0
  public var trembleRate: Float = 0
  public var eq: [Band] = []
  public var distortion: Distortion?
  public var delay: Delay?
  public var reverb: Reverb?

  public init(_ id: String, _ name: String, pitch: Float = 0, trembleDepth: Float = 0, trembleRate: Float = 0, eq: [Band] = [],
              distortion: Distortion? = nil, delay: Delay? = nil, reverb: Reverb? = nil) {
    self.id = id; self.name = name; self.pitch = pitch; self.trembleDepth = trembleDepth; self.trembleRate = trembleRate
    self.eq = eq; self.distortion = distortion; self.delay = delay; self.reverb = reverb
  }
}

public enum VoiceFilters {
  private static func reverb(_ p: AVAudioUnitReverbPreset, _ wet: Float) -> VoiceFilter.Reverb { .init(preset: p.rawValue, wet: wet) }
  private static func dist(_ p: AVAudioUnitDistortionPreset, _ wet: Float) -> VoiceFilter.Distortion { .init(preset: p.rawValue, wet: wet) }
  private static func delay(_ s: Float, _ f: Float, _ w: Float, _ lp: Float = 15000) -> VoiceFilter.Delay { .init(seconds: s, feedback: f, wet: w, lowPass: lp) }

  /// Every filter, in the order they're shown, after Original.
  public static let all: [VoiceFilter] = [
    VoiceFilter("echo", "Echo", delay: delay(0.25, 40, 35)),
    VoiceFilter("clear-vocals", "Clear Vocals", eq: [.init(.highPass, 120), .init(.parametric, 3000, bandwidth: 0.8, gain: 3), .init(.highShelf, 9000, gain: 1.5)]),
    VoiceFilter("divine-echo", "Divine Echo", delay: delay(0.4, 30, 25), reverb: reverb(.cathedral, 30)),
    VoiceFilter("sweet", "Sweet", pitch: 150, eq: [.init(.lowShelf, 200, gain: -2), .init(.highShelf, 6000, gain: 2)]),
    VoiceFilter("flashback", "Flashback", eq: [.init(.lowPass, 5000)], reverb: reverb(.largeHall, 35)),
    VoiceFilter("deep", "Deep", pitch: -400, eq: [.init(.lowShelf, 200, gain: 2)]),
    VoiceFilter("low", "Low", pitch: -700),
    VoiceFilter("deep-clear", "Deep & Clear", pitch: -300, eq: [.init(.parametric, 3000, bandwidth: 1, gain: 2.5)]),
    VoiceFilter("sharpener", "Sound Sharpener", eq: [.init(.highPass, 100), .init(.highShelf, 5000, gain: 4)]),
    VoiceFilter("broken-mic", "Broken Mic", eq: [.init(.bandPass, 1200, bandwidth: 1)], distortion: dist(.speechWaves, 40)),
    VoiceFilter("mic-echo", "Mic Echo", delay: delay(0.12, 20, 30), reverb: reverb(.smallRoom, 15)),
    VoiceFilter("voice-focus", "Voice Focus", eq: [.init(.highPass, 150), .init(.parametric, 2500, bandwidth: 1, gain: 3), .init(.lowPass, 9000)]),
    VoiceFilter("memories", "Memories", pitch: -50, eq: [.init(.lowPass, 4500)], reverb: reverb(.mediumHall, 25)),
    VoiceFilter("super-reverb", "Super Reverb", reverb: reverb(.cathedral, 60)),
    VoiceFilter("high", "High", pitch: 500),
    VoiceFilter("echo-bell", "Echo Bell", eq: [.init(.highPass, 400)], delay: delay(0.33, 55, 40)),
    VoiceFilter("studio-mic", "Studio Mic", eq: [.init(.lowShelf, 120, gain: 1), .init(.parametric, 3000, bandwidth: 1, gain: 2), .init(.highShelf, 10000, gain: 1.5)]),
    VoiceFilter("bad-mic", "Bad Mic", eq: [.init(.bandPass, 1500, bandwidth: 1.2)], distortion: dist(.speechCosmicInterference, 35)),
    VoiceFilter("hand", "Hand", eq: [.init(.bandPass, 1000, bandwidth: 1.5), .init(.lowPass, 6000)]),
    VoiceFilter("vintage-phone", "Vintage Phone", eq: [.init(.highPass, 300), .init(.lowPass, 3400)], distortion: dist(.speechRadioTower, 10)),
    VoiceFilter("toy-mic", "Toy Microphone", pitch: 100, eq: [.init(.bandPass, 1500, bandwidth: 1)], distortion: dist(.speechRadioTower, 30)),
    VoiceFilter("backpack-radio", "Backpack Radio", eq: [.init(.bandPass, 1800, bandwidth: 0.8)], distortion: dist(.speechRadioTower, 20)),
    VoiceFilter("old-phone", "Old Phone", eq: [.init(.highPass, 400), .init(.lowPass, 2800)], distortion: dist(.speechRadioTower, 15)),
    VoiceFilter("megaphone", "Megaphone", eq: [.init(.highPass, 550), .init(.parametric, 2100, bandwidth: 0.9, gain: 7), .init(.lowPass, 3400)], distortion: dist(.speechRadioTower, 28)),
    VoiceFilter("mystic-echo", "Mystic Echo", pitch: -50, delay: delay(0.5, 35, 30), reverb: reverb(.cathedral, 30)),
    VoiceFilter("soul-journey", "Soul Journey", pitch: -100, eq: [.init(.highShelf, 6000, gain: -2)], reverb: reverb(.largeHall, 40)),
    VoiceFilter("evil-spirit", "Evil Spirit", pitch: -600, distortion: dist(.speechAlienChatter, 25), reverb: reverb(.mediumHall, 20)),
    VoiceFilter("cute-droid", "Cute Droid", pitch: 800, trembleDepth: 30, trembleRate: 5, distortion: dist(.speechRadioTower, 20)),
    VoiceFilter("trash-mic", "Trash Mic", eq: [.init(.lowPass, 2000)], distortion: dist(.speechAlienChatter, 50)),
    VoiceFilter("tremble", "Tremble", trembleDepth: 80, trembleRate: 6),
  ]

  /// Voice characters made on the device, as the filters are: the voices pitch and effects can do. Sweet Toddler is a
  /// little voice between Kiddo and Squirrel, thin in the lows and bright; Distorted the voice crushed and torn.
  public static let characters: [VoiceFilter] = [
    VoiceFilter("chipmunk", "Chipmunk", pitch: 900, eq: [.init(.highPass, 200)]),
    VoiceFilter("squirrel", "Squirrel", pitch: 1200, eq: [.init(.highPass, 300)]),
    VoiceFilter("announcer", "Radio Announcer", pitch: -150, eq: [.init(.highPass, 120), .init(.parametric, 2500, bandwidth: 1, gain: 3)], distortion: dist(.speechRadioTower, 8)),
    VoiceFilter("kiddo", "Kiddo", pitch: 500, eq: [.init(.lowShelf, 250, gain: -3), .init(.highShelf, 5000, gain: 2)]),
    VoiceFilter("elf", "Elf", pitch: 700, reverb: reverb(.smallRoom, 15)),
    VoiceFilter("dark-lord", "Dark Lord", pitch: -1100, distortion: dist(.speechAlienChatter, 15), reverb: reverb(.largeHall, 20)),
    VoiceFilter("toddler", "Sweet Toddler", pitch: 800, eq: [.init(.lowShelf, 300, gain: -6), .init(.parametric, 3200, bandwidth: 1, gain: 4)]),
    VoiceFilter("distorted", "Distorted", pitch: -200, eq: [.init(.highPass, 150)], distortion: dist(.multiDistortedSquared, 40)),
    VoiceFilter("giant", "Giant", pitch: -900, eq: [.init(.lowShelf, 180, gain: 3)], reverb: reverb(.mediumHall, 15)),
    VoiceFilter("robot", "Robot", pitch: -100, trembleDepth: 15, trembleRate: 30, distortion: dist(.speechGoldenPi, 45)),
    VoiceFilter("alien", "Alien", pitch: 300, trembleDepth: 40, trembleRate: 9, distortion: dist(.speechAlienChatter, 35)),
  ]

  public static func named(_ id: String?) -> VoiceFilter? { all.first { $0.id == id } ?? characters.first { $0.id == id } }

  /// `samples` (mono) through `filter`, offline, the same length out as in and in step with it (an echo's tail is cut where
  /// the clip ends).
  public static func apply(_ samples: [Float], sampleRate: Double, filter: VoiceFilter) throws -> [Float] {
    // in stereo, then back to mono: Apple's distortion unit doesn't take one channel
    guard !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return samples }
    let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    engine.attach(player)
    var chain: [AVAudioNode] = []
    var pitchUnit: AVAudioUnitTimePitch?
    if filter.pitch != 0 || filter.trembleDepth != 0 {
      let u = AVAudioUnitTimePitch()
      u.pitch = filter.pitch
      engine.attach(u)
      chain.append(u)
      pitchUnit = u
    }
    if !filter.eq.isEmpty {
      let eq = AVAudioUnitEQ(numberOfBands: filter.eq.count)
      for (i, b) in filter.eq.enumerated() {
        let band = eq.bands[i]
        band.bypass = false
        band.frequency = b.hz
        band.bandwidth = b.bandwidth
        band.gain = b.gain
        switch b.kind {
        case .lowPass: band.filterType = .lowPass
        case .highPass: band.filterType = .highPass
        case .bandPass: band.filterType = .bandPass
        case .lowShelf: band.filterType = .lowShelf
        case .highShelf: band.filterType = .highShelf
        case .parametric: band.filterType = .parametric
        }
      }
      engine.attach(eq)
      chain.append(eq)
    }
    if let d = filter.distortion, let preset = AVAudioUnitDistortionPreset(rawValue: d.preset) {
      let u = AVAudioUnitDistortion()
      u.loadFactoryPreset(preset)
      u.wetDryMix = d.wet
      engine.attach(u)
      chain.append(u)
    }
    if let d = filter.delay {
      let u = AVAudioUnitDelay()
      u.delayTime = TimeInterval(d.seconds)
      u.feedback = d.feedback
      u.wetDryMix = d.wet
      u.lowPassCutoff = d.lowPass
      engine.attach(u)
      chain.append(u)
    }
    if let r = filter.reverb, let preset = AVAudioUnitReverbPreset(rawValue: r.preset) {
      let u = AVAudioUnitReverb()
      u.loadFactoryPreset(preset)
      u.wetDryMix = r.wet
      engine.attach(u)
      chain.append(u)
    }
    var previous: AVAudioNode = player
    for node in chain {
      engine.connect(previous, to: node, format: format)
      previous = node
    }
    engine.connect(previous, to: engine.mainMixerNode, format: format)
    let block: AVAudioFrameCount = 4096
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: block)
    guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
          let left = input.floatChannelData?[0], let right = input.floatChannelData?[1],
          let output = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: block) else { return samples }
    input.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { left.update(from: $0.baseAddress!, count: samples.count); right.update(from: $0.baseAddress!, count: samples.count) }
    try engine.start()
    defer { engine.stop() }
    player.scheduleBuffer(input, at: nil)
    player.play()
    // the units hold the sound back by their latency: render that much more and drop it from the start, so it stays in sync
    let skip = Int((chain.reduce(0.0) { $0 + $1.latency } * sampleRate).rounded())
    let want = samples.count + skip
    var out = [Float](); out.reserveCapacity(want)
    var t: Float = 0
    while out.count < want {
      if let pitchUnit, filter.trembleDepth != 0 {               // Tremble: the pitch wobbles
        pitchUnit.pitch = filter.pitch + filter.trembleDepth * sin(2 * .pi * filter.trembleRate * t)
      }
      let frames = min(block, AVAudioFrameCount(want - out.count))
      let status = try engine.renderOffline(frames, to: output)
      switch status {
      case .success:
        guard let l = output.floatChannelData?[0], let r = output.floatChannelData?[1] else { return samples }
        for i in 0..<Int(output.frameLength) { out.append((l[i] + r[i]) / 2) }
        t += Float(output.frameLength) / Float(sampleRate)
      case .error:
        return samples
      case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
        continue
      @unknown default:
        return samples
      }
    }
    return Array(out.dropFirst(skip))
  }
}
