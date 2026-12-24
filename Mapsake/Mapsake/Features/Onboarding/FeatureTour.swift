//
//  FeatureTour.swift
//  Mapsake
//
//  A guided, on-the-real-app new-user tour: it auto-switches between the 5 tabs, dims the screen
//  with a spotlight cut out over the key component of each tab (tagged with `.tourAnchor(...)`), adds
//  an accent glow ring, and shows a short caption with Next / Skip. Driven from RootView (which owns
//  `selectedTab` and the step index); the overlay reads each tab's component bounds via an anchor
//  preference. iOS-only (the tvOS viewer has its own shell).
//

import SwiftUI

// MARK: - Anchors

/// The key component of each tab, tagged with `.tourAnchor(_:)` so the tour can spotlight it.
enum TourAnchorID: String, Hashable, CaseIterable {
    case atlas, movement, passport, achievements, friends, profile
}

struct TourAnchorKey: PreferenceKey {
    static let defaultValue: [TourAnchorID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [TourAnchorID: Anchor<CGRect>], nextValue: () -> [TourAnchorID: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Tag a view as the tour's highlight target for its tab.
    func tourAnchor(_ id: TourAnchorID) -> some View {
        anchorPreference(key: TourAnchorKey.self, value: .bounds) { [id: $0] }
    }
}

// MARK: - Steps

struct TourStep: Identifiable {
    let id = UUID()
    let tab: AppTab
    let anchor: TourAnchorID
    let icon: String
    let title: LocalizedStringKey
    let blurb: LocalizedStringKey
}

enum FeatureTour {
    /// Atlas includes a separate Movement spotlight before the remaining tabs. Copy adapts to whether the user has any places yet.
    static func steps(hasPlaces: Bool, movementEnabled: Bool = MovementFeature.isEnabled()) -> [TourStep] {
        [
            TourStep(tab: .atlas, anchor: .atlas, icon: "globe.americas.fill", title: "Your living globe",
                     blurb: hasPlaces
                        ? "Pinch from the globe to street level. Switch between visited, lived, and next, search any place, or open Maplight, data maps, time zones, parks, Photo Routes, and live location."
                        : "Open Record to add a place, draw an area or route, or import safely from photos and travel apps. Then pinch around the globe and switch between visited, lived, and next."),
            TourStep(tab: .atlas, anchor: .movement, icon: "figure.walk", title: "Remember your movement",
                     blurb: "Tap the walking button next to Record to set up private route recording. Once enabled, see your daily dashboard, timeline, routes, and patterns. You control battery use, retention, and which stops reach Atlas."),
            TourStep(tab: .passport, anchor: .passport, icon: "book.pages.fill", title: "Your passport",
                     blurb: "See travel cards, stamps, Body Clock, world time, and yearly Rewind. Passport chip scanning is optional, offline, and stays on your device."),
            TourStep(tab: .achievements, anchor: .achievements, icon: "rosette", title: "Achievements",
                     blurb: "Unlock achievements as you explore. Tap one for its map, or use Almost There to find the places that move you closest to another milestone."),
            TourStep(tab: .friends, anchor: .friends, icon: "person.2.fill", title: "Friends",
                     blurb: "Follow friends' travel updates, compare countries and parks, and share only what you choose. Friends, public links, and shared homes all have separate controls."),
            TourStep(tab: .profile, anchor: .profile, icon: "person.crop.circle.fill", title: "Make it yours",
                     blurb: "Open memories, Travel DNA, games, Constellations, Tools, and the Mapsake Journal. Settings organizes appearance, maps, security, widgets, data ownership, backups, and AI access."),
        ].filter { movementEnabled || $0.anchor != .movement }
    }
}

// MARK: - Overlay

struct TourOverlayView: View {
    let steps: [TourStep]
    let index: Int
    let anchors: [TourAnchorID: Anchor<CGRect>]
    let proxy: GeometryProxy
    let accent: Color
    let onAdvance: () -> Void
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var step: TourStep { steps[max(0, min(index, steps.count - 1))] }

    /// The highlighted component's frame in screen space, once its tab has laid out. `nil` for the
    /// brief moment after a tab switch (then we just dim + caption until it appears).
    private var rect: CGRect? { anchors[step.anchor].map { proxy[$0] }.map { $0.insetBy(dx: -12, dy: -12) } }

    /// A near-full-screen target (the immersive globe) reads better with a light dim and no hole.
    private var isFullBleed: Bool {
        guard let rect else { return false }
        return rect.width >= proxy.size.width * 0.92 && rect.height >= proxy.size.height * 0.82
    }

    var body: some View {
        ZStack {
            scrim
            if let rect, !isFullBleed { ring(rect) }
            caption
        }
        .animation(stepAnimation, value: index)
        .animation(stepAnimation, value: rect)
    }

    private var stepAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.5, dampingFraction: 0.85)
    }

    private var scrim: some View {
        Color.black.opacity(isFullBleed ? 0.22 : 0.6)
            .ignoresSafeArea()
            .reverseMask {
                if let rect, !isFullBleed {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {}   // swallow taps so the app behind isn't touched; advance via the buttons
    }

    private func ring(_ rect: CGRect) -> some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .stroke(accent, lineWidth: 2.5)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .shadow(color: accent.opacity(0.7), radius: 16)
            .allowsHitTesting(false)
    }

    /// Place the caption opposite the spotlight (bottom if the highlight is up top, else top).
    private var captionAtBottom: Bool {
        guard let rect, !isFullBleed else { return true }
        return rect.midY < proxy.size.height * 0.5
    }

    @ViewBuilder
    private var caption: some View {
        VStack {
            if captionAtBottom { Spacer() }
            card
            if !captionAtBottom { Spacer() }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 36)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: step.icon)
                    .font(.title2).foregroundStyle(accent)
                    .shadow(color: accent.opacity(0.6), radius: 10)
                    .symbolEffect(.bounce, options: .nonRepeating, value: index)
                Text(step.title).font(.title3.weight(.bold)).foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            Text(step.blurb)
                .font(.subheadline).foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    ForEach(steps.indices, id: \.self) { i in
                        Capsule().fill(i == index ? accent : Color.white.opacity(0.3))
                            .frame(width: i == index ? 18 : 7, height: 7)
                    }
                }
                Spacer(minLength: 0)
                Button { onFinish() } label: {
                    Text("Skip").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                Button { onAdvance() } label: {
                    Text(index >= steps.count - 1
                         ? String(localized: "Done") : String(localized: "Next"))
                        .primaryCTA(fill: accent, fullWidth: false)
                }
                .buttonStyle(.pressableSoft)
                .mapsakeSensoryFeedback(.selection, trigger: index)
            }
        }
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tour.card")
    }
}

// MARK: - reverse mask (punch a hole)

extension View {
    /// Mask `self` with everything EXCEPT the given shape (i.e. cut a hole where the shape is).
    func reverseMask<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask {
            Rectangle()
                .overlay(mask().blendMode(.destinationOut))
                .compositingGroup()
        }
    }
}
