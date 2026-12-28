//
//  ContinuedUploadTests.swift
//  ADR-037: the progress iOS shows while the upload goes on outside the app, and when that task may end. The task
//  itself is started by iOS on a real phone and is not covered here.
//

import XCTest

@testable import FaceType_AI

final class ContinuedUploadTests: XCTestCase {
  func testAnotherCaptureGrowsTheTotalAndKeepsWhatIsDone() {
    var p = UploadProgress()
    p.observe(left: 21)
    XCTAssertEqual([p.total, p.done], [21, 0])
    p.observe(left: 11)
    XCTAssertEqual([p.total, p.done], [21, 10])
    p.observe(left: 32)
    XCTAssertEqual([p.total, p.done], [42, 10])
    p.observe(left: 0)
    XCTAssertEqual([p.total, p.done], [42, 42])
  }

  /// iOS refuses an identifier that is not declared.
  func testTheTaskIsDeclared() {
    let declared = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
    XCTAssertEqual(declared, [ContinuedUpload.identifier])
    XCTAssertTrue(ContinuedUpload.identifier.hasPrefix((Bundle.main.bundleIdentifier ?? "?") + "."))
  }
}
