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
  /// One of the 16 four-letter codes the owner set for this person (ADR-019), or nil.
  let personality: String?
  /// ADR-021: the person is a reference for his code, one of the people everybody is compared with.
  /// Nil on an older server, where every person with a code was one.
  let reference: Bool?
  /// When the code was last set or changed. Nil without a code and on an older server.
  let personality_set_at: String?
  /// ADR-022: the owner chose to show the person his code and its written profile. Nil on an older server.
  var shared: Bool? = nil

  /// A reference as the app treats it on any server: on one older than ADR-021 a code alone made one.
  var isReference: Bool {
    guard let code = personality, !code.isEmpty else { return false }
    return reference ?? true
  }
}

/// A person's soft types under one research standard (ADR-019): a research display, not a result.
struct SuperStandard: Decodable, Equatable {
  /// The type with the largest share, 1-based.
  let type: Int
  let shares: [Double]
  let version: String?
  let captures_used: Int?
  /// The eight-type candidate failed the final held-out test: shown for comparison only.
  let comparison_only: Bool?
}

struct SuperStandards: Decodable, Equatable {
  /// Five directions dropped, four types: the authoritative standard.
  let k4: SuperStandard?
  /// Four directions dropped, eight types: comparison only.
  let k8: SuperStandard?
}

/// How near a person's numbers are to the people the owner labelled with one code (distances in R units).
struct SuperPersonalityScore: Decodable, Equatable, Identifiable {
  let code: String
  let n_anchors: Int
  let distance: Double?
  let nearest_anchor: Double?

  var id: String { code }
}

struct SuperNeighbour: Decodable, Equatable, Identifiable {
  let id: String
  let name: String
  let color: String?
  let personality: String
  let distance: Double
}

/// The 16 codes ordered by nearness of the numbers (ADR-019). Owner-only; not a diagnosis.
struct SuperPersonalityRanking: Decodable, Equatable {
  let basis: String
  let version: String?
  let scale_r: Double?
  let anchors: Int
  let codes: [SuperPersonalityScore]
  let nearest_people: [SuperNeighbour]
}

/// One of the owner's reference people, as he named him (ADR-021).
struct SuperReference: Decodable, Equatable, Identifiable {
  let id: String
  let name: String
  let color: String?
  let personality: String
  let adopted: Bool?
}

/// The references whose type under one standard is this person's type (ADR-021).
struct SuperSameType: Decodable, Equatable {
  let type: Int
  /// References with a result under this standard, the person himself excluded.
  let references: Int?
  let same: [SuperReference]
}

struct SuperSameTypes: Decodable, Equatable {
  let k4: SuperSameType?
  let k8: SuperSameType?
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
  /// ADR-020: the result is the mean of the complete captures, adopted once there are `adopt_target` of them.
  /// Nil on an older server.
  let adopt_target: Int?
  let adopted: Bool?
  let last_capture_at: String?
  let last_status: String?
  let label: SuperLabel?
  let place: SuperPlace?
  /// Nil until a complete capture carries research-standard types (and on an older server).
  let standards: SuperStandards?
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
  /// Nil while the person has no complete capture with atlas coordinates (and on an older server).
  let personality_ranking: SuperPersonalityRanking?
  /// ADR-021: under each standard, the references of the person's own type. Nil without a result (and on an
  /// older server).
  let same_type: SuperSameTypes?

  private enum Keys: String, CodingKey {
    case id_document_type, id_issuing_country, id_last4, phone_last4
    case consent_version, consent_research_use, consent_at, capture_list, attempts, personality_ranking
    case same_type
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
    personality_ranking = try c.decodeIfPresent(SuperPersonalityRanking.self, forKey: .personality_ranking)
    same_type = try c.decodeIfPresent(SuperSameTypes.self, forKey: .same_type)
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

  /// Saves the owner's label. `personality` nil clears the code (sent as JSON null). `reference` (ADR-021) says
  /// whether the person is a reference for that code; without a code it is always false.
  /// `shared` (ADR-022) says whether the person sees the code in his own app; without a code it is always false.
  func superSetLabel(
    personId: String, name: String, color: String, personality: String?, reference: Bool, shared: Bool
  ) async throws -> SuperLabel {
    let code: Any = personality.map { $0 as Any } ?? NSNull()
    let body: [String: Any] = [
      "name": name, "color": color, "personality": code, "reference": personality != nil && reference,
      "shared": personality != nil && shared,
    ]
    let data = try await request("PUT", Self.superRoot + "/people/\(Self.escape(personId))/label", body: body)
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
