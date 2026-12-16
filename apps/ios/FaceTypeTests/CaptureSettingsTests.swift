//
//  CaptureSettingsTests.swift
//  ADR-026: the owner's capture settings. The editor shows the gate in the owner's units and writes back exactly the
//  numbers it showed (the default survives a round trip byte for byte, so its hash is unchanged); a pair never
//  crosses; the values that follow from others keep the server's rules; the camera adopts the server's settings
//  only when they decode and validate like the bundled gate, and otherwise records why it fell back.
//

import XCTest

@testable import FaceType_AI

final class CaptureSettingsTests: XCTestCase {
  private func gateFixture() throws -> [String: Any] {
    let bundle = Bundle(for: CaptureSettingsTests.self)
    let url = try XCTUnwrap(
      bundle.url(forResource: "gate", withExtension: "json", subdirectory: "client")
        ?? bundle.url(forResource: "gate", withExtension: "json"))
    return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
  }

  private var specs: [CaptureSettingSpec] { CaptureSettingsLayout.groups.flatMap(\.specs) }

  private func canonical(_ value: JSONValue) -> String? { FaceTypeClientCanonicalJSON.serialize(value.any) }

  func testTheDefaultSurvivesTheEditorUnchanged() throws {
    let fixture = try gateFixture()
    let config = JSONValue(any: fixture["config"])
    let draft = CaptureSettingsDraft(config: config, specs: specs)
    XCTAssertEqual(draft.values["light.ev100"], [4.5, 10])
    XCTAssertEqual(draft.values["light.cheekImbalance"], [3, 9], "side light is shown in whole percents")
    XCTAssertEqual(draft.values["distance.enterCm"], [49, 51])
    XCTAssertEqual(Set(draft.values.keys), [
      "light.ev100", "light.cheekImbalance", "distance.enterCm", "pose.enterDeg", "pose.rollMessageDeg",
    ], "only the five values shown during the capture are edited")
    let back = draft.config(over: config, default: config, specs: specs)
    XCTAssertEqual(canonical(back), fixture["canonical_json"] as? String)
  }

  func testEditedValuesAreWrittenInServerUnitsWithTheirFollowers() throws {
    let fixture = try gateFixture()
    let config = JSONValue(any: fixture["config"])
    var draft = CaptureSettingsDraft(config: config, specs: specs)
    draft.values["light.ev100"] = [6, 11.5]
    draft.values["light.cheekImbalance"] = [2, 12]
    draft.values["distance.enterCm"] = [45, 55]
    draft.values["pose.enterDeg"] = [3.5]
    let out = draft.config(over: config, default: config, specs: specs)
    XCTAssertEqual(out.at("light.ev100")?.numbers, [6, 11.5])
    XCTAssertEqual(out.at("light.cheekImbalance")?.numbers, [0.015, 0.125])
    // The outer cheek bound widens to let the wider side-light window through.
    let ratio = try XCTUnwrap(out.at("light.cheekRatio")?.numbers)
    XCTAssertLessThanOrEqual(ratio[0], 1 / 1.125)
    XCTAssertGreaterThanOrEqual(ratio[1], 1.125)
    XCTAssertEqual(out.at("distance.exitCm")?.numbers, [44, 56])
    XCTAssertEqual(out.at("pose.exitDeg")?.numbers, [4.5])
    XCTAssertEqual(out.at("size.minFaceWidthPx")?.numbers, config.at("size.minFaceWidthPx")?.numbers)
    // What is saved is still a gate the camera accepts.
    let json = try XCTUnwrap(canonical(out))
    guard case .success = FaceTypeClientGate.parse(json) else { return XCTFail("the edited gate does not parse") }
  }

  func testSidePercentsRoundTrip() {
    let side = specs.first { $0.path == "light.cheekImbalance" }!
    for percent in stride(from: 0.0, through: 50, by: 1) {
      XCTAssertEqual(side.shown(side.stored(percent, low: true), low: true), percent)
      XCTAssertEqual(side.shown(side.stored(percent, low: false), low: false), percent)
    }
    XCTAssertEqual(side.stored(3, low: true), 0.025)
    XCTAssertEqual(side.stored(9, low: false), 0.095)
    XCTAssertEqual(side.stored(0, low: true), 0)
  }

  func testTheConsoleReadsTheSettingsShape() throws {
    let fixture = try gateFixture()
    let config = try XCTUnwrap(fixture["config"])
    let body: [String: Any] = [
      "config": config, "hash": fixture["sha256"]!, "default_config": config, "default_hash": fixture["sha256"]!,
      "overridden": false, "changed_at": NSNull(), "changed_action": NSNull(), "changed_by": NSNull(),
      "changed_by_me": false,
      "fields": [
        ["path": "light.ev100", "low": 1, "high": 15, "step": 0.1, "pair": true, "integer": false,
         "value": [4.5, 10], "default": [4.5, 10]],
        ["path": "burst.targetFrames", "low": 10, "high": 10, "step": 1, "pair": false, "integer": true,
         "value": 10, "default": 10],
      ],
    ]
    let data = try JSONSerialization.data(withJSONObject: body)
    let settings = try JSONDecoder().decode(SuperCaptureSettings.self, from: data)
    XCTAssertFalse(settings.overridden)
    XCTAssertEqual(settings.fields[0].value.numbers, [4.5, 10])
    XCTAssertEqual(settings.fields[1].default.numbers, [10])
    XCTAssertEqual(settings.config.at("light.cheekImbalance")?.numbers, [0.025, 0.095])
  }

  func testTheCameraAdoptsOnlyAValidServerGateAndRecordsTheSource() throws {
    let fixture = try gateFixture()
    let camera = CameraService.shared
    defer { camera.useBundled(reason: "test") }
    var config = try XCTUnwrap(fixture["config"] as? [String: Any])
    var light = try XCTUnwrap(config["light"] as? [String: Any])
    light["ev100"] = [6, 11.5]
    config["light"] = light
    let good = try JSONSerialization.data(withJSONObject: ["config": config, "source": "owner"])
    XCTAssertTrue(camera.adoptServerSettings(good))
    XCTAssertEqual(camera.gateSource, "server_owner")
    XCTAssertEqual(camera.gate?.config.light.ev100, [6, 11.5])
    XCTAssertNotEqual(camera.gateHash, fixture["sha256"] as? String)
    XCTAssertTrue(camera.gateJSON.contains("\"ev100\":[6,11.5]"))

    var broken = config
    broken["faces"] = ["maxFaces": 1]
    let bad = try JSONSerialization.data(withJSONObject: ["config": broken, "source": "owner"])
    XCTAssertFalse(camera.adoptServerSettings(bad))
    XCTAssertEqual(camera.gateSource, "bundled_fallback:invalid")
    XCTAssertEqual(camera.gateHash, fixture["sha256"] as? String)

    let same = try JSONSerialization.data(
      withJSONObject: ["config": fixture["config"]!, "hash": fixture["sha256"]!, "source": "default"])
    XCTAssertTrue(camera.adoptServerSettings(same))
    XCTAssertEqual(camera.gateSource, "server_default")
    XCTAssertEqual(camera.gateHash, fixture["sha256"] as? String)
  }
}
