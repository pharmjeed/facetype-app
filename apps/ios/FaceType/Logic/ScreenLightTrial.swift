//
//  ScreenLightTrial.swift
//  The owner's screen-light trial with the depth camera (super admin only, his own explicit start): eight separate
//  depth captures taken one after another, the screen light off or on by itself in a fixed order. Pure rules,
//  no side effect: who may start, which step has the light, when a burst may start, and that a step is left only
//  after its own burst is wholly with the server. The capture screen applies them (CaptureScreen.swift).
//

import Foundation

enum ScreenLightTrial {
  /// `protocol_version` of the trial's metadata; it changes whenever the order or the rules below change.
  static let protocolVersion = 1
  /// Screen light per step, steps 1…8 (owner 2026-12-22: OFF ON ON OFF ON OFF OFF ON).
  static let order: [Bool] = [false, true, true, false, true, false, false, true]
  /// The key of the trial's dictionary inside the capture's camera descriptor.
  static let metadataKey = "screen_light_trial"
  /// How long the camera runs untouched before each burst, counted again from every change of the light, every
  /// retry and every resume (my choice of 3 s: a safeguard so exposure and depth are not taken in the middle of a
  /// change, not a measured value).
  static let settleMs: Double = 3_000

  enum Stop: String, Equatable, CaseIterable {
    case cancelled, depth_unavailable, metadata_invalid, enqueue_failed, upload_failed, retake
  }

  enum Status: Equatable {
    case running
    case finished
    case stopped(Stop)
  }

  /// What the spool's stage says about the burst of the step in hand.
  enum Upload: Equatable { case waiting, completed, failed }

  struct State: Equatable {
    let runId: String
    private(set) var step = 1
    private(set) var status: Status = .running
    private(set) var settleUntilMs: Double
    /// The client capture id of this step's burst once it is in the spool; nil while the step is still to be taken.
    private(set) var uploadId: String?

    fileprivate init(runId: String, nowMs: Double) {
      self.runId = runId
      settleUntilMs = nowMs + ScreenLightTrial.settleMs
    }

    var isRunning: Bool { status == .running }
    var total: Int { ScreenLightTrial.order.count }
    /// Whether this step is taken with the screen light.
    var enabled: Bool { ScreenLightTrial.order.indices.contains(step - 1) && ScreenLightTrial.order[step - 1] }
    /// The light follows the step for as long as the trial runs, so it changes at a step's end only.
    var lightOn: Bool { isRunning && enabled }

    func settled(nowMs: Double) -> Bool { nowMs >= settleUntilMs }

    /// Start the wait again; the frames seen before it are the caller's to drop.
    mutating func resettle(nowMs: Double) {
      guard isRunning, uploadId == nil else { return }
      settleUntilMs = nowMs + ScreenLightTrial.settleMs
    }

    /// A burst may start only in a running step that has no burst yet, after the wait, with the screen light
    /// really in the state the step says, and under the depth gate (never the plain photo capture).
    func canBurst(nowMs: Double, lightIsOn: Bool, gateExperiment: String?) -> Bool {
      isRunning && uploadId == nil && settled(nowMs: nowMs) && lightIsOn == enabled
        && ScreenLightTrial.isDepth(gateExperiment)
    }

    /// The dictionary recorded with this step's capture; nil once the trial is not running.
    var metadata: [String: JSONValue]? {
      guard isRunning, (1...total).contains(step) else { return nil }
      return [
        "run_id": .string(runId), "step": .number(Double(step)), "enabled": .bool(enabled),
        "protocol_version": .number(Double(ScreenLightTrial.protocolVersion)),
      ]
    }

    mutating func burstEnqueued(clientCaptureId: String) {
      guard isRunning, uploadId == nil, !clientCaptureId.isEmpty else { return }
      uploadId = clientCaptureId
    }

    /// The burst of this step is wholly with the server: the next step, or the end after the eighth. False (and
    /// nothing changes) for any other capture, a step with no burst, or a trial that is not running.
    mutating func uploadCompleted(clientCaptureId: String, nowMs: Double) -> Bool {
      guard isRunning, let uploadId, uploadId == clientCaptureId else { return false }
      self.uploadId = nil
      if step >= total {
        status = .finished
      } else {
        step += 1
        settleUntilMs = nowMs + ScreenLightTrial.settleMs
      }
      return true
    }

    /// Ends a running trial for good; a finished or stopped one is left as it is. Nothing starts it again.
    mutating func stop(_ reason: Stop) {
      guard isRunning else { return }
      status = .stopped(reason)
    }
  }

  /// A new run, only for the super admin and only where the capture in force is the depth capture.
  static func begin(isSuperAdmin: Bool, depthCapture: Bool, nowMs: Double,
                    runId: String = UUID().uuidString.lowercased()) -> State? {
    guard isSuperAdmin, depthCapture, UUID(uuidString: runId) != nil else { return nil }
    return State(runId: runId, nowMs: nowMs)
  }

  /// The gate's experiment label is the depth one.
  static func isDepth(_ gateExperiment: String?) -> Bool { gateExperiment == "depth" }

  /// Every frame of the burst was taken under the depth gate and carries its own depth map.
  static func framesAreDepth(_ metas: [[String: Any]?]) -> Bool {
    !metas.isEmpty
      && metas.allSatisfy { meta in
        guard let meta, isDepth(meta["experiment"] as? String), let depth = meta["depth"] as? [String: Any],
          let data = depth["data"] as? String
        else { return false }
        return !data.isEmpty
      }
  }

  /// A step is left only once every frame is uploaded and completed and the server took the finalize: `checking`
  /// or one of its verdicts that keep the capture. A refused, failed or lost capture ends the trial.
  static func upload(_ stage: SpoolStage) -> Upload {
    switch stage {
    case .pending_create, .uploading, .finalizing: return .waiting
    case .checking, .received, .stored, .needs_more, .complete: return .completed
    case .needs_retake, .failed, .abandoned: return .failed
    }
  }
}
