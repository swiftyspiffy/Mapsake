//
//  CountryStampsSection.swift
//  Mapsake
//
//  The "Passport stamps" section shown on a country's story (PlaceStoryView). Kept in its own view,
//  outside the shared/tvOS-compiled PlaceStoryView, so that file never references the stamp types.
//  iOS / iPad / Mac only.
//

import SwiftUI
import SwiftData

/// The arriving (entry) / departing (exit) arrow badge for a stamp type; nil for other / unset types.
/// Shared by the square thumbnail and the gallery's portrait card so the badge stays consistent.
func stampDirectionBadge(_ type: StampType?) -> (symbol: String, color: Color, label: Text)? {
    switch type {
    case .entry: return ("arrow.down.to.line", .green, Text("Arriving"))
    case .exit: return ("arrow.up.to.line", .orange, Text("Departing"))
    default: return nil
    }
}

/// A cache-first stamp thumbnail for the country story. Rendered as a fixed square (`size` x `size`) with
/// the image filling and clipped, so every stamp shows at the same size regardless of how it was cropped,
/// matching the share-card collage and the "+" add tile. It refreshes live when the stamp's image changes
/// (e.g. after an edit) via `.stampDidChange`.
struct StampThumb: View {
    let stamp: PassportStamp
    var size: CGFloat = 96
    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.secondary.opacity(0.12))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if loaded {
                Image(systemName: "seal")
                    .font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeIn(duration: 0.18), value: image)
        .overlay(alignment: .bottomLeading) {
            Text(countryFlag(stamp.countryISO2))
                .font(.caption)
                .padding(3)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(4)
        }
        .overlay(alignment: .topTrailing) {
            if let dir = stampDirectionBadge(stamp.type) {
                Image(systemName: dir.symbol)
                    .font(.system(size: size * 0.13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(size * 0.05)
                    .background(dir.color, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1))
                    .padding(4)
                    .accessibilityLabel(dir.label)
            }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .stampDidChange)) { note in
            if note.object as? UUID == stamp.id { Task { await load() } }
        }
    }

    private func load() async {
        image = await StampImageLoader.thumbnail(for: stamp)
        loaded = true
    }
}

struct CountryStampsSection: View {
    let countryISO2: String
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context

    @State private var stamps: [PassportStamp] = []
    @State private var selected: PassportStamp?
    @State private var showScan = false

    private var accent: Color { appState.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Passport stamps", systemImage: "seal.fill").font(.headline)
                Spacer()
                if !stamps.isEmpty { Text("\(stamps.count)").font(.headline).foregroundStyle(accent) }
            }
            if stamps.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.viewfinder").font(.title).foregroundStyle(.secondary)
                    Text("No stamps yet").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Button { showScan = true } label: {
                        Label("Scan a stamp", systemImage: "camera.viewfinder").font(.subheadline)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.controlTint)
                    .foregroundStyle(Theme.controlForeground)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(stamps) { stamp in
                            Button { selected = stamp } label: { StampThumb(stamp: stamp, size: 104) }
                                .buttonStyle(.plain)
                        }
                        Button { showScan = true } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                                    .foregroundStyle(.secondary)
                                Image(systemName: "plus").font(.title3).foregroundStyle(accent)
                            }
                            .frame(width: 104, height: 104)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .task { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .stampDidChange)) { _ in reload() }
        .sheet(item: $selected, onDismiss: reload) { stamp in
            NavigationStack { StampDetailView(stamp: stamp) }
                .environment(appState)
        }
        .sheet(isPresented: $showScan, onDismiss: reload) {
            StampScanView().environment(appState).environment(marks)
        }
    }

    private func reload() {
        stamps = StampStore.stamps(forCountry: countryISO2, in: context)
    }
}
