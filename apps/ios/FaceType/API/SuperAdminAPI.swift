//
//  SuperAdminAPI.swift
//  The owner's console over the client lane: /api/v1/superadmin (ADR-018, owner 2026-11-29:
//  «اريد ان يكون السوبر ادمن عندي في الجوال واراقب فيه كل شيء يحدث»).
//  Wire shapes of services/api/src/facetype_api/schemas/superadmin.py. Decoding is lenient, like Models.swift.
//  Nothing here ever carries a full name, an identity number, a phone number or a birth date: the server
//  sends the first word of the name, an age in years and the last four characters only.
//

import Foundation

struct SuperLabel: Decodable, Equatable {
  let name: String
  /// "#RRGGBB".
  let color: String
  let updated_at: String?
}

/// A place on the display axes: a drawing aid, never a type or a decision.
struct SuperPlace: Decodable, Equatable {
  let x: Double
  let y: Double
  let captures: Int?
  let frames: Int?
}

struct SuperPerson: Decodable, Equatable, Identifiable {
  let id: String
  let state: String?
  let provider: String?
  let is_self: Bool?
  let created_at: String?
  let first_name: String?
  let sex: String?
  let age_years: Int?
  let nationality: String?
  let has_profile: Bool?
  let has_consent: Bool?
  let captures: Int?
  let complete_captures: Int?
  let last_capture_at: String?
  let last_status: String?
  let label: SuperLabel?
  let place: SuperPlace?
}

struct SuperFrame: Decodable, Equatable, Identifiable {
  let index: Int
  let stored: Bool?
  /// The server's checks on this frame: "pass" | "fail" | "not_run".
  let quality: [String: String]?
  let distance_cm: Double?
  let yaw: Double?
  let pitch: Double?
  let roll: Double?
  let iso: Double?
  let exposure_ms: Double?
  let ev100: Double?
  let face_width_px: Double?
  let gyro_deg_s: Double?

  var id: Int { index }
}

struct SuperCapture: Decodable, Equatable, Identifiable {
  let id: String
  let sequence: Int?
  let status: String
  let reasons: [String]?
  let series_round: Int?
  let frame_count: Int?
  let accepted_frames: Int?
  let clean_frames: Int?
  let server_checks: [String: JSONValue]?
  let device_model: String?
  let os_version: String?
  let app_version: String?
  let created_at: String?
  let finalized_at: String?
  let measured_at: String?
  let place: SuperPlace?
  let frames: [SuperFrame]?
}

struct SuperAttempt: Decodable, Equatable {
  let outcome: String
  let duration_ms: Int?
  let attempts: Int?
  let reason_counts: [String: Int]?
  let created_at: String?
}

/// One person in full: the row of the list plus what only the detail carries.
struct SuperPersonDetail: Decodable, Equatable {
  let person: SuperPerson
  let id_document_type: String?
  let id_issuing_country: String?
  let id_last4: String?
  let phone_last4: String?
  let consent_version: String?
  let consent_research_use: Bool?
  let consent_at: String?
  let capture_list: [SuperCapture]
  let attempts: [SuperAttempt]

  private enum Keys: String, CodingKey {
    case id_document_type, id_issuing_country, id_last4, phone_last4
    case consent_version, consent_research_use, consent_at, capture_list, attempts
  }

  init(from decoder: Decoder) throws {
    person = try SuperPerson(from: decoder)
    let c = try decoder.container(keyedBy: Keys.self)
    id_document_type = try c.decodeIfPresent(String.self, forKey: .id_document_type)
    id_issuing_country = try c.decodeIfPresent(String.self, forKey: .id_issuing_country)
    id_last4 = try c.decodeIfPresent(String.self, forKey: .id_last4)
    phone_last4 = try c.decodeIfPresent(String.self, forKey: .phone_last4)
    consent_version = try c.decodeIfPresent(String.self, forKey: .consent_version)
    consent_research_use = try c.decodeIfPresent(Bool.self, forKey: .consent_research_use)
    consent_at = try c.decodeIfPresent(String.self, forKey: .consent_at)
    capture_list = try c.decodeIfPresent([SuperCapture].self, forKey: .capture_list) ?? []
    attempts = try c.decodeIfPresent([SuperAttempt].self, forKey: .attempts) ?? []
  }
}

struct SuperOverview: Decodable, Equatable {
  let people: Int
  let people_24h: Int?
  let people_with_complete: Int?
  let captures: Int?
  let captures_24h: Int?
  let by_status: [String: Int]?
  let waiting_long: Int?
  let attempts_24h: Int?
  let last_activity_at: String?
  let server_time: String?
}

struct SuperEvent: Decodable, Equatable {
  let at: String
  let kind: String
  let person_id: String?
  let person_name: String?
  let color: String?
  let status: String?
  let reasons: [String]?
  let capture_id: String?
}

struct SuperMapPoint: Decodable, Equatable, Identifiable {
  let id: String
  let name: String?
  let color: String?
  let x: Double
  let y: Double
  let captures: Int?
  let frames: Int?
}

struct SuperMap: Decodable, Equatable {
  let version: String?
  /// Radii that hold 50%, 90% and 99% of the reference men on these axes.
  let rings: [Double]?
  let points: [SuperMapPoint]
}

extension ClientAPI {
  private static var superRoot: String { ClientAPIMapping.superPrefix }

  func superOverview() async throws -> SuperOverview {
    try decode(SuperOverview.self, try await request("GET", Self.superRoot + "/overview"))
  }

  func superPeople() async throws -> [SuperPerson] {
    try decode([SuperPerson].self, try await request("GET", Self.superRoot + "/people"))
  }

  func superPerson(id: String) async throws -> SuperPersonDetail {
    try decode(SuperPersonDetail.self, try await request("GET", Self.superRoot + "/people/\(Self.escape(id))"))
  }

  func superSetLabel(personId: String, name: String, color: String) async throws -> SuperLabel {
    let data = try await request(
      "PUT", Self.superRoot + "/people/\(Self.escape(personId))/label", body: ["name": name, "color": color])
    return try decode(SuperLabel.self, data)
  }

  func superActivity(limit: Int = 60) async throws -> [SuperEvent] {
    try decode([SuperEvent].self, try await request("GET", Self.superRoot + "/activity?limit=\(limit)"))
  }

  func superMap() async throws -> SuperMap {
    try decode(SuperMap.self, try await request("GET", Self.superRoot + "/map"))
  }

  /// One stored photo as JPEG bytes. The server records every read; the app keeps the bytes in memory only.
  func superFrame(captureId: String, index: Int) async throws -> Data {
    try await request(
      "GET", Self.superRoot + "/captures/\(Self.escape(captureId))/frames/\(index)", accept: "image/jpeg")
  }
}
