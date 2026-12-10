// The VidAgent camera's capture. The camera and microphone come in; each frame is turned upright (and mirrored
// for the front camera), given its background (you, cut out by Vision's person segmentation) and its look, and
// rendered once into a frame the size of the file. That same frame goes to the preview and, while recording,
// into the movie, so the file is what you saw. The teleprompter, countdown and buttons are SwiftUI on top.
//
// The frames are taken as the sensor delivers them (landscape, nothing rotated or stabilized on the way: rotating
// and stabilizing in the capture pipeline both add latency, and the rotation wasn't reliable for the front camera).
import AVFoundation
import CoreImage
import UIKit
import Vision
import VideoToolbox
import VideoAgentCore

// Its state lives on `queue` (the capture's) and the main thread (the @Published values), handed over by hand.
final class CameraEngine: NSObject, ObservableObject, @unchecked Sendable {
  enum Availability { case starting, ready, noCamera, denied }

  // read on the main thread
  @Published private(set) var availability: Availability = .starting
  @Published private(set) var position: AVCaptureDevice.Position
  @Published private(set) var options = CameraQualityOptions(formats: [])
  @Published private(set) var quality = CameraQuality()
  @Published private(set) var zoomStops: [Double] = [1]
  @Published private(set) var zoom: Double = 1
  @Published private(set) var hasTorch = false
  @Published private(set) var torch = false
  @Published private(set) var recording = false
  @Published private(set) var finalizing = false
  @Published private(set) var micDenied = false
  @Published private(set) var stabilization = false
  @Published private(set) var audioLevel: Float = 0
  @Published private(set) var elapsed: Double = 0
  /// Each look on a small copy of the camera's picture, for the tiles in Filters (while `showLookThumbs`).
  @Published private(set) var lookThumbs: [String: CGImage] = [:]
  /// With `-cameraStats`: what the camera is doing, a line a second ("30 fps · draw 2.1 ms · mask 14 ms").
  @Published private(set) var stats = ""

  /// The preview. Frames go in already drawn.
  let display = AVSampleBufferDisplayLayer()
  /// The camera was taken away (a call, another app) — on the main thread.
  var interrupted: (() -> Void)?

  // everything below is used on `queue`
  private let queue = DispatchQueue(label: "com.vidagent.camera", qos: .userInteractive)
  private let session = AVCaptureSession()
  private let videoOut = AVCaptureVideoDataOutput()
  private let audioOut = AVCaptureAudioDataOutput()
  private var videoInput: AVCaptureDeviceInput?
  private var hasMic = false
  private var device: AVCaptureDevice?
  private var zoomMultiplier = 1.0       // the shown zoom per device zoom factor (0.5 on a camera with an ultra wide)
  private var current = CameraQuality()
  private var orientation = CGImagePropertyOrientation.right   // what turns a frame upright (mirrored for the front)
  private let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                                       .cacheIntermediates: false, .name: "VidAgent camera"])
  private let segmentation: VNGeneratePersonSegmentationRequest = {
    let r = VNGeneratePersonSegmentationRequest()
    r.qualityLevel = .balanced
    r.outputPixelFormat = kCVPixelFormatType_OneComponent8
    return r
  }()
  private var pool: CVPixelBufferPool?
  private var poolKey = ""
  private var formatDescription: (key: String, desc: CMVideoFormatDescription)?
  private var look: EditDocument.Grade?
  private var lookName = "None"
  private var background: CameraBackground = .none
  private var photo: CIImage?
  private var fittedPhoto: (size: CGSize, img: CIImage)?
  private var lastMask: CIImage?
  private var maskTime = 0.0            // what a mask takes, smoothed over recent frames
  private var maskFrames = 0
  private var thumbs = false
  private var lastThumbs = 0.0
  private var writer: AVAssetWriter?
  private var writerVideo: AVAssetWriterInput?
  private var writerAudio: AVAssetWriterInput?
  private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
  private var started: CMTime?
  private var lastVideo = CMTime.zero
  private var lastPosted = 0.0
  private var lastAudioMeter = 0.0
  private var stabilizationOn = false
  private var observers: [NSObjectProtocol] = []
  private var stopped = false
  /// Real-time horizon-level rotation coordinator.
  private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
  /// True when recording/previewing in 16:9 landscape.
  private var landscapeOutputLock = false
  func setLandscapeOutput(_ on: Bool) {
    queue.async { self.landscapeOutputLock = on }
  }
  // -cameraStats
  private let statsOn = ProcessInfo.processInfo.arguments.contains("-cameraStats")
  private var counted = (frames: 0, dropped: 0, draw: 0.0, mask: 0.0, masks: 0, since: 0.0)
  private var describe = ""

  init(position: AVCaptureDevice.Position) {
    self.position = position
    super.init()
    display.videoGravity = .resizeAspectFill
  }

  deinit {
    for token in observers { NotificationCenter.default.removeObserver(token) }
    observers.removeAll()
  }

  // MARK: setup

  func start() {
    guard AVCaptureDevice.default(for: .video) != nil else { availability = .noCamera; return }
    Task {
      guard await AVCaptureDevice.requestAccess(for: .video) else { await MainActor.run { availability = .denied }; return }
      let micGranted = await AVCaptureDevice.requestAccess(for: .audio)
      await MainActor.run { self.micDenied = !micGranted }
      let p = await MainActor.run { position }
      queue.async {
        self.hasMic = micGranted
        self.configure(p)
      }
    }
  }

  func stop() {
    queue.async {
      self.stopped = true
      for token in self.observers { NotificationCenter.default.removeObserver(token) }
      self.observers.removeAll()
      self.writer?.cancelWriting()
      self.writer = nil
      if self.session.isRunning { self.session.stopRunning() }
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      DispatchQueue.main.async {
        self.recording = false
        self.finalizing = false
        self.audioLevel = 0
      }
    }
  }

  func deactivateAudioForBackground() {
    queue.async {
      if self.session.isRunning { self.session.stopRunning() }
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  func resumeFromBackground() {
    queue.async {
      guard !self.stopped else { return }
      let audio = AVAudioSession.sharedInstance()
      try? audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothHFP])
      try? audio.setActive(true)
      if !self.session.isRunning { self.session.startRunning() }
    }
  }

  private func configure(_ p: AVCaptureDevice.Position) {
    guard !stopped else { return }                // closed while the permission prompt was up
    // the app's own audio session, so a track can play from the speaker while the microphone records
    let audio = AVAudioSession.sharedInstance()
    try? audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker, .allowBluetoothHFP])
    try? audio.setActive(true)

    session.beginConfiguration()
    session.sessionPreset = .inputPriority
    session.automaticallyConfiguresApplicationAudioSession = false
    session.automaticallyConfiguresCaptureDeviceForWideColor = false
    if hasMic, let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
      session.addInput(input)
    } else {
      hasMic = false
      DispatchQueue.main.async { self.micDenied = true }
    }
    videoOut.alwaysDiscardsLateVideoFrames = true
    videoOut.setSampleBufferDelegate(self, queue: queue)
    if session.canAddOutput(videoOut) { session.addOutput(videoOut) }
    if hasMic {
      audioOut.setSampleBufferDelegate(self, queue: queue)
      if session.canAddOutput(audioOut) { session.addOutput(audioOut) }
    }
    session.commitConfiguration()
    use(p)
    // a call or another app taking the camera ends the take (and keeps it); the session picks up again by itself
    for token in observers { NotificationCenter.default.removeObserver(token) }
    observers.removeAll()
    let interruptToken = NotificationCenter.default.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
      self?.interrupted?()
    }
    let errorToken = NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in
      self?.queue.async {
        guard let self, !self.stopped else { return }
        if !self.session.isRunning { self.session.startRunning() }
      }
    }
    observers = [interruptToken, errorToken]
    session.startRunning()
  }

  /// The front camera, or the back camera that switches between all its lenses as you zoom.
  private func camera(_ p: AVCaptureDevice.Position) -> AVCaptureDevice? {
    let types: [AVCaptureDevice.DeviceType] = p == .back
      ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
      : [.builtInTrueDepthCamera, .builtInUltraWideCamera, .builtInWideAngleCamera]
    let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: p).devices
    return types.lazy.compactMap { t in found.first { $0.deviceType == t } }.first
  }

  private func liveSensorOrientation(for dev: AVCaptureDevice) -> (orientation: CGImagePropertyOrientation, angle: Int) {
    let angle = Int((rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90).rounded()) % 360
    let front = dev.position == .front
    let ori: CGImagePropertyOrientation
    switch angle {
    case 0: ori = front ? .upMirrored : .up
    case 180: ori = front ? .downMirrored : .down
    case 270: ori = front ? .rightMirrored : .left
    default: ori = front ? .leftMirrored : .right
    }
    return (ori, angle)
  }

  private func use(_ p: AVCaptureDevice.Position) {
    guard let dev = camera(p) ?? camera(p == .back ? .front : .back), let input = try? AVCaptureDeviceInput(device: dev) else {
      DispatchQueue.main.async { self.availability = .noCamera }
      return
    }
    session.beginConfiguration()
    if let old = videoInput { session.removeInput(old) }
    guard session.canAddInput(input) else { session.commitConfiguration(); return }
    session.addInput(input)
    videoInput = input
    device = dev
    rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: dev, previewLayer: nil)
    orientation = liveSensorOrientation(for: dev).orientation
    let opts = CameraQualityOptions(formats: dev.formats.map { f in
      let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
      return CameraFormatInfo(width: Int(d.width), height: Int(d.height),
                              maxFPS: f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0,
                              hdr: f.supportedColorSpaces.contains(.HLG_BT2020))
    })
    let q = opts.fitted(current) ?? current
    apply(q, on: dev)
    if let c = videoOut.connection(with: .video) {
      // frames as the sensor delivers them: upright and mirrored by our drawing, not by the pipeline
      if c.isVideoRotationAngleSupported(0) { c.videoRotationAngle = 0 }
      if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
      if c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = stabilizationOn ? .auto : .off }
    }
    session.commitConfiguration()

    zoomMultiplier = Double(dev.displayVideoZoomFactorMultiplier)
    let stops = CameraZoom.stops(min: Double(dev.minAvailableVideoZoomFactor) * zoomMultiplier,
                                 max: Double(dev.maxAvailableVideoZoomFactor) * zoomMultiplier,
                                 lenses: dev.virtualDeviceSwitchOverVideoZoomFactors.map { Double(truncating: $0) * zoomMultiplier })
    setDeviceZoom(1)
    let pos = dev.position, torch = dev.hasTorch
    describeFormat(dev)
    if statsOn { print("camera: \(describe), orientation \(orientation.rawValue), zoom stops \(stops)") }
    DispatchQueue.main.async {
      self.position = pos
      self.options = opts
      self.quality = q
      self.zoomStops = stops
      self.zoom = 1
      self.hasTorch = torch
      self.torch = false
      self.availability = .ready
    }
  }

  private func describeFormat(_ dev: AVCaptureDevice) {
    let d = CMVideoFormatDescriptionGetDimensions(dev.activeFormat.formatDescription)
    describe = "\(dev.localizedName) \(d.width)×\(d.height) → \(current.resolution.rawValue)\(current.hdr ? " HDR" : "") \(current.fps) fps"
  }

  /// The camera format for a quality: its size, frame rate and (for HDR) HLG.
  private func apply(_ q: CameraQuality, on dev: AVCaptureDevice) {
    let tenBit = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, eightBit = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    let fits = dev.formats.filter { f in
      let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
      return Int(d.width) == q.resolution.captureWidth && Int(d.height) == q.resolution.captureHeight
        && f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Double(q.fps) - 0.5 && $0.minFrameRate <= Double(q.fps) }
        && (!q.hdr || f.supportedColorSpaces.contains(.HLG_BT2020))
    }
    let wanted = q.hdr ? tenBit : eightBit
    let unbinned = fits.filter { !$0.isVideoBinned }
    guard let format = unbinned.first(where: { CMFormatDescriptionGetMediaSubType($0.formatDescription) == wanted })
      ?? fits.first(where: { CMFormatDescriptionGetMediaSubType($0.formatDescription) == wanted }) ?? unbinned.first ?? fits.first else { return }
    do {
      try dev.lockForConfiguration()
      dev.activeFormat = format
      let space: AVCaptureColorSpace = q.hdr ? .HLG_BT2020 : .sRGB
      if format.supportedColorSpaces.contains(space) { dev.activeColorSpace = space }
      let frame = CMTime(value: 1, timescale: CMTimeScale(q.fps))
      dev.activeVideoMinFrameDuration = frame
      dev.activeVideoMaxFrameDuration = frame
      dev.unlockForConfiguration()
    } catch { return }
    if videoOut.availableVideoPixelFormatTypes.contains(wanted) {
      videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: wanted]
    }
    current = q
  }

  // MARK: controls (from the main thread)

  func flip() {
    let to: AVCaptureDevice.Position = position == .front ? .back : .front
    queue.async { self.use(to) }
  }

  func setQuality(_ q: CameraQuality) {
    quality = q
    queue.async {
      guard let dev = self.device else { return }
      self.session.beginConfiguration()
      self.apply(q, on: dev)
      self.session.commitConfiguration()
      self.describeFormat(dev)
    }
  }

  func setZoom(_ z: Double) {
    zoom = z
    queue.async { self.setDeviceZoom(z) }
  }

  private func setDeviceZoom(_ z: Double) {
    guard let dev = device, (try? dev.lockForConfiguration()) != nil else { return }
    let f = z / zoomMultiplier
    dev.videoZoomFactor = CGFloat(min(max(f, Double(dev.minAvailableVideoZoomFactor)), Double(dev.maxAvailableVideoZoomFactor)))
    dev.unlockForConfiguration()
  }

  /// The shown zoom range (pinch).
  var zoomRange: ClosedRange<Double> {
    let lo = zoomStops.first ?? 1
    return lo...max(lo, min(10, (zoomStops.last ?? 1) * 2))
  }

  func setTorch(_ on: Bool) {
    torch = on
    queue.async {
      guard let dev = self.device, dev.hasTorch, (try? dev.lockForConfiguration()) != nil else { return }
      dev.torchMode = on ? .on : .off
      dev.unlockForConfiguration()
    }
  }

  func setStabilization(_ on: Bool) {
    stabilization = on
    queue.async {
      self.stabilizationOn = on
      if let c = self.videoOut.connection(with: .video), c.isVideoStabilizationSupported {
        c.preferredVideoStabilizationMode = on ? .auto : .off
      }
    }
  }

  /// Tap-to-focus & exposure at a normalized point (`0...1`, `0...1`) in the upright preview coordinates.
  func focus(at point: CGPoint) {
    queue.async {
      guard let dev = self.device, (try? dev.lockForConfiguration()) != nil else { return }
      let nx = min(1, max(0, point.x)), ny = min(1, max(0, point.y))
      let angle = self.liveSensorOrientation(for: dev).angle
      let mx = dev.position == .front ? (1 - nx) : nx
      let sensorPt: CGPoint
      switch angle {
      case 0: sensorPt = CGPoint(x: mx, y: ny)
      case 180: sensorPt = CGPoint(x: 1 - mx, y: 1 - ny)
      case 270: sensorPt = CGPoint(x: 1 - ny, y: mx)
      default: sensorPt = CGPoint(x: ny, y: 1 - mx)
      }
      if dev.isFocusPointOfInterestSupported {
        dev.focusPointOfInterest = sensorPt
        if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
        else if dev.isFocusModeSupported(.autoFocus) { dev.focusMode = .autoFocus }
      }
      if dev.isExposurePointOfInterestSupported {
        dev.exposurePointOfInterest = sensorPt
        if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
      }
      dev.unlockForConfiguration()
    }
  }

  func setLook(_ l: CameraLook) { queue.async { self.look = l.grade; self.lookName = l.name } }

  func setBackground(_ b: CameraBackground, photo image: UIImage? = nil) {
    let pic = image.flatMap(Self.upright)
    queue.async {
      self.background = b
      if let pic { self.photo = pic; self.fittedPhoto = nil }
    }
  }

  /// Draws `lookThumbs` while on (Filters is open).
  func showLookThumbs(_ on: Bool) { queue.async { self.thumbs = on; self.lastThumbs = 0 } }

  /// A photo turned upright and no larger than a 4K frame.
  private static func upright(_ image: UIImage) -> CIImage? {
    let s = min(1, 3840 / max(image.size.width, image.size.height))
    let size = CGSize(width: image.size.width * s, height: image.size.height * s)
    let format = UIGraphicsImageRendererFormat(); format.scale = 1
    let cg = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    return cg.map { CIImage(cgImage: $0) }
  }

  // MARK: recording

  func startRecording(to url: URL) {
    recording = true
    elapsed = 0
    queue.async {
      let q = self.current
      let (w, h) = q.resolution.size(landscape: self.landscapeOutputLock)
      guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else {
        DispatchQueue.main.async { self.recording = false }
        return
      }
      let color: [String: Any] = q.hdr
        ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
           AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
        : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
           AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
      var compression: [String: Any] = [AVVideoExpectedSourceFrameRateKey: q.fps]
      if q.hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
      let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoColorPropertiesKey: color, AVVideoCompressionPropertiesKey: compression])
      video.expectsMediaDataInRealTime = true
      guard writer.canAdd(video) else {
        try? FileManager.default.removeItem(at: url)
        DispatchQueue.main.async { self.recording = false }
        return
      }
      writer.add(video)
      var audio: AVAssetWriterInput?
      if self.hasMic, let settings = self.audioOut.recommendedAudioSettingsForAssetWriter(writingTo: .mov) {
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        a.expectsMediaDataInRealTime = true
        if writer.canAdd(a) { writer.add(a); audio = a }
      }
      self.writer = writer
      self.writerVideo = video
      self.writerAudio = audio
      self.adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
      self.started = nil
      self.lastPosted = 0
    }
  }

  /// Finishes the take: its file and length, or nil if nothing was written.
  func stopRecording(_ done: @escaping (URL?, Double) -> Void) {
    recording = false
    finalizing = true
    queue.async {
      guard let writer = self.writer else {
        DispatchQueue.main.async { self.finalizing = false; done(nil, 0) }
        return
      }
      self.writer = nil
      let start = self.started, end = self.lastVideo
      guard let start, writer.status == .writing else {
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: writer.outputURL)
        DispatchQueue.main.async { self.finalizing = false; done(nil, 0) }
        return
      }
      self.writerVideo?.markAsFinished()
      self.writerAudio?.markAsFinished()
      writer.endSession(atSourceTime: end)
      writer.finishWriting {
        let ok = writer.status == .completed
        if !ok { try? FileManager.default.removeItem(at: writer.outputURL) }
        DispatchQueue.main.async {
          self.finalizing = false
          done(ok ? writer.outputURL : nil, (end - start).seconds)
        }
      }
    }
  }

  // MARK: drawing

  /// A camera frame turned upright, the background and look on it, at the file's size. `plain` is the same without the look.
  private func draw(_ px: CVPixelBuffer, t: Double) -> (out: CVPixelBuffer, plain: CIImage)? {
    let (w, h) = current.resolution.size(landscape: landscapeOutputLock)
    let frame = CGRect(x: 0, y: 0, width: w, height: h)
    let liveOri = device.map { liveSensorOrientation(for: $0).orientation } ?? orientation
    let landscape = CVPixelBufferGetWidth(px) > CVPixelBufferGetHeight(px)
    let turn: CGImagePropertyOrientation = landscape ? liveOri : (liveOri == .leftMirrored || liveOri == .upMirrored ? .upMirrored : .up)
    var img = CIImage(cvPixelBuffer: px).oriented(turn)
    // fill the frame, centred
    let s = max(Double(w) / img.extent.width, Double(h) / img.extent.height)
    if abs(s - 1) > 0.0001 { img = img.transformed(by: CGAffineTransform(scaleX: s, y: s)) }
    img = img.transformed(by: CGAffineTransform(translationX: (-img.extent.minX - (img.extent.width - Double(w)) / 2).rounded(),
                                                y: (-img.extent.minY - (img.extent.height - Double(h)) / 2).rounded())).cropped(to: frame)
    if background != .none {
      // a new mask every frame while it leaves time to draw the frame; every other frame when it doesn't (60 fps)
      let every = maskTime > 0.6 / Double(current.fps) ? 2 : 1
      if lastMask?.extent != frame || maskFrames % every == 0 {
        let t0 = CACurrentMediaTime()
        lastMask = personMask(img)
        let took = CACurrentMediaTime() - t0
        maskTime = maskTime == 0 ? took : maskTime * 0.8 + took * 0.2
        counted.mask += took; counted.masks += 1
      }
      maskFrames += 1
      if let mask = lastMask {
        img = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: ground(img, frame), kCIInputMaskImageKey: mask])
      }
    } else { lastMask = nil; maskFrames = 0 }
    let plain = img
    if let look { img = look.applied(to: img, t: t) }
    guard let out = buffer(w, h, format: CVPixelBufferGetPixelFormatType(px)) else { return nil }
    CVBufferPropagateAttachments(px, out)
    let space = CGColorSpace(name: current.hdr ? CGColorSpace.itur_2100_HLG : CGColorSpace.itur_709)!
    ci.render(img, to: out, bounds: frame, colorSpace: space)
    return (out, plain)
  }

  /// You, as a mask over the frame (white where you are), from a small copy of it.
  private func personMask(_ img: CIImage) -> CIImage? {
    let e = img.extent
    let s = min(1, 720 / max(e.width, e.height))
    let small = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
    let handler = VNImageRequestHandler(ciImage: small, orientation: .up, options: [.ciContext: ci])
    do { try handler.perform([segmentation]) } catch { return nil }
    guard let m = segmentation.results?.first?.pixelBuffer else { return nil }
    let mask = CIImage(cvPixelBuffer: m)
    let k = e.width / 1080
    return mask.transformed(by: CGAffineTransform(scaleX: e.width / mask.extent.width, y: e.height / mask.extent.height))
      .clampedToExtent().applyingGaussianBlur(sigma: 1.5 * k).cropped(to: e)
  }

  /// What goes behind you.
  private func ground(_ img: CIImage, _ frame: CGRect) -> CIImage {
    switch background {
    case .green: return CIImage(color: CIColor(red: 0, green: 0.694, blue: 0.251)).cropped(to: frame)
    case .blur: return img.clampedToExtent().applyingGaussianBlur(sigma: 28 * frame.width / 1080).cropped(to: frame)
    case .photo:
      guard let photo else { return CIImage(color: .black).cropped(to: frame) }
      if let f = fittedPhoto, f.size == frame.size { return f.img }
      let s = max(frame.width / photo.extent.width, frame.height / photo.extent.height)
      let scaled = photo.transformed(by: CGAffineTransform(scaleX: s, y: s))
      let fitted = scaled.transformed(by: CGAffineTransform(translationX: -scaled.extent.minX - (scaled.extent.width - frame.width) / 2,
                                                            y: -scaled.extent.minY - (scaled.extent.height - frame.height) / 2)).cropped(to: frame)
      fittedPhoto = (frame.size, fitted)
      return fitted
    case .none: return img
    }
  }

  private func buffer(_ w: Int, _ h: Int, format: OSType) -> CVPixelBuffer? {
    let key = "\(w)x\(h)/\(format)"
    if pool == nil || poolKey != key {
      let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: w,
                                  kCVPixelBufferHeightKey as String: h, kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
      var p: CVPixelBufferPool?
      CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 6] as CFDictionary, attrs as CFDictionary, &p)
      pool = p; poolKey = key
    }
    guard let pool else { return nil }
    var out: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
    return out
  }

  private func show(_ px: CVPixelBuffer, at pts: CMTime) {
    let key = "\(CVPixelBufferGetWidth(px))x\(CVPixelBufferGetHeight(px))/\(CVPixelBufferGetPixelFormatType(px))"
    if formatDescription?.key != key {
      var d: CMVideoFormatDescription?
      CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: px, formatDescriptionOut: &d)
      guard let d else { return }
      formatDescription = (key, d)
    }
    guard let format = formatDescription?.desc else { return }
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: px, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
    guard let sample else { return }
    if let a = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(a) > 0 {
      let d = unsafeBitCast(CFArrayGetValueAtIndex(a, 0), to: CFMutableDictionary.self)
      CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                           Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
    let r = display.sampleBufferRenderer
    if r.status == .failed || !r.isReadyForMoreMediaData { r.flush() }     // show this frame, not a queue of old ones
    r.enqueue(sample)
  }

  /// Every look on a small copy of the picture, twice a second while Filters is open.
  private func makeLookThumbs(_ plain: CIImage, t: Double) {
    guard t - lastThumbs > 0.5 else { return }
    lastThumbs = t
    let s = 160 / plain.extent.width
    let small = plain.transformed(by: CGAffineTransform(scaleX: s, y: s))
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    var out: [String: CGImage] = [:]
    for l in CameraLook.all {
      let img = l.grade.map { $0.applied(to: small, t: t) } ?? small
      out[l.id] = ci.createCGImage(img, from: small.extent, format: .RGBA8, colorSpace: srgb)
    }
    DispatchQueue.main.async { self.lookThumbs = out }
  }

  private func count(draw seconds: Double, at now: Double) {
    counted.frames += 1
    counted.draw += seconds
    if counted.since == 0 { counted.since = now }
    guard now - counted.since >= 1 else { return }
    let c = counted
    let mask = c.masks > 0 ? String(format: "%.0f ms", c.mask / Double(c.masks) * 1000) : "–"
    let line = String(format: "%.0f fps · draw %.1f ms · mask %@ · dropped %d\n%@\n%@ · %@", Double(c.frames) / (now - c.since),
                      c.draw / Double(max(c.frames, 1)) * 1000, mask, c.dropped, describe, background.title, lookName)
    counted = (0, 0, 0, 0, 0, now)
    print("camera: \(line.replacingOccurrences(of: "\n", with: " · "))")
    DispatchQueue.main.async { self.stats = line }
  }
}

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
  func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
    if output === audioOut {
      if let start = started, pts >= start, let a = writerAudio, a.isReadyForMoreMediaData { a.append(sample) }
      let now = CACurrentMediaTime()
      if now - lastAudioMeter >= 0.08 {
        lastAudioMeter = now
        let lvl = Self.sampleAudioLevel(sample)
        DispatchQueue.main.async { self.audioLevel = lvl }
      }
      return
    }
    guard let px = CMSampleBufferGetImageBuffer(sample) else { return }
    let t0 = CACurrentMediaTime()
    guard let drawn = draw(px, t: pts.seconds) else { return }
    if thumbs { makeLookThumbs(drawn.plain, t: pts.seconds) }
    show(drawn.out, at: pts)
    if statsOn { count(draw: CACurrentMediaTime() - t0, at: t0) }

    guard let writer, let video = writerVideo, let adaptor else { return }
    if started == nil {
      guard writer.startWriting() else {
        self.writer = nil
        try? FileManager.default.removeItem(at: writer.outputURL)
        DispatchQueue.main.async { self.recording = false }
        return
      }
      writer.startSession(atSourceTime: pts)
      started = pts
    }
    if video.isReadyForMoreMediaData, adaptor.append(drawn.out, withPresentationTime: pts) { lastVideo = pts }
    let e = (pts - (started ?? pts)).seconds
    if e - lastPosted >= 0.1 { lastPosted = e; DispatchQueue.main.async { if self.recording { self.elapsed = e } } }
  }

  func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    if output === videoOut { counted.dropped += 1 }
  }

  /// Fast normalized 0...1 mic level from a PCM `CMSampleBuffer` for the eye-line Teleprompter live VU indicator.
  private static func sampleAudioLevel(_ sample: CMSampleBuffer) -> Float {
    guard let block = CMSampleBufferGetDataBuffer(sample) else { return 0 }
    var length = 0
    var dataPtr: UnsafeMutablePointer<Int8>?
    guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPtr) == kCMBlockBufferNoErr,
          let dataPtr, length >= 2 else { return 0 }
    let count = min(length / 2, 512)
    let samples = dataPtr.withMemoryRebound(to: Int16.self, capacity: count) { UnsafeBufferPointer(start: $0, count: count) }
    var peak: Int32 = 0
    for s in samples {
      let a = abs(Int32(s))
      if a > peak { peak = a }
    }
    let norm = Float(peak) / Float(Int16.max)
    guard norm > 0.001 else { return 0 }
    let db = 20 * log10(norm)
    return max(0, min(1, (db + 50) / 50))
  }
}
