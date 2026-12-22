//
//  FaceTypeClientCameraController.swift
//  FaceType AI — the client camera's single owner of frames
//  (docs/client-native-interface.md, docs/capture-spec-v2.md §2 and §4).
//
//  Owns the AVCaptureSession, the per-frame QA, JPEG encoding, burst
//  selection and the encrypted spool; JavaScript only guides and presents.
//
//  STREAM. Front camera (`.builtInWideAngleCamera`, else
//  `.builtInTrueDepthCamera` used purely as a camera), the highest of the
//  config's preferred sizes (floor `stream.minSize`), BGRA video data output
//  that discards late frames, rotated by the connection to upright portrait
//  and NOT mirrored, stabilisation off, HDR off, geometric distortion
//  correction on where supported, Center Stage off where the app controls
//  it, camera intrinsic matrix delivery on where supported. Portrait, Studio
//  Light and reaction effects block storing while active (`effects_active`).
//
//  SAME BUFFER. Each delivered buffer is measured (MediaPipe on a downscaled
//  copy, pixel statistics on the buffer itself) and, if it becomes a burst
//  candidate, JPEG-encoded from that same buffer at full delivered
//  resolution, upright and unmirrored, before the delegate returns it.
//
//  WHAT THIS FILE MUST NEVER DO
//  Use ARKit, Face ID, LocalAuthentication or the Secure Enclave (FT-00 §3).
//
//  THE OWNER'S DEPTH EXPERIMENT (ADR-027). Only when the gate in force is
//  labelled `experiment = depth` (a switch on the owner's own tips card) the
//  session opens `.builtInTrueDepthCamera` with a format that carries depth,
//  adds the public `AVCaptureDepthDataOutput`, and receives each video frame
//  together with its depth map through a data-output synchroniser. The depth
//  map of every stored frame is recorded in that frame's metadata. Nobody
//  else's capture takes this path, and none of it is Face ID.
//
//  THREADS. Session lifecycle runs on `sessionQueue`; every frame, the
//  analyser, the gate and the burst live on `videoQueue`; UI and RN events on
//  main. `lock` guards only `generation`, `sink`, the observed-capability
//  flags and the output rotation the view reads. No queue ever waits
//  synchronously on `sessionQueue`, so the `videoQueue.sync` calls made from
//  it cannot deadlock.
//

import AVFoundation
import CoreImage
import CoreMedia
import CoreMotion
import CryptoKit
import Foundation
import ImageIO
import UIKit

/// The `onError` codes of docs/client-native-interface.md §2 -- no others.
enum FaceTypeClientErrorCode: String {
  case permissionDenied = "permission_denied"
  case cameraUnavailable = "camera_unavailable"
  case cameraInterrupted = "camera_interrupted"
  case modelUnavailable = "model_unavailable"
  case effectsActive = "effects_active"
  case internalError = "internal"
}

/// The mounted `FaceTypeClientCameraView`. Called on the main thread only.
protocol FaceTypeClientCameraEventSink: AnyObject {
  func clientCameraMeasured(_ payload: [String: Any])
  func clientCameraBurstProgress(_ payload: [String: Any])
  func clientCameraError(code: String, message: String)
  func clientCameraAttachPreview(_ session: AVCaptureSession?)
}

final class FaceTypeClientCameraController: NSObject {
  static let shared = FaceTypeClientCameraController()

  /// `onFrameMeasure` and `onBurstProgress` are capped at 15 Hz.
  static let eventIntervalNs: UInt64 = 1_000_000_000 / 15
  /// Upright portrait from a landscape-mounted sensor whose output
  /// connection starts at 0 (every front camera up to iPhone 16).
  static let legacyPortraitRotationDeg: Double = 90
  /// A throughput cap, not a gate: more than 30 fps only costs analysis time.
  static let maxRequestedFps: Double = 30

  let spool = FaceTypeClientSpool()

  private let sessionQueue = DispatchQueue(label: "ai.facetype.client-camera.session")
  private let videoQueue = DispatchQueue(label: "ai.facetype.client-camera.video", qos: .userInitiated)

  // `lock`-guarded.
  private let lock = NSLock()
  private var generation: UInt64 = 0
  private weak var sink: FaceTypeClientCameraEventSink?
  private var observedIntrinsicMatrix = false
  private var observedFocalLengthMm: Double?
  /// The output connection's own angle before the app set one, and the
  /// angle applied for upright portrait (see `portraitRotation(defaultDeg:)`).
  private var outputDefaultRotationDeg: Double = 0
  private var outputPortraitRotationDeg: Double = FaceTypeClientCameraController.legacyPortraitRotationDeg

  // `sessionQueue`-confined.
  private var session: AVCaptureSession?
  private var observers: [NSObjectProtocol] = []
  private let motion = CMMotionManager()

  // `videoQueue`-confined.
  private struct Running {
    let session: AVCaptureSession
    let device: AVCaptureDevice
    let output: AVCaptureVideoDataOutput
    let camera: FaceTypeClientCameraSnapshot
    /// The depth experiment only (ADR-027); nil for every ordinary capture.
    var depthOutput: AVCaptureDepthDataOutput?
    var synchronizer: AVCaptureDataOutputSynchronizer?
  }

  /// The label a gate carries for the owner's experiments (ADR-027).
  static let experimentLabel = "experiment"
  static let depthExperiment = "depth"

  private var running: Running?
  private var analyzer: FaceTypeClientFrameAnalyzer?
  private var gate: FaceTypeClientGate?
  private var burst: FaceTypeClientBurst?
  private var lastMeasureNs: UInt64 = 0
  private var lastPtsNs: Int64?
  private var fps: Double?
  private var effectsBlocking = false
  private var frameSequence: UInt64 = 0
  private let ciContext = CIContext(options: [.cacheIntermediates: false])

  // MARK: - view lifecycle (main thread)

  /// Starts (or keeps) the camera for `sink`. Returns the token the view
  /// later hands to `deactivate`.
  @discardableResult
  func activate(_ sink: FaceTypeClientCameraEventSink, gate: FaceTypeClientGate) -> UInt64 {
    lock.lock()
    generation &+= 1
    let token = generation
    self.sink = sink
    lock.unlock()
    videoQueue.async { self.gate = gate }
    sessionQueue.async { self.startOnQueue(generation: token) }
    return token
  }

  func updateGate(_ gate: FaceTypeClientGate) {
    videoQueue.async { self.gate = gate }
  }

  /// Stops the camera if `token` is still the current activation; a view
  /// that was superseded by a newer one cannot stop the newer one's camera.
  func deactivate(token: UInt64) {
    lock.lock()
    guard generation == token else {
      lock.unlock()
      return
    }
    generation &+= 1
    sink = nil
    lock.unlock()
    sessionQueue.async { self.stopOnQueue(burstStatus: .cancelled) }
  }

  private func isCurrent(_ token: UInt64) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return generation == token
  }

  // MARK: - session lifecycle (sessionQueue)

  private func startOnQueue(generation token: UInt64) {
    dispatchPrecondition(condition: .onQueue(sessionQueue))
    guard isCurrent(token) else { return }
    if let session {
      // Already running for an earlier activation: hand it to the new view.
      emitPreview(session)
      return
    }
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      configureAndRunOnQueue(generation: token)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { granted in
        self.sessionQueue.async {
          // Decided in queue order: a prompt answered after the screen went
          // away must neither open the camera nor report a denial.
          guard self.isCurrent(token) else { return }
          if granted {
            self.configureAndRunOnQueue(generation: token)
          } else {
            self.emitError(.permissionDenied, "Camera access was denied.")
          }
        }
      }
    case .denied, .restricted:
      emitError(.permissionDenied, "Camera access is not permitted for this app.")
    @unknown default:
      emitError(.permissionDenied, "Camera authorisation could not be determined.")
    }
  }

  private func configureAndRunOnQueue(generation token: UInt64) {
    dispatchPrecondition(condition: .onQueue(sessionQueue))
    guard isCurrent(token), session == nil else { return }

    // The model first: without it no frame can be judged, so the camera
    // never opens for nothing.
    var analyzer = videoQueue.sync { self.analyzer }
    if analyzer == nil {
      switch FaceTypeClientFrameAnalyzer.make() {
      case .success(let made):
        analyzer = made
      case .failure(let error):
        emitError(.modelUnavailable, error.message)
        return
      }
    }
    guard let gate = videoQueue.sync(execute: { self.gate }) else {
      emitError(.internalError, "No gate config is set.")
      return
    }
    let wantsDepth = gate.config.labels[Self.experimentLabel] == Self.depthExperiment
    guard let device = wantsDepth ? Self.depthCamera() : Self.frontCamera() else {
      emitError(.cameraUnavailable, wantsDepth ? "This device has no front depth camera." : "This device has no front camera.")
      return
    }
    guard let format = Self.selectFormat(device, gate.config, requireDepth: wantsDepth) else {
      emitError(.cameraUnavailable, "The front camera offers no format at or above the configured floor.")
      return
    }
    let input: AVCaptureDeviceInput
    do {
      input = try AVCaptureDeviceInput(device: device)
    } catch {
      emitError(.cameraUnavailable, "The front camera could not be opened: \(error.localizedDescription)")
      return
    }

    let captureSession = AVCaptureSession()
    captureSession.beginConfiguration()
    if captureSession.canSetSessionPreset(.inputPriority) {
      captureSession.sessionPreset = .inputPriority
    }
    guard captureSession.canAddInput(input) else {
      captureSession.commitConfiguration()
      emitError(.cameraUnavailable, "The front camera cannot be added to a capture session.")
      return
    }
    captureSession.addInput(input)

    do {
      try Self.configure(device, format: format)
    } catch {
      captureSession.commitConfiguration()
      emitError(.cameraUnavailable, "The front camera could not be configured: \(error.localizedDescription)")
      return
    }

    let output = AVCaptureVideoDataOutput()
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    output.alwaysDiscardsLateVideoFrames = true
    guard captureSession.canAddOutput(output) else {
      captureSession.commitConfiguration()
      emitError(.cameraUnavailable, "The video output cannot be added to the capture session.")
      return
    }
    captureSession.addOutput(output)
    guard let connection = output.connection(with: .video) else {
      captureSession.commitConfiguration()
      emitError(.cameraUnavailable, "The video output has no connection to the front camera.")
      return
    }
    let (rotation, defaultRotation) = Self.configure(connection)
    var depthOutput: AVCaptureDepthDataOutput?
    var synchronizer: AVCaptureDataOutputSynchronizer?
    if wantsDepth {
      let depth = AVCaptureDepthDataOutput()
      // As measured: no temporal smoothing and no hole filling.
      depth.isFilteringEnabled = false
      depth.alwaysDiscardsLateDepthData = true
      guard captureSession.canAddOutput(depth) else {
        captureSession.commitConfiguration()
        emitError(.cameraUnavailable, "The depth output cannot be added to the capture session.")
        return
      }
      captureSession.addOutput(depth)
      guard let depthConnection = depth.connection(with: .depthData), Self.selectDepthFormat(device, format: format) else {
        captureSession.commitConfiguration()
        emitError(.cameraUnavailable, "The front camera delivers no depth with this format.")
        return
      }
      depthConnection.isEnabled = true
      Self.align(depthConnection, toDeg: rotation)
      depthOutput = depth
      synchronizer = AVCaptureDataOutputSynchronizer(dataOutputs: [output, depth])
    }
    captureSession.commitConfiguration()
    lock.lock()
    outputDefaultRotationDeg = defaultRotation
    outputPortraitRotationDeg = rotation
    lock.unlock()

    Self.disableCenterStageWhereAllowed()

    let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
    let camera = FaceTypeClientCameraSnapshot(
      cameraId: "\(device.deviceType.rawValue)/\(device.uniqueID)",
      deviceType: device.deviceType.rawValue,
      formatWidth: Int(dimensions.width),
      formatHeight: Int(dimensions.height),
      rotationAppliedDeg: rotation,
      mirrored: connection.isVideoMirrored,
      stabilization: connection.isVideoStabilizationSupported
        ? FaceTypeClientFrameMeta.stabilizationName(connection.activeVideoStabilizationMode)
        : "unsupported",
      hdr: format.isVideoHDRSupported ? (device.isVideoHDREnabled ? "on" : "off") : "unsupported",
      distortionCorrection: device.isGeometricDistortionCorrectionSupported
        ? (device.isGeometricDistortionCorrectionEnabled ? "on" : "off")
        : "unsupported",
      intrinsicDeliveryEnabled: connection.isCameraIntrinsicMatrixDeliveryEnabled,
      nominalFocalPx: Self.nominalFocalPx(device, format: format)
    )

    if let synchronizer {
      synchronizer.setDelegate(self, queue: videoQueue)
    } else {
      output.setSampleBufferDelegate(self, queue: videoQueue)
    }
    videoQueue.sync {
      self.analyzer = analyzer
      self.running = Running(
        session: captureSession, device: device, output: output, camera: camera,
        depthOutput: depthOutput, synchronizer: synchronizer)
      self.lastPtsNs = nil
      self.fps = nil
      self.effectsBlocking = false
      self.lastMeasureNs = 0
    }
    self.session = captureSession
    addObservers(captureSession)
    startMotion()
    captureSession.startRunning()

    // `startRunning` blocks; the view may have gone away meanwhile.
    guard isCurrent(token) else {
      stopOnQueue(burstStatus: .cancelled)
      return
    }
    emitPreview(captureSession)
  }

  private func stopOnQueue(burstStatus: FaceTypeClientBurstStatus) {
    dispatchPrecondition(condition: .onQueue(sessionQueue))
    removeObservers()
    stopMotion()
    let ending = session
    session = nil
    if let ending {
      ending.stopRunning()
      for output in ending.outputs {
        (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
      }
    }
    // Drains any frame still in flight and settles a burst that was running.
    videoQueue.sync {
      self.running?.synchronizer?.setDelegate(nil, queue: nil)
      self.running = nil
      self.finishBurstOnVideoQueue(burstStatus)
    }
    DispatchQueue.main.async {
      // Only clear a preview showing the session that just ended.
      self.lock.lock()
      let sink = self.sink
      self.lock.unlock()
      if ending != nil { sink?.clientCameraAttachPreview(nil) }
    }
  }

  private func addObservers(_ session: AVCaptureSession) {
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil) {
        [weak self] _ in
        self?.emitError(.cameraInterrupted, "The camera was interrupted.")
        self?.videoQueue.async { self?.finishBurstOnVideoQueue(.partial) }
      }
    )
    observers.append(
      center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) {
        [weak self] note in
        guard let self else { return }
        let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
        self.videoQueue.async { self.finishBurstOnVideoQueue(.partial) }
        if error?.code == .mediaServicesWereReset {
          self.sessionQueue.async {
            if let current = self.session, current === session, !current.isRunning {
              current.startRunning()
            }
          }
        } else {
          self.emitError(.cameraUnavailable, "The capture session failed: \(error?.localizedDescription ?? "unknown error").")
        }
      }
    )
  }

  private func removeObservers() {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers.removeAll()
  }

  private func startMotion() {
    if motion.isDeviceMotionAvailable {
      motion.deviceMotionUpdateInterval = 1.0 / 60
      motion.startDeviceMotionUpdates()
    } else if motion.isGyroAvailable {
      motion.gyroUpdateInterval = 1.0 / 60
      motion.startGyroUpdates()
    }
  }

  private func stopMotion() {
    motion.stopDeviceMotionUpdates()
    motion.stopGyroUpdates()
  }

  // MARK: - device and connection configuration

  static func frontCamera() -> AVCaptureDevice? {
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInWideAngleCamera, .builtInTrueDepthCamera],
      mediaType: .video,
      position: .front
    )
    return discovery.devices.first { $0.deviceType == .builtInWideAngleCamera } ?? discovery.devices.first
  }

  /// The front TrueDepth camera, for the owner's depth experiment only (ADR-027).
  static func depthCamera() -> AVCaptureDevice? {
    AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
  }

  /// Sets the largest depth format this video format carries (32-bit float depth first). False if it carries none.
  private static func selectDepthFormat(_ device: AVCaptureDevice, format: AVCaptureDevice.Format) -> Bool {
    let all = format.supportedDepthDataFormats
    let float32 = all.filter {
      CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
    }
    guard let best = (float32.isEmpty ? all : float32).max(by: { dimensions($0).0 < dimensions($1).0 }) else {
      return false
    }
    do {
      try device.lockForConfiguration()
      device.activeDepthDataFormat = best
      device.unlockForConfiguration()
      return true
    } catch {
      return false
    }
  }

  /// Turns the depth maps the way the stored frames are turned, where the connection allows it; what was
  /// actually applied is read back and recorded with every depth map.
  private static func align(_ connection: AVCaptureConnection, toDeg angle: Double) {
    if connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = false
    }
    if #available(iOS 17.0, *) {
      if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
    } else if connection.isVideoOrientationSupported {
      connection.videoOrientation = .portrait
    }
  }

  /// A synchronised output's capture time in nanoseconds; nil when it carries none.
  static func nanoseconds(_ time: CMTime) -> Int64? {
    time.isNumeric ? CMTimeConvertScale(time, timescale: 1_000_000_000, method: .default).value : nil
  }

  /// The clock a capture session stamps its synchronised outputs on, by name: `host_time` when it is the host
  /// time clock, `other` for any other clock, nil when the session states none.
  static func clockName(_ clock: CMClock?) -> String? {
    guard let clock else { return nil }
    return CFEqual(clock, CMClockGetHostTimeClock()) ? "host_time" : "other"
  }

  private static func depthOrientation(_ connection: AVCaptureConnection?) -> (rotationDeg: Double?, mirrored: Bool?) {
    guard let connection else { return (nil, nil) }
    var rotation: Double?
    if #available(iOS 17.0, *) {
      rotation = Double(connection.videoRotationAngle)
    } else if connection.isVideoOrientationSupported {
      rotation = connection.videoOrientation == .portrait ? legacyPortraitRotationDeg : nil
    }
    return (rotation, connection.isVideoMirroringSupported ? connection.isVideoMirrored : nil)
  }

  static func dimensions(_ format: AVCaptureDevice.Format) -> (Int, Int) {
    let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
    return (Int(d.width), Int(d.height))
  }

  /// The highest of `stream.preferredSizes` this camera offers, in the
  /// config's order; otherwise the largest format at or above
  /// `stream.minSize`; otherwise none. Among formats of one size: reaching
  /// `preferredMinFps`, then not supporting Portrait/Studio Light/reactions,
  /// then full-range 4:2:0, then the higher frame rate (up to 30).
  static func selectFormat(
    _ device: AVCaptureDevice, _ config: FaceTypeClientGateConfig, requireDepth: Bool = false
  ) -> AVCaptureDevice.Format? {
    let video = device.formats.filter {
      CMFormatDescriptionGetMediaType($0.formatDescription) == kCMMediaType_Video
        && (!requireDepth || !$0.supportedDepthDataFormats.isEmpty)
    }
    func maxFps(_ f: AVCaptureDevice.Format) -> Double {
      f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
    }
    func supportsEffects(_ f: AVCaptureDevice.Format) -> Bool {
      var any = f.isPortraitEffectSupported
      if #available(iOS 16.0, *) { any = any || f.isStudioLightSupported }
      if #available(iOS 17.0, *) { any = any || f.reactionEffectsSupported }
      return any
    }
    func rank(_ f: AVCaptureDevice.Format) -> (Int, Int, Int, Double) {
      let fullRange = CMFormatDescriptionGetMediaSubType(f.formatDescription)
        == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
      return (
        maxFps(f) >= config.stream.preferredMinFps ? 1 : 0,
        supportsEffects(f) ? 0 : 1,
        fullRange ? 1 : 0,
        min(maxFps(f), maxRequestedFps)
      )
    }
    for (width, height) in config.preferredSizes {
      let matches = video.filter { dimensions($0) == (width, height) }
      if let best = matches.max(by: { rank($0) < rank($1) }) { return best }
    }
    let floor = config.minSize
    let acceptable = video.filter {
      let d = dimensions($0)
      return d.0 >= floor.0 && d.1 >= floor.1
    }
    return acceptable.max { a, b in
      let da = dimensions(a)
      let db = dimensions(b)
      if da.0 * da.1 != db.0 * db.1 { return da.0 * da.1 < db.0 * db.1 }
      return rank(a) < rank(b)
    }
  }

  private static func configure(_ device: AVCaptureDevice, format: AVCaptureDevice.Format) throws {
    try device.lockForConfiguration()
    defer { device.unlockForConfiguration() }
    device.activeFormat = format
    let cap = CMTime(value: 1, timescale: CMTimeScale(maxRequestedFps))
    if format.videoSupportedFrameRateRanges.contains(where: {
      $0.minFrameRate <= maxRequestedFps && maxRequestedFps <= $0.maxFrameRate
    }) {
      device.activeVideoMinFrameDuration = cap
    }
    // HDR off. The automatic flag must be cleared before the explicit one
    // may be set, and the explicit one only exists on HDR-capable formats.
    device.automaticallyAdjustsVideoHDREnabled = false
    if format.isVideoHDRSupported {
      device.isVideoHDREnabled = false
    }
    if device.isGeometricDistortionCorrectionSupported {
      device.isGeometricDistortionCorrectionEnabled = true
    }
    if device.isFocusModeSupported(.continuousAutoFocus) {
      device.focusMode = .continuousAutoFocus
    }
    if device.isExposureModeSupported(.continuousAutoExposure) {
      device.exposureMode = .continuousAutoExposure
    }
    if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
      device.whiteBalanceMode = .continuousAutoWhiteBalance
    }
  }

  /// Returns the rotation actually applied and the connection's own angle
  /// before it, in degrees.
  private static func configure(_ connection: AVCaptureConnection) -> (applied: Double, defaultDeg: Double) {
    // Stored frames are never mirrored. The automatic flag must be cleared
    // before `isVideoMirrored` may be set at all.
    if connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = false
    }
    var rotation: Double = 0
    var defaultDeg: Double = 0
    if #available(iOS 17.0, *) {
      defaultDeg = Double(connection.videoRotationAngle)
      let target = portraitRotation(defaultDeg: defaultDeg)
      if connection.isVideoRotationAngleSupported(target) {
        connection.videoRotationAngle = target
      }
      rotation = Double(connection.videoRotationAngle)
    } else if connection.isVideoOrientationSupported {
      // iOS 16 runs only on phones whose front camera is landscape-mounted.
      connection.videoOrientation = .portrait
      rotation = legacyPortraitRotationDeg
    }
    if connection.isVideoStabilizationSupported {
      connection.preferredVideoStabilizationMode = .off
    }
    if connection.isCameraIntrinsicMatrixDeliverySupported {
      connection.isCameraIntrinsicMatrixDeliveryEnabled = true
    }
    return (rotation, defaultDeg)
  }

  /// The angle that turns this camera's buffers upright portrait: its
  /// output connection's own starting angle plus a quarter turn.
  ///
  /// Front cameras up to iPhone 16 start at 0 and need 90. The Center Stage
  /// front camera of iPhone 17 is mounted a quarter turn differently, and its
  /// output connection starts at a non-zero angle so that buffers keep the old
  /// landscape orientation (Apple, developer forums threads 813548 and
  /// 825928). A fixed 90 therefore laid the face on its side on that phone
  /// (owner's report 2026-12-09: roll -86 in the live readout). On a
  /// landscape-mounted camera this is exactly the old 90. The view replaces
  /// it with the rotation coordinator's angle when the two differ
  /// (`applyPortraitRotation`).
  static func portraitRotation(defaultDeg: Double) -> Double {
    guard let start = quarterTurn(defaultDeg) else { return legacyPortraitRotationDeg }
    return (start + 90).truncatingRemainder(dividingBy: 360)
  }

  /// `deg` as 0, 90, 180 or 270 if it lies within 1 degree of one of them.
  static func quarterTurn(_ deg: Double) -> Double? {
    guard deg.isFinite else { return nil }
    let wrapped = (deg.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    let quarter = (wrapped / 90).rounded()
    guard abs(wrapped - quarter * 90) <= 1 else { return nil }
    return (quarter * 90).truncatingRemainder(dividingBy: 360)
  }

  /// What the view needs to rotate its preview the same way: the angle
  /// applied to the stored frames, and whether the camera is mounted as on
  /// every iPhone before 17 (output connection starting at 0).
  func portraitRotationState() -> (deg: Double, landscapeMounted: Bool) {
    lock.lock()
    defer { lock.unlock() }
    return (outputPortraitRotationDeg, Self.quarterTurn(outputDefaultRotationDeg) == 0)
  }

  /// True while gravity says the phone is held upright in portrait (not
  /// flat, not on its side); nil before the first motion sample.
  func isHeldUprightPortrait() -> Bool? {
    guard let gravity = motion.deviceMotion?.gravity else { return nil }
    let planar = (gravity.x * gravity.x + gravity.y * gravity.y).squareRoot()
    return planar >= 0.5 && orientationDeg() == 0
  }

  /// Turns the stored frames to `angle` (the view's rotation coordinator
  /// reading). Never during a burst: all frames of one burst share one
  /// orientation. Frames measured before it are rejected by the roll gate.
  func applyPortraitRotation(_ angle: Double) {
    guard let target = Self.quarterTurn(angle) else { return }
    videoQueue.async {
      guard self.burst == nil, let run = self.running,
            let connection = run.output.connection(with: .video) else { return }
      guard #available(iOS 17.0, *), connection.isVideoRotationAngleSupported(target) else { return }
      connection.videoRotationAngle = target
      let applied = Double(connection.videoRotationAngle)
      if let depthConnection = run.depthOutput?.connection(with: .depthData) {
        Self.align(depthConnection, toDeg: applied)
      }
      self.running = Running(
        session: run.session,
        device: run.device,
        output: run.output,
        camera: run.camera.with(rotationAppliedDeg: applied),
        depthOutput: run.depthOutput,
        synchronizer: run.synchronizer
      )
      self.lock.lock()
      self.outputPortraitRotationDeg = applied
      self.lock.unlock()
    }
  }

  /// Center Stage is a process-wide setting. Taking `.app` control is what
  /// allows the app to switch it off; if control stays with the user, the
  /// state is only recorded per frame.
  private static func disableCenterStageWhereAllowed() {
    if AVCaptureDevice.centerStageControlMode == .user {
      AVCaptureDevice.centerStageControlMode = .app
    }
    if AVCaptureDevice.centerStageControlMode != .user {
      AVCaptureDevice.isCenterStageEnabled = false
    }
  }

  /// Focal length in upright delivered-frame pixels from the format's
  /// horizontal field of view, which spans the landscape width -- the
  /// upright frame's height.
  private static func nominalFocalPx(_ device: AVCaptureDevice, format: AVCaptureDevice.Format) -> Double? {
    let fieldOfView = device.isGeometricDistortionCorrectionEnabled
      ? Double(format.geometricDistortionCorrectedVideoFieldOfView)
      : Double(format.videoFieldOfView)
    guard fieldOfView > 0, fieldOfView < 180 else { return nil }
    let landscapeWidth = Double(dimensions(format).0)
    let focal = (landscapeWidth / 2) / tan(fieldOfView * Double.pi / 360) * Double(device.videoZoomFactor)
    return finiteValue(focal)
  }

  // MARK: - burst (any thread in, videoQueue inside)

  func startBurst(
    _ options: FaceTypeClientBurstOptions,
    resolve: @escaping RCTPromiseResolveBlock,
    reject: @escaping RCTPromiseRejectBlock
  ) {
    videoQueue.async {
      guard self.burst == nil else {
        reject("burst_in_progress", "A burst is already running.", nil)
        return
      }
      guard self.running != nil else {
        reject(FaceTypeClientErrorCode.cameraUnavailable.rawValue, "The camera is not running.", nil)
        return
      }
      guard self.analyzer != nil, let gate = self.gate else {
        reject(FaceTypeClientErrorCode.modelUnavailable.rawValue, "The face landmarker is not loaded.", nil)
        return
      }
      guard !self.effectsBlocking else {
        reject(FaceTypeClientErrorCode.effectsActive.rawValue, "A system video effect is active.", nil)
        return
      }
      let burst = FaceTypeClientBurst(
        options: options,
        gate: gate.config,
        startedNs: DispatchTime.now().uptimeNanoseconds,
        resolve: resolve
      )
      self.burst = burst
      let token = burst.token
      let deadline = DispatchTime.now() + .milliseconds(Int(options.maxDurationMs.rounded(.up)))
      self.videoQueue.asyncAfter(deadline: deadline) {
        // Also ends a burst whose frames stopped arriving altogether.
        if self.burst?.token == token { self.finishBurstOnVideoQueue(.partial) }
      }
      self.emitProgress(burst, force: true)
    }
  }

  func cancelBurst(_ done: @escaping () -> Void) {
    videoQueue.async {
      self.finishBurstOnVideoQueue(.cancelled)
      done()
    }
  }

  private func finishBurstOnVideoQueue(_ requested: FaceTypeClientBurstStatus) {
    dispatchPrecondition(condition: .onQueue(videoQueue))
    guard let burst else { return }
    self.burst = nil
    let outcome = burst.outcome(requested)
    spool.delete(ids: outcome.discarded.map(\.id))

    var frames: [[String: Any]] = []
    var unsealed: [String] = []
    for candidate in outcome.selected {
      var meta = candidate.meta
      if var checks = meta["checks"] as? [String: Any] {
        // Every returned frame passed both burst-relative rules.
        checks["sharp_relative_to_burst_max"] = true
        checks["eyes_relative_opening"] = true
        meta["checks"] = checks
      }
      // The final FrameMeta is sealed beside its JPEG for `getFrameMeta`
      // (contract §5.12). A frame whose metadata could not be kept is not
      // returned: after a restart it could never be resumed.
      do {
        try spool.storeMeta(id: candidate.id, meta: meta)
      } catch {
        unsealed.append(candidate.id)
        continue
      }
      frames.append([
        "id": candidate.id,
        "width": candidate.width,
        "height": candidate.height,
        "sha256": candidate.sha256,
        "bytes": candidate.bytes,
        "meta": meta,
      ])
    }
    var status = outcome.status
    if !unsealed.isEmpty {
      spool.delete(ids: unsealed)
      emitError(.internalError, "Frame metadata could not be written to the encrypted spool.")
      if status == .complete { status = .partial }
    }

    burst.resolve([
      "status": status.rawValue,
      "topRejectReason": outcome.topRejectReason ?? NSNull(),
      "frames": frames,
    ] as [String: Any])
    let now = DispatchTime.now().uptimeNanoseconds
    let accepted = frames.count
    emitSink { sink in
      sink.clientCameraBurstProgress([
        "accepted": accepted,
        "target": burst.options.targetFrames,
        "elapsedMs": Int(burst.elapsedMs(now: now).rounded()),
        "topRejectReason": outcome.topRejectReason ?? NSNull(),
      ])
    }
    // One success tick, only for a complete burst (contract §5.13).
    if status == .complete {
      DispatchQueue.main.async {
        let haptic = UINotificationFeedbackGenerator()
        haptic.prepare()
        haptic.notificationOccurred(.success)
      }
    }
  }

  private func emitProgress(_ burst: FaceTypeClientBurst, force: Bool) {
    let now = DispatchTime.now().uptimeNanoseconds
    guard force || now &- burst.lastProgressNs >= Self.eventIntervalNs else { return }
    burst.lastProgressNs = now
    let payload: [String: Any] = [
      "accepted": burst.acceptedCount,
      "target": burst.options.targetFrames,
      "elapsedMs": Int(burst.elapsedMs(now: now).rounded()),
      "topRejectReason": burst.topRejectReason ?? NSNull(),
    ]
    emitSink { $0.clientCameraBurstProgress(payload) }
  }

  // MARK: - capabilities

  func observedCapabilities() -> (intrinsicMatrix: Bool, focalLengthMm: Double?) {
    lock.lock()
    defer { lock.unlock() }
    return (observedIntrinsicMatrix, observedFocalLengthMm)
  }

  // MARK: - per frame (videoQueue)

  private func process(
    _ sampleBuffer: CMSampleBuffer, run: Running, depth: AVDepthData? = nil,
    depthTimestampNs: Int64? = nil, videoTimestampNs: Int64? = nil
  ) {
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
      let analyzer, let gate
    else { return }
    let receivedNs = DispatchTime.now().uptimeNanoseconds
    let wallMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
    let width = CVPixelBufferGetWidth(pixelBuffer)
    let height = CVPixelBufferGetHeight(pixelBuffer)

    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    let ptsNs: Int64? = pts.isNumeric
      ? CMTimeConvertScale(pts, timescale: 1_000_000_000, method: .default).value
      : nil
    var frameDurationNs: Int64?
    let duration = CMSampleBufferGetDuration(sampleBuffer)
    if duration.isNumeric, duration.value > 0 {
      frameDurationNs = CMTimeConvertScale(duration, timescale: 1_000_000_000, method: .default).value
    }
    if let ptsNs, let last = lastPtsNs, ptsNs > last {
      let delta = ptsNs - last
      if frameDurationNs == nil { frameDurationNs = delta }
      let instant = 1e9 / Double(delta)
      fps = fps.map { 0.9 * $0 + 0.1 * instant } ?? instant
    }
    lastPtsNs = ptsNs ?? lastPtsNs

    let effects = FaceTypeClientEffects.read(run.device)
    if effects.blocking != effectsBlocking {
      effectsBlocking = effects.blocking
      if effects.blocking {
        emitError(.effectsActive, "A system video effect (Portrait, Studio Light or a reaction) is active.")
      }
    }

    let intrinsics = FaceTypeClientIntrinsics.fromAttachment(sampleBuffer, width: width, height: height)
    let focalPx = intrinsics?.fx ?? run.camera.nominalFocalPx
    let exif = FaceTypeClientFrameMeta.exif(sampleBuffer)
    let focalLengthMm = (exif?[kCGImagePropertyExifFocalLength as String] as? NSNumber)?.doubleValue
    if intrinsics != nil || focalLengthMm != nil {
      lock.lock()
      if intrinsics != nil { observedIntrinsicMatrix = true }
      if let focalLengthMm { observedFocalLengthMm = focalLengthMm }
      lock.unlock()
    }

    let ptsMs = Double(ptsNs ?? Int64(receivedNs)) / 1_000_000
    let gyro = gyroDegPerS()
    let exposureNs = Self.exposureTimeNs(exif: exif, device: run.device)
    let measurement = analyzer.analyse(
      pixelBuffer,
      gate: gate.config,
      focalPx: focalPx,
      sensor: Self.sensorState(exif: exif, device: run.device, exposureNs: exposureNs, gyro: gyro)
    )
    frameSequence &+= 1

    if let burst {
      if burst.elapsedMs(now: receivedNs) >= burst.options.maxDurationMs {
        finishBurstOnVideoQueue(.partial)
      } else {
        if effects.blocking {
          burst.countReject("effects_active")
        } else if let failure = measurement.checks.firstFailure {
          burst.countReject(failure)
        } else if run.depthOutput != nil, depth == nil {
          // The depth experiment stores a frame only together with its own depth map.
        } else if burst.isSpaced(ptsMs) {
          let context = frameContext(
            sampleBuffer: sampleBuffer, device: run.device, exif: exif,
            ptsNs: ptsNs, receivedNs: receivedNs, wallMs: wallMs, width: width, height: height,
            frameDurationNs: frameDurationNs, intrinsics: intrinsics, focalLengthMm: focalLengthMm,
            exposureNs: exposureNs, effects: effects, gyro: gyro
          )
          let orientation = Self.depthOrientation(run.depthOutput?.connection(with: .depthData))
          let depthMeta = depth.map {
            FaceTypeClientDepth.payload(
              $0, rotationDeg: orientation.rotationDeg, mirrored: orientation.mirrored,
              timestampNs: depthTimestampNs, videoTimestampNs: videoTimestampNs,
              clock: Self.clockName(run.session.synchronizationClock))
          }
          if run.depthOutput != nil, !(depthMeta?["data"] is String) {
            // The depth map arrived but could not be read: not stored, as when none arrived.
          } else if storeCandidate(pixelBuffer, burst: burst, context: context, camera: run.camera,
                                   gate: gate, analyzer: analyzer, measurement: measurement, depthMeta: depthMeta)
          {
            if burst.isComplete {
              finishBurstOnVideoQueue(.complete)
            } else {
              emitProgress(burst, force: true)
            }
          }
        }
        if self.burst === burst { emitProgress(burst, force: false) }
      }
    }

    if receivedNs &- lastMeasureNs >= Self.eventIntervalNs {
      lastMeasureNs = receivedNs
      var payload = Self.measurePayload(
        measurement, frameId: String(frameSequence), tsMs: ptsMs, gyro: gyro, exposureNs: exposureNs
      )
      if run.depthOutput != nil {
        // The depth experiment's live reading: the depth at the middle of the map, or none.
        payload["depthCm"] = depth.flatMap { FaceTypeClientDepth.centreCm($0) }.map { $0 as Any } ?? NSNull()
      }
      emitSink { $0.clientCameraMeasured(payload) }
    }
  }

  /// Encodes, hashes and seals one candidate from the buffer it was measured
  /// on. Returns false (and counts the reason) if any step fails.
  private func storeCandidate(
    _ pixelBuffer: CVPixelBuffer,
    burst: FaceTypeClientBurst,
    context: FaceTypeClientFrameContext,
    camera: FaceTypeClientCameraSnapshot,
    gate: FaceTypeClientGate,
    analyzer: FaceTypeClientFrameAnalyzer,
    measurement: FaceTypeClientMeasurement,
    depthMeta: [String: Any]? = nil
  ) -> Bool {
    guard let sharpness = measurement.sharpness,
      let openingL = measurement.openingL,
      let openingR = measurement.openingR,
      let jpeg = encodeJPEG(pixelBuffer, quality: gate.config.jpegQuality)
    else {
      burst.countReject("internal")
      return false
    }
    let id = UUID().uuidString.lowercased()
    do {
      try spool.store(id: id, jpeg: jpeg)
    } catch {
      burst.countReject("internal")
      emitError(.internalError, "A frame could not be written to the encrypted spool.")
      return false
    }
    let sha256 = SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined()
    var meta = FaceTypeClientFrameMeta.build(
      frameId: id, context: context, camera: camera, gate: gate,
      analyzer: analyzer, measurement: measurement
    )
    // The owner's experiments (ADR-027): which one this frame was taken under, and its depth map if any.
    if let experiment = gate.config.labels[Self.experimentLabel] { meta["experiment"] = experiment }
    if let depthMeta { meta["depth"] = depthMeta }
    burst.add(
      FaceTypeClientBurstCandidate(
        id: id,
        ptsMs: context.ptsMs,
        width: CVPixelBufferGetWidth(pixelBuffer),
        height: CVPixelBufferGetHeight(pixelBuffer),
        sha256: sha256,
        bytes: jpeg.count,
        meta: meta,
        sharpness: sharpness,
        openingL: openingL,
        openingR: openingR
      )
    )
    return true
  }

  /// JPEG at the config quality from the delivered buffer itself: full
  /// resolution, upright as the connection delivered it, never mirrored or
  /// re-oriented, and with no metadata carried over from the buffer.
  private func encodeJPEG(_ pixelBuffer: CVPixelBuffer, quality: Int) -> Data? {
    let image = CIImage(cvPixelBuffer: pixelBuffer, options: [.properties: [String: Any]()])
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
    guard
      let jpeg = ciContext.jpegRepresentation(
        of: image,
        colorSpace: colorSpace,
        options: [qualityKey: Double(quality) / 100]
      ),
      !jpeg.isEmpty
    else { return nil }
    return jpeg
  }

  private func frameContext(
    sampleBuffer: CMSampleBuffer,
    device: AVCaptureDevice,
    exif: [String: Any]?,
    ptsNs: Int64?,
    receivedNs: UInt64,
    wallMs: Int64,
    width: Int,
    height: Int,
    frameDurationNs: Int64?,
    intrinsics: FaceTypeClientIntrinsics?,
    focalLengthMm: Double?,
    exposureNs: Int64?,
    effects: FaceTypeClientEffects,
    gyro: Double?
  ) -> FaceTypeClientFrameContext {
    let sensor = Self.sensorState(exif: exif, device: device, exposureNs: exposureNs, gyro: gyro)
    let gains = device.deviceWhiteBalanceGains
    return FaceTypeClientFrameContext(
      ptsNs: ptsNs,
      receivedMonotonicNs: receivedNs,
      wallMs: wallMs,
      width: width,
      height: height,
      deliveredFps: fps,
      frameDurationNs: frameDurationNs,
      intrinsics: intrinsics,
      exposureTimeNs: exposureNs,
      iso: sensor.iso,
      lensAperture: sensor.aperture,
      focalLengthMm: focalLengthMm,
      focusMode: FaceTypeClientFrameMeta.focusModeName(device.focusMode),
      focusState: device.isAdjustingFocus ? "scanning" : "stable",
      lensPosition: Double(device.lensPosition),
      awbMode: FaceTypeClientFrameMeta.whiteBalanceModeName(device.whiteBalanceMode),
      awbState: device.isAdjustingWhiteBalance ? "adjusting" : "stable",
      awbGains: [
        "red": Double(gains.redGain), "green": Double(gains.greenGain), "blue": Double(gains.blueGain),
      ],
      zoomRatio: Double(device.videoZoomFactor),
      effects: effects,
      gyroDegPerS: gyro,
      orientationDeg: orientationDeg()
    )
  }

  /// ISO, exposure time, aperture and gyro rate of this frame: EXIF first, the device's live values otherwise.
  static func sensorState(
    exif: [String: Any]?, device: AVCaptureDevice, exposureNs: Int64?, gyro: Double?
  ) -> FaceTypeClientSensorState {
    var iso = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
    if iso == nil, device.iso.isFinite, device.iso > 0 { iso = Double(device.iso) }
    var aperture = (exif?[kCGImagePropertyExifFNumber as String] as? NSNumber)?.doubleValue
    if aperture == nil, device.lensAperture.isFinite, device.lensAperture > 0 {
      aperture = Double(device.lensAperture)
    }
    return FaceTypeClientSensorState(
      iso: iso, exposureS: exposureNs.map { Double($0) / 1_000_000_000 }, aperture: aperture, gyroDegPerS: gyro)
  }

  /// Exposure time of this frame in ns: the sample buffer's own EXIF
  /// ExposureTime first, the device's current `exposureDuration` where a frame
  /// carries none, `nil` when neither is readable. Sent with every
  /// `onFrameMeasure` (contract §5.11) and stored as `exposure_time_ns`.
  static func exposureTimeNs(exif: [String: Any]?, device: AVCaptureDevice) -> Int64? {
    if let seconds = (exif?[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue,
      seconds.isFinite, seconds > 0
    {
      return Int64((seconds * 1e9).rounded())
    }
    let duration = device.exposureDuration
    guard duration.isNumeric, duration.value > 0 else { return nil }
    return CMTimeConvertScale(duration, timescale: 1_000_000_000, method: .default).value
  }

  private func gyroDegPerS() -> Double? {
    let rate = motion.deviceMotion?.rotationRate ?? motion.gyroData?.rotationRate
    guard let rate else { return nil }
    let radians = (rate.x * rate.x + rate.y * rate.y + rate.z * rate.z).squareRoot()
    return finiteValue(radians * 180 / Double.pi)
  }

  /// How far the phone is turned from upright portrait (0/90/180/270),
  /// from gravity. The connection always delivers portrait, so anything but
  /// 0 means the stored image is rotated relative to the scene.
  private func orientationDeg() -> Int? {
    guard let gravity = motion.deviceMotion?.gravity else { return nil }
    let angle = atan2(gravity.x, -gravity.y) * 180 / Double.pi
    guard angle.isFinite else { return nil }
    let quarter = Int((angle / 90).rounded())
    return ((quarter * 90) % 360 + 360) % 360
  }

  static func measurePayload(
    _ m: FaceTypeClientMeasurement,
    frameId: String,
    tsMs: Double,
    gyro: Double?,
    exposureNs: Int64?
  ) -> [String: Any] {
    func n(_ value: Double?) -> Any { finiteValue(value) ?? NSNull() }
    return [
      "frameId": frameId,
      "tsMs": tsMs,
      "faces": m.faces,
      "yaw": n(m.yaw),
      "pitch": n(m.pitch),
      "roll": n(m.roll),
      "interPupilPx": n(m.interPupilPx),
      "faceBox": m.faceBox ?? NSNull(),
      "eyeMidX": n(m.eyeMidX),
      "faceCentreY": n(m.faceCentreY),
      "faceWidthPx": n(m.faceWidthPx),
      "distanceCm": n(m.distanceCm),
      "clipFrac": n(m.clipFrac),
      "crushFrac": n(m.crushFrac),
      "cheekRatio": n(m.cheekRatio),
      "smile": n(m.smile),
      "jawOpen": n(m.jawOpen),
      "blinkL": n(m.blinkL),
      "blinkR": n(m.blinkR),
      "sharpness": n(m.sharpness),
      "gyroDegPerS": n(gyro),
      // Contract §5.11: guidance shows «اجعل الضوء أمامك» above 1/30 s.
      "exposureTimeNs": exposureNs.map { NSNumber(value: $0) } ?? NSNull(),
      // The metered light level and the predicted motion blur, for the live readout and guidance.
      "ev100": n(m.ev100),
      "blurFrac": n(m.blurFrac),
      "checks": m.checks.eventPayload,
    ]
  }

  // MARK: - events (main thread)

  private func emitSink(_ body: @escaping (FaceTypeClientCameraEventSink) -> Void) {
    DispatchQueue.main.async {
      self.lock.lock()
      let sink = self.sink
      self.lock.unlock()
      if let sink { body(sink) }
    }
  }

  private func emitError(_ code: FaceTypeClientErrorCode, _ message: String) {
    emitSink { $0.clientCameraError(code: code.rawValue, message: message) }
  }

  private func emitPreview(_ session: AVCaptureSession) {
    emitSink { $0.clientCameraAttachPreview(session) }
  }
}

extension FaceTypeClientCameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    // Only frames of the session this controller is currently running.
    guard let run = running, output === run.output else { return }
    process(sampleBuffer, run: run)
  }
}

/// The depth experiment only (ADR-027): each video frame arrives with the depth map taken at the same instant.
extension FaceTypeClientCameraController: AVCaptureDataOutputSynchronizerDelegate {
  func dataOutputSynchronizer(
    _ synchronizer: AVCaptureDataOutputSynchronizer,
    didOutput collection: AVCaptureSynchronizedDataCollection
  ) {
    guard let run = running, let depthOutput = run.depthOutput, synchronizer === run.synchronizer,
      let video = collection.synchronizedData(for: run.output) as? AVCaptureSynchronizedSampleBufferData,
      !video.sampleBufferWasDropped
    else { return }
    var depth: AVDepthData?
    var depthTimestampNs: Int64?
    if let synced = collection.synchronizedData(for: depthOutput) as? AVCaptureSynchronizedDepthData,
      !synced.depthDataWasDropped
    {
      depth = synced.depthData
      depthTimestampNs = Self.nanoseconds(synced.timestamp)
    }
    process(
      video.sampleBuffer, run: run, depth: depth,
      depthTimestampNs: depthTimestampNs, videoTimestampNs: Self.nanoseconds(video.timestamp))
  }
}
