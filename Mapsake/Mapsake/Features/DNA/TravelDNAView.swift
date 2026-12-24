//
//  TravelDNAView.swift
//  Mapsake
//
//  The dedicated Travel DNA screen (pushed from the Profile tile, tab bar hidden): the animated
//  helix hero with band labels, the archetype identity block, the trait bars, the "What shaped
//  this" evidence, and the share CTA. Staged reveal: the helix draws in (~1.3 s), the bar markers
//  spring from center at 1.5 s, and the name/evidence/CTA rise at 2.6 s. Reduce Motion skips the
//  staging and fades everything in. Under 3 visited countries the whole screen is the forming state.
//

import OSLog
import SwiftUI

/// Marks the Profile tile's NEW badge as seen once the screen has been opened.
nonisolated enum TravelDNASeen {
    static let key = "dna.seen"
    static var isSeen: Bool { UserDefaults.standard.bool(forKey: key) }
    static func markSeen() { UserDefaults.standard.set(true, forKey: key) }
}

struct TravelDNAView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(TravelDNAModel.self) private var dna
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var revealStart = Date.now
    @State private var revealStep = 0        // 0 helix only, 1 + bar markers, 2 + name/evidence/CTA
    @State private var revealTask: Task<Void, Never>?
    @State private var hasRevealed = false
    @State private var showShare = false

    private var accent: Color { appState.accent(for: .visited) }
    private var traitColors: [Color] {
        TravelDNA.traitColors(visited: appState.accent(for: .visited),
                              lived: appState.accent(for: .lived),
                              next: appState.accent(for: .next),
                              count: max(1, dna.result?.present.count ?? 6))
    }

    var body: some View {
        ScrollView {
            Group {
                if let result = dna.result {
                    if result.forming {
                        formingContent(result)
                    } else {
                        revealedContent(result)
                    }
                } else {
                    ProgressView()
                        .padding(.top, 120)
                }
            }
            .frame(maxWidth: 460)             // width-capped and centered on iPad / Mac
            .frame(maxWidth: .infinity)
            .padding(.horizontal)
            .padding(.bottom, 32)
        }
        .frameContext("dna")
        .background(Theme.background)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if dna.result?.forming == false {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showShare = true } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share Travel DNA")
                }
            }
        }
        .fullScreenCover(isPresented: $showShare) {
            TravelDNAShareView()
                .environment(appState)
                .environment(dna)
        }
        .task {
            dna.refreshIfNeeded(marks)
            TravelDNASeen.markSeen()
        }
        .onAppear { startReveal() }
        .onDisappear {
            revealTask?.cancel()
            // A share opened mid-reveal snaps to the finished state on return instead of restarting.
            if dna.result?.forming == false { hasRevealed = true }
        }
        .onChange(of: dna.result?.forming) { startReveal() }
    }

    /// Staged reveal timing from the design: bars at 1.5 s, name/evidence/CTA at 2.6 s.
    /// Reduce Motion: everything fades in together.
    private func startReveal() {
        revealTask?.cancel()
        // Already revealed this visit (e.g. returning from the share cover): keep the helix's
        // draw-in saturated and its rotation phase continuous instead of replaying the staging.
        if hasRevealed { revealStep = 2; return }
        revealStart = .now
        if reduceMotion || dna.result?.forming != false {
            revealStep = 2
            if dna.result?.forming == false { hasRevealed = true }
            return
        }
        revealStep = 0
        Log.dna.debug("Travel DNA reveal started")
        revealTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.9)) { revealStep = 1 }
            try? await Task.sleep(for: .seconds(1.1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.7)) { revealStep = 2 }
            hasRevealed = true
        }
    }

    // MARK: Revealed content

    private func revealedContent(_ result: TravelDNAResult) -> some View {
        let colors = traitColors
        return VStack(spacing: 0) {
            hero(result, colors)
            identity(result)
                .opacity(revealStep >= 2 ? 1 : 0)
                .offset(y: revealStep >= 2 ? 0 : 16)
            traitBars(result, colors)
                .padding(.top, 4)
            evidence(result, colors)
                .opacity(revealStep >= 2 ? 1 : 0)
            shareCTA
                .opacity(revealStep >= 2 ? 1 : 0)
        }
    }

    private func hero(_ result: TravelDNAResult, _ colors: [Color]) -> some View {
        LiveHelixView(colors: colors,
                      scores: result.scores,
                      labels: zip(result.present, result.scores).map { ($0.name, $0.lean($1)) },
                      revealStart: revealStart)
            .frame(height: 300)
            .background(
                RadialGradient(colors: [accent.opacity(0.14), .clear],
                               center: UnitPoint(x: 0.5, y: 0.45),
                               startRadius: 0, endRadius: 190)
            )
    }

    private func identity(_ result: TravelDNAResult) -> some View {
        VStack(spacing: 6) {
            Text("YOUR TRAVEL DNA")
                .font(.system(size: 11, weight: .bold))
                .kerning(2)
                .foregroundStyle(accent)
            Text(result.primary?.name ?? "")
                .font(.system(size: 34, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            if let flavor = result.flavor {
                Text("with a \(flavor.name) streak")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
        .padding(.bottom, 22)
    }

    // MARK: Trait bars

    private func traitBars(_ result: TravelDNAResult, _ colors: [Color]) -> some View {
        VStack(spacing: 15) {
            ForEach(Array(zip(result.present, result.scores).enumerated()), id: \.offset) { i, pair in
                traitBar(trait: pair.0, score: pair.1, color: colors[i])
            }
            if result.present.count < DNATrait.allCases.count {
                Text("Terrain appears when your photos carry altitude data. Everything is computed on this device.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func traitBar(trait: DNATrait, score: Double, color: Color) -> some View {
        let pos = revealStep >= 1 ? score : 0.5
        return VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(trait.name)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(trait.lean(score, dotted: true))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(color)
                    .opacity(revealStep >= 1 ? 1 : 0)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary.opacity(0.6))
                    Rectangle()
                        .fill(.separator)
                        .frame(width: 1, height: 12)
                        .position(x: geo.size.width / 2, y: 4)
                    Circle()
                        .fill(color)
                        .frame(width: 16, height: 16)
                        .shadow(color: color.opacity(0.55), radius: 6)
                        .position(x: geo.size.width * pos, y: 4)
                        .animation(.spring(duration: 0.9), value: pos)
                }
            }
            .frame(height: 8)
            HStack {
                Text(trait.lowPole)
                Spacer()
                Text(trait.highPole)
            }
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
        }
    }

    // MARK: Evidence

    private func evidence(_ result: TravelDNAResult, _ colors: [Color]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What shaped this")
                .font(.system(size: 19, weight: .bold))
                .padding(.horizontal, 2)
                .padding(.top, 22)
                .padding(.bottom, 10)
            VStack(spacing: 0) {
                ForEach(result.facts) { fact in
                    HStack(alignment: .top, spacing: 12) {
                        Circle()
                            .fill(colorFor(fact.trait, result: result, colors: colors))
                            .frame(width: 9, height: 9)
                            .padding(.top, 5)
                        Text(fact.text)
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 13)
                    if fact.id != result.facts.last?.id { Divider() }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            Text("Computed from your marks and photo details, entirely on device.")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.top, 12)
        }
    }

    private func colorFor(_ trait: DNATrait, result: TravelDNAResult, colors: [Color]) -> Color {
        guard let i = result.present.firstIndex(of: trait), i < colors.count else { return colors[0] }
        return colors[i]
    }

    private var shareCTA: some View {
        Button { showShare = true } label: {
            Text("Share your Travel DNA")
                .primaryCTA(fill: accent)
        }
        .buttonStyle(.pressable)
        .padding(.top, 18)
    }

    // MARK: Forming state

    private func formingContent(_ result: TravelDNAResult) -> some View {
        VStack(spacing: 0) {
            LiveHelixView(colors: Array(repeating: HelixSpec.formingGray, count: 6),
                          scores: Array(repeating: 0.5, count: 6),
                          dim: true,
                          revealStart: revealStart,
                          progressCap: 0.66)
                .frame(height: 280)
            Text("YOUR TRAVEL DNA")
                .font(.system(size: 11, weight: .bold))
                .kerning(2)
                .foregroundStyle(accent)
                .padding(.top, 8)
            Text("Your Travel DNA is still forming")
                .font(.system(size: 26, weight: .bold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
                .padding(.top, 8)
            Text("Mark places in 3 countries and your travel personality will appear here.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 290)
                .padding(.top, 10)
            ProgressView(value: Double(min(result.visitedCountries, 3)), total: 3)
                .tint(accent)
                .frame(width: 220)
                .padding(.top, 22)
            Text("\(result.visitedCountries) of 3 countries")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            Button { dismiss() } label: {
                Text("Back to Profile")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 26)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.pressable)
            .padding(.top, 26)
        }
        .padding(.top, 8)
    }
}
