//
//  OvalRuleTests.swift
//  ADR-035 (owner 2026-12-28: the flash came before the person could put the face inside the oval): the flash
//  capture starts only with the face inside the oval drawn on the screen, held long enough to be seen.
//

import XCTest

@testable import FaceType_AI

final class OvalRuleTests: XCTestCase {
  /// A 430 × 932 point screen with 59/34 point insets, the oval as the capture screen draws it, a 9:16 picture.
  private func rule() throws -> OvalRule {
    let oval = CGRect(x: 60.2, y: 59 + 839 * 0.27, width: 309.6, height: 412.8)
    let box = try XCTUnwrap(
      OvalRule.box(oval: oval, preview: CGSize(width: 430, height: 932), frameWidth: 2160, frameHeight: 3840))
    return OvalRule(box: box)
  }

  private func gate() throws -> FaceTypeClientGateConfig {
    let url = try XCTUnwrap(Bundle.main.url(forResource: "gate-config", withExtension: "json"))
    let json = try XCTUnwrap(CameraService.variant(of: String(contentsOf: url, encoding: .utf8), .depthFlash))
    guard case .success(let parsed) = FaceTypeClientGate.parse(json) else {
      XCTFail("the flash variant does not parse")
      throw CancellationError()
    }
    return parsed.config
  }

  /// A frame that passes every other check; only the face box differs.
  private func measure(_ ms: Double, _ box: [Double]) -> FrameMeasure {
    FrameMeasure(
      tsMs: ms, faces: 1, yaw: 0, pitch: 0, roll: 0, faceBox: box, eyeMidX: box[0] + box[2] / 2,
      faceCentreY: box[1] + box[3] / 2, faceWidthPx: box[2] * 2160, distanceCm: 45, clipFrac: 0, crushFrac: 0,
      cheekRatio: 1, exposureTimeNs: 10_000_000, ev100: 6)
  }

  private func firstReady(_ box: [Double], oval: OvalRule?, until: Double = 6000) throws -> Double? {
    let config = try gate()
    var state = GuidanceState(nowMs: 0)
    for ms in stride(from: 0.0, through: until, by: 100) {
      state = Guidance.step(state, measure(ms, box), config, oval: oval)
      if Guidance.view(state, config, oval: oval).ready { return ms }
    }
    return nil
  }

  private let inside = [0.34, 0.42, 0.32, 0.21]
  /// A face standing above the oval, which the flash used to take.
  private let above = [0.32, 0.25, 0.34, 0.22]

  func testTheDrawnOvalInThePicture() throws {
    let box = try rule().box
    XCTAssertEqual(box.minX, 0.205, accuracy: 0.002)
    XCTAssertEqual(box.minY, 0.306, accuracy: 0.002)
    XCTAssertEqual(box.width, 0.591, accuracy: 0.002)
    XCTAssertEqual(box.height, 0.443, accuracy: 0.002)
  }

  func testAFaceInsideStartsAfterTheHold() throws {
    XCTAssertEqual(try firstReady(inside, oval: rule()), OvalRule.holdMs)
  }

  func testAFaceOutsideTheOvalNeverStarts() throws {
    XCTAssertNotNil(try firstReady(above, oval: nil), "it did start before ADR-035")
    XCTAssertNil(try firstReady(above, oval: rule()))
  }

  func testTheCountdownShowsThreeTwoOne() {
    XCTAssertNil(OvalRule.countdown(progress: 0))
    XCTAssertEqual(OvalRule.countdown(progress: 0.01), 3)
    XCTAssertEqual(OvalRule.countdown(progress: 0.5), 2)
    XCTAssertEqual(OvalRule.countdown(progress: 0.9), 1)
    XCTAssertNil(OvalRule.countdown(progress: 1))
  }

  func testWhatIsSaid() throws {
    let rule = try rule()
    XCTAssertNil(rule.problem(face: inside, wasInside: false))
    XCTAssertEqual(rule.problem(face: above, wasInside: false), .centre)
    XCTAssertEqual(rule.problem(face: [0.1, 0.25, 0.8, 0.55], wasInside: false), .move_back)
    // The nearest distance the flash capture allows (30 cm, a face about 0.53 of the picture wide) still fits.
    XCTAssertNil(rule.problem(face: [0.235, 0.34, 0.53, 0.37], wasInside: false))
  }

  func testLeavingTheOvalRestartsTheHold() throws {
    let config = try gate()
    let rule = try rule()
    var state = GuidanceState(nowMs: 0)
    for ms in stride(from: 0.0, through: 1000, by: 100) { state = Guidance.step(state, measure(ms, inside), config, oval: rule) }
    for ms in stride(from: 1100.0, through: 2000, by: 100) { state = Guidance.step(state, measure(ms, above), config, oval: rule) }
    XCTAssertFalse(state.ready)
    XCTAssertNil(state.holdStartMs)
  }
}
