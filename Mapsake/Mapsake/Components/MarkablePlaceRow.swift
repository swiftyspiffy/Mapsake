//
//  MarkablePlaceRow.swift
//  Mapsake
//
//  A gazetteer place row with a one-tap mark toggle for the active lens, plus
//  small dots showing any other lenses the place is already in. `PlaceListRow`
//  wraps it so hierarchical kinds (continent/country/region) drill down.
//

import SwiftUI

struct MarkablePlaceRow: View {
    let place: GazetteerPlace
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks

    var body: some View {
        HStack(spacing: 12) {
            leadingIcon

            VStack(alignment: .leading, spacing: 2) {
                Text(place.localizedName)
                if !place.localizedSubtitle.isEmpty {
                    Text(place.localizedSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            // Dots for the other lenses this place is already in.
            HStack(spacing: 3) {
                ForEach(marks.statuses(for: place).filter { $0 != appState.currentStatus }, id: \.self) { s in
                    Circle().fill(appState.accent(for: s)).frame(width: 6, height: 6)
                }
            }

            markToggle
        }
        .contentShape(Rectangle())
    }

    /// Countries show their flag; everything else uses a kind glyph.
    @ViewBuilder
    private var leadingIcon: some View {
        if place.kind == .country {
            Text(countryFlag(place.countryISO2 ?? place.rawID))
                .font(.title3)
                .frame(width: 28, alignment: .center)
        } else {
            Image(systemName: place.kind.systemImage)
                .frame(width: 28)
                .foregroundStyle(.secondary)
        }
    }

    private var markToggle: some View {
        let on = marks.isMarked(place, appState.currentStatus)
        let accent = appState.accent(for: appState.currentStatus)
        return Button {
            withAnimation(.snappy) { marks.toggle(place, appState.currentStatus) }
        } label: {
            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(on ? accent : Color.secondary.opacity(0.4))
                .contentTransition(.symbolEffect(.replace))
                .scaleEffect(on ? 1.08 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.55), value: on)
        }
        .buttonStyle(.borderless)
        .mapsakeSensoryFeedback(.impact(weight: .light), trigger: on) { _, now in now }
        .accessibilityLabel(on ? "Marked \(appState.currentStatus.title)" : "Mark \(appState.currentStatus.title)")
    }
}

/// Lists a place: hierarchical kinds become navigation links (drill down);
/// leaf kinds (city/airport/custom) show just the markable row.
struct PlaceListRow: View {
    let place: GazetteerPlace

    var body: some View {
        NavigationLink(value: place.kind.hasChildren ? PlaceNav.browse(place) : PlaceNav.detail(place)) {
            MarkablePlaceRow(place: place)
        }
    }
}
