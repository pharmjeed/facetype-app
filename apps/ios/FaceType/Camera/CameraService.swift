//
//  CameraService.swift
//  Async Swift over the moved camera module (FaceTypeClientCamera + controller + native spool), and the
//  SwiftUI view around FaceTypeClientCameraView. Nothing here measures or decides: the controller does,
//  exactly as it did under React Native.
//

import AVFoundation
import SwiftUI
import UIKit

/// The owner's capture experiments (super admin only, ADR-027). Each is the gate in force with a label of its own,
/// so its hash marks the captures taken under it apart from the standard ones; `none` is the standard capture.
enum CaptureExperiment: String, CaseIterable, Identifiable {
  case none
  /// Owner 2026-12-04: no light-level window, everything else unchanged.
  case lightTest = "light_test"
  /// The screen turns white at full brightness around the face; every limit unchanged.
  case screenLight = "screen_light"
  /// The light message says which way to turn; every limit unchanged.
  case turnGuide = "turn_guide"
  /// Both of the above together (owner 2026-12-20: «نختار بينها او ندمج بينهم»); every limit unchanged.
  case screenTurn = "screen_turn"
  /// The front depth camera records a depth map with every frame; no light-level and no side-light limit.
  case depth
  /// Owner 2026-12-23: the depth capture taken much closer, with the whole screen white at full brightness while
  /// the frames are taken, so the screen is the main light on the face. Offered to the owner first (ADR-029).
  case depthFlash = "depth_flash"
  /// Owner 2026-12-23: the depth capture with the head-turn, distance and centring limits opened wide, to see
  /// whether the depth shape stays the same without them (ADR-030). The owner's own captures only.
  case depthWide = "depth_wide"

  var id: String { rawValue }
  /// The front depth camera records with every frame in these.
  var usesDepth: Bool { self == .depth || self == .depthFlash || self == .depthWide }
}

struct BurstOutcome {
  let status: BurstResult.Status
  let frames: [BurstFrameRecord]
  let topRejectReason: String?
}

final class CameraService: SpoolCamera, @unchecked Sendable {
  static let shared = CameraService()

  private let module = FaceTypeClientCamera()
  private var controller: FaceTypeClientCameraController { .shared }

  /// The gate config the app ships (canonical JSON from docs/fixtures/client/gate.json, bundled as
  /// gate-config.json) and its hash: the default, and the fallback when the server cannot be reached.
  private let bundledJSON: String
  private let bundledGate: FaceTypeClientGate?
  /// ADR-026: the capture settings the server says are in force for everybody (the owner's, or the default),
  /// fetched at the start of each capture. nil until fetched, or after a failed fetch (the bundled gate applies).
  private var serverJSON: String?
  private var serverGate: FaceTypeClientGate?
  /// Where the gate in force came from, recorded in every capture's camera descriptor (`gate_source`):
  /// `bundled` (not fetched yet), `server_default`, `server_owner`, or `bundled_fallback:<reason>`.
  private(set) var gateSource = "bundled"
  /// The owner's light test (super admin only, owner 2026-12-04): the gate in force with the light-level window
  /// opened to every level the camera can meter, so captures at several light levels can be compared. Every other
  /// check (clipping, dark areas, cheek balance, motion, pose, distance, expression) is unchanged, the level is still
  /// recorded with every frame, and its own hash marks these captures apart from the standard ones.
  private var lightTestJSON: String
  private var lightTestGate: FaceTypeClientGate?
  /// The other experiments' gates (ADR-027), rebuilt whenever the standard gate changes.
  private var variants: [CaptureExperiment: (json: String, gate: FaceTypeClientGate)] = [:]
  /// Set on the capture tips card; reset to `none` each time the capture screen opens.
  var experiment: CaptureExperiment = .none
  var lightTest: Bool {
    get { experiment == .lightTest }
    set { experiment = newValue ? .lightTest : .none }
  }

  private var standardJSON: String { serverGate != nil ? (serverJSON ?? bundledJSON) : bundledJSON }
  private var standardGate: FaceTypeClientGate? { serverGate ?? bundledGate }
  var gateJSON: String {
    if lightTest && lightTestGate != nil { return lightTestJSON }
    return variants[experiment]?.json ?? standardJSON
  }
  var gate: FaceTypeClientGate? {
    if lightTest && lightTestGate != nil { return lightTestGate }
    return variants[experiment]?.gate ?? standardGate
  }

  /// ADR-028 (owner 2026-12-20): the depth capture is the capture wherever the phone has a front depth camera and
  /// the gate's depth variant decodes; the plain photo capture everywhere else. The other experiments of ADR-027
  /// are no longer offered.
  var availableExperiments: [CaptureExperiment] {
    CaptureExperiment.allCases.filter { experiment in
      switch experiment {
      case .none: return true
      case .depth, .depthFlash, .depthWide: return variants[experiment] != nil && FaceTypeClientCameraController.depthCamera() != nil
      default: return false
      }
    }
  }

  /// What a capture starts in: depth where this phone can, else the plain capture.
  var defaultExperiment: CaptureExperiment { availableExperiments.contains(.depth) ? .depth : .none }

  private func rebuildVariants(from json: String) {
    variants = [:]
    for experiment in [CaptureExperiment.screenLight, .turnGuide, .screenTurn, .depth, .depthFlash, .depthWide] {
      guard let text = Self.variant(of: json, experiment),
        case .success(let parsed) = FaceTypeClientGate.parse(text)
      else { continue }
      variants[experiment] = (text, parsed)
    }
  }

  /// The standard gate labelled with the experiment. Only `depth` changes limits: the light-level window and the
  /// side-light band are opened (the depth camera lights the face itself); every other limit is the standard one.
  static func variant(of json: String, _ experiment: CaptureExperiment) -> String? {
    if experiment == .lightTest { return lightTestVariant(of: json) }
    guard experiment != .none, let data = json.data(using: .utf8),
      var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      var light = object["light"] as? [String: Any], var labels = object["labels"] as? [String: Any]
    else { return nil }
    labels[FaceTypeClientCameraController.experimentLabel] = experiment.rawValue
    if experiment.usesDepth {
      light["ev100"] = [-20, 30]
      light["cheekImbalance"] = [0, 1000]
      light["cheekRatio"] = [0.001, 1000]
    }
    if experiment == .depthFlash {
      // The close distance and the face-width ceiling that goes with it are first values to try (ADR-029), not
      // measured ones: about half the standard distance, so the screen gives about four times the light.
      guard var distance = object["distance"] as? [String: Any], var size = object["size"] as? [String: Any] else { return nil }
      distance["enterCm"] = Self.flashEnterCm
      distance["exitCm"] = Self.flashExitCm
      size["maxFaceWidthFrac"] = Self.flashMaxFaceWidthFrac
      object["distance"] = distance
      object["size"] = size
    }
    if experiment == .depthWide {
      // ADR-030: wide limits to try, none measured. The turn limits go from 2 to 10 degrees, the distance from
      // 49–51 to 30–60 cm, and the face may sit anywhere in the middle 40 % of the picture.
      guard var distance = object["distance"] as? [String: Any], var size = object["size"] as? [String: Any],
        var pose = object["pose"] as? [String: Any], var centre = object["centre"] as? [String: Any]
      else { return nil }
      pose["enterDeg"] = 10
      pose["exitDeg"] = 12
      pose["rollMessageDeg"] = 10
      distance["enterCm"] = [30, 60]
      distance["exitCm"] = [28, 62]
      size["maxFaceWidthFrac"] = 0.9
      centre["eyeMidX"] = [0.3, 0.7]
      centre["faceCentreY"] = [0.3, 0.7]
      object["pose"] = pose
      object["distance"] = distance
      object["size"] = size
      object["centre"] = centre
    }
    object["light"] = light
    object["labels"] = labels
    return FaceTypeClientCanonicalJSON.serialize(object)
  }

  /// ADR-029, first values to try (my choice, not measured): the flash capture's distance window and how much of the
  /// picture's width the face may fill at that distance.
  static let flashEnterCm: [Int] = [24, 26]
  static let flashExitCm: [Int] = [23, 27]
  static let flashMaxFaceWidthFrac: Double = 0.9

  private init() {
    let url = Bundle.main.url(forResource: "gate-config", withExtension: "json")
    bundledJSON = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    if case .success(let parsed) = FaceTypeClientGate.parse(bundledJSON) { bundledGate = parsed } else { bundledGate = nil }
    lightTestJSON = Self.lightTestVariant(of: bundledJSON) ?? ""
    if case .success(let parsed) = FaceTypeClientGate.parse(lightTestJSON) { lightTestGate = parsed } else { lightTestGate = nil }
    rebuildVariants(from: bundledJSON)
  }

  /// ADR-026: adopts the server's capture settings (the body of GET /client/capture-settings). The config must
  /// decode and validate exactly like the bundled one; its hash is computed here over the canonical JSON, as for
  /// the bundled gate, and is what every frame records. Anything else leaves the bundled gate in force and says why.
  @discardableResult
  func adoptServerSettings(_ body: Data) -> Bool {
    guard
      let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
      let config = object["config"] as? [String: Any],
      let canonical = FaceTypeClientCanonicalJSON.serialize(config)
    else {
      useBundled(reason: "unreadable")
      return false
    }
    guard case .success(let parsed) = FaceTypeClientGate.parse(canonical) else {
      useBundled(reason: "invalid")
      return false
    }
    serverJSON = canonical
    serverGate = parsed
    let source = (object["source"] as? String) == "owner" ? "server_owner" : "server_default"
    let sent = object["hash"] as? String
    gateSource = sent == nil || sent == parsed.hash ? source : source + ":hash_differs"
    lightTestJSON = Self.lightTestVariant(of: canonical) ?? ""
    if case .success(let lt) = FaceTypeClientGate.parse(lightTestJSON) { lightTestGate = lt } else { lightTestGate = nil }
    rebuildVariants(from: canonical)
    return true
  }

  /// The server could not be asked (offline, timeout, an error): the bundled default applies, and the capture says so.
  func useBundled(reason: String) {
    serverJSON = nil
    serverGate = nil
    gateSource = "bundled_fallback:" + reason
    lightTestJSON = Self.lightTestVariant(of: bundledJSON) ?? ""
    if case .success(let parsed) = FaceTypeClientGate.parse(lightTestJSON) { lightTestGate = parsed } else { lightTestGate = nil }
    rebuildVariants(from: bundledJSON)
  }

  /// The standard gate with `light.ev100` opened to [-20, 30] and labelled "light_test"; canonical JSON.
  static func lightTestVariant(of json: String) -> String? {
    guard let data = json.data(using: .utf8),
      var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      var light = object["light"] as? [String: Any], var labels = object["labels"] as? [String: Any]
    else { return nil }
    light["ev100"] = [-20, 30]
    labels["light.ev100"] = "light_test"
    object["light"] = light
    object["labels"] = labels
    return FaceTypeClientCanonicalJSON.serialize(object)
  }

  var lightTestAvailable: Bool { lightTestGate != nil }

  var gateHash: String { gate?.hash ?? "" }

  func capabilities() async -> [String: Any]? {
    await withCheckedContinuation { continuation in
      module.getCapabilities({ value in continuation.resume(returning: value as? [String: Any]) },
                             rejecter: { _, _, _ in continuation.resume(returning: nil) })
    }
  }

  func startBurst() async throws -> BurstOutcome {
    guard let burst = gate?.config.burst else { throw SpoolNativeError(code: "internal") }
    let options: NSDictionary = [
      "targetFrames": burst.targetFrames, "maxDurationMs": burst.maxDurationMs, "minSpacingMs": burst.minSpacingMs,
      "minCoverageMs": burst.minCoverageMs,
    ]
    let payload: [String: Any] = try await withCheckedThrowingContinuation { continuation in
      module.startBurst(
        options,
        resolver: { value in continuation.resume(returning: value as? [String: Any] ?? [:]) },
        rejecter: { code, _, _ in continuation.resume(throwing: SpoolNativeError(code: code ?? "internal")) })
    }
    let frames = (payload["frames"] as? [[String: Any]] ?? []).compactMap { f -> BurstFrameRecord? in
      guard let id = f["id"] as? String, let sha = f["sha256"] as? String else { return nil }
      return BurstFrameRecord(
        id: id, width: (f["width"] as? NSNumber)?.intValue ?? 0, height: (f["height"] as? NSNumber)?.intValue ?? 0,
        sha256: sha, bytes: (f["bytes"] as? NSNumber)?.intValue ?? 0)
    }
    let status = BurstResult.Status(rawValue: payload["status"] as? String ?? "") ?? .partial
    return BurstOutcome(status: status, frames: frames, topRejectReason: payload["topRejectReason"] as? String)
  }

  func cancelBurst() async {
    await withCheckedContinuation { continuation in
      module.cancelBurst({ _ in continuation.resume() }, rejecter: { _, _, _ in continuation.resume() })
    }
  }

  // MARK: SpoolCamera

  func uploadFrame(id: String, url: String, headers: [String: String]) async throws -> Int {
    let target: NSDictionary = ["url": url, "method": "PUT", "headers": headers]
    return try await withCheckedThrowingContinuation { continuation in
      module.uploadFrame(
        id, target: target,
        resolver: { value in
          continuation.resume(returning: ((value as? [String: Any])?["status"] as? NSNumber)?.intValue ?? 0)
        },
        rejecter: { code, _, _ in continuation.resume(throwing: SpoolNativeError(code: code ?? "upload_failed")) })
    }
  }

  func deleteFrames(_ ids: [String]) {
    guard !ids.isEmpty else { return }
    controller.spool.delete(ids: ids)
  }

  func listSpool() throws -> [(id: String, createdAtMs: Double)] {
    do {
      return try controller.spool.list().compactMap { entry in
        guard let id = entry["id"] as? String else { return nil }
        return (id, (entry["createdAtMs"] as? NSNumber)?.doubleValue ?? 0)
      }
    } catch let error as FaceTypeClientSpoolError {
      throw SpoolNativeError(code: error.code)
    }
  }

  func frameMeta(id: String) -> [String: Any]? {
    try? controller.spool.openMeta(id: id)
  }
}

/// The live camera preview with its measure/progress/error events.
struct CameraPreview: UIViewRepresentable {
  let active: Bool
  let gateJSON: String
  let onMeasure: (FrameMeasure) -> Void
  let onProgress: (_ accepted: Int, _ topRejectReason: String?) -> Void
  let onError: (String) -> Void

  func makeUIView(context: Context) -> FaceTypeClientCameraView {
    let view = FaceTypeClientCameraView(frame: .zero)
    view.gateConfig = gateJSON
    return view
  }

  func updateUIView(_ view: FaceTypeClientCameraView, context: Context) {
    view.onFrameMeasure = { payload in onMeasure(FrameMeasure(payload: payload ?? [:])) }
    view.onBurstProgress = { payload in
      onProgress((payload?["accepted"] as? NSNumber)?.intValue ?? 0, payload?["topRejectReason"] as? String)
    }
    view.onError = { payload in onError(payload?["code"] as? String ?? "internal") }
    if view.gateConfig != gateJSON { view.gateConfig = gateJSON }
    if view.active != active { view.active = active }
  }

  static func dismantleUIView(_ view: FaceTypeClientCameraView, coordinator: ()) {
    view.active = false
  }
}
