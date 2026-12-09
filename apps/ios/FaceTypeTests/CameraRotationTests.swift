//
//  CameraRotationTests.swift
//  The stored frames and the preview are turned upright portrait from the output connection's own starting
//  angle, not from a fixed 90 degrees. Owner's report 2026-12-09: on iPhone 17 (iPhone18,3) the capture came out
//  sideways (roll -86 in the live readout), because its Center Stage front camera is mounted a quarter turn
//  differently from every earlier iPhone.
//

import XCTest

@testable import FaceType_AI

final class CameraRotationTests: XCTestCase {
  func testALandscapeMountedCameraKeepsTheProvenNinetyDegrees() {
    // Every front camera up to iPhone 16: the connection starts at 0 and 90 is what the owner's captures used.
    XCTAssertEqual(FaceTypeClientCameraController.portraitRotation(defaultDeg: 0), 90)
    XCTAssertEqual(FaceTypeClientCameraController.portraitRotation(defaultDeg: 0),
                   FaceTypeClientCameraController.legacyPortraitRotationDeg)
  }

  func testADifferentlyMountedCameraIsTurnedFromItsOwnStartingAngle() {
    XCTAssertEqual(FaceTypeClientCameraController.portraitRotation(defaultDeg: 270), 0)
    XCTAssertEqual(FaceTypeClientCameraController.portraitRotation(defaultDeg: 90), 180)
    XCTAssertEqual(FaceTypeClientCameraController.portraitRotation(defaultDeg: 180), 270)
    XCTAssertEqual(FaceTypeClientCameraController.portraitRotation(defaultDeg: 359.6), 90)
  }

  func testAnAngleThatIsNoQuarterTurnFallsBackToNinety() {
    XCTAssertEqual(FaceTypeClientCameraController.portraitRotation(defaultDeg: 45), 90)
    XCTAssertEqual(FaceTypeClientCameraController.portraitRotation(defaultDeg: .nan), 90)
  }

  func testQuarterTurnsAreRecognisedWithinOneDegree() {
    XCTAssertEqual(FaceTypeClientCameraController.quarterTurn(0), 0)
    XCTAssertEqual(FaceTypeClientCameraController.quarterTurn(90.4), 90)
    XCTAssertEqual(FaceTypeClientCameraController.quarterTurn(-90), 270)
    XCTAssertEqual(FaceTypeClientCameraController.quarterTurn(450), 90)
    XCTAssertEqual(FaceTypeClientCameraController.quarterTurn(359.5), 0)
    XCTAssertNil(FaceTypeClientCameraController.quarterTurn(88))
    XCTAssertNil(FaceTypeClientCameraController.quarterTurn(.infinity))
  }
}
