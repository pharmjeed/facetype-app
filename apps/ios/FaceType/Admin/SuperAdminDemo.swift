//
//  SuperAdminDemo.swift
//  Synthetic content of the owner's console for the CI screenshots
//  (`-FTDemo admin | admin-person | admin-map | admin-refs`)
//  and for the decoding tests. The texts below are the server's wire shapes (schemas/superadmin.py), so the
//  tests that decode them also check that the app reads what the server sends. Nobody here is a real person.
//

import Foundation

enum SuperAdminDemo {
  static let personId = "cla_00000000000000000000000000000002"

  static let overview = """
    {"people": 4, "people_24h": 2, "people_with_complete": 3, "captures": 7, "captures_24h": 3,
     "by_status": {"complete": 5, "needs_more": 2}, "waiting_long": 0, "attempts_24h": 9,
     "last_activity_at": "2026-11-29T09:20:00Z", "server_time": "2026-11-29T09:21:00Z"}
    """

  static let people = """
    [{"id": "cla_00000000000000000000000000000001", "state": "active", "provider": "apple", "is_self": true,
      "created_at": "2026-11-23T08:00:00Z", "first_name": "سالم", "sex": "male", "age_years": 31,
      "nationality": "SA", "has_profile": true, "has_consent": true, "captures": 3, "complete_captures": 2,
      "adopt_target": 5, "adopted": false,
      "last_capture_at": "2026-11-29T09:20:00Z", "last_status": "complete",
      "label": {"name": "الأول", "color": "#2563EB", "updated_at": "2026-11-29T09:00:00Z", "personality": "INTJ",
                "reference": true, "personality_set_at": "2026-11-29T09:00:00Z"},
      "place": {"x": -0.62, "y": 0.41, "captures": 2, "frames": 20},
      "standards": {
       "k4": {"type": 1, "shares": [0.52, 0.17, 0.2, 0.11], "version": "a770_drop5_k4", "captures_used": 2,
              "comparison_only": false},
       "k8": {"type": 3, "shares": [0.1, 0.12, 0.31, 0.09, 0.08, 0.13, 0.1, 0.07], "version": "a779_drop4_k8",
              "captures_used": 2, "comparison_only": true}}},
     {"id": "cla_00000000000000000000000000000002", "state": "active", "provider": "google", "is_self": false,
      "created_at": "2026-11-28T17:30:00Z", "first_name": "فهد", "sex": "male", "age_years": 27,
      "nationality": "SA", "has_profile": true, "has_consent": true, "captures": 2, "complete_captures": 1,
      "adopt_target": 5, "adopted": false,
      "last_capture_at": "2026-11-29T08:10:00Z", "last_status": "needs_more",
      "label": {"name": "الثاني", "color": "#EA580C", "updated_at": "2026-11-29T08:30:00Z", "personality": null},
      "place": {"x": 1.18, "y": -0.35, "captures": 1, "frames": 10},
      "standards": {
       "k4": {"type": 2, "shares": [0.18, 0.46, 0.21, 0.15], "version": "a770_drop5_k4", "captures_used": 1,
              "comparison_only": false},
       "k8": {"type": 5, "shares": [0.08, 0.11, 0.06, 0.12, 0.27, 0.14, 0.13, 0.09], "version": "a779_drop4_k8",
              "captures_used": 1, "comparison_only": true}}},
     {"id": "cla_00000000000000000000000000000003", "state": "active", "provider": "apple", "is_self": false,
      "created_at": "2026-11-29T07:00:00Z", "first_name": "خالد", "sex": "male", "age_years": 44,
      "nationality": "EG", "has_profile": true, "has_consent": true, "captures": 2, "complete_captures": 2,
      "adopt_target": 5, "adopted": false,
      "last_capture_at": "2026-11-29T07:40:00Z", "last_status": "complete",
      "label": {"name": "الثالث", "color": "#16A34A", "updated_at": "2026-11-29T08:40:00Z", "personality": "ISTP",
                "reference": true, "personality_set_at": "2026-11-29T08:40:00Z"},
      "place": {"x": 0.25, "y": 1.52, "captures": 2, "frames": 20},
      "standards": {
       "k4": {"type": 2, "shares": [0.12, 0.49, 0.22, 0.17], "version": "a770_drop5_k4", "captures_used": 2,
              "comparison_only": false},
       "k8": null}},
     {"id": "cla_00000000000000000000000000000004", "state": "active", "provider": "google", "is_self": false,
      "created_at": "2026-11-29T09:05:00Z", "first_name": null, "sex": null, "age_years": null,
      "nationality": null, "has_profile": false, "has_consent": false, "captures": 0, "complete_captures": 0,
      "adopt_target": 5, "adopted": false,
      "last_capture_at": null, "last_status": null, "label": null, "place": null, "standards": null}]
    """

  static let events = """
    [{"at": "2026-11-29T09:20:00Z", "kind": "capture_result", "person_id": "cla_00000000000000000000000000000001",
      "person_name": "الأول", "color": "#2563EB", "status": "complete", "reasons": [],
      "capture_id": "clc_00000000000000000000000000000011"},
     {"at": "2026-11-29T09:05:00Z", "kind": "joined", "person_id": "cla_00000000000000000000000000000004",
      "person_name": null, "color": null, "status": null, "reasons": [], "capture_id": null},
     {"at": "2026-11-29T08:10:00Z", "kind": "capture_result", "person_id": "cla_00000000000000000000000000000002",
      "person_name": "الثاني", "color": "#EA580C", "status": "needs_more", "reasons": ["remove_glasses"],
      "capture_id": "clc_00000000000000000000000000000022"},
     {"at": "2026-11-29T08:07:00Z", "kind": "attempt", "person_id": "cla_00000000000000000000000000000002",
      "person_name": "الثاني", "color": "#EA580C", "status": "timed_out", "reasons": ["light", "facing"],
      "capture_id": null},
     {"at": "2026-11-29T07:00:00Z", "kind": "consented", "person_id": "cla_00000000000000000000000000000003",
      "person_name": "الثالث", "color": "#16A34A", "status": null, "reasons": [], "capture_id": null},
     {"at": "2026-11-28T20:00:00Z", "kind": "left", "person_id": null, "person_name": null, "color": null,
      "status": null, "reasons": [], "capture_id": null}]
    """

  static let map = """
    {"version": "display_map_v1", "rings": [1.1739, 2.1417, 3.0732],
     "points": [
      {"id": "cla_00000000000000000000000000000001", "name": "الأول", "color": "#2563EB", "x": -0.62, "y": 0.41,
       "captures": 2, "frames": 20},
      {"id": "cla_00000000000000000000000000000002", "name": "الثاني", "color": "#EA580C", "x": 1.18, "y": -0.35,
       "captures": 1, "frames": 10},
      {"id": "cla_00000000000000000000000000000003", "name": "الثالث", "color": "#16A34A", "x": 0.25, "y": 1.52,
       "captures": 2, "frames": 20}]}
    """

  static let detail = """
    {"id": "cla_00000000000000000000000000000002", "state": "active", "provider": "google", "is_self": false,
     "created_at": "2026-11-28T17:30:00Z", "first_name": "فهد", "sex": "male", "age_years": 27,
     "nationality": "SA", "has_profile": true, "has_consent": true, "captures": 2, "complete_captures": 1,
     "adopt_target": 5, "chosen_captures": 1, "counted_captures": 1, "adopted": false,
     "last_capture_at": "2026-11-29T08:10:00Z", "last_status": "needs_more",
     "label": {"name": "الثاني", "color": "#EA580C", "updated_at": "2026-11-29T08:30:00Z", "personality": null},
     "place": {"x": 1.18, "y": -0.35, "captures": 1, "frames": 10},
     "standards": {
       "k4": {"type": 2, "shares": [0.18, 0.46, 0.21, 0.15], "version": "a770_drop5_k4", "captures_used": 1,
              "comparison_only": false},
       "k8": {"type": 5, "shares": [0.08, 0.11, 0.06, 0.12, 0.27, 0.14, 0.13, 0.09], "version": "a779_drop4_k8",
              "captures_used": 1, "comparison_only": true}},
     "id_document_type": "national_id", "id_issuing_country": "SA", "id_last4": "0008", "phone_last4": "5678",
     "consent_version": "client-terms-v1", "consent_research_use": true, "consent_at": "2026-11-28T17:32:00Z",
     "capture_list": [
      {"id": "clc_00000000000000000000000000000022", "sequence": 2, "status": "needs_more",
       "reasons": ["remove_glasses"], "series_round": 1, "frame_count": 10, "accepted_frames": 10,
       "clean_frames": 7,
       "server_checks": {"integrity": "passed", "measure": "passed", "glasses": "failed", "cover": "passed",
                         "identity": "not_run", "chain_version": "std-a771-chain-1", "rule": "C0"},
       "device_model": "iPhone16,2", "os_version": "18.1", "app_version": null,
       "created_at": "2026-11-29T08:10:00Z", "finalized_at": "2026-11-29T08:11:00Z",
       "measured_at": "2026-11-29T08:12:00Z", "place": {"x": 1.3, "y": -0.2, "captures": 1, "frames": 7},
       "frames": [
        {"index": 0, "stored": false, "quality": {"glasses": "fail", "measured": "pass", "cover": "pass"},
         "distance_cm": 50.2, "yaw": 0.4, "pitch": -1.1, "roll": 0.2, "iso": 25, "exposure_ms": 8.3,
         "ev100": 10.9, "face_width_px": 512, "gyro_deg_s": 1.4},
        {"index": 1, "stored": false, "quality": {"glasses": "pass", "measured": "pass", "cover": "pass"},
         "distance_cm": 49.8, "yaw": -0.6, "pitch": 0.3, "roll": -0.1, "iso": 25, "exposure_ms": 8.3,
         "ev100": 10.9, "face_width_px": 516, "gyro_deg_s": 0.9},
        {"index": 2, "stored": false, "quality": {"glasses": "pass", "measured": "pass", "cover": "pass"},
         "distance_cm": 50.5, "yaw": 1.2, "pitch": 0.8, "roll": 0.0, "iso": 32, "exposure_ms": 8.3,
         "ev100": 10.6, "face_width_px": 508, "gyro_deg_s": 2.1}]},
      {"id": "clc_00000000000000000000000000000021", "sequence": 1, "status": "complete", "reasons": [],
       "series_round": 1, "frame_count": 10, "accepted_frames": 10, "clean_frames": 10,
       "server_checks": {"integrity": "passed", "measure": "passed", "glasses": "passed", "cover": "passed",
                         "identity": "not_run"},
       "device_model": "iPhone16,2", "os_version": "18.1", "app_version": null,
       "created_at": "2026-11-28T17:40:00Z", "finalized_at": "2026-11-28T17:41:00Z",
       "measured_at": "2026-11-28T17:42:00Z", "place": {"x": 1.18, "y": -0.35, "captures": 1, "frames": 10},
       "frames": [], "chosen": true, "counted": true,
       "reference_matches": [
        {"id": "cla_00000000000000000000000000000001", "name": "الأول", "color": "#2563EB", "personality": "INTJ",
         "share": 0.62, "distance": 0.8412},
        {"id": "cla_00000000000000000000000000000003", "name": "الثالث", "color": "#16A34A", "personality": "ISTP",
         "share": 0.48, "distance": 1.1236}]}],
     "attempts": [
      {"outcome": "timed_out", "duration_ms": 180000, "attempts": 1,
       "reason_counts": {"light": 212, "facing": 96, "distance_or_size": 40},
       "created_at": "2026-11-29T08:07:00Z"},
      {"outcome": "complete", "duration_ms": 41000, "attempts": 1, "reason_counts": {"facing": 31},
       "created_at": "2026-11-28T17:41:00Z"}],
     "personality_ranking": {
      "basis": "atlas_drop5_k4", "version": "atlas_drop5_k4_v1", "scale_r": 19.464, "anchors": 2,
      "codes": [
      {"code": "INTJ", "n_anchors": 1, "distance": 0.8412, "nearest_anchor": 0.8412},
      {"code": "ISTP", "n_anchors": 1, "distance": 1.1236, "nearest_anchor": 1.1236},
      {"code": "ENFJ", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ENFP", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ENTJ", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ENTP", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ESFJ", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ESFP", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ESTJ", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ESTP", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "INFJ", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "INFP", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "INTP", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ISFJ", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ISFP", "n_anchors": 0, "distance": null, "nearest_anchor": null},
      {"code": "ISTJ", "n_anchors": 0, "distance": null, "nearest_anchor": null}],
      "nearest_people": [
       {"id": "cla_00000000000000000000000000000001", "name": "الأول", "color": "#2563EB", "personality": "INTJ",
        "distance": 0.8412},
       {"id": "cla_00000000000000000000000000000003", "name": "الثالث", "color": "#16A34A", "personality": "ISTP",
        "distance": 1.1236}]},
     "same_type": {
      "k4": {"type": 2, "references": 2, "same": [
       {"id": "cla_00000000000000000000000000000003", "name": "الثالث", "color": "#16A34A", "personality": "ISTP",
        "adopted": false}]},
      "k8": {"type": 5, "references": 1, "same": []}},
     "match_basis": {"ready": true, "people": 3, "pairs": 12, "numbers": 452, "scale_r": 19.464},
     "consistency": null}
    """

  static let references = """
    {"basis": {"ready": true, "people": 3, "pairs": 12, "numbers": 452, "scale_r": 19.464},
     "references": [
      {"id": "cla_00000000000000000000000000000001", "name": "الأول", "color": "#2563EB", "personality": "INTJ",
       "complete_captures": 2,
       "consistency": {"captures": 2, "pairs": 1, "median_share": 0.81, "median_distance": 0.3512}},
      {"id": "cla_00000000000000000000000000000003", "name": "الثالث", "color": "#16A34A", "personality": "ISTP",
       "complete_captures": 1, "consistency": null}],
     "pairs": [
      {"a": "cla_00000000000000000000000000000001", "b": "cla_00000000000000000000000000000003",
       "share": 0.44, "distance": 1.3021}]}
    """

  static func parse<T: Decodable>(_ type: T.Type, _ json: String) -> T? {
    try? JSONDecoder().decode(type, from: Data(json.utf8))
  }
}

extension SuperAdminModel {
  /// CI screenshots only: fills the console with the synthetic content above. No request is made afterwards.
  func applyDemo() {
    adoptDemo(
      overview: SuperAdminDemo.parse(SuperOverview.self, SuperAdminDemo.overview),
      people: SuperAdminDemo.parse([SuperPerson].self, SuperAdminDemo.people) ?? [],
      events: SuperAdminDemo.parse([SuperEvent].self, SuperAdminDemo.events) ?? [],
      map: SuperAdminDemo.parse(SuperMap.self, SuperAdminDemo.map),
      detail: SuperAdminDemo.parse(SuperPersonDetail.self, SuperAdminDemo.detail),
      references: SuperAdminDemo.parse(SuperReferenceTable.self, SuperAdminDemo.references))
  }
}
