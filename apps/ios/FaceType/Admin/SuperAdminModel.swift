//
//  SuperAdminModel.swift
//  What the owner's console shows, loaded from /api/v1/superadmin (ADR-018). Owned by AppModel, above the views,
//  because a language switch rebuilds every view. Photos are kept in memory only, a few at a time, and are
//  dropped when the session ends; nothing image-shaped is written to disk.
//

import SwiftUI
import UIKit

@MainActor
final class SuperAdminModel: ObservableObject {
  @Published private(set) var overview: SuperOverview?
  @Published private(set) var people: [SuperPerson] = []
  @Published private(set) var events: [SuperEvent] = []
  @Published private(set) var map: SuperMap?
  @Published private(set) var details: [String: SuperPersonDetail] = [:]
  /// ADR-024: the references against each other; nil until loaded (and on an older server).
  @Published private(set) var referenceTable: SuperReferenceTable?
  @Published private(set) var loading = false
  /// The last refresh did not reach the server (or the role was taken back).
  @Published private(set) var failed = false
  @Published private(set) var lastLoaded: Date?
  /// Small previews, by "capture/index".
  @Published private(set) var thumbs: [String: UIImage] = [:]
  @Published private(set) var missingPhotos: Set<String> = []
  @Published private(set) var savingLabel = false
  /// nil = nothing to say; true = saved; false = the save failed.
  @Published var labelSaved: Bool?

  private static let thumbLimit = 60
  private static let dataLimit = 12

  private let api: ClientAPI
  /// CI screenshots only: the content is synthetic and no request is ever made.
  private var demo = false
  /// The JPEG bytes of the photos opened last, newest at the end.
  private var photoData: [(key: String, data: Data)] = []
  private var thumbOrder: [String] = []
  private var loadingPhotos: Set<String> = []

  init(api: ClientAPI) {
    self.api = api
  }

  /// The session ended: nothing about other people stays in memory.
  func reset() {
    overview = nil
    people = []
    events = []
    map = nil
    details = [:]
    referenceTable = nil
    failed = false
    lastLoaded = nil
    thumbs = [:]
    missingPhotos = []
    photoData = []
    thumbOrder = []
    loadingPhotos = []
    labelSaved = nil
    captureSettings = nil
    settingsNote = nil
    settingsProblems = []
  }

  /// CI screenshots only (`SuperAdminDemo`): adopts synthetic content and stops every request.
  func adoptDemo(
    overview: SuperOverview?, people: [SuperPerson], events: [SuperEvent], map: SuperMap?,
    detail: SuperPersonDetail?, references: SuperReferenceTable? = nil
  ) {
    demo = true
    referenceTable = references
    self.overview = overview
    self.people = people
    self.events = events
    self.map = map
    if let detail { details[detail.person.id] = detail }
    failed = false
    lastLoaded = Date()
  }

  // MARK: loading

  func refresh() async {
    if loading || demo { return }
    loading = true
    defer { loading = false }
    do {
      async let overviewCall = api.superOverview()
      async let peopleCall = api.superPeople()
      async let eventsCall = api.superActivity(limit: 60)
      async let mapCall = api.superMap()
      let (newOverview, newPeople, newEvents, newMap) = try await (overviewCall, peopleCall, eventsCall, mapCall)
      overview = newOverview
      people = newPeople
      events = newEvents
      map = newMap
      failed = false
      lastLoaded = Date()
    } catch {
      failed = true
    }
  }

  func loadPerson(_ id: String) async {
    if demo { return }
    if let detail = try? await api.superPerson(id: id) {
      details[id] = detail
    }
  }

  /// ADR-024: loads the references against each other. A failure keeps what was shown.
  func loadReferences() async {
    if demo { return }
    if let table = try? await api.superReferences() {
      referenceTable = table
    }
  }

  func person(_ id: String) -> SuperPerson? {
    details[id]?.person ?? people.first { $0.id == id }
  }

  /// Saves the owner's name and colour for a person, then reloads what shows them.
  /// `personality` is one of the 16 codes, or nil to clear it; `reference` makes him a reference for it (ADR-021).
  /// `shared` shows the code, with its written profile, to the person in his own app (ADR-022).
  func saveLabel(
    personId: String, name: String, color: String, personality: String?, reference: Bool, shared: Bool
  ) async {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !savingLabel, !demo else { return }
    savingLabel = true
    labelSaved = nil
    defer { savingLabel = false }
    do {
      _ = try await api.superSetLabel(
        personId: personId, name: String(trimmed.prefix(48)), color: color, personality: personality,
        reference: reference, shared: shared)
      labelSaved = true
      await loadPerson(personId)
      await refresh()
    } catch {
      labelSaved = false
    }
  }

  // MARK: capture settings (ADR-026)

  /// The capture settings in force for everybody; nil until loaded.
  @Published private(set) var captureSettings: SuperCaptureSettings?
  @Published private(set) var settingsBusy = false
  /// nil = nothing to say; "saved" / "reset" / "failed" / "refused" / "load_failed".
  @Published var settingsNote: String?
  /// What the server said was wrong with a refused save (field path: message), shown under the buttons.
  @Published private(set) var settingsProblems: [String] = []

  func loadCaptureSettings() async {
    if demo { return }
    do {
      captureSettings = try await api.superCaptureSettings()
    } catch {
      settingsNote = "load_failed"
    }
  }

  /// Saves the settings for everybody. Returns true when the server took them.
  @discardableResult
  func saveCaptureSettings(_ config: JSONValue) async -> Bool {
    guard !settingsBusy, !demo else { return false }
    settingsBusy = true
    settingsNote = nil
    settingsProblems = []
    defer { settingsBusy = false }
    do {
      captureSettings = try await api.superSaveCaptureSettings(config)
      settingsNote = "saved"
      return true
    } catch let error as ClientAPIError {
      if error.status == 422 {
        settingsNote = "refused"
        settingsProblems = error.fieldErrors.map { "\($0.key): \($0.value)" }.sorted()
      } else {
        settingsNote = "failed"
      }
      return false
    } catch {
      settingsNote = "failed"
      return false
    }
  }

  func resetCaptureSettings() async {
    guard !settingsBusy, !demo else { return }
    settingsBusy = true
    settingsNote = nil
    settingsProblems = []
    defer { settingsBusy = false }
    do {
      captureSettings = try await api.superResetCaptureSettings()
      settingsNote = "reset"
    } catch {
      settingsNote = "failed"
    }
  }

  /// CI screenshots only.
  func adoptDemoSettings(_ settings: SuperCaptureSettings) {
    demo = true
    captureSettings = settings
  }

  /// ADR-024: the capture whose adoption is being saved, and whether the last save failed.
  @Published private(set) var savingAdoption: String?
  @Published var adoptionFailed = false

  /// Chooses or un-chooses a complete capture for the person's means, then reloads what shows them.
  func setAdopted(personId: String, captureId: String, adopted: Bool) async {
    guard savingAdoption == nil, !demo else { return }
    savingAdoption = captureId
    adoptionFailed = false
    defer { savingAdoption = nil }
    do {
      _ = try await api.superSetCaptureAdopted(captureId: captureId, adopted: adopted)
      await loadPerson(personId)
      await refresh()
    } catch {
      adoptionFailed = true
    }
  }

  // MARK: photos

  /// Loads one stored photo and keeps a small preview of it. The server records the read.
  func loadPhoto(captureId: String, index: Int) async {
    let key = SuperAdminText.photoKey(captureId, index)
    if demo || thumbs[key] != nil || missingPhotos.contains(key) || loadingPhotos.contains(key) { return }
    loadingPhotos.insert(key)
    defer { loadingPhotos.remove(key) }
    guard let data = try? await api.superFrame(captureId: captureId, index: index), let image = UIImage(data: data)
    else {
      missingPhotos.insert(key)
      return
    }
    let side: CGFloat = 360
    let scale = min(1, side / max(image.size.width, 1))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let thumb = image.preparingThumbnail(of: size) ?? image
    thumbs[key] = thumb
    thumbOrder.append(key)
    while thumbOrder.count > Self.thumbLimit {
      thumbs[thumbOrder.removeFirst()] = nil
    }
    photoData.removeAll { $0.key == key }
    photoData.append((key: key, data: data))
    while photoData.count > Self.dataLimit { photoData.removeFirst() }
  }

  /// The photo at full size, for the one that is open. Fetched again when its bytes were let go.
  func fullPhoto(captureId: String, index: Int) async -> UIImage? {
    let key = SuperAdminText.photoKey(captureId, index)
    if demo { return nil }
    if let kept = photoData.first(where: { $0.key == key }) { return UIImage(data: kept.data) }
    guard let data = try? await api.superFrame(captureId: captureId, index: index) else { return nil }
    return UIImage(data: data)
  }
}

/// One of the 16 codes with the owner's references for it (ADR-021); `people` is empty while it has none.
struct SuperReferenceGroup: Identifiable, Equatable {
  let code: String
  let people: [SuperPerson]

  var id: String { code }
}

/// Small pure helpers of the console's views.
enum SuperAdminText {
  /// The colours offered for a person's label; any other colour comes from the system picker.
  static let palette = ["#2563EB", "#EA580C", "#16A34A", "#DC2626", "#9333EA", "#0891B2", "#CA8A04", "#DB2777"]

  /// The key of one stored photo in the console's in-memory caches.
  static func photoKey(_ captureId: String, _ index: Int) -> String { "\(captureId)/\(index)" }

  /// A capture status or an attempt outcome in words; the raw code when the app has no sentence for it.
  static func status(_ code: String?) -> String {
    guard let code, !code.isEmpty else { return "" }
    let key = "admin.status.\(code)"
    let text = s(key)
    return text == key ? code : text
  }

  /// A reason code in words when the app has a sentence for it («more.*»), else the code itself.
  static func reason(_ code: String) -> String {
    let key = "more.\(code)"
    let text = s(key)
    return text == key ? code : text
  }

  /// The name of a server check or of a camera condition in words, else the code itself.
  static func checkName(_ code: String) -> String {
    let key = "admin.checkname.\(code)"
    let text = s(key)
    return text == key ? code : text
  }

  static func check(_ value: String) -> String {
    let key = "admin.check.\(value)"
    let text = s(key)
    return text == key ? value : text
  }

  /// "اليوم 14:05" style: the day and the time, in the interface language with Latin digits.
  static func when(_ iso: String?) -> String {
    guard let iso, let date = ISO8601DateFormatter.lenient(iso) else { return "" }
    let f = DateFormatter()
    f.locale = Locale(identifier: L10n.lang == .ar ? "ar@numbers=latn" : "en")
    f.dateStyle = .medium
    f.timeStyle = .short
    f.doesRelativeDateFormatting = true
    return f.string(from: date)
  }

  static func name(_ person: SuperPerson) -> String {
    person.label?.name ?? person.first_name ?? s("admin.no_name")
  }

  static func number(_ value: Double?, digits: Int = 0) -> String {
    guard let value else { return "–" }
    return String(format: "%.\(digits)f", value)
  }

  // MARK: research standards and the personality ranking (ADR-019)

  /// The sixteen four-letter personality codes, in the server's order.
  static let personalityCodes: [String] = {
    var codes: [String] = []
    for a in ["E", "I"] {
      for b in ["S", "N"] {
        for c in ["T", "F"] {
          for d in ["J", "P"] { codes.append(a + b + c + d) }
        }
      }
    }
    return codes
  }()

  /// "" (none) or one of the codes, as the label editor's picker holds it; anything else becomes "".
  static func pickerCode(_ code: String?) -> String {
    guard let code = code?.uppercased(), personalityCodes.contains(code) else { return "" }
    return code
  }

  /// A share or a fraction clamped to 0...1 for a bar.
  static func unit(_ value: Double) -> Double {
    value.isFinite ? min(1, max(0, value)) : 0
  }

  /// "37%".
  static func percent(_ value: Double) -> String {
    "\(Int((unit(value) * 100).rounded()))%"
  }

  /// The length of each code's bar: the nearest code gets a full bar, a code twice as far a half one,
  /// a code without anchors none.
  static func closeness(_ scores: [SuperPersonalityScore]) -> [String: Double] {
    let nearest = scores.compactMap(\.distance).filter { $0 > 0 }.min()
    var out: [String: Double] = [:]
    for score in scores {
      guard let d = score.distance else {
        out[score.code] = 0
        continue
      }
      if d <= 0 {
        out[score.code] = 1
      } else if let nearest {
        out[score.code] = unit(nearest / d)
      } else {
        out[score.code] = 1
      }
    }
    return out
  }

  /// "البعد 0.42 R · 3 مراجع", or "لا مرجع" for a code nobody was labelled with.
  static func rankLine(_ score: SuperPersonalityScore) -> String {
    guard let d = score.distance else { return s("admin.rank_no_anchors") }
    return s("admin.rank_distance", ["value": number(d, digits: 2)]) + " · "
      + s("admin.rank_anchors", ["value": score.n_anchors])
  }

  /// The list row's research line: "القسم 2 · INTJ · مرجع"; empty when there is nothing to say.
  static func rowResearch(_ person: SuperPerson) -> String {
    var parts: [String] = []
    if let k4 = person.standards?.k4 { parts.append(s("admin.std_type", ["value": k4.type])) }
    if let code = person.label?.personality, !code.isEmpty { parts.append(code) }
    if person.label?.isReference == true { parts.append(s("admin.row_reference")) }
    return parts.joined(separator: " · ")
  }

  // MARK: the references and the three standards (ADR-021)

  /// "INTJ (الأول)، ISTP (الثالث)": the references of the person's own type, or the words for "none yet".
  static func sameLine(_ same: SuperSameType) -> String {
    if same.same.isEmpty { return s("admin.three_same_none") }
    let names = same.same.map { "\($0.personality) (\($0.name))" }
    return s("admin.three_same", ["value": names.joined(separator: L10n.lang == .ar ? "، " : ", ")])
  }

  /// The code nearest in the numbers: the first of the ranking that has a reference.
  static func nearestCode(_ ranking: SuperPersonalityRanking?) -> SuperPersonalityScore? {
    ranking?.codes.first { $0.distance != nil }
  }

  /// The 16 codes in the server's order, each with the people the owner made a reference for it.
  static func references(_ people: [SuperPerson]) -> [SuperReferenceGroup] {
    personalityCodes.map { code in
      SuperReferenceGroup(
        code: code, people: people.filter { $0.label?.isReference == true && $0.label?.personality == code })
    }
  }

  /// "معتمد" or "مبدئي 2 من 5" for a reference's own result (ADR-020); empty on an older server.
  static func adoption(_ person: SuperPerson) -> String {
    guard let target = person.adopt_target, let adopted = person.adopted else { return "" }
    if adopted { return s("admin.refs_adopted") }
    return s("admin.refs_provisional", ["done": person.complete_captures ?? 0, "target": target])
  }
}

// MARK: matching numbers and distances (ADR-024)

extension SuperAdminText {
  /// "تطابق 64% · البعد 0.42 R"; a dash for what cannot be measured.
  static func matchLine(share: Double?, distance: Double?) -> String {
    s(
      "admin.match_line",
      ["share": share.map(percent) ?? "–", "distance": number(distance, digits: 2)])
  }

  /// The matches worth a capture's one-line summary: the nearest reference, or nil without any.
  static func nearestMatch(_ matches: [SuperReferenceMatch]?) -> SuperReferenceMatch? {
    matches?.first { $0.distance != nil } ?? matches?.first
  }

  /// "الأول (INTJ)" for a reference id of the table, else the id itself.
  static func referenceName(_ id: String, in table: SuperReferenceTable) -> String {
    guard let row = table.references.first(where: { $0.id == id }) else { return id }
    return "\(row.name) (\(row.personality))"
  }
}

extension Color {
  /// "#RRGGBB" → a colour; nil for anything else.
  init?(hex: String?) {
    guard let hex, hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else {
      return nil
    }
    self.init(
      .sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
      blue: Double(value & 0xFF) / 255, opacity: 1)
  }

  /// "#RRGGBB" of this colour in sRGB.
  var hexString: String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
    func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
    return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
  }
}
