//
//  SuperCaptureSettingsView.swift
//  «إعدادات التصوير» (ADR-026; owner 2026-12-16: «اريد ايضا ان تجعل عندي في التطبيق ك ادمن اعدادات التصوير يمكنني ان
//  اغير بها واحفظها ويبدأ تطبيقها على الكل من عندي في الجوال، ويوجد زر اعدادات ديفولت اذا اخترته يرجع كل شيء», then
//  «اغير في درجتها اقصد»). Every value has a slider and a stepper with the exact number shown live; a [low, high] pair is
//  two linked controls that cannot cross. «حفظ» applies to everybody from the next capture; «الإعدادات الافتراضية»
//  puts the bundled gate back after a confirmation. The hard bounds come from the server; it checks them again.
//

import SwiftUI

/// How one gate value is shown: its label, the factor from server units to the shown units, the step and decimals.
struct CaptureSettingSpec: Identifiable {
  enum Kind {
    /// The shown number is the server number × `scale`.
    case scaled(Double)
    /// Side light: whole percents, the server stores the ±0.5 % limits around them (ADR-023).
    case sidePercent
  }

  let path: String
  let label: String
  let kind: Kind
  let step: Double
  let decimals: Int
  var id: String { path }

  /// Server value → shown value.
  func shown(_ value: Double, low: Bool) -> Double {
    switch kind {
    case .scaled(let scale): return Self.round(value * scale, decimals)
    case .sidePercent:
      if low { return value <= 0 ? 0 : (value * 100 + 0.5).rounded() }
      return (value * 100 - 0.5).rounded()
    }
  }

  /// Shown value → server value (rounded to six decimals so 3 % − 0.5 % is 0.025, not 0.024999…).
  func stored(_ shown: Double, low: Bool) -> Double {
    switch kind {
    case .scaled(let scale): return Self.round(shown / scale, 6)
    case .sidePercent:
      if low { return shown <= 0 ? 0 : Self.round(shown / 100 - 0.005, 6) }
      return Self.round(shown / 100 + 0.005, 6)
    }
  }

  func text(_ shown: Double) -> String { String(format: "%.\(decimals)f", shown) }

  static func round(_ value: Double, _ decimals: Int) -> Double {
    let factor = pow(10, Double(decimals))
    return (value * factor).rounded() / factor
  }
}

struct CaptureSettingGroup: Identifiable {
  let id: String
  let specs: [CaptureSettingSpec]
}

enum CaptureSettingsLayout {
  /// The values the owner sets. The others in the server's list follow from them (see `derive`).
  static var groups: [CaptureSettingGroup] {
    func spec(_ path: String, _ key: String, _ kind: CaptureSettingSpec.Kind, _ step: Double, _ decimals: Int)
      -> CaptureSettingSpec
    {
      CaptureSettingSpec(path: path, label: s("admin.settings_f.\(key)"), kind: kind, step: step, decimals: decimals)
    }
    return [
      CaptureSettingGroup(id: "light", specs: [
        spec("light.ev100", "ev100", .scaled(1), 0.1, 1),
        spec("light.cheekImbalance", "side", .sidePercent, 1, 0),
        spec("light.maxClipFrac", "clip", .scaled(100), 0.5, 1),
        spec("light.maxCrushFrac", "crush", .scaled(100), 0.5, 1),
      ]),
      CaptureSettingGroup(id: "distance", specs: [spec("distance.enterCm", "distance", .scaled(1), 1, 0)]),
      CaptureSettingGroup(id: "angles", specs: [
        spec("pose.enterDeg", "pose", .scaled(1), 0.5, 1),
        spec("pose.rollMessageDeg", "roll", .scaled(1), 0.5, 1),
      ]),
      CaptureSettingGroup(id: "place", specs: [
        spec("size.minFaceWidthPx", "min_width", .scaled(1), 10, 0),
        spec("size.maxFaceWidthFrac", "max_width", .scaled(100), 5, 0),
        spec("centre.eyeMidX", "eye_x", .scaled(100), 1, 0),
        spec("centre.faceCentreY", "face_y", .scaled(100), 1, 0),
        spec("centre.edgeMarginFrac", "edge", .scaled(100), 1, 0),
      ]),
      CaptureSettingGroup(id: "sharp", specs: [
        spec("sharpness.minRelativeToBurstMax", "sharp", .scaled(100), 5, 0),
        spec("motion.maxBlurFrac", "blur", .scaled(100), 0.05, 2),
      ]),
      CaptureSettingGroup(id: "face", specs: [
        spec("expression.maxSmile", "smile", .scaled(100), 5, 0),
        spec("expression.maxJawOpen", "jaw", .scaled(100), 1, 0),
        spec("eyes.maxBlink", "blink", .scaled(100), 5, 0),
        spec("eyes.minRelativeOpening", "eyes_open", .scaled(100), 5, 0),
      ]),
      CaptureSettingGroup(id: "burst", specs: [
        spec("burst.targetFrames", "frames", .scaled(1), 1, 0),
        spec("burst.maxDurationMs", "duration", .scaled(0.001), 10, 0),
      ]),
    ]
  }

  /// The values that follow from the ones the owner sets, so a saved config always passes the server's rules:
  /// the guidance limits one step outside the capture limits (distance ±1 cm, angles +1°, as in the default),
  /// the preferred face width never below the smallest, and the cheek-ratio outer bound wide enough for the side
  /// light window (the default bound while it is wide enough).
  static func derive(_ config: JSONValue, default base: JSONValue) -> JSONValue {
    var out = config
    if let enter = out.at("distance.enterCm")?.numbers, enter.count == 2 {
      out = out.setting("distance.exitCm", .array([.number(max(20, enter[0] - 1)), .number(min(95, enter[1] + 1))]))
    }
    if let enter = out.at("pose.enterDeg")?.numbers?.first {
      out = out.setting("pose.exitDeg", .number(enter + 1))
    }
    if let minWidth = out.at("size.minFaceWidthPx")?.numbers?.first,
      let preferred = base.at("size.preferredFaceWidthPx")?.numbers?.first
    {
      out = out.setting("size.preferredFaceWidthPx", .number(max(preferred, minWidth)))
    }
    if let side = out.at("light.cheekImbalance")?.numbers, side.count == 2,
      let ratio = base.at("light.cheekRatio")?.numbers, ratio.count == 2
    {
      let ceiling = 1 + side[1]
      if ratio[1] >= ceiling && ratio[0] <= 1 / ceiling {
        out = out.setting("light.cheekRatio", .array(ratio.map(JSONValue.number)))
      } else {
        let low = (1 / ceiling * 1000).rounded(.down) / 1000
        let high = (ceiling * 1000).rounded(.up) / 1000
        out = out.setting("light.cheekRatio", .array([.number(low), .number(high)]))
      }
    }
    return out
  }
}

/// The draft the screen edits: shown numbers, one or two per path.
struct CaptureSettingsDraft: Equatable {
  var values: [String: [Double]] = [:]

  init() {}

  init(config: JSONValue, specs: [CaptureSettingSpec]) {
    for spec in specs {
      guard let numbers = config.at(spec.path)?.numbers else { continue }
      values[spec.path] = numbers.enumerated().map { spec.shown($0.element, low: numbers.count == 2 && $0.offset == 0) }
    }
  }

  /// The config to save: `base` with every edited value put back in server units, then the derived values.
  func config(over base: JSONValue, default defaults: JSONValue, specs: [CaptureSettingSpec]) -> JSONValue {
    var out = base
    for spec in specs {
      guard let shown = values[spec.path] else { continue }
      if shown.count == 2 {
        out = out.setting(
          spec.path,
          .array([.number(spec.stored(shown[0], low: true)), .number(spec.stored(shown[1], low: false))]))
      } else if let one = shown.first {
        out = out.setting(spec.path, .number(spec.stored(one, low: false)))
      }
    }
    return CaptureSettingsLayout.derive(out, default: defaults)
  }
}

struct SuperCaptureSettingsView: View {
  @ObservedObject var admin: SuperAdminModel
  @State private var draft = CaptureSettingsDraft()
  @State private var loadedHash: String?
  @State private var confirmReset = false

  private var groups: [CaptureSettingGroup] { CaptureSettingsLayout.groups }
  private var specs: [CaptureSettingSpec] { groups.flatMap(\.specs) }

  private var saved: CaptureSettingsDraft? {
    admin.captureSettings.map { CaptureSettingsDraft(config: $0.config, specs: specs) }
  }

  private var defaults: CaptureSettingsDraft? {
    admin.captureSettings.map { CaptureSettingsDraft(config: $0.default_config, specs: specs) }
  }

  private var dirty: Bool { saved.map { $0 != draft } ?? false }

  var body: some View {
    List {
      if let settings = admin.captureSettings {
        Section {
          Text(s(settings.overridden ? "admin.settings_state_owner" : "admin.settings_state_default"))
            .font(.subheadline.weight(.semibold))
            .accessibilityIdentifier("admin.settings.state")
          Text(changedLine(settings)).font(.footnote).foregroundStyle(.secondary)
          Text(s("admin.settings_note")).font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(groups) { group in
          Section {
            ForEach(group.specs.filter { fieldFor($0.path, in: settings) != nil }) { spec in
              if let field = fieldFor(spec.path, in: settings) {
                CaptureSettingRow(
                  spec: spec, field: field, values: binding(spec.path),
                  saved: saved?.values[spec.path], defaults: defaults?.values[spec.path])
              }
            }
          } header: {
            Text(s("admin.settings_g.\(group.id)"))
          }
        }
        Section {
          if dirty {
            Text(s("admin.settings_unsaved")).font(.footnote).foregroundStyle(Color.orange)
          }
          Button {
            let config = draft.config(over: settings.config, default: settings.default_config, specs: specs)
            Task { await admin.saveCaptureSettings(config) }
          } label: {
            HStack {
              Text(s("admin.settings_save")).fontWeight(.semibold)
              if admin.settingsBusy { Spacer(); ProgressView() }
            }
          }
          .disabled(admin.settingsBusy || !dirty)
          .accessibilityIdentifier("admin.settings.save")
          if dirty {
            Button(s("admin.settings_undo")) { if let saved { draft = saved } }
          }
          Button(role: .destructive) {
            confirmReset = true
          } label: {
            Text(s("admin.settings_default"))
          }
          .disabled(admin.settingsBusy)
          .accessibilityIdentifier("admin.settings.default")
          if let note = admin.settingsNote { noteView(note) }
        }
      } else if admin.settingsNote == "load_failed" {
        Text(s("admin.settings_load_failed")).foregroundStyle(Color.red)
      } else {
        ProgressView()
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle(s("admin.settings"))
    .confirmationDialog(s("admin.settings_default_confirm"), isPresented: $confirmReset, titleVisibility: .visible) {
      Button(s("admin.settings_default_do"), role: .destructive) {
        Task { await admin.resetCaptureSettings() }
      }
    }
    .task {
      admin.settingsNote = nil
      await admin.loadCaptureSettings()
    }
    .onChange(of: admin.captureSettings?.hash) { _ in adoptSaved(force: false) }
    .onChange(of: admin.captureSettings?.changed_at) { _ in adoptSaved(force: true) }
    .onAppear { adoptSaved(force: false) }
  }

  private func adoptSaved(force: Bool) {
    guard let settings = admin.captureSettings, let saved else { return }
    if force || loadedHash != settings.hash || draft.values.isEmpty {
      draft = saved
      loadedHash = settings.hash
    }
  }

  private func fieldFor(_ path: String, in settings: SuperCaptureSettings) -> SuperCaptureSettingsField? {
    settings.fields.first { $0.path == path }
  }

  private func binding(_ path: String) -> Binding<[Double]> {
    Binding(get: { draft.values[path] ?? [] }, set: { draft.values[path] = $0 })
  }

  private func changedLine(_ settings: SuperCaptureSettings) -> String {
    guard let at = settings.changed_at else { return s("admin.settings_changed_none") }
    var who = (settings.changed_by_me ?? false) ? s("admin.settings_by_me") : (settings.changed_by ?? "—")
    if settings.changed_action == "reset" { who += " " + s("admin.settings_was_reset") }
    return s("admin.settings_changed", ["when": SuperAdminText.when(at), "who": who])
  }

  @ViewBuilder
  private func noteView(_ note: String) -> some View {
    switch note {
    case "saved": Text(s("admin.settings_saved")).font(.footnote).foregroundStyle(Color.green)
    case "reset": Text(s("admin.settings_reset_done")).font(.footnote).foregroundStyle(Color.green)
    case "refused":
      VStack(alignment: .leading, spacing: 4) {
        Text(s("admin.settings_refused")).font(.footnote).foregroundStyle(Color.red)
        ForEach(admin.settingsProblems, id: \.self) { problem in
          Text(problem).font(.caption2.monospaced()).foregroundStyle(Color.red)
            .environment(\.layoutDirection, .leftToRight)
        }
      }
    case "load_failed": Text(s("admin.settings_load_failed")).font(.footnote).foregroundStyle(Color.red)
    default: Text(s("admin.settings_failed")).font(.footnote).foregroundStyle(Color.red)
    }
  }
}

/// One value: a slider and a stepper per number (two linked ones for a [low, high] pair, which cannot cross), the
/// exact number live, and the saved and default values beside it.
struct CaptureSettingRow: View {
  let spec: CaptureSettingSpec
  let field: SuperCaptureSettingsField
  @Binding var values: [Double]
  let saved: [Double]?
  let defaults: [Double]?

  private var low: Double { spec.shown(field.low, low: true) }
  private var high: Double { spec.shown(field.high, low: false) }
  private var fixed: Bool { high <= low }

  private func line(_ numbers: [Double]?) -> String {
    guard let numbers, !numbers.isEmpty else { return "—" }
    return numbers.map(spec.text).joined(separator: " … ")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(spec.label).font(.subheadline)
        Spacer()
        Text(line(values)).font(.body.monospacedDigit().weight(.semibold))
          .foregroundStyle(values == saved ?? [] ? Color.primary : Color.orange)
          .accessibilityIdentifier("admin.settings.value.\(spec.path)")
      }
      if fixed {
        Text(s("admin.settings_fixed")).font(.caption).foregroundStyle(.secondary)
      } else if values.count == 2 {
        control(index: 0, title: s("admin.settings_from"))
        control(index: 1, title: s("admin.settings_to"))
      } else if values.count == 1 {
        control(index: 0, title: nil)
      }
      HStack(spacing: 12) {
        Text(s("admin.settings_saved_value", ["value": line(saved)]))
        Text(s("admin.settings_default_value", ["value": line(defaults)]))
      }
      .font(.caption).foregroundStyle(.secondary)
    }
    .padding(.vertical, 4)
  }

  /// The bounds of one number: a pair's low end cannot pass its high end, nor the high end its low end.
  private func range(_ index: Int) -> ClosedRange<Double> {
    guard values.count == 2 else { return low...high }
    return index == 0 ? low...max(low, values[1]) : min(high, values[0])...high
  }

  private func clamp(_ value: Double, _ index: Int) -> Double {
    let r = range(index)
    let stepped = CaptureSettingSpec.round((value / spec.step).rounded() * spec.step, max(spec.decimals, 2))
    return min(r.upperBound, max(r.lowerBound, CaptureSettingSpec.round(stepped, spec.decimals)))
  }

  private func number(_ index: Int) -> Binding<Double> {
    Binding(
      get: { index < values.count ? values[index] : low },
      set: { newValue in
        guard index < values.count else { return }
        var copy = values
        copy[index] = clamp(newValue, index)
        values = copy
      })
  }

  @ViewBuilder
  private func control(index: Int, title: String?) -> some View {
    let r = range(index)
    HStack(spacing: 8) {
      if let title { Text(title).font(.caption).frame(minWidth: 28, alignment: .leading) }
      if r.upperBound > r.lowerBound {
        Slider(value: number(index), in: r)
      } else {
        Spacer()
      }
      Stepper(value: number(index), in: r, step: spec.step) {
        Text(spec.text(index < values.count ? values[index] : low)).font(.callout.monospacedDigit())
          .frame(minWidth: 44, alignment: .trailing)
      }
      .fixedSize()
    }
    .accessibilityIdentifier("admin.settings.control.\(spec.path).\(index)")
  }
}
