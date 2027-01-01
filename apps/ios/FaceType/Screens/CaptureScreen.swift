//
//  CaptureScreen.swift
//  Screen 4 — capture (port of apps/mobile/src/client/screens/CaptureScreen.tsx): tips → camera with the oval
//  and one live message at a time → the burst starts by itself once guidance is ready (no shutter) → upload →
//  the server's check and measurement → its verdict. The only instruction about the face itself is «بدون ابتسامة».
//

import Metal
import QuartzCore
import SwiftUI
import UIKit

@MainActor
final class CaptureModel: ObservableObject {
  @Published private(set) var flow: CaptureFlowState
  @Published private(set) var guidance: GuidanceState
  @Published private(set) var enqueueFailed = false
  private var burstTask: Task<Void, Never>?
  private var ticker: Task<Void, Never>?
  private weak var app: AppModel?
  /// The gate in force now: the standard one, or the owner's light test once he switches it on (tips card only).
  private var gate: FaceTypeClientGateConfig? { app?.camera.gate?.config }
  private var enqueued = false
  /// The owner's capture experiments (super admin only, ADR-027); `none` is the standard capture.
  @Published var experiment: CaptureExperiment = .none {
    didSet { app?.camera.experiment = experiment }
  }
  /// The experiments this phone can run, read once when the screen opens.
  let experiments: [CaptureExperiment]
  /// The light-level window is open in these two; the side-light band only in the depth experiment.
  private var levelOpen: Bool { experiment == .lightTest || experiment.lightOpen }
  /// ADR-029: in the flash capture the whole screen is white while the frames are taken, and only then. When the
  /// guidance stops passing during the burst the picture comes back so the person can put the face right again.
  var flash: Bool {
    guard experiment == .depthFlash, case .bursting = flow.phase else { return false }
    return (view?.message ?? .camera_starting) == .hold_still
  }
  /// Full screen brightness for the whole camera phase in the flash capture, so only the white surface switches.
  var screenBright: Bool { screenLight || (experiment == .depthFlash && flow.phase.isCamera) }
  /// How long the white screen is up before the first frame is asked for, so the camera's exposure can follow the
  /// new light (my choice of 0.7 s: not measured).
  static let flashSettleNs: UInt64 = 700_000_000
  /// The screen is the light source while the camera runs in the screen-light experiment.
  var screenLight: Bool { (experiment == .screenLight || experiment == .screenTurn) && flow.phase.isCamera }
  /// The five captures (ADR-020): the server's complete count when this screen opened, and how many completed here.
  private let completeBaseline: Int
  @Published private(set) var completedHere = 0
  /// ADR-026: the fetch of the capture settings in force, started when this screen opens; the camera starts after it.
  private var settingsTask: Task<Void, Never>?

  var five: FiveCaptures.Progress? {
    FiveCaptures.progress(app?.state.me?.captures, baseline: completeBaseline, completedHere: completedHere)
  }

  static func startExperiment(_ app: AppModel) -> CaptureExperiment {
    guard app.depthConsented else { return .none }
    // ADR-034 (owner 2026-12-26: «اعتمد كاميرا العمق مع فلاش»): the depth capture with the screen flash is the
    // capture for everybody whose phone can take it; the plain depth capture and then the photo capture otherwise.
    return app.camera.availableExperiments.contains(.depthFlash) ? .depthFlash : app.camera.defaultExperiment
  }

  /// This phone can capture depth, and the account has not agreed to the terms that cover it yet.
  var depthAwaitsTerms: Bool {
    guard let app else { return false }
    return !app.depthConsented && experiments.contains(.depth)
  }
  @Published var acceptingTerms = false

  func acceptTerms() async {
    guard let app, !acceptingTerms else { return }
    acceptingTerms = true
    defer { acceptingTerms = false }
    if await app.acceptCurrentTerms() { experiment = Self.startExperiment(app) }
  }

  init(app: AppModel) {
    self.app = app
    // ADR-028: depth is the capture on a phone with a front depth camera; nothing to choose.
    // ADR-029: the owner's own captures start in the flash capture where this phone can run it; he can switch
    // back on the tips card. Everybody else is unchanged.
    // Depth is kept only from somebody who agreed to the terms that say so (client-terms-v2).
    let chosen: CaptureExperiment = Self.startExperiment(app)
    app.camera.experiment = chosen
    experiment = chosen
    experiments = app.camera.availableExperiments
    completeBaseline = app.state.me?.captures?.complete_count ?? 0
    let now = Self.nowMs()
    flow = CaptureFlowState(nowMs: now)
    guidance = GuidanceState(nowMs: now)
    if let target = app.camera.gate?.config.burst.targetFrames { CaptureFlow.targetFrames = target }
    settingsTask = Task { [weak self, weak app] in
      await app?.refreshCaptureSettings()
      guard let self, let app else { return }
      if let target = app.camera.gate?.config.burst.targetFrames { CaptureFlow.targetFrames = target }
      self.objectWillChange.send()
    }
    if DemoScreen.requested == .captureNext {
      // Screenshot mode only: the card after the second of the five captures.
      flow.phase = .complete
      completedHere = 2
    }
  }

  static func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }

  private func send(_ event: CaptureEvent) { flow = CaptureFlow.reduce(flow, event) }

  var view: GuidanceView? { gate.map { Guidance.view(guidance, $0, oval: ovalRule) } }

  /// Where the oval is drawn and how large the preview is, both in the preview's points; set by the camera view.
  var drawnOval: (oval: CGRect, preview: CGSize)?
  /// ADR-035: only the flash capture is held to the drawn oval, because its white screen hides the picture, and only
  /// until the flash starts: from then on the camera's own limits decide, so no frame is taken with the flash off.
  private var ovalRule: OvalRule? {
    guard experiment == .depthFlash, case .guiding = flow.phase, let drawnOval, let frame = guidance.window.last ?? lastMeasure,
      let w = frame.frameWidth, let h = frame.frameHeight
    else { return nil }
    return OvalRule.box(oval: drawnOval.oval, preview: drawnOval.preview, frameWidth: w, frameHeight: h).map(OvalRule.init)
  }
  private var lastMeasure: FrameMeasure?

  // MARK: camera events

  func start() {
    guard let pending = settingsTask else { return startNow() }
    Task { [weak self] in
      await pending.value
      self?.settingsTask = nil
      self?.startNow()
    }
  }

  private func startNow() {
    blocked = BlockedSeconds()
    send(.start(nowMs: Self.nowMs()))
    guidance = GuidanceState(nowMs: Self.nowMs())
    startTicker()
  }

  func resume() {
    send(.resume(nowMs: Self.nowMs()))
    guidance = Guidance.rearm(guidance)
  }

  private func startTicker() {
    ticker?.cancel()
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        await MainActor.run { self?.send(.tick(nowMs: Self.nowMs())) }
      }
    }
  }

  /// ADR-038: when the depth camera does not serve this phone, the ordinary front camera takes over by itself, under
  /// the same wide limits. Before, the person met an error card and then the standard limits (49–51 cm, 2 degrees).
  private var depthWatch = DepthWatch()
  private var blocked = BlockedSeconds()
  private var leftDepth = false

  private func leaveDepth(_ code: CameraErrorCode) {
    experiment = .photoWide
    leftDepth = true
    // The camera view goes away with the camera phase and closes the depth session; it then opens without depth.
    send(.cameraError(code))
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: 400_000_000)
      guard let self, self.experiment == .photoWide, self.flow.phase == .cameraError(code) else { return }
      self.resume()
    }
  }

  /// What the attempt record says about the phone, and how the capture ran on it.
  private func attemptDevice(_ app: AppModel) -> [String: JSONValue] {
    var out = app.device()
    out["app_version"] = .string(FaceTypeClientDeviceInfo.appVersion)
    out["capture_mode"] = .string(experiment.rawValue)
    out["left_depth"] = .string(leftDepth ? "yes" : "no")
    out["depth_seen"] = .string(depthWatch.depthSeen ? "yes" : "no")
    out["face_seen"] = .string(depthWatch.faceSeen ? "yes" : "no")
    return out
  }

  func onMeasure(_ m: FrameMeasure) {
    if experiment.usesDepth, flow.phase.isCamera {
      let leave = depthWatch.observe(face: (m.faces ?? 0) > 0, depth: m.depthCm != nil, nowMs: Self.nowMs())
      if leave, case .guiding = flow.phase { return leaveDepth(.camera_unavailable) }
    }
    guard let gate, flow.phase.isCamera else { return }
    lastMeasure = m
    let rule = ovalRule
    // The flash never starts before the drawn oval is known.
    if experiment == .depthFlash, rule == nil, case .guiding = flow.phase { return }
    guidance = Guidance.step(guidance, m, gate, oval: rule)
    if case .guiding = flow.phase, burstTask == nil {
      let view = Guidance.view(guidance, gate, oval: rule)
      blocked.observe(view.failing, nowMs: Self.nowMs())
      if view.ready { beginBurst() }
    }
  }

  func onProgress(accepted: Int, topRejectReason: String?) {
    send(.burstProgress(accepted: accepted, topRejectReason: topRejectReason))
  }

  func onError(_ code: String) {
    let parsed = CameraErrorCode(rawValue: code) ?? .internal
    if experiment.usesDepth, parsed == .camera_unavailable || parsed == .internal { return leaveDepth(parsed) }
    send(.cameraError(parsed))
  }

  private func beginBurst() {
    guard let app else { return }
    send(.burstStarted)
    let settle = experiment == .depthFlash
    burstTask = Task { [weak self] in
      do {
        if settle { try await Task.sleep(nanoseconds: Self.flashSettleNs) }
        let out = try await app.camera.startBurst()
        await self?.handle(out)
      } catch {
        self?.send(.burstFailed(nowMs: Self.nowMs()))
      }
      self?.burstTask = nil
    }
  }

  private func handle(_ out: BurstOutcome) async {
    guard let app else { return }
    let result = BurstResult(status: out.status, frames: out.frames, topRejectReason: out.topRejectReason)
    let disposition = CaptureFlow.burstDisposition(result)
    if !disposition.discard.isEmpty { app.deleteFrames(disposition.discard) }
    send(.burstResult(result, nowMs: Self.nowMs()))
    guard !disposition.keep.isEmpty else {
      guidance = Guidance.rearm(guidance)
      return
    }
    let pending = PendingAttempt.make(
      startedAtMs: flow.sessionStartedAtMs, nowMs: Self.nowMs(), attempts: flow.attempts,
      reasonCounts: flow.reasonCounts, device: attemptDevice(app))
    do {
      ownCaptureId = try await app.enqueue(frames: disposition.keep, attempts: flow.attempts, telemetry: pending)
      enqueued = true
      send(.enqueued)
    } catch {
      enqueueFailed = true
    }
  }

  /// The capture just taken on this screen. The spool may be sending an earlier one: its news is not shown here.
  @Published private var ownCaptureId: String?

  func spoolChanged(_ outcome: SpoolOutcome) {
    guard let ownCaptureId, outcome.manifest?.clientCaptureId == ownCaptureId else { return }
    let before = flow.phase
    send(.spoolStatus(outcome, nowMs: Self.nowMs()))
    if flow.phase == .complete, before != .complete {
      completedHere += 1
      Task { [weak self] in await self?.app?.refreshMe() }
    }
  }

  // MARK: actions

  func cancel() async {
    guard let app else { return }
    ticker?.cancel()
    if burstTask != nil { await app.camera.cancelBurst() }
    if !enqueued, !flow.kept.isEmpty { app.deleteFrames(flow.kept.map(\.id)) }
    if flow.phase != .tips, !flow.phase.isAfterCamera {
      let outcome: AttemptOutcome =
        flow.phase == .permissionDenied ? .permission_denied : (flow.helpShown ? .timed_out : .cancelled)
      let pending = PendingAttempt.make(
        startedAtMs: flow.sessionStartedAtMs, nowMs: Self.nowMs(), attempts: flow.attempts,
        reasonCounts: flow.reasonCounts.merging(blocked.counts) { $0 + $1 }, device: attemptDevice(app))
      await app.recordAttempt(AttemptTelemetry(outcome: outcome, pending: pending))
    }
    if enqueueFailed, !flow.kept.isEmpty { app.deleteFrames(flow.kept.map(\.id)) }
    app.closeCapture()
  }

  func finish() async {
    guard let app else { return }
    ticker?.cancel()
    await app.acknowledge()
    app.closeCapture()
  }

  func retake() async {
    await app?.acknowledge()
    ownCaptureId = nil
    enqueued = false
    enqueueFailed = false
    send(.retake)
  }

  func continueCapture() async {
    await app?.acknowledge()
    ownCaptureId = nil
    enqueued = false
    send(.continueCapture(nowMs: Self.nowMs()))
    guidance = GuidanceState(nowMs: Self.nowMs())
  }

  /// The capture is stored on the phone: it is sent and checked by itself, and the next one can be taken now
  /// (owner 2026-12-20, and before the upload ends since 2026-12-28, ADR-036).
  var canCaptureWithoutWaiting: Bool { ownCaptureId != nil && (app?.canTakeAnother ?? false) }

  func captureWithoutWaiting() {
    guard canCaptureWithoutWaiting else { return }
    ownCaptureId = nil
    enqueued = false
    enqueueFailed = false
    flow = CaptureFlowState(nowMs: Self.nowMs())
    start()
  }

  /// The next of the five captures: a fresh capture, straight to the camera (the tips were read once).
  func nextCapture() async {
    await app?.acknowledge()
    ownCaptureId = nil
    enqueued = false
    enqueueFailed = false
    flow = CaptureFlowState(nowMs: Self.nowMs())
    start()
  }

  // MARK: the one live message

  /// The turn-guidance experiment: while the light check is the one failing, say which way to turn. The light
  /// level first, then the side light: the cheek ratio is the picture's left cheek over its right one, and the
  /// stored picture is not mirrored, so a ratio above 1 means the person's own right cheek is the brighter one.
  private var turnHint: String? {
    guard experiment == .turnGuide || experiment == .screenTurn, let gate, (view?.message ?? .camera_starting) == .light,
      !guidance.window.isEmpty
    else { return nil }
    let v = Guidance.smooth(guidance.window)
    if let level = v.ev100 {
      if level < gate.light.ev100[0] { return s("guide.turn_dim") }
      if level > gate.light.ev100[1] { return s("guide.turn_bright") }
    }
    guard let ratio = v.cheekRatio, ratio > 0 else { return nil }
    let imbalance = max(ratio, 1 / ratio) - 1
    if imbalance > gate.light.cheekImbalance[1] { return s(ratio > 1 ? "guide.turn_right" : "guide.turn_left") }
    if imbalance < gate.light.cheekImbalance[0] { return s("guide.turn_even") }
    return nil
  }

  /// The seconds left before the flash, while the face is held inside the oval (ADR-035).
  var flashCountdown: Int? {
    guard experiment == .depthFlash, case .guiding = flow.phase, let view, view.message == .hold_still else { return nil }
    return OvalRule.countdown(progress: view.holdProgress)
  }

  var liveMessage: String {
    let current = view?.message ?? .camera_starting
    if flashCountdown != nil { return s("guide.flash_in") }
    if let hint = turnHint { return hint }
    switch flow.phase {
    case .bursting(let accepted, let target, let top):
      if let top, top == "effects_active" || top == "internal",
        let key = Messages.rejectReasonKey(top, current: current)
      {
        return s(key)
      }
      if current != .hold_still { return s("guide.\(current.rawValue)") }
      return s("burst.progress", ["accepted": accepted, "target": target])
    default:
      return s("guide.\(current.rawValue)")
    }
  }

  var subMessage: String? {
    // While frames are being taken the guidance can pass and the camera still refuse frames (its limits are the
    // ENTER limits, the guidance's are wider). The most frequent refusal is named, so the wait is never silent
    // (owner 2026-12-07: «تظهر كلمة جار الالتقاط ولا يلتقط شيء»).
    if case .bursting(_, _, let top) = flow.phase, let top, (view?.message ?? .camera_starting) == .hold_still,
      top != "effects_active", top != "internal",
      let key = Messages.rejectReasonKey(top, current: .hold_still)
    {
      return s(key)
    }
    guard case .guiding(let reason, let retrying) = flow.phase, retrying else { return nil }
    if let reason, let key = Messages.rejectReasonKey(reason, current: view?.message ?? .camera_starting) {
      return s("burst.incomplete", ["reason": s(key)])
    }
    return s("burst.partial")
  }

  var progress: Double {
    if case .bursting(let accepted, let target, _) = flow.phase, target > 0 { return Double(accepted) / Double(target) }
    return view?.holdProgress ?? 0
  }

  // MARK: the live readout (fixed set-points, owner 2026-11-28)

  /// One reading beside its fixed number. `matched` uses the same ENTER limits as the camera's per-frame check.
  struct ReadoutRow: Identifiable, Equatable {
    let id: String
    let now: String
    let target: String
    let matched: Bool
  }

  /// The smoothed readings (median of the last five frames) beside the range each must fall in.
  var readout: [ReadoutRow] {
    guard let gate, flow.phase.isCamera, !guidance.window.isEmpty else { return [] }
    let v = Guidance.smooth(guidance.window)
    func text(_ value: Double, _ decimals: Int) -> String {
      let scale = pow(10, Double(decimals))
      let rounded = (value * scale).rounded() / scale
      return String(format: "%.\(decimals)f", rounded == 0 ? 0 : rounded)
    }
    // The whole allowed range, not its middle (owner 2026-12-19: «اكتب افضل الرينج»); "±2" when symmetric.
    // Isolated left-to-right so "4.5–10" never flips to "10–4.5" inside the Arabic line.
    func trimmed(_ value: Double, _ decimals: Int) -> String {
      let t = text(value, decimals)
      return t.hasSuffix(".0") ? String(t.dropLast(2)) : t
    }
    func range(_ lo: Double, _ hi: Double, _ decimals: Int) -> String {
      let body = abs(lo + hi) < 1e-9 && hi > 0 ? "±" + trimmed(hi, decimals) : trimmed(lo, decimals) + "–" + trimmed(hi, decimals)
      return "\u{2066}" + body + "\u{2069}"
    }
    func row(_ key: String, _ value: Double?, _ lo: Double, _ hi: Double, _ decimals: Int) -> ReadoutRow {
      let target = range(lo, hi, 1)
      guard let value, value.isFinite else { return ReadoutRow(id: key, now: "—", target: target, matched: false) }
      return ReadoutRow(id: key, now: text(value, decimals), target: target, matched: value >= lo && value <= hi)
    }
    let distance = gate.distance.enterCm
    let pose = gate.pose.enterDeg
    let roll = gate.pose.rollMessageDeg
    let level = gate.light.ev100
    var light = row("hud.light", v.ev100, level[0], level[1], 1)
    if levelOpen { light = ReadoutRow(id: light.id, now: light.now, target: "—", matched: true) }
    // Side light as a whole-number percentage, the way the owner set it (3 … 9).
    var cheek = row(
      "hud.cheek", v.cheekRatio.flatMap { $0 > 0 ? (max($0, 1 / $0) - 1) * 100 : nil },
      gate.light.cheekImbalance[0] * 100, gate.light.cheekImbalance[1] * 100, 0)
    if experiment.lightOpen { cheek = ReadoutRow(id: cheek.id, now: cheek.now, target: "—", matched: true) }
    var rows = [
      row("hud.distance", v.distanceCm, distance[0], distance[1], 0),
      row("hud.yaw", v.yaw, -pose, pose, 0),
      row("hud.pitch", v.pitch, -pose, pose, 0),
      row("hud.roll", v.roll, -roll, roll, 0),
      light,
      cheek,
    ]
    if experiment.usesDepth {
      // The depth camera's own reading at the middle of its map: «—» means no depth is arriving.
      let depth = Guidance.median(guidance.window.map(\.depthCm))
      rows.append(ReadoutRow(id: "hud.depth", now: depth.map { text($0, 0) } ?? "—", target: "—", matched: depth != nil))
    }
    return rows
  }
}

struct CaptureScreen: View {
  @EnvironmentObject private var app: AppModel

  var body: some View {
    CaptureContent(model: CaptureModel(app: app))
  }
}

private struct CaptureContent: View {
  @EnvironmentObject private var app: AppModel
  @Environment(\.scenePhase) private var scenePhase
  @StateObject private var model: CaptureModel
  @State private var lastAnnounced = ""

  init(model: @autoclosure @escaping () -> CaptureModel) {
    _model = StateObject(wrappedValue: model())
  }

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()
      if model.flow.phase.isCamera {
        camera
      } else {
        card
      }
    }
    .onChange(of: app.spool) { outcome in model.spoolChanged(outcome) }
    .onChange(of: model.liveMessage) { message in
      if model.flow.phase.isCamera, message != lastAnnounced {
        lastAnnounced = message
        UIAccessibility.post(notification: .announcement, argument: message)
      }
    }
    .onChange(of: scenePhase) { phase in
      if phase != .active, case .bursting = model.flow.phase { Task { await app.camera.cancelBurst() } }
      ScreenLight.set(model.screenBright && phase == .active)
    }
    .onChange(of: model.screenBright) { on in ScreenLight.set(on && scenePhase == .active) }
    .onDisappear { ScreenLight.set(false) }
    .task { _ = await app.loadCapabilities() }
  }

  // MARK: camera

  private var camera: some View {
    GeometryReader { geo in
      ZStack(alignment: .top) {
        CameraPreview(
          active: model.flow.phase.isCamera && scenePhase == .active,
          gateJSON: app.camera.gateJSON,
          onMeasure: { model.onMeasure($0) },
          onProgress: { model.onProgress(accepted: $0, topRejectReason: $1) },
          onError: { model.onError($0) })
          .ignoresSafeArea()
        if model.screenLight {
          // The screen-light experiment: everything around the oval is white, so the screen lights the face.
          ScreenLightSurround(
            oval: CGRect(
              x: geo.size.width * 0.14, y: geo.size.height * 0.27, width: geo.size.width * 0.72,
              height: geo.size.width * 0.72 / 0.75)
          )
          .fill(Color.white, style: FillStyle(eoFill: true))
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
        if model.flash {
          // The flash capture: the whole screen is the light while the frames are taken.
          // ADR-031: where the display can go brighter than its ordinary white, the surface asks for that.
          FlashSurface().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        }
        // The guidance sits at the top, right under the front camera (owner 2026-12-04): reading it keeps the eyes
        // and the head near the lens instead of looking down. The oval sits below it.
        let width = geo.size.width * 0.72
        Ellipse()
          .stroke(model.view?.message == .hold_still ? Color.green : ink, lineWidth: 4)
          .frame(width: width, height: width / 0.75)
          .padding(.top, geo.size.height * 0.27)
          .accessibilityHidden(true)
          .onAppear { model.drawnOval = Self.drawnOval(geo) }
          .onChange(of: geo.size) { _ in model.drawnOval = Self.drawnOval(geo) }
        VStack(spacing: 8) {
          VStack(spacing: 6) {
            Text(model.liveMessage)
              .font(.title3.bold())
              .foregroundStyle(ink)
              .multilineTextAlignment(.center)
            if let left = model.flashCountdown {
              Text("\(left)").font(.system(size: 56, weight: .bold)).monospacedDigit().foregroundStyle(ink)
            }
            if let sub = model.subMessage {
              Text(sub).font(.footnote).foregroundStyle(ink.opacity(0.85)).multilineTextAlignment(.center)
            }
            ProgressView(value: model.progress).tint(.green)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity)
          .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
          if !model.readout.isEmpty { readoutPanel }
          Spacer()
          Button(s("common.cancel")) { Task { await model.cancel() } }
            .buttonStyle(.bordered)
            .tint(ink)
            .controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 20)
      }
    }
  }

  /// The oval above in the coordinates of the preview, which also covers the safe-area insets.
  private static func drawnOval(_ geo: GeometryProxy) -> (oval: CGRect, preview: CGSize) {
    let insets = geo.safeAreaInsets
    let width = geo.size.width * 0.72
    let preview = CGSize(
      width: geo.size.width + insets.leading + insets.trailing, height: geo.size.height + insets.top + insets.bottom)
    let oval = CGRect(
      x: (preview.width - width) / 2, y: insets.top + geo.size.height * 0.27, width: width, height: width / 0.75)
    return (oval, preview)
  }

  /// Text and outlines over the camera: white on the picture, dark on the white screen-light surround.
  private var ink: Color { model.screenLight || model.flash ? Color.black : Color.white }
  private var matchedInk: Color { model.screenLight || model.flash ? Color(red: 0, green: 0.45, blue: 0.1) : Color.green }

  /// Each reading beside its fixed number, in one compact row under the message; a cell turns green when it matches.
  private var readoutPanel: some View {
    HStack(alignment: .top, spacing: 4) {
      ForEach(model.readout) { row in
        VStack(spacing: 2) {
          Text(s(row.id))
            .font(.caption2)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(.center)
            .frame(minHeight: 26, alignment: .top)
          Text(row.now).font(.headline).monospacedDigit()
          Text("\(s("hud.target")) \(row.target)")
            .font(.caption2).monospacedDigit()
            .lineLimit(2).minimumScaleFactor(0.7)
            .multilineTextAlignment(.center)
            .opacity(0.8)
          Image(systemName: row.matched ? "checkmark.circle.fill" : "circle").font(.caption)
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(row.matched ? matchedInk : ink)
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    .accessibilityIdentifier("capture.readout")
  }

  // MARK: cards

  @ViewBuilder private var card: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        cardContent
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(Color(.systemBackground))
  }

  /// Owner 2026-12-13 (ADR-024): «عند التصوير اشعار بوجوب اكمال الخمس تصويرات من نفس المكان». Advice only: no gate
  /// checks it.
  private var samePlaceNotice: some View {
    Label(s("five.same_place"), systemImage: "exclamationmark.triangle.fill")
      .font(.body.weight(.semibold))
      .foregroundStyle(Color.orange)
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
      .accessibilityIdentifier("capture.same_place")
  }

  private func title(_ key: String) -> some View {
    Text(s(key)).font(.largeTitle.bold())
  }

  private func primary(_ key: String, _ action: @escaping () async -> Void) -> some View {
    Button { Task { await action() } } label: { Text(s(key)).frame(maxWidth: .infinity, minHeight: 44) }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
  }

  private func secondary(_ key: String, _ action: @escaping () async -> Void) -> some View {
    Button { Task { await action() } } label: { Text(s(key)).frame(maxWidth: .infinity, minHeight: 44) }
      .buttonStyle(.bordered)
      .controlSize(.large)
  }

  @ViewBuilder private var cardContent: some View {
    switch model.flow.phase {
    case .tips:
      title("tips.title")
      Label(s("tips.glasses"), systemImage: "eyeglasses")
      Label(s("tips.no_smile"), systemImage: "face.smiling")
      Label(s("tips.light"), systemImage: "sun.max")
      if let five = model.five, !five.finished {
        Label(s("tips.five", ["target": five.target]), systemImage: "square.stack.3d.up")
          .accessibilityIdentifier("capture.five_tip")
        samePlaceNotice
      }
      Text(s("tips.auto")).foregroundStyle(.secondary)
      if model.depthAwaitsTerms {
        VStack(alignment: .leading, spacing: 8) {
          Text(s("terms.depth_update")).font(.footnote).foregroundStyle(.secondary)
          Button(s("terms.accept")) { Task { await model.acceptTerms() } }
            .buttonStyle(.bordered)
            .disabled(model.acceptingTerms)
            .accessibilityIdentifier("capture.depth_terms")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      if app.isSuperAdmin, app.depthConsented, model.experiments.contains(.depthFlash) {
        // ADR-029: the owner chooses between the depth capture and the close flash capture.
        VStack(alignment: .leading, spacing: 6) {
          Picker(s("exp.title"), selection: $model.experiment) {
            ForEach(model.experiments.filter(\.usesDepth)) { experiment in
              Text(s("exp.\(experiment.rawValue)")).tag(experiment)
            }
          }
          .pickerStyle(.menu)
          .accessibilityIdentifier("capture.experiment")
          Text(s("exp.note.\(model.experiment.rawValue)")).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      primary("tips.start") { model.start() }
      secondary("common.cancel") { await model.cancel() }
    case .help:
      title("help.title")
      Label(s("help.eye_level"), systemImage: "iphone")
      Label(s("help.light"), systemImage: "sun.max")
      Label(s("help.alone"), systemImage: "person")
      Label(s("tips.glasses"), systemImage: "eyeglasses")
      Label(s("tips.no_smile"), systemImage: "face.smiling")
      primary("help.again") { model.resume() }
      secondary("common.cancel") { await model.cancel() }
    case .permissionDenied:
      Text(s("camera.permission_denied")).font(.title3)
      primary("camera.open_settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) { _ = await UIApplication.shared.open(url) }
      }
      secondary("common.retry") { model.resume() }
      secondary("common.cancel") { await model.cancel() }
    case .interrupted:
      Text(s("camera.interrupted")).font(.title3)
      primary("camera.resume") { model.resume() }
      secondary("common.cancel") { await model.cancel() }
    case .cameraError(let code):
      Text(s(cameraErrorKey(code))).font(.title3)
      primary("common.retry") { model.resume() }
      secondary("common.cancel") { await model.cancel() }
    case .uploading(let done, let total, let offline):
      title("upload.title")
      ProgressView(value: total > 0 ? Double(done) / Double(total) : 0)
      Text(s("upload.progress", ["done": done, "total": total])).foregroundStyle(.secondary)
      if offline { Text(s("upload.offline")) }
      if model.canCaptureWithoutWaiting {
        Text(s(app.uploadContinues ? "upload.leave_note" : "upload.next_note")).foregroundStyle(.secondary)
        primary("check.next_now") { model.captureWithoutWaiting() }
      }
      secondary("capture.back_profile") { await model.cancel() }
    case .checking(let slow, let measuring):
      title("check.title")
      ProgressView()
      if measuring { Text(s("check.measuring")) }
      if slow { Text(s("check.slow")).foregroundStyle(.secondary) }
      if model.canCaptureWithoutWaiting {
        Text(s("check.next_note")).foregroundStyle(.secondary)
        primary("check.next_now") { model.captureWithoutWaiting() }
      }
      secondary("capture.back_profile") { app.closeCapture() }
    case .received:
      Text(s("received.body")).font(.title3)
      primary("capture.back_profile") { await model.finish() }
    case .done:
      title("done.title")
      Text(s("done.body"))
      primary("capture.back_profile") { await model.finish() }
    case .complete:
      Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(.green)
      if let five = model.five {
        if five.finished {
          title("complete.title")
          Text(s("complete.all_body", ["target": five.target]))
          primary("capture.back_profile") { await model.finish() }
        } else {
          Text(s("complete.progress", ["done": five.done, "target": five.target]))
            .font(.title2.bold())
            .accessibilityIdentifier("capture.five_progress")
          ProgressView(value: Double(five.done), total: Double(five.target))
          samePlaceNotice
          Label(s("complete.next_tip"), systemImage: "mappin.and.ellipse")
          primary("complete.next") { await model.nextCapture() }
          secondary("capture.back_profile") { await model.finish() }
        }
      } else {
        title("complete.title")
        Text(s("complete.body"))
        primary("capture.back_profile") { await model.finish() }
      }
    case .more(let reasons):
      title("more.title")
      Text(s(Messages.moreReasonKey(reasons.first)))
      primary("more.continue") { await model.continueCapture() }
      secondary("capture.back_profile") { await model.finish() }
    case .retake(let reasons):
      title("retake.title")
      ForEach(Array(Set(reasons.map(Messages.verdictReasonKey))).sorted(), id: \.self) { key in
        Label(s(key), systemImage: "exclamationmark.circle")
      }
      primary("retake.again") { await model.retake() }
      secondary("capture.back_profile") { await model.finish() }
    case .lost:
      Text(s("upload.lost")).font(.title3)
      primary("retake.again") { await model.retake() }
      secondary("capture.back_profile") { await model.finish() }
    case .failed(let code):
      Text(Messages.apiErrorKey(code: code, kind: nil).map { s($0) } ?? s("upload.rejected", ["code": code]))
        .font(.title3)
      primary("retake.again") { await model.retake() }
      secondary("capture.back_profile") { await model.finish() }
    case .guiding, .bursting:
      EmptyView()
    }
  }

  private func cameraErrorKey(_ code: CameraErrorCode) -> String {
    switch code {
    case .camera_unavailable: return "camera.unavailable"
    case .model_unavailable: return "camera.model_unavailable"
    case .effects_active: return "camera.effects_active"
    default: return "camera.internal"
    }
  }
}

/// The whole screen with the capture oval cut out of it (even-odd fill).
private struct ScreenLightSurround: Shape {
  let oval: CGRect

  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.addRect(rect.insetBy(dx: -400, dy: -400))
    path.addEllipse(in: oval)
    return path
  }
}

/// The screen-light experiment (ADR-027): full screen brightness while the camera runs, and the brightness the
/// person had before it, restored as soon as it ends.
@MainActor
/// ADR-031: the flash surface. Plain white everywhere; on a display with extended dynamic range the layer is
/// cleared to the brightest white the display offers (public Core Animation and Metal only). How much brighter that
/// is on a given phone is not measured here: the frames' own exposure readings show it.
struct FlashSurface: UIViewRepresentable {
  func makeUIView(context: Context) -> FlashSurfaceView { FlashSurfaceView() }
  func updateUIView(_ view: FlashSurfaceView, context: Context) { view.setNeedsLayout() }
}

final class FlashSurfaceView: UIView {
  #if !targetEnvironment(simulator)
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
  #endif

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .white
    isUserInteractionEnabled = false
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func layoutSubviews() {
    super.layoutSubviews()
    paint()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    paint()
  }

  private func paint() {
    #if !targetEnvironment(simulator)
      guard let screen = window?.screen, bounds.width > 0, let device, let queue,
        let metal = layer as? CAMetalLayer, let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
      else { return }
      let headroom = Double(max(1, screen.potentialEDRHeadroom))
      metal.device = device
      metal.pixelFormat = .rgba16Float
      metal.colorspace = space
      metal.wantsExtendedDynamicRangeContent = headroom > 1
      metal.isOpaque = true
      metal.drawableSize = CGSize(width: 16, height: 16)
      guard let drawable = metal.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
      let pass = MTLRenderPassDescriptor()
      pass.colorAttachments[0].texture = drawable.texture
      pass.colorAttachments[0].loadAction = .clear
      pass.colorAttachments[0].storeAction = .store
      pass.colorAttachments[0].clearColor = MTLClearColor(red: headroom, green: headroom, blue: headroom, alpha: 1)
      guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
      encoder.endEncoding()
      buffer.present(drawable)
      buffer.commit()
    #endif
  }
}

enum ScreenLight {
  private static var before: CGFloat?

  static func set(_ on: Bool) {
    if on {
      if before == nil { before = UIScreen.main.brightness }
      UIScreen.main.brightness = 1
    } else if let previous = before {
      UIScreen.main.brightness = previous
      before = nil
    }
  }
}
