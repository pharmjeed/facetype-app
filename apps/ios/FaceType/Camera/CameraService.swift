//
//  CameraService.swift
//  Async Swift over the moved camera module (FaceTypeClientCamera + controller + native spool), and the
//  SwiftUI view around FaceTypeClientCameraView. Nothing here measures or decides: the controller does,
//  exactly as it did under React Native.
//

import AVFoundation
import SwiftUI
import UIKit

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
  /// Set on the capture tips card; reset to false each time the capture screen opens.
  var lightTest = false

  private var standardJSON: String { serverGate != nil ? (serverJSON ?? bundledJSON) : bundledJSON }
  private var standardGate: FaceTypeClientGate? { serverGate ?? bundledGate }
  var gateJSON: String { lightTest && lightTestGate != nil ? lightTestJSON : standardJSON }
  var gate: FaceTypeClientGate? { lightTest && lightTestGate != nil ? lightTestGate : standardGate }

  private init() {
    let url = Bundle.main.url(forResource: "gate-config", withExtension: "json")
    bundledJSON = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    if case .success(let parsed) = FaceTypeClientGate.parse(bundledJSON) { bundledGate = parsed } else { bundledGate = nil }
    lightTestJSON = Self.lightTestVariant(of: bundledJSON) ?? ""
    if case .success(let parsed) = FaceTypeClientGate.parse(lightTestJSON) { lightTestGate = parsed } else { lightTestGate = nil }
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
    return true
  }

  /// The server could not be asked (offline, timeout, an error): the bundled default applies, and the capture says so.
  func useBundled(reason: String) {
    serverJSON = nil
    serverGate = nil
    gateSource = "bundled_fallback:" + reason
    lightTestJSON = Self.lightTestVariant(of: bundledJSON) ?? ""
    if case .success(let parsed) = FaceTypeClientGate.parse(lightTestJSON) { lightTestGate = parsed } else { lightTestGate = nil }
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
