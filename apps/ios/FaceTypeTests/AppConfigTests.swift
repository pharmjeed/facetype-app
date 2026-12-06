//
//  AppConfigTests.swift
//  The two links that leave the app: the privacy policy page and the support address. A build that carries a
//  wrong value shows no link rather than a broken one.
//

import XCTest
@testable import FaceType_AI

final class AppConfigTests: XCTestCase {
  func testOnlyAnHttpsAddressIsAPrivacyLink() {
    XCTAssertEqual(AppConfig.httpsURL("https://example.org/privacy.html")?.host, "example.org")
    XCTAssertNil(AppConfig.httpsURL(""))
    XCTAssertNil(AppConfig.httpsURL("http://example.org/privacy.html"))
    XCTAssertNil(AppConfig.httpsURL("example.org/privacy.html"))
    XCTAssertNil(AppConfig.httpsURL("javascript:alert(1)"))
  }

  func testOnlyAnEmailAddressBecomesAMailLink() {
    XCTAssertTrue(AppConfig.isEmail("team@example.org"))
    XCTAssertTrue(AppConfig.isEmail("first.last+tag@mail.example.org"))
    for bad in ["", "team", "@example.org", "team@", "team@example", "team@.org", "team@example.",
                "a b@example.org", "team@example.org?subject=x", "team@example.org&cc=y", "a@b@example.org",
                "+966500000000"] {
      XCTAssertFalse(AppConfig.isEmail(bad), bad)
    }
  }

  /// The simulator build carries the page of the public mirror, so the sign-in page and «معلوماتي» show the link.
  func testThisBuildCarriesThePrivacyPage() {
    XCTAssertEqual(AppConfig.privacyURL?.scheme, "https")
    XCTAssertTrue(AppConfig.privacyURL?.path.hasSuffix("privacy-policy.html") ?? false)
  }
}
