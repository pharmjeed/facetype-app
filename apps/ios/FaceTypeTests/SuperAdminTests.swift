//
//  SuperAdminTests.swift
//  The owner's console (ADR-018): the app reads the server's shapes, the role comes from /client/me, colours
//  survive the trip to "#RRGGBB" and back, and every code the console can show has words in both languages.
//

import SwiftUI
import XCTest

@testable import FaceType_AI

final class SuperAdminTests: XCTestCase {
  func testTheConsoleReadsTheServersShapes() throws {
    let overview = try XCTUnwrap(SuperAdminDemo.parse(SuperOverview.self, SuperAdminDemo.overview))
    XCTAssertEqual(overview.people, 4)
    XCTAssertEqual(overview.by_status?["complete"], 5)

    let people = try XCTUnwrap(SuperAdminDemo.parse([SuperPerson].self, SuperAdminDemo.people))
    XCTAssertEqual(people.count, 4)
    XCTAssertEqual(people[0].label?.color, "#2563EB")
    XCTAssertEqual(people[0].is_self, true)
    XCTAssertNil(people[3].place)
    XCTAssertNil(people[3].first_name)

    let events = try XCTUnwrap(SuperAdminDemo.parse([SuperEvent].self, SuperAdminDemo.events))
    XCTAssertEqual(
      events.map(\.kind), ["capture_result", "joined", "capture_result", "attempt", "consented", "left"])
    XCTAssertEqual(events[2].reasons ?? [], ["remove_glasses"])

    let map = try XCTUnwrap(SuperAdminDemo.parse(SuperMap.self, SuperAdminDemo.map))
    XCTAssertEqual(map.points.count, 3)
    XCTAssertEqual(map.rings?.count, 3)
    XCTAssertNil(map.points[2].color)

    let detail = try XCTUnwrap(SuperAdminDemo.parse(SuperPersonDetail.self, SuperAdminDemo.detail))
    XCTAssertEqual(detail.person.id, SuperAdminDemo.personId)
    XCTAssertEqual(detail.person.label?.name, "الثاني")
    XCTAssertEqual(detail.id_last4, "0008")
    XCTAssertEqual(detail.phone_last4, "5678")
    XCTAssertEqual(detail.consent_research_use, true)
    XCTAssertEqual(detail.capture_list.count, 2)
    XCTAssertEqual(detail.capture_list[0].clean_frames, 7)
    XCTAssertEqual(detail.capture_list[0].frames?.first?.quality?["glasses"], "fail")
    XCTAssertEqual(detail.capture_list[0].server_checks?["glasses"], .string("failed"))
    XCTAssertEqual(detail.attempts.first?.reason_counts?["light"], 212)
  }

  func testTheRoleComesFromMeAndIsAbsentByDefault() throws {
    let admin = try JSONDecoder().decode(
      AccountView.self,
      from: Data(#"{"id": "cla_1", "provider": "apple", "state": "active", "role": "super_admin"}"#.utf8))
    XCTAssertEqual(admin.role, "super_admin")
    let older = try JSONDecoder().decode(AccountView.self, from: Data(#"{"id": "cla_1"}"#.utf8))
    XCTAssertNil(older.role)
    XCTAssertNil(AccountView(id: "x", provider: nil, state: nil, created_at: nil).role)
  }

  func testColoursSurviveTheTripToHexAndBack() {
    for hex in SuperAdminText.palette {
      XCTAssertEqual(Color(hex: hex)?.hexString, hex)
    }
    XCTAssertNil(Color(hex: nil))
    XCTAssertNil(Color(hex: "red"))
    XCTAssertNil(Color(hex: "#12345G"))
    XCTAssertNil(Color(hex: "112233"))
  }

  /// Every status, outcome, event kind, check value and check name the server can send has words in both
  /// languages; an unknown code is shown as it is instead of as a missing key.
  func testEveryCodeTheConsoleShowsHasWords() {
    let statuses = ["complete", "needs_more", "needs_retake", "measuring", "checking", "received", "stored",
                    "abandoned", "cancelled", "timed_out", "out_of_scope", "permission_denied"]
    let kinds = ["joined", "profile_saved", "consented", "capture_started", "capture_result", "attempt", "left"]
    let names = ["integrity", "measure", "measured", "glasses", "cover", "identity", "face_count", "one_face",
                 "pose", "facing", "expression", "eyes", "sharpness", "sharp", "distance_or_size", "centred",
                 "light", "effects_active", "internal"]
    for language in [Lang.ar, Lang.en] {
      for code in statuses {
        XCTAssertNotEqual(L10n.s("admin.status.\(code)", [:], language: language), "admin.status.\(code)")
      }
      for kind in kinds {
        XCTAssertNotEqual(L10n.s("admin.event.\(kind)", [:], language: language), "admin.event.\(kind)")
      }
      for value in ["pass", "fail", "not_run"] {
        XCTAssertNotEqual(L10n.s("admin.check.\(value)", [:], language: language), "admin.check.\(value)")
      }
      for name in names {
        XCTAssertNotEqual(L10n.s("admin.checkname.\(name)", [:], language: language), "admin.checkname.\(name)")
      }
    }
    XCTAssertEqual(SuperAdminText.status("something_new"), "something_new")
    XCTAssertEqual(SuperAdminText.reason("something_new"), "something_new")
    XCTAssertEqual(SuperAdminText.status(nil), "")
    XCTAssertEqual(SuperAdminText.photoKey("clc_1", 3), "clc_1/3")
  }

  @MainActor
  func testTheDemoContentFillsTheConsoleWithoutARequest() async {
    let api = ClientAPI(baseURL: "https://invalid.invalid", tokens: MemoryTokenStore()) {}
    let model = SuperAdminModel(api: api)
    model.applyDemo()
    await model.refresh()
    XCTAssertFalse(model.failed)
    XCTAssertEqual(model.people.count, 4)
    XCTAssertEqual(model.map?.points.count, 3)
    XCTAssertEqual(model.person(SuperAdminDemo.personId)?.first_name, "فهد")
    XCTAssertEqual(model.details[SuperAdminDemo.personId]?.capture_list.count, 2)
    model.reset()
    XCTAssertTrue(model.people.isEmpty)
    XCTAssertNil(model.map)
  }
}
