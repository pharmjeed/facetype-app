//
//  SuperMapView.swift
//  The people map of the owner's console (ADR-018; owner 2026-11-28: «اريد فقط ان يكون لكل شخص مكانه على الخريطة
//  ويكون بلون و اسم انا احدده»). One dot per person at the mean of his completed frames on two fixed display
//  axes (research log A8.15), in the colour and with the name the owner gave him. Adding a person never moves
//  the others. The rings hold 50%, 90% and 99% of the reference men. Nothing else is drawn: no types, no
//  borders, no statistics. Pinch to zoom, drag to move, tap a dot to open the person.
//

import SwiftUI

struct SuperMapView: View {
  @ObservedObject var admin: SuperAdminModel

  @State private var zoom: CGFloat = 1
  @State private var zoomBase: CGFloat = 1
  @State private var offset: CGSize = .zero
  @State private var offsetBase: CGSize = .zero
  @State private var selected: String?

  private var points: [SuperMapPoint] { admin.map?.points ?? [] }
  private var rings: [Double] { admin.map?.rings ?? [1, 2, 3] }

  /// Half the width of the drawing in map units: the outer ring and every point fit inside it.
  private var extent: Double {
    var most = (rings.max() ?? 3) * 1.08
    for p in points { most = max(most, abs(p.x) * 1.1, abs(p.y) * 1.1) }
    return max(most, 1)
  }

  private func location(_ p: SuperMapPoint, in size: CGSize) -> CGPoint {
    let unit = Double(min(size.width, size.height)) / (2 * extent) * Double(zoom)
    return CGPoint(
      x: Double(size.width) / 2 + p.x * unit + Double(offset.width),
      y: Double(size.height) / 2 - p.y * unit + Double(offset.height))
  }

  private func pick(at tap: CGPoint, in size: CGSize) {
    var best: String?
    var bestDistance = CGFloat(26 * 26)
    for p in points {
      let at = location(p, in: size)
      let d = (at.x - tap.x) * (at.x - tap.x) + (at.y - tap.y) * (at.y - tap.y)
      if d < bestDistance {
        bestDistance = d
        best = p.id
      }
    }
    selected = best
  }

  private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
    let unit = Double(min(size.width, size.height)) / (2 * extent) * Double(zoom)
    let centre = CGPoint(
      x: Double(size.width) / 2 + Double(offset.width), y: Double(size.height) / 2 + Double(offset.height))
    for radius in rings.sorted(by: >) {
      let r = radius * unit
      let ring = Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r))
      context.fill(ring, with: .color(Color.secondary.opacity(0.07)))
      context.stroke(ring, with: .color(Color.secondary.opacity(0.35)), lineWidth: 1)
    }
    for p in points {
      let at = location(p, in: size)
      let colour = Color(hex: p.color) ?? Color.secondary
      let isSelected = p.id == selected
      let radius: CGFloat = isSelected ? 9 : 7
      let dot = Path(ellipseIn: CGRect(x: at.x - radius, y: at.y - radius, width: 2 * radius, height: 2 * radius))
      context.fill(dot, with: .color(colour))
      context.stroke(dot, with: .color(isSelected ? Color.primary : Color.white), lineWidth: isSelected ? 2.5 : 1.5)
      let name = Text(p.name ?? s("admin.no_name"))
        .font(isSelected ? Font.caption.weight(.bold) : Font.caption)
        .foregroundColor(.primary)
      context.draw(name, at: CGPoint(x: at.x, y: at.y - radius - 3), anchor: .bottom)
    }
  }

  var body: some View {
    List {
      Section {
        if points.isEmpty {
          Text(s("admin.map_empty")).foregroundStyle(.secondary)
        }
        GeometryReader { geo in
          Canvas { context, size in
            draw(&context, size)
          }
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 8)
              .onChanged { value in
                offset = CGSize(
                  width: offsetBase.width + value.translation.width,
                  height: offsetBase.height + value.translation.height)
              }
              .onEnded { _ in offsetBase = offset }
          )
          .simultaneousGesture(
            MagnificationGesture()
              .onChanged { value in zoom = min(10, max(1, zoomBase * value)) }
              .onEnded { _ in zoomBase = zoom }
          )
          .simultaneousGesture(
            SpatialTapGesture().onEnded { value in pick(at: value.location, in: geo.size) }
          )
        }
        .aspectRatio(1, contentMode: .fit)
        // The drawing keeps the mathematical direction (x grows to the right) in both languages.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityIdentifier("admin.map_canvas")
        if zoom != 1 || offset != .zero {
          Button(s("admin.map_reset")) {
            zoom = 1
            zoomBase = 1
            offset = .zero
            offsetBase = .zero
          }
        }
      } footer: {
        VStack(alignment: .leading, spacing: 6) {
          Text(s("admin.map_note"))
          Text(s("admin.map_view_note"))
        }
      }
      if let id = selected, let point = points.first(where: { $0.id == id }) {
        Section {
          NavigationLink {
            SuperPersonView(admin: admin, personId: id)
          } label: {
            HStack(spacing: 12) {
              Circle()
                .fill(Color(hex: point.color) ?? Color.secondary.opacity(0.35))
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
              VStack(alignment: .leading, spacing: 2) {
                Text(point.name ?? s("admin.no_name")).font(.body.weight(.semibold))
                Text(s("admin.place_value", ["captures": point.captures ?? 0, "frames": point.frames ?? 0]))
                  .font(.footnote).foregroundStyle(.secondary)
              }
            }
          }
          .accessibilityLabel(s("admin.map_open"))
        }
      }
      Section {
        ForEach(points) { point in
          Button {
            selected = point.id
          } label: {
            HStack(spacing: 12) {
              Circle()
                .fill(Color(hex: point.color) ?? Color.secondary.opacity(0.35))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
              Text(point.name ?? s("admin.no_name")).foregroundStyle(Color.primary)
              Spacer(minLength: 8)
              if point.id == selected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
          }
        }
      }
    }
    .listStyle(.insetGrouped)
    .navigationTitle(s("admin.map"))
    .navigationBarTitleDisplayMode(.inline)
    .refreshable { await admin.refresh() }
  }
}
