//
//  ScreenLightTrialTests.swift
//  The owner's screen-light trial with the depth camera (owner 2026-12-22): who may start it, the fixed order of
//  the light, the wait before every burst, a step left only after its own burst is with the server, what ends it,
//  and the dictionary recorded inside the capture's camera descriptor.
//

import XCTest

@testable import FaceType_AI

private struct Refused: Error {}

/// Keeps the body of `POST /client/captures`, then refuses: nothing more is needed to read what would be sent.
private final class RecordingAPI: SpoolAPI, @unchecked Sendable {
  private let lock = NSLock()
  private var body: [String: Any]?
  var created: [String: Any]? {
    lock.lock()
    defer { lock.unlock() }
    return body
  }

  func createCapture(_ body: [String: Any], idempotencyKey: String) async throws -> CaptureCreated {
    lock.lock()
    self.body = body
    lock.unlock()
    throw Refused()
  }
  func renewFrameUpload(captureId: String, index: Int) async throws -> FrameUploadTarget { throw Refused() }
  func completeFrame(captureId: String, index: Int, meta: [String: Any]) async throws { throw Refused() }
  func finalizeCapture(captureId: String) async throws -> CaptureView { throw Refused() }
  func getCapture(captureId: String) async throws -> CaptureView { throw Refused() }
  func postAttempt(_ telemetry: [String: Any]) async throws {}
}

private final class EmptyCamera: SpoolCamera, @unchecked Sendable {
  func uploadFrame(id: String, url: String, headers: [String: String]) async throws -> Int { 0 }
  func deleteFrames(_ ids: [String]) {}
  func listSpool() throws -> [(id: String, createdAtMs: Double)] { [] }
  func frameMeta(id: String) -> [String: Any]? { nil }
}

final class ScreenLightTrialTests: XCTestCase {
  private let runId = "0f8fad5b-d9cb-469f-a165-70867728950e"

  private func begun(nowMs: Double = 0) throws -> ScreenLightTrial.State {
    try XCTUnwrap(ScreenLightTrial.begin(isSuperAdmin: true, depthCapture: true, nowMs: nowMs, runId: runId))
  }

  /// Takes the step in hand through its burst and its completed upload.
  private func complete(_ state: inout ScreenLightTrial.State, nowMs: Double) {
    let id = "capture-\(state.step)"
    state.burstEnqueued(clientCaptureId: id)
    XCTAssertTrue(state.uploadCompleted(clientCaptureId: id, nowMs: nowMs))
  }

  // MARK: who may start

  func testOnlyTheSuperAdminOnADepthCaptureMayStart() {
    XCTAssertNil(ScreenLightTrial.begin(isSuperAdmin: false, depthCapture: true, nowMs: 0))
    XCTAssertNil(ScreenLightTrial.begin(isSuperAdmin: true, depthCapture: false, nowMs: 0))
    XCTAssertNil(ScreenLightTrial.begin(isSuperAdmin: false, depthCapture: false, nowMs: 0))
    XCTAssertNil(ScreenLightTrial.begin(isSuperAdmin: true, depthCapture: true, nowMs: 0, runId: "not-a-uuid"))
    let state = ScreenLightTrial.begin(isSuperAdmin: true, depthCapture: true, nowMs: 0)
    XCTAssertEqual(state?.step, 1)
    XCTAssertEqual(state?.status, .running)
    XCTAssertNotNil(state.flatMap { UUID(uuidString: $0.runId) })
  }

  func testEachRunHasItsOwnId() {
    let a = ScreenLightTrial.begin(isSuperAdmin: true, depthCapture: true, nowMs: 0)
    let b = ScreenLightTrial.begin(isSuperAdmin: true, depthCapture: true, nowMs: 0)
    XCTAssertNotEqual(a?.runId, b?.runId)
  }

  // MARK: the order

  func testTheOrderIsOffOnOnOffOnOffOffOn() throws {
    XCTAssertEqual(ScreenLightTrial.order, [false, true, true, false, true, false, false, true])
    XCTAssertEqual(ScreenLightTrial.protocolVersion, 1)
    var state = try begun()
    var seen: [Bool] = []
    var steps: [Int] = []
    while state.isRunning {
      seen.append(state.lightOn)
      steps.append(state.step)
      XCTAssertEqual(state.lightOn, state.enabled)
      complete(&state, nowMs: 0)
    }
    XCTAssertEqual(seen, ScreenLightTrial.order)
    XCTAssertEqual(steps, Array(1...8))
    XCTAssertEqual(state.status, .finished)
    XCTAssertFalse(state.lightOn, "the light stays on after the last step")
  }

  // MARK: the wait before each burst

  func testNoBurstBeforeTheWaitIsOver() throws {
    let state = try begun(nowMs: 1_000)
    let end = 1_000 + ScreenLightTrial.settleMs
    XCTAssertFalse(state.canBurst(nowMs: 1_000, lightIsOn: false, gateExperiment: "depth"))
    XCTAssertFalse(state.canBurst(nowMs: end - 1, lightIsOn: false, gateExperiment: "depth"))
    XCTAssertTrue(state.canBurst(nowMs: end, lightIsOn: false, gateExperiment: "depth"))
  }

  func testEveryStepWaitsAgain() throws {
    var state = try begun(nowMs: 0)
    for _ in 1..<state.total {
      let now = state.settleUntilMs + 50_000
      complete(&state, nowMs: now)
      XCTAssertFalse(state.settled(nowMs: now), "step \(state.step) started without a wait")
      XCTAssertFalse(state.canBurst(nowMs: now, lightIsOn: state.enabled, gateExperiment: "depth"))
      XCTAssertTrue(state.canBurst(nowMs: now + ScreenLightTrial.settleMs, lightIsOn: state.enabled, gateExperiment: "depth"))
    }
  }

  func testARetryOrResumeStartsTheWaitAgain() throws {
    var state = try begun(nowMs: 0)
    let later = ScreenLightTrial.settleMs + 10
    XCTAssertTrue(state.settled(nowMs: later))
    state.resettle(nowMs: later)
    XCTAssertFalse(state.settled(nowMs: later))
    XCTAssertFalse(state.canBurst(nowMs: later + ScreenLightTrial.settleMs - 1, lightIsOn: false, gateExperiment: "depth"))
    XCTAssertTrue(state.canBurst(nowMs: later + ScreenLightTrial.settleMs, lightIsOn: false, gateExperiment: "depth"))
  }

  func testNoBurstWhileTheScreenLightIsNotWhatTheStepSays() throws {
    var state = try begun()
    let late = 1e9
    XCTAssertFalse(state.canBurst(nowMs: late, lightIsOn: true, gateExperiment: "depth"), "step 1 is taken without the light")
    complete(&state, nowMs: 0)
    XCTAssertEqual(state.step, 2)
    XCTAssertFalse(state.canBurst(nowMs: late, lightIsOn: false, gateExperiment: "depth"), "step 2 is taken with the light")
    XCTAssertTrue(state.canBurst(nowMs: late, lightIsOn: true, gateExperiment: "depth"))
  }

  func testNoBurstUnderAnythingButTheDepthGate() throws {
    let state = try begun()
    for label in [nil, "", "screen_light", "light_test", "none", "Depth"] as [String?] {
      XCTAssertFalse(state.canBurst(nowMs: 1e9, lightIsOn: false, gateExperiment: label), label ?? "nil")
    }
    XCTAssertTrue(ScreenLightTrial.isDepth(CaptureExperiment.depth.rawValue))
  }

  func testNoSecondBurstWhileTheFirstIsOnItsWay() throws {
    var state = try begun()
    state.burstEnqueued(clientCaptureId: "one")
    XCTAssertFalse(state.canBurst(nowMs: 1e9, lightIsOn: false, gateExperiment: "depth"))
    // The burst in the spool is the step's: a later id does not replace it, and the wait is not restarted.
    let until = state.settleUntilMs
    state.burstEnqueued(clientCaptureId: "two")
    state.resettle(nowMs: 1e9)
    XCTAssertEqual(state.uploadId, "one")
    XCTAssertEqual(state.settleUntilMs, until)
  }

  // MARK: a step is left only after its own completed upload

  func testNothingAdvancesWithoutTheStepsOwnUpload() throws {
    var state = try begun()
    XCTAssertFalse(state.uploadCompleted(clientCaptureId: "one", nowMs: 0), "no burst was taken")
    state.burstEnqueued(clientCaptureId: "")
    XCTAssertNil(state.uploadId)
    state.burstEnqueued(clientCaptureId: "one")
    XCTAssertFalse(state.uploadCompleted(clientCaptureId: "another", nowMs: 0))
    XCTAssertFalse(state.uploadCompleted(clientCaptureId: "", nowMs: 0))
    XCTAssertEqual(state.step, 1)
    XCTAssertTrue(state.uploadCompleted(clientCaptureId: "one", nowMs: 0))
    XCTAssertEqual(state.step, 2)
    XCTAssertNil(state.uploadId)
    XCTAssertFalse(state.uploadCompleted(clientCaptureId: "one", nowMs: 0), "the same upload counted twice")
    XCTAssertEqual(state.step, 2)
  }

  func testOnlyAFinalizedCaptureCountsAsUploaded() {
    for stage in SpoolStage.allCases {
      let expected: ScreenLightTrial.Upload
      switch stage {
      case .pending_create, .uploading, .finalizing: expected = .waiting
      case .checking, .received, .stored, .needs_more, .complete: expected = .completed
      case .needs_retake, .failed, .abandoned: expected = .failed
      }
      XCTAssertEqual(ScreenLightTrial.upload(stage), expected, stage.rawValue)
    }
  }

  // MARK: what ends it

  func testAStoppedTrialNeverGoesOn() throws {
    for reason in ScreenLightTrial.Stop.allCases {
      var state = try begun()
      complete(&state, nowMs: 0)
      state.burstEnqueued(clientCaptureId: "two")
      state.stop(reason)
      XCTAssertEqual(state.status, .stopped(reason))
      XCTAssertFalse(state.isRunning)
      XCTAssertFalse(state.lightOn, "the light stays on after a stop")
      XCTAssertNil(state.metadata)
      XCTAssertFalse(state.uploadCompleted(clientCaptureId: "two", nowMs: 0))
      XCTAssertFalse(state.canBurst(nowMs: 1e9, lightIsOn: true, gateExperiment: "depth"))
      XCTAssertEqual(state.step, 2, "it stays where it stopped")
      // A later reason does not rewrite the first one.
      state.stop(.cancelled)
      XCTAssertEqual(state.status, .stopped(reason))
    }
  }

  func testAFinishedTrialDoesNothingMore() throws {
    var state = try begun()
    while state.isRunning { complete(&state, nowMs: 0) }
    let finished = state
    state.stop(.cancelled)
    state.burstEnqueued(clientCaptureId: "nine")
    state.resettle(nowMs: 5)
    XCTAssertFalse(state.uploadCompleted(clientCaptureId: "nine", nowMs: 0))
    XCTAssertEqual(state, finished)
    XCTAssertEqual(state.step, 8)
    XCTAssertNil(state.metadata)
    XCTAssertFalse(state.canBurst(nowMs: 1e9, lightIsOn: true, gateExperiment: "depth"))
  }

  // MARK: the metadata

  func testTheMetadataOfEveryStep() throws {
    var state = try begun()
    for (index, light) in ScreenLightTrial.order.enumerated() {
      let meta = try XCTUnwrap(state.metadata)
      XCTAssertEqual(Set(meta.keys), ["run_id", "step", "enabled", "protocol_version"])
      XCTAssertEqual(meta["run_id"], .string(runId))
      XCTAssertEqual(meta["step"], .number(Double(index + 1)))
      XCTAssertEqual(meta["enabled"], .bool(light))
      XCTAssertEqual(meta["protocol_version"], .number(1))
      complete(&state, nowMs: 0)
    }
  }

  func testOnlyDepthFramesAreAccepted() {
    let good: [String: Any] = ["experiment": "depth", "depth": ["data": "AAAA", "unit": "mm_u16_le"]]
    XCTAssertTrue(ScreenLightTrial.framesAreDepth([good, good]))
    XCTAssertFalse(ScreenLightTrial.framesAreDepth([]), "no frames")
    XCTAssertFalse(ScreenLightTrial.framesAreDepth([good, nil]), "a frame without readable metadata")
    XCTAssertFalse(ScreenLightTrial.framesAreDepth([good, ["experiment": "depth"]]), "a plain photo frame")
    XCTAssertFalse(ScreenLightTrial.framesAreDepth([["depth": ["data": "AAAA"]]]), "no experiment label")
    XCTAssertFalse(
      ScreenLightTrial.framesAreDepth([["experiment": "screen_light", "depth": ["data": "AAAA"]]]), "another gate")
    XCTAssertFalse(ScreenLightTrial.framesAreDepth([["experiment": "depth", "depth": ["data": ""]]]), "an empty map")
    XCTAssertFalse(ScreenLightTrial.framesAreDepth([["experiment": "depth", "depth": ["unit": "mm_u16_le"]]]), "no map")
    XCTAssertFalse(ScreenLightTrial.framesAreDepth([["experiment": "depth", "depth": NSNull()]]), "a null depth")
  }

  /// The dictionary goes to the server nested inside the camera descriptor of `POST /client/captures`, beside the
  /// keys that were there before, with whole numbers and a real boolean.
  func testTheCreateBodyCarriesTheTrialInsideTheCameraDescriptor() async throws {
    var state = try begun()
    complete(&state, nowMs: 0)
    complete(&state, nowMs: 0)
    let meta = try XCTUnwrap(state.metadata)
    let name = "trial-test-\(UUID().uuidString).json"
    let manifestFile = ProtectedFile(name: name)
    addTeardownBlock { manifestFile.remove() }
    let queueFile = ProtectedFile(name: "q-" + name)
    addTeardownBlock { queueFile.remove() }
    let api = RecordingAPI()
    let runner = SpoolRunner(
      api: api, camera: EmptyCamera(), manifestFile: manifestFile, queue: AttemptQueue(file: queueFile),
      gateHash: "standard", protocolVersion: "capture-spec-v2", protectedData: { true })
    await runner.bindAccount("a")
    let frame = BurstFrameRecord(id: "frame-0", width: 1, height: 1, sha256: String(repeating: "a", count: 64), bytes: 1)
    let manifest = try await runner.enqueue(
      frames: [frame], attempt: 1, device: ["platform": .string("ios")],
      camera: ["gate_source": .string("bundled"), ScreenLightTrial.metadataKey: .object(meta)],
      telemetry: nil, gateHash: "depth-gate")
    // The spool keeps it as it was given, so the step can be checked against its own capture later.
    XCTAssertEqual(manifest.camera[ScreenLightTrial.metadataKey], .object(meta))
    _ = await runner.runOnce()

    let body = try XCTUnwrap(api.created)
    XCTAssertEqual(
      Set(body.keys), ["client_capture_id", "protocol_version", "gate_config_hash", "device", "camera", "frames", "attempt"])
    XCTAssertEqual(body["gate_config_hash"] as? String, "depth-gate")
    let camera = try XCTUnwrap(body["camera"] as? [String: Any])
    XCTAssertEqual(camera["gate_source"] as? String, "bundled")
    let trial = try XCTUnwrap(camera["screen_light_trial"] as? [String: Any])
    XCTAssertEqual(Set(trial.keys), ["run_id", "step", "enabled", "protocol_version"])
    let text = try XCTUnwrap(
      String(data: JSONSerialization.data(withJSONObject: trial, options: [.sortedKeys]), encoding: .utf8))
    XCTAssertEqual(text, #"{"enabled":true,"protocol_version":1,"run_id":"\#(runId)","step":3}"#)
  }

  func testAnOrdinaryCaptureCarriesNoTrial() async throws {
    let name = "trial-test-\(UUID().uuidString).json"
    let manifestFile = ProtectedFile(name: name)
    addTeardownBlock { manifestFile.remove() }
    let queueFile = ProtectedFile(name: "q-" + name)
    addTeardownBlock { queueFile.remove() }
    let api = RecordingAPI()
    let runner = SpoolRunner(
      api: api, camera: EmptyCamera(), manifestFile: manifestFile, queue: AttemptQueue(file: queueFile),
      gateHash: "standard", protocolVersion: "capture-spec-v2", protectedData: { true })
    await runner.bindAccount("a")
    let frame = BurstFrameRecord(id: "frame-0", width: 1, height: 1, sha256: String(repeating: "a", count: 64), bytes: 1)
    _ = try await runner.enqueue(
      frames: [frame], attempt: 1, device: [:], camera: ["gate_source": .string("bundled")], telemetry: nil)
    _ = await runner.runOnce()
    let camera = try XCTUnwrap(api.created?["camera"] as? [String: Any])
    XCTAssertNil(camera["screen_light_trial"])
  }

  // MARK: the words

  func testTheTrialStringsExistInBothLanguagesAndFillTheirNumbers() {
    var keys = ["trial.start", "trial.note", "trial.progress", "trial.light_on", "trial.light_off", "trial.settling",
                "trial.stop", "trial.finished_title", "trial.finished_body", "trial.stopped_title", "trial.stopped_at",
                "trial.no_restart"]
    keys += ScreenLightTrial.Stop.allCases.map { "trial.stop.\($0.rawValue)" }
    for key in keys {
      for lang in [Lang.ar, .en] {
        XCTAssertNotEqual(L10n.s(key, language: lang), key, "missing \(lang) string for \(key)")
      }
    }
    for lang in [Lang.ar, .en] {
      let text = L10n.s("trial.progress", ["step": 3, "total": 8], language: lang)
      XCTAssertTrue(text.contains("3") && text.contains("8") && !text.contains("{"), text)
    }
  }
}
