//
//  SuperPersonView.swift
//  One person in the owner's console (ADR-018): the name and colour the owner gives him, his details as the
//  terms allow them to be shown (shortened), his captures with what the server decided and why, the stored
//  photos, and what his phone reported about each try at the camera.
//  Owner 2026-11-28: «يكون بلون و اسم انا احدده لكل شخص».
//  ADR-019 (owner 2026-12-01): the two research standards (four sections, authoritative; eight sections, comparison
//  only), the personality code the owner knows a person to have, and the 16 codes ranked by nearness of the numbers
//  to the people he labelled. A research display for the owner, not a diagnosis.
//  ADR-021 (owner 2026-12-06): the owner marks a person as a reference for his code, and one section puts the
//  three standards side by side before he decides: four sections, eight sections, the nearest personality.
//  ADR-024 (owner 2026-12-13): «نسبة الارقام المتطابقة مع من يمثل كل شخصية … عند كل تصوير لشخص» and «نسبة التطابق
//  في تصويراته»: every capture against every reference, and his own captures against each other.
//

import SwiftUI
import UIKit

struct SuperPersonView: View {
  @ObservedObject var admin: SuperAdminModel
  let personId: String

  @State private var name = ""
  @State private var color = SuperAdminText.palette[0]
  /// "" = none, else one of the 16 codes.
  @State private var personality = ""
  /// A reference for that code (ADR-021); means nothing while there is no code.
  @State private var reference = false
  /// The person sees the code and its written profile in his own app (ADR-022); nothing while there is no code.
  @State private var shared = false
  @State private var synced = false

  private var detail: SuperPersonDetail? { admin.details[personId] }
  private var person: SuperPerson? { admin.person(personId) }

  private func sync() {
    guard !synced, let label = admin.details[personId]?.person.label else { return }
    name = label.name
    color = label.color
    personality = SuperAdminText.pickerCode(label.personality)
    reference = label.isReference
    shared = label.shared ?? false
    synced = true
  }

  private func masked(_ last4: String?) -> String {
    guard let last4, !last4.isEmpty else { return "–" }
    return "•••• " + last4
  }

  var body: some View {
    List {
      // Owner 2026-12-06: «تظهر لي نتيجة ثلاث معايير قبل اعتماد شخصيته»: the result first, then the decision.
      if let detail {
        adoptionSection(detail.person)
        threeSection(detail)
        selfSection(detail)
        matchSection(detail)
      }
      labelSection
      if let detail {
        detailsSection(detail)
        standardSection(
          detail.person.standards?.k4, title: s("admin.std_k4_title"), note: s("admin.std_k4_note"),
          tint: Color.accentColor)
        standardSection(
          detail.person.standards?.k8, title: s("admin.std_k8_title"), note: s("admin.std_k8_note"),
          tint: Color.orange)
        rankingSection(detail)
        nearestSection(detail)
        placeSection(detail.person)
        capturesSection(detail)
        if !detail.attempts.isEmpty { attemptsSection(detail) }
      } else {
        Section { ProgressView() }
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle(person.map(SuperAdminText.name) ?? s("admin.person"))
    .navigationBarTitleDisplayMode(.inline)
    .refreshable {
      await admin.loadPerson(personId)
      sync()
    }
    .task {
      admin.labelSaved = nil
      await admin.loadPerson(personId)
      sync()
    }
  }

  // MARK: the owner's label

  private var labelSection: some View {
    Section {
      TextField(s("admin.label_name"), text: $name)
        .accessibilityIdentifier("admin.label_name")
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          ForEach(SuperAdminText.palette, id: \.self) { hex in
            Button {
              color = hex
            } label: {
              Circle()
                .fill(Color(hex: hex) ?? Color.gray)
                .frame(width: 30, height: 30)
                .overlay(Circle().stroke(Color.primary, lineWidth: color == hex ? 3 : 0))
                .padding(3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s("admin.label_color"))
          }
        }
      }
      ColorPicker(
        s("admin.label_other_color"),
        selection: Binding(get: { Color(hex: color) ?? Color.blue }, set: { color = $0.hexString }),
        supportsOpacity: false)
      Picker(s("admin.label_personality"), selection: $personality) {
        Text(s("admin.label_personality_none")).tag("")
        ForEach(SuperAdminText.personalityCodes, id: \.self) { code in
          Text(code).tag(code)
        }
      }
      .accessibilityIdentifier("admin.label_personality")
      Toggle(s("admin.label_reference"), isOn: $reference)
        .disabled(personality.isEmpty)
        .accessibilityIdentifier("admin.label_reference")
      Toggle(s("admin.label_shared"), isOn: $shared)
        .disabled(personality.isEmpty)
        .accessibilityIdentifier("admin.label_shared")
      Button {
        let code = personality.isEmpty ? nil : personality
        let isReference = code != nil && reference
        Task {
          await admin.saveLabel(
            personId: personId, name: name, color: color, personality: code, reference: isReference,
            shared: code != nil && shared)
        }
      } label: {
        if admin.savingLabel {
          ProgressView().frame(maxWidth: .infinity, minHeight: 36)
        } else {
          Text(s("admin.label_save")).frame(maxWidth: .infinity, minHeight: 36)
        }
      }
      .buttonStyle(.borderedProminent)
      .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || admin.savingLabel)
      .accessibilityIdentifier("admin.label_save")
      if let saved = admin.labelSaved {
        Text(s(saved ? "admin.label_saved" : "admin.label_failed"))
          .font(.footnote)
          .foregroundStyle(saved ? Color.green : Color.red)
      }
    } header: {
      Text(s("admin.label_title"))
    } footer: {
      Text(s("admin.label_personality_note"))
    }
  }

  // MARK: adopted or provisional (ADR-020, owner 2026-12-06)

  @ViewBuilder private func adoptionSection(_ p: SuperPerson) -> some View {
    if let target = p.adopt_target, let adopted = p.adopted {
      let done = p.complete_captures ?? 0
      Section {
        Label(
          adopted
            ? s("admin.adopt_adopted", ["done": done])
            : s("admin.adopt_provisional", ["done": done, "target": target]),
          systemImage: adopted ? "checkmark.seal.fill" : "hourglass"
        )
        .foregroundStyle(adopted ? Color.green : Color.orange)
        .accessibilityIdentifier("admin.adoption")
        if !adopted { ProgressView(value: Double(min(done, target)), total: Double(target)) }
      } header: {
        Text(s("admin.adopt_title"))
      } footer: {
        Text(s("admin.adopt_note", ["target": target]))
      }
    }
  }

  // MARK: the three standards side by side (ADR-021, owner 2026-12-06)

  /// One standard's line: the person's section, then the references of that section.
  @ViewBuilder private func threeRow(title: String, standard: SuperStandard?, same: SuperSameType?) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(title).font(.body.weight(.semibold))
        Spacer(minLength: 8)
        if let standard {
          Text(s("admin.std_type", ["value": standard.type]) + " · " + SuperAdminText.percent(standard.shares.max() ?? 0))
            .font(.body.monospacedDigit())
        } else {
          Text(s("admin.three_no_result")).font(.footnote).foregroundStyle(.secondary)
        }
      }
      if standard != nil, let same {
        Text(SuperAdminText.sameLine(same)).font(.footnote).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 1)
    .accessibilityElement(children: .combine)
  }

  private func threeSection(_ detail: SuperPersonDetail) -> some View {
    let nearest = SuperAdminText.nearestCode(detail.personality_ranking)
    let nearestPerson = detail.personality_ranking?.nearest_people.first
    return Section {
      threeRow(title: s("admin.three_k4"), standard: detail.person.standards?.k4, same: detail.same_type?.k4)
      threeRow(title: s("admin.three_k8"), standard: detail.person.standards?.k8, same: detail.same_type?.k8)
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text(s("admin.three_nearest")).font(.body.weight(.semibold))
          Spacer(minLength: 8)
          if let nearest {
            Text(nearest.code).font(.body.monospaced().weight(.semibold))
          } else {
            Text(s("admin.rank_no_anchors")).font(.footnote).foregroundStyle(.secondary)
          }
        }
        if let nearestPerson {
          Text(
            s(
              "admin.three_nearest_person",
              [
                "name": nearestPerson.name, "code": nearestPerson.personality,
                "value": SuperAdminText.number(nearestPerson.distance, digits: 2),
              ])
          )
          .font(.footnote).foregroundStyle(.secondary)
        }
      }
      .padding(.vertical, 1)
      .accessibilityElement(children: .combine)
    } header: {
      Text(s("admin.three_title"))
    } footer: {
      Text(s("admin.three_note"))
    }
  }

  // MARK: matching numbers and distances (ADR-024, owner 2026-12-13)

  private func selfSection(_ detail: SuperPersonDetail) -> some View {
    Section {
      if let c = detail.consistency {
        LabeledContent(
          s("admin.self_share"), value: c.median_share.map(SuperAdminText.percent) ?? "–")
          .accessibilityIdentifier("admin.self_share")
        LabeledContent(
          s("admin.self_distance"), value: SuperAdminText.number(c.median_distance, digits: 2) + " R")
        Text(s("admin.self_pairs", ["pairs": c.pairs, "captures": c.captures]))
          .font(.footnote).foregroundStyle(.secondary)
      } else {
        Text(s("admin.self_none")).font(.footnote).foregroundStyle(.secondary)
      }
    } header: {
      Text(s("admin.self_title"))
    } footer: {
      if detail.match_basis?.ready == false { Text(s("admin.match_not_ready")) }
    }
  }

  private func matchSection(_ detail: SuperPersonDetail) -> some View {
    let measured = detail.capture_list.filter { $0.reference_matches != nil }
    return Section {
      if measured.isEmpty || measured.allSatisfy({ $0.reference_matches?.isEmpty ?? true }) {
        Text(s(measured.isEmpty ? "admin.captures_empty" : "admin.match_none"))
          .font(.footnote).foregroundStyle(.secondary)
      } else {
        ForEach(measured) { capture in
          DisclosureGroup {
            ForEach(capture.reference_matches ?? []) { match in
              SuperMatchRow(match: match)
            }
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              HStack {
                Text(s("admin.match_capture", ["value": capture.sequence ?? 0])).font(.body.weight(.semibold))
                  .foregroundStyle(SuperCaptureView.tint(capture.status))
                Spacer(minLength: 8)
                Text(SuperAdminText.when(capture.created_at)).font(.footnote).foregroundStyle(.secondary)
              }
              if let nearest = SuperAdminText.nearestMatch(capture.reference_matches) {
                Text(
                  "\(nearest.personality) (\(nearest.name)) · "
                    + SuperAdminText.matchLine(share: nearest.share, distance: nearest.distance)
                )
                .font(.footnote).foregroundStyle(.secondary)
              }
            }
          }
          .accessibilityIdentifier("admin.match_capture")
        }
      }
    } header: {
      Text(s("admin.match_title"))
    } footer: {
      VStack(alignment: .leading, spacing: 4) {
        Text(s("admin.match_note"))
        if let basis = detail.match_basis {
          Text(
            basis.ready
              ? s("admin.match_basis", ["pairs": basis.pairs ?? 0, "people": basis.people ?? 0])
              : s("admin.match_not_ready"))
        }
      }
    }
  }

  // MARK: the research standards and the personality ranking (ADR-019)

  private func standardSection(_ standard: SuperStandard?, title: String, note: String, tint: Color) -> some View {
    Section {
      if let standard {
        LabeledContent(s("admin.std_result"), value: s("admin.std_type", ["value": standard.type]))
          .font(.body.weight(.semibold))
        ForEach(Array(standard.shares.enumerated()), id: \.offset) { index, share in
          HStack(spacing: 8) {
            Text(s("admin.std_type", ["value": index + 1]))
              .font(.footnote)
              .frame(minWidth: 70, alignment: .leading)
            ProgressView(value: SuperAdminText.unit(share))
              .tint(index + 1 == standard.type ? tint : Color.secondary)
            Text(SuperAdminText.percent(share))
              .font(.footnote.monospacedDigit())
              .frame(minWidth: 44, alignment: .trailing)
          }
          .accessibilityElement(children: .combine)
        }
        Text(s("admin.std_captures", ["value": standard.captures_used ?? 0]))
          .font(.footnote).foregroundStyle(.secondary)
      } else {
        Text(s("admin.std_none")).font(.footnote).foregroundStyle(.secondary)
      }
    } header: {
      Text(title)
    } footer: {
      Text(note)
    }
  }

  private func rankingSection(_ detail: SuperPersonDetail) -> some View {
    Section {
      if let ranking = detail.personality_ranking {
        if ranking.anchors == 0 {
          Text(s("admin.rank_empty")).font(.footnote).foregroundStyle(.secondary)
        }
        let bars = SuperAdminText.closeness(ranking.codes)
        ForEach(ranking.codes) { score in
          VStack(alignment: .leading, spacing: 4) {
            HStack {
              Text(score.code).font(.body.monospaced().weight(.semibold))
              Spacer(minLength: 8)
              Text(SuperAdminText.rankLine(score)).font(.footnote).foregroundStyle(.secondary)
            }
            if score.distance != nil {
              ProgressView(value: bars[score.code] ?? 0).tint(Color.accentColor)
            }
          }
          .padding(.vertical, 1)
          .accessibilityElement(children: .combine)
        }
      } else {
        Text(s("admin.rank_none")).font(.footnote).foregroundStyle(.secondary)
      }
    } header: {
      Text(s("admin.rank_title"))
    } footer: {
      Text(
        s("admin.rank_caveat") + "\n"
          + s("admin.rank_basis", ["value": detail.personality_ranking?.anchors ?? 0]))
    }
  }

  private func nearestSection(_ detail: SuperPersonDetail) -> some View {
    Section {
      let people = detail.personality_ranking?.nearest_people ?? []
      if people.isEmpty {
        Text(s("admin.nearest_empty")).font(.footnote).foregroundStyle(.secondary)
      }
      ForEach(people) { neighbour in
        NavigationLink {
          SuperPersonView(admin: admin, personId: neighbour.id)
        } label: {
          HStack(spacing: 10) {
            Circle()
              .fill(Color(hex: neighbour.color) ?? Color.secondary.opacity(0.35))
              .frame(width: 12, height: 12)
              .accessibilityHidden(true)
            Text(neighbour.name).font(.body.weight(.semibold))
            Text(neighbour.personality).font(.footnote.monospaced()).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(s("admin.rank_distance", ["value": SuperAdminText.number(neighbour.distance, digits: 2)]))
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
      }
    } header: {
      Text(s("admin.nearest_title"))
    }
  }

  // MARK: details, shortened as the terms require

  private func detailsSection(_ detail: SuperPersonDetail) -> some View {
    let p = detail.person
    return Section {
      LabeledContent(s("admin.first_name"), value: p.first_name ?? "–")
      if let age = p.age_years { LabeledContent(s("admin.age"), value: "\(age)") }
      if let sex = p.sex { LabeledContent(s("setup.sex"), value: s(sex == "female" ? "sex.female" : "sex.male")) }
      if let code = p.nationality { LabeledContent(s("setup.nationality"), value: Countries.name(code)) }
      if detail.id_document_type != nil { LabeledContent(s("admin.id_doc"), value: document(detail)) }
      if detail.phone_last4 != nil { LabeledContent(s("admin.phone"), value: masked(detail.phone_last4)) }
      LabeledContent(s("admin.joined"), value: SuperAdminText.when(p.created_at))
      LabeledContent(s("admin.consent"), value: consent(detail))
    } header: {
      Text(s("admin.person"))
    } footer: {
      Text(s("admin.masked_note"))
    }
  }

  private func document(_ detail: SuperPersonDetail) -> String {
    var parts: [String] = []
    if let doc = detail.id_document_type { parts.append(s("doc." + doc)) }
    if let country = detail.id_issuing_country { parts.append(Countries.name(country)) }
    parts.append(masked(detail.id_last4))
    return parts.joined(separator: " · ")
  }

  private func consent(_ detail: SuperPersonDetail) -> String {
    guard detail.consent_version != nil else { return s("admin.consent_none") }
    return s(detail.consent_research_use == true ? "admin.consent_yes" : "admin.consent_no_research")
  }

  private func placeSection(_ p: SuperPerson) -> some View {
    Section {
      if let place = p.place {
        LabeledContent(
          s("admin.place"),
          value: "\(SuperAdminText.number(place.x, digits: 2)) ، \(SuperAdminText.number(place.y, digits: 2))")
        Text(s("admin.place_value", ["captures": place.captures ?? 0, "frames": place.frames ?? 0]))
          .font(.footnote).foregroundStyle(.secondary)
      } else {
        Text(s("admin.place_none")).font(.footnote).foregroundStyle(.secondary)
      }
    }
  }

  // MARK: captures and attempts

  private func capturesSection(_ detail: SuperPersonDetail) -> some View {
    Section {
      if detail.capture_list.isEmpty {
        Text(s("admin.captures_empty")).foregroundStyle(.secondary)
      }
      if let counted = detail.person.counted_captures {
        Text(
          (detail.person.chosen_captures ?? 0) > 0
            ? s("admin.chosen_count", ["value": counted])
            : s("admin.chosen_none", ["value": counted])
        )
        .font(.footnote.weight(.semibold))
        .accessibilityIdentifier("admin.chosen_count")
      }
      if admin.adoptionFailed {
        Text(s("admin.chosen_failed")).font(.footnote).foregroundStyle(Color.red)
      }
      ForEach(detail.capture_list) { capture in
        NavigationLink {
          SuperCaptureView(admin: admin, capture: capture)
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            HStack {
              Text(SuperAdminText.status(capture.status)).font(.body.weight(.semibold))
                .foregroundStyle(SuperCaptureView.tint(capture.status))
              Spacer(minLength: 8)
              Text(SuperAdminText.when(capture.created_at)).font(.footnote).foregroundStyle(.secondary)
            }
            if let clean = capture.clean_frames {
              Text(s("admin.clean_frames", ["value": clean, "total": capture.frame_count ?? 10]))
                .font(.footnote).foregroundStyle(.secondary)
            }
            if let reasons = capture.reasons, !reasons.isEmpty {
              Text(reasons.map(SuperAdminText.reason).joined(separator: " · "))
                .font(.footnote).foregroundStyle(.secondary)
            }
          }
          .padding(.vertical, 2)
        }
        if capture.status == "complete", capture.chosen != nil {
          Toggle(
            isOn: Binding(
              get: { capture.chosen == true },
              set: { value in
                Task { await admin.setAdopted(personId: personId, captureId: capture.id, adopted: value) }
              })
          ) {
            Text(s("admin.chosen_toggle")).font(.footnote)
          }
          .disabled(admin.savingAdoption != nil)
          .accessibilityIdentifier("admin.chosen_toggle")
        }
      }
    } header: {
      Text(s("admin.stat_captures"))
    } footer: {
      Text(s("admin.chosen_note"))
    }
  }

  private func attemptsSection(_ detail: SuperPersonDetail) -> some View {
    Section {
      ForEach(Array(detail.attempts.enumerated()), id: \.offset) { _, attempt in
        VStack(alignment: .leading, spacing: 2) {
          HStack {
            Text(SuperAdminText.status(attempt.outcome)).font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Text(SuperAdminText.when(attempt.created_at)).font(.footnote).foregroundStyle(.secondary)
          }
          Text(
            s(
              "admin.attempt_line",
              ["tries": attempt.attempts ?? 0, "seconds": Int(((attempt.duration_ms ?? 0) + 500) / 1000)])
          )
          .font(.footnote).foregroundStyle(.secondary)
          if let counts = attempt.reason_counts, !counts.isEmpty {
            Text(
              counts.sorted { $0.value > $1.value }.prefix(4)
                .map { "\(SuperAdminText.checkName($0.key)) \($0.value)" }.joined(separator: " · ")
            )
            .font(.caption).foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, 2)
      }
    } header: {
      Text(s("admin.attempts"))
    }
  }
}

/// One capture: what the server decided, its checks, the ten stored photos and what the phone read for each.
struct SuperCaptureView: View {
  @ObservedObject var admin: SuperAdminModel
  @EnvironmentObject private var model: AppModel
  let capture: SuperCapture

  @State private var opened: SuperFrame?

  static func tint(_ status: String) -> Color {
    switch status {
    case "complete", "stored": return Color.green
    case "needs_retake": return Color.red
    case "needs_more": return Color.orange
    default: return Color.primary
    }
  }

  private var frames: [SuperFrame] { capture.frames ?? [] }

  private var checks: [(name: String, value: String)] {
    (capture.server_checks ?? [:]).compactMap { key, value -> (name: String, value: String)? in
      guard case .string(let text) = value, ["passed", "failed", "not_run", "record_only"].contains(text) else {
        return nil
      }
      let short = text == "passed" ? "pass" : (text == "failed" ? "fail" : "not_run")
      return (name: SuperAdminText.checkName(key), value: SuperAdminText.check(short))
    }
    .sorted { $0.name < $1.name }
  }

  private func failed(_ frame: SuperFrame) -> [String] {
    (frame.quality ?? [:]).filter { $0.value == "fail" }.map { SuperAdminText.checkName($0.key) }.sorted()
  }

  var body: some View {
    List {
      Section {
        LabeledContent(s("admin.capture_status"), value: SuperAdminText.status(capture.status))
          .foregroundStyle(Self.tint(capture.status))
        if let clean = capture.clean_frames {
          Text(s("admin.clean_frames", ["value": clean, "total": capture.frame_count ?? 10]))
        }
        if let round = capture.series_round { LabeledContent(s("admin.round"), value: "\(round)") }
        if let device = capture.device_model {
          LabeledContent(s("admin.device"), value: [device, capture.os_version ?? ""].joined(separator: " "))
        }
        LabeledContent(s("admin.captured_at"), value: SuperAdminText.when(capture.created_at))
        if let reasons = capture.reasons, !reasons.isEmpty {
          LabeledContent(s("admin.reasons"), value: reasons.map(SuperAdminText.reason).joined(separator: " · "))
        }
      }
      if !checks.isEmpty {
        Section {
          ForEach(Array(checks.enumerated()), id: \.offset) { _, check in
            LabeledContent(check.name, value: check.value)
          }
        } header: {
          Text(s("admin.checks"))
        }
      }
      if let matches = capture.reference_matches, !matches.isEmpty {
        Section {
          ForEach(matches) { match in SuperMatchRow(match: match) }
        } header: {
          Text(s("admin.match_title"))
        }
      }
      Section {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
          ForEach(frames) { frame in
            Button {
              opened = frame
            } label: {
              SuperThumb(admin: admin, captureId: capture.id, frame: frame, bad: !failed(frame).isEmpty)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s("admin.frame", ["value": frame.index + 1]))
          }
        }
        .padding(.vertical, 4)
      } header: {
        Text(s("admin.photos"))
      } footer: {
        Text(s("admin.photos_note"))
      }
      Section {
        ForEach(frames) { frame in
          VStack(alignment: .leading, spacing: 2) {
            Text(s("admin.frame", ["value": frame.index + 1])).font(.subheadline.weight(.semibold))
            Text(readings(frame)).font(.caption).foregroundStyle(.secondary)
            let bad = failed(frame)
            if !bad.isEmpty {
              Text(bad.joined(separator: " · ")).font(.caption).foregroundStyle(Color.red)
            }
          }
          .padding(.vertical, 1)
        }
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle(s("admin.capture_title", ["value": capture.sequence ?? 0]))
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $opened) { frame in
      SuperPhotoView(admin: admin, captureId: capture.id, frame: frame, readings: readings(frame))
        .modifier(LanguageDirection(language: model.language))
        .environment(\.locale, Locale(identifier: model.language == .ar ? "ar@numbers=latn" : "en"))
    }
  }

  private func readings(_ frame: SuperFrame) -> String {
    var parts: [String] = []
    if let d = frame.distance_cm { parts.append("\(s("admin.frame_distance")) \(SuperAdminText.number(d, digits: 0))") }
    if frame.yaw != nil || frame.pitch != nil || frame.roll != nil {
      parts.append(
        "\(s("admin.frame_pose")) \(SuperAdminText.number(frame.yaw, digits: 1)) / "
          + "\(SuperAdminText.number(frame.pitch, digits: 1)) / \(SuperAdminText.number(frame.roll, digits: 1))")
    }
    if let ev = frame.ev100 {
      parts.append("\(s("admin.frame_light")) \(SuperAdminText.number(ev, digits: 1))")
    } else if let iso = frame.iso {
      parts.append("\(s("admin.frame_light")) \(SuperAdminText.number(iso, digits: 0))")
    }
    return parts.joined(separator: " · ")
  }
}

/// One reference against a capture or a person: colour, name, code, share of matching numbers and distance.
struct SuperMatchRow: View {
  let match: SuperReferenceMatch

  var body: some View {
    HStack(spacing: 10) {
      Circle()
        .fill(Color(hex: match.color) ?? Color.secondary.opacity(0.35))
        .frame(width: 12, height: 12)
        .accessibilityHidden(true)
      Text(match.personality).font(.footnote.monospaced().weight(.semibold))
      Text(match.name).font(.footnote)
      Spacer(minLength: 8)
      Text(SuperAdminText.matchLine(share: match.share, distance: match.distance))
        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A small preview of one stored photo, loaded when it comes on screen.
struct SuperThumb: View {
  @ObservedObject var admin: SuperAdminModel
  let captureId: String
  let frame: SuperFrame
  let bad: Bool

  private var key: String { SuperAdminText.photoKey(captureId, frame.index) }

  var body: some View {
    ZStack {
      Rectangle().fill(Color.secondary.opacity(0.12))
      if let image = admin.thumbs[key] {
        Image(uiImage: image).resizable().scaledToFill()
      } else if admin.missingPhotos.contains(key) || frame.stored == false {
        Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
      } else {
        ProgressView()
      }
    }
    .aspectRatio(9.0 / 16.0, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).stroke(bad ? Color.red : Color.clear, lineWidth: 2))
    .overlay(alignment: .topLeading) {
      Text("\(frame.index + 1)")
        .font(.caption2.weight(.bold))
        .padding(4)
        .background(Color.black.opacity(0.55), in: Circle())
        .foregroundStyle(Color.white)
        .padding(4)
    }
    .task {
      if frame.stored != false { await admin.loadPhoto(captureId: captureId, index: frame.index) }
    }
  }
}

/// One photo at full size. Nothing is saved: the image lives in this sheet only.
struct SuperPhotoView: View {
  @ObservedObject var admin: SuperAdminModel
  @Environment(\.dismiss) private var dismiss
  let captureId: String
  let frame: SuperFrame
  let readings: String

  @State private var image: UIImage?
  @State private var missing = false

  var body: some View {
    NavigationStack {
      VStack(spacing: 8) {
        if let image {
          Image(uiImage: image).resizable().scaledToFit()
        } else if missing {
          Text(s("admin.photo_missing")).foregroundStyle(.secondary).frame(maxHeight: .infinity)
        } else {
          ProgressView().frame(maxHeight: .infinity)
        }
        Text(readings).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
      }
      .padding(.bottom, 8)
      .navigationTitle(s("admin.frame", ["value": frame.index + 1]))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .navigationBarTrailing) { Button(s("admin.close")) { dismiss() } }
      }
      .task {
        if let loaded = await admin.fullPhoto(captureId: captureId, index: frame.index) {
          image = loaded
        } else {
          missing = true
        }
      }
    }
  }
}
