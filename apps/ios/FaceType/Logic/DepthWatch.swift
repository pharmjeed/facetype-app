//
//  DepthWatch.swift
//  ADR-038: when the front depth camera does not serve this phone, the capture goes on with the ordinary front camera.
//  Two signs: a face is seen but no depth reading comes with it, or no face was ever seen since the camera opened.
//  A missing reading without a face says nothing (an object held too close gives none), so it no longer counts.
//

import Foundation

struct DepthWatch: Equatable {
  /// Neither time is measured: safeguards so nobody is left unable to capture.
  static let depthPatienceMs: Double = 8_000
  static let facePatienceMs: Double = 10_000
  /// Readings further apart than this are not one wait (the app was in the background, the camera restarted).
  static let gapMs: Double = 1_000

  private(set) var depthSeen = false
  private(set) var faceSeen = false
  private var lastMs: Double?
  private var noDepthSinceMs: Double?
  private var noFaceSinceMs: Double?

  /// True when the ordinary camera should take over.
  mutating func observe(face: Bool, depth: Bool, nowMs: Double) -> Bool {
    if let lastMs, nowMs - lastMs > Self.gapMs { restart() }
    lastMs = nowMs
    if depth { depthSeen = true }
    guard face else {
      noDepthSinceMs = nil
      if faceSeen { return false }
      let since = noFaceSinceMs ?? nowMs
      noFaceSinceMs = since
      return nowMs - since >= Self.facePatienceMs
    }
    faceSeen = true
    noFaceSinceMs = nil
    if depth {
      noDepthSinceMs = nil
      return false
    }
    let since = noDepthSinceMs ?? nowMs
    noDepthSinceMs = since
    return nowMs - since >= Self.depthPatienceMs
  }

  /// The waits start again; what was seen stays seen.
  mutating func restart() {
    lastMs = nil
    noDepthSinceMs = nil
    noFaceSinceMs = nil
  }
}

/// ADR-038: for how many seconds each condition kept the capture from starting, so an attempt that ended before the
/// first frame still says why. Keys are the camera's own reason names (Telemetry.wireReasons).
struct BlockedSeconds: Equatable {
  private(set) var counts: [String: Int] = [:]
  private var lastMs: Double?

  static func reason(_ check: GuidanceCheck) -> String {
    switch check {
    case .oneFace: return "oneFace"
    case .distance, .size: return "distanceOrSize"
    case .centred: return "centred"
    case .facing: return "facing"
    case .light: return "light"
    }
  }

  mutating func observe(_ failing: GuidanceCheck?, nowMs: Double) {
    if let lastMs, nowMs - lastMs < 1_000 { return }
    lastMs = nowMs
    if let failing { counts[Self.reason(failing), default: 0] += 1 }
  }
}
