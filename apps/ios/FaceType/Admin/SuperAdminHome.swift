//
//  SuperAdminHome.swift
//  The owner's console, the fourth tab (ADR-018; owner 2026-11-29: «اريد ان يكون السوبر ادمن عندي في الجوال
//  واراقب فيه كل شيء يحدث»). Counters, the people, the map, and a feed of the newest events that refreshes
//  itself while the page is on screen. Shown only when the server says the account holds the role.
//

import SwiftUI

struct SuperAdminHome: View {
  @ObservedObject var admin: SuperAdminModel

  private var updated: String {
    guard let date = admin.lastLoaded else { return "" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm:ss"
    return s("admin.updated", ["value": f.string(from: date)])
  }

  var body: some View {
    NavigationStack {
      List {
        if admin.failed {
          Section {
            Text(s("admin.load_failed")).font(.footnote).foregroundStyle(Color.red)
              .accessibilityIdentifier("admin.load_failed")
          }
        }
        Section {
          if let o = admin.overview {
            LabeledContent(s("admin.stat_people"), value: "\(o.people)")
            LabeledContent(s("admin.stat_people_today"), value: "\(o.people_24h ?? 0)")
            LabeledContent(s("admin.stat_with_complete"), value: "\(o.people_with_complete ?? 0)")
            LabeledContent(s("admin.stat_captures"), value: "\(o.captures ?? 0)")
            LabeledContent(s("admin.stat_captures_today"), value: "\(o.captures_24h ?? 0)")
            LabeledContent(s("admin.stat_attempts_today"), value: "\(o.attempts_24h ?? 0)")
            if (o.waiting_long ?? 0) > 0 {
              LabeledContent(s("admin.stat_waiting"), value: "\(o.waiting_long ?? 0)")
                .foregroundStyle(Color.red)
            }
          } else if !admin.failed {
            ProgressView()
          }
        } header: {
          Text(s("admin.overview"))
        } footer: {
          Text(updated)
        }
        Section {
          NavigationLink {
            SuperPeopleView(admin: admin)
          } label: {
            Label(s("admin.people"), systemImage: "person.2")
          }
          .accessibilityIdentifier("admin.people")
          NavigationLink {
            SuperReferencesView(admin: admin)
          } label: {
            Label(s("admin.refs"), systemImage: "person.crop.circle.badge.checkmark")
          }
          .accessibilityIdentifier("admin.refs")
          NavigationLink {
            SuperMapView(admin: admin)
          } label: {
            Label(s("admin.map"), systemImage: "circle.grid.cross")
          }
          .accessibilityIdentifier("admin.map")
        }
        Section {
          if admin.events.isEmpty {
            Text(s("admin.activity_empty")).foregroundStyle(.secondary)
          }
          ForEach(Array(admin.events.enumerated()), id: \.offset) { _, event in
            if let id = event.person_id {
              NavigationLink {
                SuperPersonView(admin: admin, personId: id)
              } label: {
                SuperEventRow(event: event)
              }
            } else {
              SuperEventRow(event: event)
            }
          }
        } header: {
          Text(s("admin.activity"))
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle(s("tab.admin"))
      .refreshable { await admin.refresh() }
      .toolbar {
        ToolbarItem(placement: .navigationBarTrailing) { LanguageToggle() }
        ToolbarItem(placement: .navigationBarLeading) {
          Button {
            Task { await admin.refresh() }
          } label: {
            if admin.loading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
          }
          .accessibilityLabel(s("profile.refresh"))
        }
      }
      // Watching: a fresh look every 20 seconds while this page is on screen. SwiftUI cancels the task when the
      // page goes away (another tab, a pushed page), and starts it again on the way back.
      .task {
        while !Task.isCancelled {
          await admin.refresh()
          try? await Task.sleep(nanoseconds: 20_000_000_000)
        }
      }
    }
  }
}

/// One line of the feed: who, what happened, when.
struct SuperEventRow: View {
  let event: SuperEvent

  private var who: String {
    if let name = event.person_name, !name.isEmpty { return name }
    return event.kind == "left" ? s("admin.event.left") : s("admin.no_name")
  }

  private var what: String {
    switch event.kind {
    case "capture_result":
      return s("admin.event.capture_result", ["value": SuperAdminText.status(event.status)])
    case "attempt":
      return s("admin.event.attempt", ["value": SuperAdminText.status(event.status)])
    case "left":
      return ""
    default:
      let key = "admin.event.\(event.kind)"
      let text = s(key)
      return text == key ? event.kind : text
    }
  }

  private var reasons: String {
    (event.reasons ?? []).map(SuperAdminText.reason).joined(separator: " · ")
  }

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Circle()
        .fill(Color(hex: event.color) ?? Color.secondary.opacity(0.35))
        .frame(width: 10, height: 10)
        .padding(.top, 6)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(who).font(.subheadline.weight(.semibold))
        if !what.isEmpty { Text(what).font(.subheadline) }
        if !reasons.isEmpty { Text(reasons).font(.caption).foregroundStyle(.secondary) }
        Text(SuperAdminText.when(event.at)).font(.caption).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .combine)
  }
}

/// Everybody who signed in, newest first.
struct SuperPeopleView: View {
  @ObservedObject var admin: SuperAdminModel

  var body: some View {
    List {
      if admin.people.isEmpty {
        Text(s("admin.people_empty")).foregroundStyle(.secondary)
      }
      ForEach(admin.people) { person in
        NavigationLink {
          SuperPersonView(admin: admin, personId: person.id)
        } label: {
          SuperPersonRow(person: person)
        }
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle(s("admin.people"))
    .navigationBarTitleDisplayMode(.inline)
    .refreshable { await admin.refresh() }
  }
}

/// The 16 personalities and the person the owner made a reference for each (ADR-021, owner 2026-12-06:
/// «احدد لكل شخصية شخص معتمد يصور من جواله»). A personality without one says so.
struct SuperReferencesView: View {
  @ObservedObject var admin: SuperAdminModel

  private var groups: [SuperReferenceGroup] { SuperAdminText.references(admin.people) }
  private var covered: Int { groups.filter { !$0.people.isEmpty }.count }

  var body: some View {
    List {
      Section {
        ForEach(groups) { group in
          if group.people.isEmpty {
            HStack {
              Text(group.code).font(.body.monospaced().weight(.semibold))
              Spacer(minLength: 8)
              Text(s("admin.refs_none")).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
          } else {
            ForEach(group.people) { person in
              NavigationLink {
                SuperPersonView(admin: admin, personId: person.id)
              } label: {
                HStack(spacing: 10) {
                  Text(group.code).font(.body.monospaced().weight(.semibold))
                  Circle()
                    .fill(Color(hex: person.label?.color) ?? Color.secondary.opacity(0.35))
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)
                  Text(SuperAdminText.name(person)).font(.body)
                  Spacer(minLength: 8)
                  Text(SuperAdminText.adoption(person)).font(.footnote)
                    .foregroundStyle(person.adopted == true ? Color.green : Color.orange)
                }
                .accessibilityElement(children: .combine)
              }
            }
          }
        }
      } header: {
        Text(s("admin.refs_covered", ["done": covered, "total": groups.count]))
      } footer: {
        Text(s("admin.refs_note"))
      }
      pairsSection
      selfSection
    }
    .listStyle(.insetGrouped)
    .navigationTitle(s("admin.refs"))
    .navigationBarTitleDisplayMode(.inline)
    .refreshable {
      await admin.refresh()
      await admin.loadReferences()
    }
    .task { await admin.loadReferences() }
  }

  // MARK: the references against each other (ADR-024, owner 2026-12-13)

  @ViewBuilder private var pairsSection: some View {
    if let table = admin.referenceTable {
      Section {
        if table.pairs.isEmpty {
          Text(s("admin.refs_pairs_none")).font(.footnote).foregroundStyle(.secondary)
        }
        ForEach(table.pairs) { pair in
          VStack(alignment: .leading, spacing: 2) {
            Text(
              SuperAdminText.referenceName(pair.a, in: table) + "  ↔  "
                + SuperAdminText.referenceName(pair.b, in: table)
            )
            .font(.subheadline.weight(.semibold))
            Text(SuperAdminText.matchLine(share: pair.share, distance: pair.distance))
              .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
          }
          .accessibilityElement(children: .combine)
        }
      } header: {
        Text(s("admin.refs_pairs_title"))
      } footer: {
        VStack(alignment: .leading, spacing: 4) {
          Text(s("admin.refs_pairs_note"))
          if let basis = table.basis {
            Text(
              basis.ready
                ? s("admin.match_basis", ["pairs": basis.pairs ?? 0, "people": basis.people ?? 0])
                : s("admin.match_not_ready"))
          }
        }
      }
      .accessibilityIdentifier("admin.refs_pairs")
    }
  }

  @ViewBuilder private var selfSection: some View {
    if let table = admin.referenceTable, !table.references.isEmpty {
      Section {
        ForEach(table.references) { row in
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
              Circle()
                .fill(Color(hex: row.color) ?? Color.secondary.opacity(0.35))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
              Text(row.personality).font(.footnote.monospaced().weight(.semibold))
              Text(row.name).font(.subheadline)
            }
            if let c = row.consistency {
              Text(
                SuperAdminText.matchLine(share: c.median_share, distance: c.median_distance) + " · "
                  + s("admin.self_pairs", ["pairs": c.pairs, "captures": c.captures])
              )
              .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            } else {
              Text(s("admin.self_none")).font(.footnote).foregroundStyle(.secondary)
            }
          }
          .accessibilityElement(children: .combine)
        }
      } header: {
        Text(s("admin.refs_self_title"))
      }
    }
  }
}

struct SuperPersonRow: View {
  let person: SuperPerson

  private var subtitle: String {
    var parts: [String] = []
    if person.label != nil, let first = person.first_name { parts.append(first) }
    if person.is_self == true { parts.append(s("admin.me")) }
    if let age = person.age_years { parts.append("\(age)") }
    if let code = person.nationality { parts.append(Countries.name(code)) }
    return parts.joined(separator: " · ")
  }

  /// The four-section type (ADR-019) and the personality code the owner set, when there are any.
  private var research: String { SuperAdminText.rowResearch(person) }

  private var state: String {
    var parts: [String] = []
    if let status = person.last_status { parts.append(SuperAdminText.status(status)) }
    if let n = person.captures, n > 0 { parts.append("\(n)") }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    HStack(spacing: 12) {
      Circle()
        .fill(Color(hex: person.label?.color) ?? Color.secondary.opacity(0.35))
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(SuperAdminText.name(person)).font(.body.weight(.semibold))
        if !subtitle.isEmpty { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
        if !research.isEmpty { Text(research).font(.footnote.weight(.medium)).foregroundStyle(Color.accentColor) }
      }
      Spacer(minLength: 8)
      Text(state).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .combine)
  }
}
