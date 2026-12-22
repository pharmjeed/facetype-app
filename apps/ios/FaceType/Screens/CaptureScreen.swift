//
//  CaptureScreen.swift
//  Screen 4 — capture (port of apps/mobile/src/client/screens/CaptureScreen.tsx): tips → camera with the oval
//  and one live message at a time → the burst starts by itself once guidance is ready (no shutter) → upload →
//  the server's check and measurement → its verdict. The only instruction about the face itself is «بدون ابتسامة».
//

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
  private var levelOpen: Bool { experiment == .lightTest || experiment == .depth }
  /// The screen is the light source while the camera runs in the screen-light experiment.
  /// In the owner's screen-light trial the light follows the step in hand, through its upload too, so it changes
  /// between steps only and never flashes.
  var screenLight: Bool {
    if let trial {
      return trial.lightOn && (flow.phase.isCamera || flow.phase.name == "uploading" || flow.phase.name == "checking")
    }
    return (experiment == .screenLight || experiment == .screenTurn) && flow.phase.isCamera
  }
  /// The owner's screen-light trial with the depth camera (ScreenLightTrial.swift); nil for every ordinary capture.
  @Published private(set) var trial: ScreenLightTrial.State?
  /// What the screen light really is now, as the view last applied it.
  private var lightIsOn = false
  private var sceneActive = true
  /// The wait before a burst is on: the frames seen during it are dropped.
  private var settling = false
  private var trialAdvancing = false
  private var leaving = false
  /// The five captures (ADR-020): the server's complete count when this screen opened, and how many completed here.
  private let completeBaseline: Int
  @Published private(set) var completedHere = 0
  /// ADR-026: the fetch of the capture settings in force, started when this screen opens; the camera starts after it.
  private var settingsTask: Task<Void, Never>?

  var five: FiveCaptures.Progress? {
    FiveCaptures.progress(app?.state.me?.captures, baseline: completeBaseline, completedHere: completedHere)
  }

  init(app: AppModel) {
    self.app = app
    // ADR-028: depth is the capture on a phone with a front depth camera; nothing to choose.
    let chosen = app.camera.defaultExperiment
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

  var view: GuidanceView? { gate.map { Guidance.view(guidance, $0) } }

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
    if trial?.isRunning == true, !gateIsDepth { return stopTrial(.depth_unavailable) }
    send(.start(nowMs: Self.nowMs()))
    guidance = GuidanceState(nowMs: Self.nowMs())
    startTicker()
    guard trial?.isRunning == true else { return }
    resettle()
    // The step came while the app was away: nothing is taken until the person says so.
    if !sceneActive { send(.cameraError(.camera_interrupted)) }
  }

  func resume() {
    send(.resume(nowMs: Self.nowMs()))
    guidance = Guidance.rearm(guidance)
    if trial?.isRunning == true { resettle() }
  }

  // MARK: the owner's screen-light trial

  private var gateIsDepth: Bool {
    ScreenLightTrial.isDepth(app?.camera.gate?.config.labels[FaceTypeClientCameraController.experimentLabel])
  }

  /// Offered on the tips card to the super admin only, and only where the capture is the depth capture.
  var canOfferTrial: Bool {
    guard let app, trial == nil, DemoScreen.requested == nil else { return false }
    return app.isSuperAdmin && experiment == .depth && gateIsDepth
  }

  /// The owner's own press on the tips card; nothing else starts a run.
  func startTrial() {
    guard let app, trial == nil, flow.phase == .tips, DemoScreen.requested == nil,
      let begun = ScreenLightTrial.begin(
        isSuperAdmin: app.isSuperAdmin, depthCapture: experiment == .depth && gateIsDepth, nowMs: Self.nowMs())
    else { return }
    trial = begun
    start()
  }

  /// The wait before a burst starts again, and every frame seen so far is dropped.
  private func resettle() {
    trial?.resettle(nowMs: Self.nowMs())
    settling = true
    guidance = GuidanceState(nowMs: Self.nowMs())
  }

  private func stopTrial(_ reason: ScreenLightTrial.Stop) {
    guard trial?.isRunning == true else { return }
    trial?.stop(reason)
    ticker?.cancel()
    if burstTask != nil, let app { Task { await app.camera.cancelBurst() } }
  }

  /// The view applied the screen light: a change of it starts the wait again.
  func screenLightChanged(_ on: Bool) {
    guard on != lightIsOn else { return }
    lightIsOn = on
    if trial?.isRunning == true, flow.phase.isCamera { resettle() }
  }

  /// Leaving the app (or any interruption of the scene) pauses the trial on the «توقّفت الكاميرا» card; only the
  /// person's own press goes on with the same step.
  func sceneChanged(active: Bool) {
    sceneActive = active
    if !active, trial?.isRunning == true, flow.phase.isCamera { send(.cameraError(.camera_interrupted)) }
  }

  private func trialUpload(_ outcome: SpoolOutcome) {
    guard let running = trial, running.isRunning, !trialAdvancing, let id = running.uploadId,
      let m = outcome.manifest, m.clientCaptureId == id
    else { return }
    guard let meta = running.metadata, m.camera[ScreenLightTrial.metadataKey] == JSONValue.object(meta) else {
      return stopTrial(.metadata_invalid)
    }
    switch ScreenLightTrial.upload(m.stage) {
    case .waiting:
      return
    case .failed:
      stopTrial(m.stage == .needs_retake ? .retake : .upload_failed)
    case .completed:
      trialAdvancing = true
      Task { [weak self] in
        guard let self, let app = self.app else { return }
        // Still being checked: the capture stays with the server. A verdict already here is acknowledged.
        var left = true
        if m.stage == .checking { left = await app.park() } else { await app.acknowledge() }
        self.trialAdvancing = false
        // Not set aside (its verdict came meanwhile): the next spool status decides.
        if left { self.advanceTrial(id) }
      }
    }
  }

  private func advanceTrial(_ id: String) {
    guard trial?.uploadCompleted(clientCaptureId: id, nowMs: Self.nowMs()) == true else { return }
    enqueued = false
    enqueueFailed = false
    flow = CaptureFlowState(nowMs: Self.nowMs())
    guard trial?.isRunning == true else {
      ticker?.cancel()  // all eight are with the server
      return
    }
    startNow()
  }

  /// The one button of the trial's last card.
  func leaveTrial() async {
    guard !leaving else { return }
    leaving = true
    if flow.phase.isAfterCamera { await finish() } else { await cancel() }
  }

  var trialLine: String? {
    guard let trial else { return nil }
    return s("trial.progress", ["step": trial.step, "total": trial.total]) + " · "
      + s(trial.enabled ? "trial.light_on" : "trial.light_off")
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

  /// ADR-028: when the depth camera cannot run on this phone (no usable format, or no depth arriving), this
  /// capture goes on as a plain photo capture: the error card's «إعادة المحاولة» restarts the camera without depth.
  private var depthWaitStartedMs: Double?
  /// How long frames may arrive without any depth reading before the plain capture takes over (my choice of 8 s:
  /// a safeguard so nobody is left unable to capture, not a measured value).
  static let depthPatienceMs: Double = 8_000

  private func leaveDepth(_ code: CameraErrorCode) {
    if trial != nil {
      // The trial is depth captures only: it ends here, and no plain photo capture takes its place.
      depthWaitStartedMs = nil
      return stopTrial(.depth_unavailable)
    }
    experiment = .none
    depthWaitStartedMs = nil
    send(.cameraError(code))
  }

  func onMeasure(_ m: FrameMeasure) {
    if let trial, !trial.isRunning { return }
    if experiment == .depth, flow.phase.isCamera {
      if m.depthCm != nil {
        depthWaitStartedMs = nil
      } else if let since = depthWaitStartedMs {
        if Self.nowMs() - since >= Self.depthPatienceMs { return leaveDepth(.camera_unavailable) }
      } else {
        depthWaitStartedMs = Self.nowMs()
      }
    }
    guard let gate, flow.phase.isCamera else { return }
    if let running = trial, case .guiding = flow.phase, burstTask == nil {
      if !gateIsDepth { return stopTrial(.depth_unavailable) }
      // The light is not yet what this step says: the wait starts when it is.
      if lightIsOn != running.enabled { return resettle() }
      if !running.settled(nowMs: Self.nowMs()) { return }
      if settling {
        // The wait is over: guidance starts from this frame, with nothing kept from before.
        settling = false
        guidance = GuidanceState(nowMs: Self.nowMs())
      }
    }
    guidance = Guidance.step(guidance, m, gate)
    if case .guiding = flow.phase, burstTask == nil, Guidance.view(guidance, gate).ready { beginBurst() }
  }

  func onProgress(accepted: Int, topRejectReason: String?) {
    send(.burstProgress(accepted: accepted, topRejectReason: topRejectReason))
  }

  func onError(_ code: String) {
    if let trial, !trial.isRunning { return }
    let parsed = CameraErrorCode(rawValue: code) ?? .internal
    if experiment == .depth, parsed == .camera_unavailable || parsed == .internal { return leaveDepth(parsed) }
    send(.cameraError(parsed))
  }

  private func beginBurst() {
    guard let app else { return }
    if let trial,
      !trial.canBurst(
        nowMs: Self.nowMs(), lightIsOn: lightIsOn,
        gateExperiment: app.camera.gate?.config.labels[FaceTypeClientCameraController.experimentLabel])
    {
      return
    }
    send(.burstStarted)
    burstTask = Task { [weak self] in
      do {
        let out = try await app.camera.startBurst()
        await self?.handle(out)
      } catch {
        self?.send(.burstFailed(nowMs: Self.nowMs()))
        if self?.trial?.isRunning == true { self?.resettle() }
      }
      self?.burstTask = nil
    }
  }

  private func handle(_ out: BurstOutcome) async {
    guard let app else { return }
    if let trial, !(trial.isRunning && flow.phase.name == "bursting") {
      // The trial stopped or was interrupted while this burst ran: its frames are not sent.
      app.deleteFrames(out.frames.map(\.id))
      return
    }
    let result = BurstResult(status: out.status, frames: out.frames, topRejectReason: out.topRejectReason)
    let disposition = CaptureFlow.burstDisposition(result)
    if !disposition.discard.isEmpty { app.deleteFrames(disposition.discard) }
    send(.burstResult(result, nowMs: Self.nowMs()))
    guard !disposition.keep.isEmpty else {
      guidance = Guidance.rearm(guidance)
      if trial?.isRunning == true { resettle() }
      return
    }
    var trialMeta: [String: JSONValue]?
    if trial != nil {
      // Every frame must be a depth frame taken with the light this step says; otherwise nothing is sent.
      let ids = disposition.keep.map(\.id)
      let camera = app.camera
      let depthFrames = await Task.detached { ScreenLightTrial.framesAreDepth(ids.map { camera.frameMeta(id: $0) }) }
        .value
      guard let running = trial, running.isRunning, let meta = running.metadata, depthFrames,
        lightIsOn == running.enabled
      else {
        app.deleteFrames(ids)
        return stopTrial(.metadata_invalid)
      }
      trialMeta = meta
    }
    let pending = PendingAttempt.make(
      startedAtMs: flow.sessionStartedAtMs, nowMs: Self.nowMs(), attempts: flow.attempts,
      reasonCounts: flow.reasonCounts, device: app.device())
    do {
      let id = try await app.enqueue(
        frames: disposition.keep, attempts: flow.attempts, telemetry: pending, screenLightTrial: trialMeta)
      enqueued = true
      send(.enqueued)
      if trial != nil {
        trial?.burstEnqueued(clientCaptureId: id)
        trialUpload(app.spool)
      }
    } catch {
      enqueueFailed = true
      if trial != nil {
        app.deleteFrames(disposition.keep.map(\.id))
        stopTrial(.enqueue_failed)
      }
    }
  }

  func spoolChanged(_ outcome: SpoolOutcome) {
    let before = flow.phase
    send(.spoolStatus(outcome, nowMs: Self.nowMs()))
    if flow.phase == .complete, before != .complete {
      completedHere += 1
      Task { [weak self] in await self?.app?.refreshMe() }
    }
    trialUpload(outcome)
  }

  // MARK: actions

  func cancel() async {
    guard let app else { return }
    if trial != nil {
      leaving = true
      trial?.stop(.cancelled)
    }
    ticker?.cancel()
    if burstTask != nil { await app.camera.cancelBurst() }
    if !enqueued, !flow.kept.isEmpty { app.deleteFrames(flow.kept.map(\.id)) }
    if flow.phase != .tips, !flow.phase.isAfterCamera {
      let outcome: AttemptOutcome =
        flow.phase == .permissionDenied ? .permission_denied : (flow.helpShown ? .timed_out : .cancelled)
      let pending = PendingAttempt.make(
        startedAtMs: flow.sessionStartedAtMs, nowMs: Self.nowMs(), attempts: flow.attempts,
        reasonCounts: flow.reasonCounts, device: app.device())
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
    guard trial == nil else { return }
    await app?.acknowledge()
    enqueued = false
    enqueueFailed = false
    send(.retake)
  }

  func continueCapture() async {
    guard trial == nil else { return }
    await app?.acknowledge()
    enqueued = false
    send(.continueCapture(nowMs: Self.nowMs()))
    guidance = GuidanceState(nowMs: Self.nowMs())
  }

  /// The server has every frame and is still checking: leave that capture with it and take the next one now
  /// (owner 2026-12-20). If its verdict arrived meanwhile the screen shows it instead.
  var canCaptureWithoutWaiting: Bool { app?.spool.manifest?.stage == .checking }

  func captureWithoutWaiting() async {
    guard trial == nil, let app, await app.park() else { return }
    enqueued = false
    enqueueFailed = false
    flow = CaptureFlowState(nowMs: Self.nowMs())
    start()
  }

  /// The next of the five captures: a fresh capture, straight to the camera (the tips were read once).
  func nextCapture() async {
    guard trial == nil else { return }
    await app?.acknowledge()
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

  var liveMessage: String {
    let current = view?.message ?? .camera_starting
    if trial?.isRunning == true, settling, case .guiding = flow.phase { return s("trial.settling") }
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
    if experiment == .depth { cheek = ReadoutRow(id: cheek.id, now: cheek.now, target: "—", matched: true) }
    var rows = [
      row("hud.distance", v.distanceCm, distance[0], distance[1], 0),
      row("hud.yaw", v.yaw, -pose, pose, 0),
      row("hud.pitch", v.pitch, -pose, pose, 0),
      row("hud.roll", v.roll, -roll, roll, 0),
      light,
      cheek,
    ]
    if experiment == .depth {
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
      if model.flow.phase.isCamera, model.trial?.isRunning != false {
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
      model.sceneChanged(active: phase == .active)
      applyLight(model.screenLight && phase == .active)
    }
    .onChange(of: model.screenLight) { on in applyLight(on && scenePhase == .active) }
    .onDisappear { applyLight(false) }
    .task { _ = await app.loadCapabilities() }
  }

  /// Sets the screen light and tells the model what it really is now.
  private func applyLight(_ on: Bool) {
    ScreenLight.set(on)
    model.screenLightChanged(ScreenLight.isOn)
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
        // The guidance sits at the top, right under the front camera (owner 2026-12-04): reading it keeps the eyes
        // and the head near the lens instead of looking down. The oval sits below it.
        let width = geo.size.width * 0.72
        Ellipse()
          .stroke(model.view?.message == .hold_still ? Color.green : ink, lineWidth: 4)
          .frame(width: width, height: width / 0.75)
          .padding(.top, geo.size.height * 0.27)
          .accessibilityHidden(true)
        VStack(spacing: 8) {
          VStack(spacing: 6) {
            Text(model.liveMessage)
              .font(.title3.bold())
              .foregroundStyle(ink)
              .multilineTextAlignment(.center)
            if let sub = model.subMessage {
              Text(sub).font(.footnote).foregroundStyle(ink.opacity(0.85)).multilineTextAlignment(.center)
            }
            ProgressView(value: model.progress).tint(.green)
            if let line = model.trialLine {
              Text(line).font(.footnote.bold()).foregroundStyle(ink).multilineTextAlignment(.center)
                .accessibilityIdentifier("capture.trial_progress")
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .frame(maxWidth: .infinity)
          .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
          if !model.readout.isEmpty { readoutPanel }
          Spacer()
          Button(s(model.trial == nil ? "common.cancel" : "trial.stop")) { Task { await model.cancel() } }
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

  /// Text and outlines over the camera: white on the picture, dark on the white screen-light surround.
  private var ink: Color { model.screenLight ? Color.black : Color.white }
  private var matchedInk: Color { model.screenLight ? Color(red: 0, green: 0.45, blue: 0.1) : Color.green }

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
            .lineLimit(1).minimumScaleFactor(0.7)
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
        if let trial = model.trial, !trial.isRunning {
          trialEnd(trial)
        } else {
          if let line = model.trialLine {
            Label(line, systemImage: "light.max").font(.body.weight(.semibold))
              .accessibilityIdentifier("capture.trial_progress")
          }
          cardContent
        }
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

  /// The last card of the owner's screen-light trial: all eight taken, or where and why it stopped. It never
  /// starts again by itself; a new run is his own press on the tips card.
  @ViewBuilder private func trialEnd(_ trial: ScreenLightTrial.State) -> some View {
    if case .stopped(let reason) = trial.status {
      title("trial.stopped_title")
      Label(s("trial.stop.\(reason.rawValue)"), systemImage: "exclamationmark.circle")
      Text(s("trial.stopped_at", ["step": trial.step, "total": trial.total]))
      Text(s("trial.no_restart")).foregroundStyle(.secondary)
    } else {
      Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(.green)
      title("trial.finished_title")
      Text(s("trial.finished_body", ["total": trial.total]))
    }
    primary("capture.back_profile") { await model.leaveTrial() }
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
      primary("tips.start") { model.start() }
      if model.canOfferTrial {
        // The owner's screen-light trial: his own press only, never offered to anybody else.
        Text(s("trial.note", ["total": ScreenLightTrial.order.count])).font(.footnote).foregroundStyle(.secondary)
        secondary("trial.start") { model.startTrial() }
          .accessibilityIdentifier("capture.trial_start")
      }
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
      secondary("capture.back_profile") { await model.cancel() }
    case .checking(let slow, let measuring):
      title("check.title")
      ProgressView()
      if measuring { Text(s("check.measuring")) }
      if slow { Text(s("check.slow")).foregroundStyle(.secondary) }
      if model.canCaptureWithoutWaiting {
        Text(s("check.next_note")).foregroundStyle(.secondary)
        primary("check.next_now") { await model.captureWithoutWaiting() }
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
enum ScreenLight {
  private static var before: CGFloat?
  /// The screen is at full brightness for the capture now.
  static var isOn: Bool { before != nil }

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
