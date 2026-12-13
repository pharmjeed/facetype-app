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
    XCTAssertEqual(map.points[2].color, "#16A34A")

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

  /// ADR-019: the label's personality code, the two research standards and the personality ranking.
  func testTheConsoleReadsTheStandardsAndTheRanking() throws {
    let people = try XCTUnwrap(SuperAdminDemo.parse([SuperPerson].self, SuperAdminDemo.people))
    XCTAssertEqual(people[0].label?.personality, "INTJ")
    XCTAssertNil(people[1].label?.personality)
    XCTAssertEqual(people[0].standards?.k4?.type, 1)
    XCTAssertEqual(people[0].standards?.k4?.shares.count, 4)
    XCTAssertEqual(people[0].standards?.k8?.shares.count, 8)
    XCTAssertEqual(people[0].standards?.k8?.comparison_only, true)
    XCTAssertEqual(people[0].standards?.k4?.comparison_only, false)
    XCTAssertNil(people[2].standards?.k8)
    XCTAssertNil(people[3].standards)
    XCTAssertEqual(
      SuperAdminText.rowResearch(people[0]),
      "\(s("admin.std_type", ["value": 1])) · INTJ · \(s("admin.row_reference"))")
    XCTAssertEqual(SuperAdminText.rowResearch(people[3]), "")

    let detail = try XCTUnwrap(SuperAdminDemo.parse(SuperPersonDetail.self, SuperAdminDemo.detail))
    XCTAssertEqual(detail.person.standards?.k4?.type, 2)
    let ranking = try XCTUnwrap(detail.personality_ranking)
    XCTAssertEqual(ranking.basis, "atlas_drop5_k4")
    XCTAssertEqual(ranking.anchors, 2)
    XCTAssertEqual(ranking.codes.count, 16)
    XCTAssertEqual(Set(ranking.codes.map(\.code)), Set(SuperAdminText.personalityCodes))
    XCTAssertEqual(ranking.codes.first?.code, "INTJ")
    XCTAssertNil(ranking.codes.last?.distance)
    XCTAssertEqual(ranking.nearest_people.map(\.personality), ["INTJ", "ISTP"])

    // An older server sends none of the new fields: everything still decodes.
    let older = try JSONDecoder().decode(
      SuperPersonDetail.self,
      from: Data(##"{"id": "cla_9", "label": {"name": "x", "color": "#000000"}, "capture_list": [], "attempts": []}"##.utf8))
    XCTAssertNil(older.personality_ranking)
    XCTAssertNil(older.person.standards)
    XCTAssertNil(older.person.label?.personality)
  }

  /// ADR-021: the reference flag, the references of the person's own type, and the page of the 16 codes.
  func testTheConsoleReadsTheReferencesAndTheThreeStandards() throws {
    let people = try XCTUnwrap(SuperAdminDemo.parse([SuperPerson].self, SuperAdminDemo.people))
    XCTAssertEqual(people[0].label?.reference, true)
    XCTAssertEqual(people[0].label?.isReference, true)
    XCTAssertEqual(people[1].label?.isReference, false)  // a name and a colour, no code
    XCTAssertNotNil(people[0].label?.personality_set_at)

    let groups = SuperAdminText.references(people)
    XCTAssertEqual(groups.map(\.code), SuperAdminText.personalityCodes)
    XCTAssertEqual(groups.filter { !$0.people.isEmpty }.map(\.code).sorted(), ["INTJ", "ISTP"])
    XCTAssertEqual(groups.first { $0.code == "INTJ" }?.people.map(\.id), [people[0].id])
    XCTAssertEqual(
      SuperAdminText.adoption(people[0]), s("admin.refs_provisional", ["done": 2, "target": 5]))

    let detail = try XCTUnwrap(SuperAdminDemo.parse(SuperPersonDetail.self, SuperAdminDemo.detail))
    let same = try XCTUnwrap(detail.same_type)
    XCTAssertEqual(same.k4?.type, 2)
    XCTAssertEqual(same.k4?.references, 2)
    XCTAssertEqual(same.k4?.same.map(\.personality), ["ISTP"])
    XCTAssertEqual(same.k8?.same.count, 0)
    let sameK4 = try XCTUnwrap(same.k4)
    let sameK8 = try XCTUnwrap(same.k8)
    XCTAssertTrue(SuperAdminText.sameLine(sameK4).contains("ISTP (الثالث)"))
    XCTAssertEqual(SuperAdminText.sameLine(sameK8), s("admin.three_same_none"))
    XCTAssertEqual(SuperAdminText.nearestCode(detail.personality_ranking)?.code, "INTJ")
    XCTAssertNil(SuperAdminText.nearestCode(nil))

    // A server older than ADR-021 sends a code and no flag: the person was an anchor there, so he is one here.
    let older = try JSONDecoder().decode(
      SuperLabel.self, from: Data(##"{"name": "x", "color": "#000000", "personality": "ENFP"}"##.utf8))
    XCTAssertNil(older.reference)
    XCTAssertTrue(older.isReference)
    let decided = try JSONDecoder().decode(
      SuperLabel.self,
      from: Data(##"{"name": "x", "color": "#000000", "personality": "ENFP", "reference": false}"##.utf8))
    XCTAssertFalse(decided.isReference)
    let plain = try JSONDecoder().decode(
      SuperLabel.self, from: Data(##"{"name": "x", "color": "#000000", "reference": true}"##.utf8))
    XCTAssertFalse(plain.isReference)
    let olderDetail = try JSONDecoder().decode(
      SuperPersonDetail.self, from: Data(##"{"id": "cla_9", "capture_list": [], "attempts": []}"##.utf8))
    XCTAssertNil(olderDetail.same_type)

    let keys = [
      "admin.label_reference", "admin.label_shared", "admin.row_reference", "admin.three_title", "admin.three_k4", "admin.three_k8",
      "admin.three_nearest", "admin.three_same", "admin.three_same_none", "admin.three_no_result",
      "admin.three_nearest_person", "admin.three_note", "admin.refs", "admin.refs_covered", "admin.refs_none",
      "admin.refs_note", "admin.refs_adopted", "admin.refs_provisional",
    ]
    for language in [Lang.ar, Lang.en] {
      for key in keys {
        XCTAssertNotEqual(L10n.s(key, [:], language: language), key)
      }
    }
    XCTAssertEqual(L10n.s("admin.refs_covered", ["done": 2, "total": 16], language: .ar), "لها مرجع: 2 من 16")
  }

  func testTheRankingHelpers() {
    XCTAssertEqual(SuperAdminText.personalityCodes.count, 16)
    XCTAssertEqual(Set(SuperAdminText.personalityCodes).count, 16)
    XCTAssertEqual(SuperAdminText.personalityCodes.first, "ESTJ")
    XCTAssertEqual(SuperAdminText.pickerCode("intj"), "INTJ")
    XCTAssertEqual(SuperAdminText.pickerCode(nil), "")
    XCTAssertEqual(SuperAdminText.pickerCode("ABCD"), "")
    XCTAssertEqual(SuperAdminText.percent(0.456), "46%")
    XCTAssertEqual(SuperAdminText.percent(1.7), "100%")
    XCTAssertEqual(SuperAdminText.unit(-1), 0)
    XCTAssertEqual(SuperAdminText.unit(.nan), 0)
    let scores = [
      SuperPersonalityScore(code: "INTJ", n_anchors: 2, distance: 0.5, nearest_anchor: 0.4),
      SuperPersonalityScore(code: "ENFP", n_anchors: 1, distance: 1.0, nearest_anchor: 1.0),
      SuperPersonalityScore(code: "ISTP", n_anchors: 0, distance: nil, nearest_anchor: nil),
    ]
    let bars = SuperAdminText.closeness(scores)
    XCTAssertEqual(bars["INTJ"], 1)
    XCTAssertEqual(bars["ENFP"] ?? 0, 0.5, accuracy: 1e-9)
    XCTAssertEqual(bars["ISTP"], 0)
    XCTAssertEqual(SuperAdminText.rankLine(scores[2]), s("admin.rank_no_anchors"))
    XCTAssertTrue(SuperAdminText.rankLine(scores[0]).contains("0.50"))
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
    let researchKeys = [
      "admin.label_personality", "admin.label_personality_none", "admin.label_personality_note",
      "admin.std_k4_title", "admin.std_k4_note", "admin.std_k8_title", "admin.std_k8_note", "admin.std_result",
      "admin.std_type", "admin.std_captures", "admin.std_none", "admin.rank_title", "admin.rank_caveat",
      "admin.rank_basis", "admin.rank_anchors", "admin.rank_no_anchors", "admin.rank_distance", "admin.rank_none",
      "admin.rank_empty", "admin.nearest_title", "admin.nearest_empty",
    ]
    for language in [Lang.ar, Lang.en] {
      for key in researchKeys {
        XCTAssertNotEqual(L10n.s(key, [:], language: language), key)
      }
    }
    XCTAssertEqual(L10n.s("admin.std_k8_note", [:], language: .ar), "للمقارنة فقط، لم يجتز الاختبار النهائي")
    XCTAssertEqual(L10n.s("admin.rank_caveat", [:], language: .ar), "قرب في الأرقام، ليس تشخيصًا")
    XCTAssertEqual(SuperAdminText.status("something_new"), "something_new")
    XCTAssertEqual(SuperAdminText.reason("something_new"), "something_new")
    XCTAssertEqual(SuperAdminText.status(nil), "")
    XCTAssertEqual(SuperAdminText.photoKey("clc_1", 3), "clc_1/3")
  }

  /// ADR-024 (owner 2026-12-13): matching numbers and distances per capture, within a person and between references.
  func testTheConsoleReadsTheMatchesAndTheReferenceTable() throws {
    let detail = try XCTUnwrap(SuperAdminDemo.parse(SuperPersonDetail.self, SuperAdminDemo.detail))
    XCTAssertEqual(detail.match_basis?.ready, true)
    XCTAssertEqual(detail.match_basis?.numbers, 452)
    XCTAssertNil(detail.consistency)
    XCTAssertNil(detail.capture_list[0].reference_matches)
    XCTAssertEqual(detail.person.chosen_captures, 1)
    XCTAssertEqual(detail.person.counted_captures, 1)
    XCTAssertNil(detail.capture_list[0].chosen)
    XCTAssertEqual(detail.capture_list[1].chosen, true)
    XCTAssertEqual(detail.capture_list[1].counted, true)
    let choice = try JSONDecoder().decode(
      SuperCaptureChoice.self,
      from: Data(
        ##"{"capture_id": "clc_1", "person_id": "cla_1", "adopted": true, "chosen_captures": 5, "counted_captures": 5}"##
          .utf8))
    XCTAssertEqual(choice.counted_captures, 5)
    let matches = try XCTUnwrap(detail.capture_list[1].reference_matches)
    XCTAssertEqual(matches.map(\.personality), ["INTJ", "ISTP"])
    XCTAssertEqual(SuperAdminText.nearestMatch(matches)?.name, "الأول")
    XCTAssertNil(SuperAdminText.nearestMatch(nil))
    XCTAssertEqual(
      L10n.fill("{share}|{distance}", ["share": SuperAdminText.percent(0.62), "distance": "0.84"]), "62%|0.84")
    XCTAssertEqual(
      SuperAdminText.matchLine(share: 0.62, distance: 0.8412),
      s("admin.match_line", ["share": "62%", "distance": "0.84"]))
    XCTAssertEqual(
      SuperAdminText.matchLine(share: nil, distance: nil), s("admin.match_line", ["share": "–", "distance": "–"]))

    let table = try XCTUnwrap(SuperAdminDemo.parse(SuperReferenceTable.self, SuperAdminDemo.references))
    XCTAssertEqual(table.references.count, 2)
    XCTAssertEqual(table.pairs.count, 1)
    XCTAssertEqual(table.references[0].consistency?.pairs, 1)
    XCTAssertNil(table.references[1].consistency)
    XCTAssertEqual(SuperAdminText.referenceName(table.pairs[0].a, in: table), "الأول (INTJ)")
    XCTAssertEqual(SuperAdminText.referenceName("cla_unknown", in: table), "cla_unknown")

    let keys = [
      "admin.match_title", "admin.match_note", "admin.match_not_ready", "admin.match_basis", "admin.match_none",
      "admin.match_line", "admin.match_capture", "admin.self_title", "admin.self_share", "admin.self_distance",
      "admin.self_pairs", "admin.self_none", "admin.refs_pairs_title", "admin.refs_pairs_note",
      "admin.refs_pairs_none", "admin.refs_self_title", "five.same_place", "admin.chosen_toggle",
      "admin.chosen_count", "admin.chosen_none", "admin.chosen_note", "admin.chosen_failed",
    ]
    for language in [Lang.ar, Lang.en] {
      for key in keys { XCTAssertNotEqual(L10n.s(key, [:], language: language), key) }
    }
    XCTAssertTrue(L10n.s("five.same_place", [:], language: .ar).contains("المكان نفسه"))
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
    XCTAssertEqual(model.referenceTable?.pairs.count, 1)
    await model.loadReferences()
    XCTAssertEqual(model.referenceTable?.pairs.count, 1)
    model.reset()
    XCTAssertTrue(model.people.isEmpty)
    XCTAssertNil(model.referenceTable)
    XCTAssertNil(model.map)
  }
}
