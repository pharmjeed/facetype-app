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

// MARK: matching numbers and distances (ADR-024, owner 2026-12-13)

/// What the shares and distances are measured with. `ready` is false while fewer than two people have two complete
/// captures: then no share can be given yet.
struct SuperMatchBasis: Decodable, Equatable {
  let ready: Bool
  let people: Int?
  let pairs: Int?
  let numbers: Int?
  let scale_r: Double?
}

/// One capture, or one person, against one of the owner's references: a share of matching numbers (0...1) and a
/// distance in R units. Either is nil when it cannot be measured.
struct SuperReferenceMatch: Decodable, Equatable, Identifiable {
  let id: String
  let name: String
  let color: String?
  let personality: String
  let share: Double?
  let distance: Double?
}

/// How alike one person's own complete captures are: medians over every pair of them.
struct SuperConsistency: Decodable, Equatable {
  let captures: Int
  let pairs: Int
  let median_share: Double?
  let median_distance: Double?
}

struct SuperReferencePair: Decodable, Equatable, Identifiable {
  let a: String
  let b: String
  let share: Double?
  let distance: Double?

  var id: String { a + "|" + b }
}

struct SuperReferenceRow: Decodable, Equatable, Identifiable {
  let id: String
  let name: String
  let color: String?
  let personality: String
  let complete_captures: Int?
  let consistency: SuperConsistency?
}

/// «المسافة بين الشخصيات التي تمثل كل شخصية»: every pair of the owner's references.
struct SuperReferenceTable: Decodable, Equatable {
  let basis: SuperMatchBasis?
  let references: [SuperReferenceRow]
  let pairs: [SuperReferencePair]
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
  /// ADR-024: the complete captures the owner chose (0 = none chosen, every complete capture counts), and the
  /// captures the result is the mean of. Nil on an older server.
  var chosen_captures: Int? = nil
  var counted_captures: Int? = nil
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
  /// ADR-024: this capture against each reference, nearest first. Nil without a measurement (and on an older server).
  let reference_matches: [SuperReferenceMatch]?
  /// ADR-024: the owner chose this capture for the person's means; and whether it is in them.
  var chosen: Bool? = nil
  var counted: Bool? = nil
}

/// The owner's choice for one capture and what the person's means now rest on (ADR-024).
struct SuperCaptureChoice: Decodable, Equatable {
  let capture_id: String
  let person_id: String
  let adopted: Bool
  let chosen_captures: Int
  let counted_captures: Int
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
  /// ADR-024: how the shares and distances were measured, and his own captures against each other. Nil on an older
  /// server; `consistency` is nil below two complete captures.
  let match_basis: SuperMatchBasis?
  let consistency: SuperConsistency?

  private enum Keys: String, CodingKey {
    case id_document_type, id_issuing_country, id_last4, phone_last4
    case consent_version, consent_research_use, consent_at, capture_list, attempts, personality_ranking
    case same_type, match_basis, consistency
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
    match_basis = try c.decodeIfPresent(SuperMatchBasis.self, forKey: .match_basis)
    consistency = try c.decodeIfPresent(SuperConsistency.self, forKey: .consistency)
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

/// ADR-026: one value the owner may change, its hard bounds (server units) and its default.
struct SuperCaptureSettingsField: Decodable, Equatable, Identifiable {
  let path: String
  let low: Double
  let high: Double
  let step: Double
  let pair: Bool
  let integer: Bool
  /// A number, or a [low, high] pair.
  let value: JSONValue
  let `default`: JSONValue

  var id: String { path }
}

/// ADR-026: the capture settings in force for everybody, and the bundled default.
struct SuperCaptureSettings: Decodable, Equatable {
  let config: JSONValue
  let hash: String
  let default_config: JSONValue
  let default_hash: String
  let overridden: Bool
  let changed_at: String?
  let changed_action: String?
  let changed_by: String?
  let changed_by_me: Bool?
  let fields: [SuperCaptureSettingsField]
}

extension JSONValue {
  /// A number or an array of numbers as [Double]; nil for anything else.
  var numbers: [Double]? {
    switch self {
    case .number(let v): return [v]
    case .array(let items):
      var out: [Double] = []
      for item in items {
        guard case .number(let v) = item else { return nil }
        out.append(v)
      }
      return out
    default: return nil
    }
  }

  /// The value at a dotted path ("light.ev100"), or nil.
  func at(_ path: String) -> JSONValue? {
    var node: JSONValue? = self
    for part in path.split(separator: ".") { node = node?.objectValue?[String(part)] }
    return node
  }

  /// A copy with the value at a dotted path replaced (the path must exist).
  func setting(_ path: String, _ value: JSONValue) -> JSONValue {
    let parts = path.split(separator: ".").map(String.init)
    func set(_ node: JSONValue, _ rest: ArraySlice<String>) -> JSONValue {
      guard let key = rest.first, var object = node.objectValue else { return node }
      if rest.count == 1 {
        object[key] = value
      } else if let child = object[key] {
        object[key] = set(child, rest.dropFirst())
      }
      return .object(object)
    }
    return set(self, parts[...])
  }
}

extension ClientAPI {
  private static var superRoot: String { ClientAPIMapping.superPrefix }

  /// ADR-026: the capture settings in force, the default and the bounds of every value.
  func superCaptureSettings() async throws -> SuperCaptureSettings {
    try decode(SuperCaptureSettings.self, try await request("GET", Self.superRoot + "/capture-settings"))
  }

  /// ADR-026: saves a full gate config for everybody. The server refuses (422) anything outside the bounds.
  func superSaveCaptureSettings(_ config: JSONValue) async throws -> SuperCaptureSettings {
    let data = try await request("PUT", Self.superRoot + "/capture-settings", body: ["config": config.any])
    return try decode(SuperCaptureSettings.self, data)
  }

  /// ADR-026: puts the bundled default back for everybody.
  func superResetCaptureSettings() async throws -> SuperCaptureSettings {
    try decode(SuperCaptureSettings.self, try await request("POST", Self.superRoot + "/capture-settings/reset"))
  }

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

  /// ADR-024: chooses (or un-chooses) a complete capture as one of the person's adopted captures.
  func superSetCaptureAdopted(captureId: String, adopted: Bool) async throws -> SuperCaptureChoice {
    let data = try await request(
      "PUT", Self.superRoot + "/captures/\(Self.escape(captureId))/adopted", body: ["adopted": adopted])
    return try decode(SuperCaptureChoice.self, data)
  }

  func superActivity(limit: Int = 60) async throws -> [SuperEvent] {
    try decode([SuperEvent].self, try await request("GET", Self.superRoot + "/activity?limit=\(limit)"))
  }

  /// ADR-024: the owner's references against each other.
  func superReferences() async throws -> SuperReferenceTable {
    try decode(SuperReferenceTable.self, try await request("GET", Self.superRoot + "/references"))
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
