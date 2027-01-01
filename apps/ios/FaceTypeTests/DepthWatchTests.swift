//
//  DepthWatchTests.swift
//  ADR-038: a phone whose depth camera does not serve the capture goes on with the ordinary front camera, and an
//  attempt that never started says which condition held it.
//

import XCTest

@testable import FaceType_AI

final class DepthWatchTests: XCTestCase {
  /// The first time, in ms, at which the watch gives up, over readings every 100 ms.
  private func gaveUp(_ watch: inout DepthWatch, from: Double = 0, until: Double, face: Bool, depth: Bool) -> Double? {
    for ms in stride(from: from, through: until, by: 100) where watch.observe(face: face, depth: depth, nowMs: ms) {
      return ms
    }
    return nil
  }

  func testAFaceWithoutDepthLeavesAfterEightSeconds() {
    var watch = DepthWatch()
    XCTAssertEqual(gaveUp(&watch, until: 20_000, face: true, depth: false), 8_000)
    XCTAssertFalse(watch.depthSeen)
  }

  func testAPhoneThatNeverFindsAFaceLeavesAfterTenSeconds() {
    var watch = DepthWatch()
    XCTAssertEqual(gaveUp(&watch, until: 20_000, face: false, depth: true), 10_000)
    XCTAssertFalse(watch.faceSeen)
  }

  func testAFaceWithDepthStays() {
    var watch = DepthWatch()
    XCTAssertNil(gaveUp(&watch, until: 60_000, face: true, depth: true))
  }

  /// Something held in front of the face: no face and no reading. That used to end the depth capture.
  func testACoveredFaceKeepsDepthOnceAFaceWasSeen() {
    var watch = DepthWatch()
    XCTAssertNil(gaveUp(&watch, until: 1_000, face: true, depth: true))
    XCTAssertNil(gaveUp(&watch, from: 1_100, until: 60_000, face: false, depth: false))
  }

  func testTimeInTheBackgroundDoesNotCount() {
    var watch = DepthWatch()
    XCTAssertNil(gaveUp(&watch, until: 5_000, face: true, depth: false))
    XCTAssertFalse(watch.observe(face: true, depth: false, nowMs: 300_000))
  }

  func testTheOrdinaryCameraTakesOverUnderTheSameWideLimits() throws {
    let url = try XCTUnwrap(Bundle.main.url(forResource: "gate-config", withExtension: "json"))
    let json = try String(contentsOf: url, encoding: .utf8)
    func config(_ experiment: CaptureExperiment) throws -> FaceTypeClientGateConfig {
      let text = try XCTUnwrap(CameraService.variant(of: json, experiment))
      guard case .success(let parsed) = FaceTypeClientGate.parse(text) else { throw CancellationError() }
      return parsed.config
    }
    let flash = try config(.depthFlash)
    let photo = try config(.photoWide)
    XCTAssertEqual(photo.distance.enterCm, flash.distance.enterCm)
    XCTAssertEqual(photo.pose.enterDeg, flash.pose.enterDeg)
    XCTAssertEqual(photo.light.ev100, flash.light.ev100)
    XCTAssertEqual(photo.labels["experiment"], "photo_wide")
    XCTAssertFalse(CaptureExperiment.photoWide.usesDepth)
    XCTAssertFalse(FaceTypeClientCameraController.depthExperiments.contains("photo_wide"))
  }

  func testTheBlockingConditionIsCountedInSecondsUnderKeysTheServerKnows() {
    var blocked = BlockedSeconds()
    for ms in stride(from: 0.0, to: 5_000, by: 100) { blocked.observe(.oneFace, nowMs: ms) }
    for ms in stride(from: 5_000.0, to: 7_000, by: 100) { blocked.observe(.size, nowMs: ms) }
    for ms in stride(from: 7_000.0, to: 9_000, by: 100) { blocked.observe(nil, nowMs: ms) }
    XCTAssertEqual(blocked.counts, ["oneFace": 5, "distanceOrSize": 2])
    for check in GuidanceCheck.allCases { XCTAssertNotNil(Telemetry.wireReasons[BlockedSeconds.reason(check)]) }
  }
}
