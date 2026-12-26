//
//  AppUpdateTests.swift
//  The update notice (ADR-033): when a store version counts as newer, and what the app accepts from the lookup.
//

import XCTest
@testable import FaceType_AI

final class AppUpdateTests: XCTestCase {
  func testVersionsAreComparedAsNumbers() {
    XCTAssertTrue(AppUpdate.isNewer("2.1.19", than: "2.1.9"))
    XCTAssertTrue(AppUpdate.isNewer("2.2", than: "2.1.19"))
    XCTAssertTrue(AppUpdate.isNewer("3", than: "2.9.9"))
    XCTAssertFalse(AppUpdate.isNewer("2.1.19", than: "2.1.19"))
    XCTAssertFalse(AppUpdate.isNewer("2.1", than: "2.1.0"))
    XCTAssertFalse(AppUpdate.isNewer("2.1.2", than: "2.1.19"))
  }

  func testAMalformedVersionNeverRaisesTheNotice() {
    for bad in ["", "abc", "2.1.x", "2..1", "v3.0", "9999999.0", "1.2.3.4.5", "٣.٠"] {
      XCTAssertFalse(AppUpdate.isNewer(bad, than: "1.0"), bad)
    }
    XCTAssertFalse(AppUpdate.isNewer("3.0", than: "installed"))
  }

  func testTheLookupAnswerGivesTheVersionAndTheStorePage() {
    let good = #"{"resultCount":1,"results":[{"version":"2.1.19","trackId":6838602917,"trackViewUrl":"https://apps.apple.com/us/app/id1?uo=4"}]}"#
    let offer = AppUpdate.parse(lookup: Data(good.utf8))
    XCTAssertEqual(offer?.version, "2.1.19")
    XCTAssertEqual(offer?.url.host, "apps.apple.com")
    XCTAssertEqual(offer?.storeId, 6838602917)
    let bare = #"{"results":[{"version":"2.1.19","trackViewUrl":"https://apps.apple.com/us/app/id1"}]}"#
    XCTAssertNil(AppUpdate.parse(lookup: Data(bare.utf8))?.storeId)
  }

  func testOnlyAnAppStorePageIsAccepted() {
    for bad in [
      #"{"resultCount":0,"results":[]}"#,
      #"{"results":[{"version":"2.1.19","trackViewUrl":"http://apps.apple.com/us/app/id1"}]}"#,
      #"{"results":[{"version":"2.1.19","trackViewUrl":"https://example.org/app"}]}"#,
      #"{"results":[{"version":"new","trackViewUrl":"https://apps.apple.com/us/app/id1"}]}"#,
      #"{"results":[{"trackViewUrl":"https://apps.apple.com/us/app/id1"}]}"#,
      "not json",
    ] {
      XCTAssertNil(AppUpdate.parse(lookup: Data(bad.utf8)), bad)
    }
  }

  func testTheLookupCarriesTheBundleIdentifierAndARegionOnly() {
    let url = AppUpdate.lookupURL(bundleId: "ai.facetype", region: "SA")
    XCTAssertEqual(url?.host, "itunes.apple.com")
    XCTAssertEqual(url?.query, "bundleId=ai.facetype&country=sa")
    XCTAssertEqual(AppUpdate.lookupURL(bundleId: "ai.facetype", region: nil)?.query, "bundleId=ai.facetype")
    XCTAssertEqual(AppUpdate.lookupURL(bundleId: "ai.facetype", region: "419")?.query, "bundleId=ai.facetype")
  }
}
