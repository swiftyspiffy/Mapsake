//
//  CelebrateView.swift
//  Mapsake
//
//  Stage 4b + 5: confetti + "I've been to X% of the world" with the full map and
//  stats, plus a share sheet with a rendered, social-ready card.
//

import SwiftUI

struct CelebrateView: View {
    @Bindable var model: ImportModel
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("settings.accessibility.confetti") private var confettiEnabled = true
    var onClose: () -> Void

    @State private var shareKind: ShareCardKind?
    @State private var showFriendInvite = false
    @State private var showWidgetHelp = false
    @State private var showOutcome = false

    private var visited: Set<String> { marks.countryCodes(status: .visited) }

    /// A world / Visited passport snapshot, for the dedicated Passport share UI.
    private var passportData: PassportData { .visitedWorld(marks, appState) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.pressable)
                    .contentShape(Circle())
                }

                (Text("I've been to ")
                 + Text("\(model.worldPercent)%").foregroundColor(.orange)
                 + Text(" of the world."))
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white.opacity(0.9))

                WorldMapCanvas(visited: visited, land: Color(white: 0.28), visitedColor: .orange)
                    .aspectRatio(2, contentMode: .fit)
                    .padding(.vertical, 12)

                HStack(alignment: .center) {
                    stat(value: model.worldCountries, total: model.worldDenominator, label: "Countries")
                    Spacer()
                    ProgressRing(fraction: min(1, Double(model.worldCountries) / 195.0))
                        .frame(width: 64, height: 64)
                    Spacer()
                    stat(value: model.worldContinents, total: 7, label: "Continents")
                }
                .padding(.horizontal, 8)

                Spacer()

                if model.outcome != nil {
                    Button { showOutcome = true } label: {
                        Label("View import results", systemImage: "checklist").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered)
                }

                Button { shareKind = .map } label: {
                    Label("Share where you've been", systemImage: "square.and.arrow.up")
                        .primaryCTA(fill: .orange)
                }
                .buttonStyle(.pressableSoft)
                .mapsakeSensoryFeedback(.impact(weight: .medium), trigger: shareKind)

                HStack(spacing: 12) {
                    celebrationNextStep(title: "Add a widget", icon: "apps.iphone") {
                        showWidgetHelp = true
                    }
                    celebrationNextStep(title: "Invite a friend", icon: "person.badge.plus") {
                        showFriendInvite = true
                    }
                }
            }
            .padding(22)

            if confettiEnabled && !reduceMotion {
                ConfettiView().allowsHitTesting(false)
            }
        }
        .fullScreenCover(item: $shareKind) { kind in
            PassportShareView(kind: kind, data: passportData,
                              breakdown: appState.continentBreakdown(visited))
                .environment(appState)
        }
        .sheet(isPresented: $showFriendInvite) {
            FriendShareView().environment(appState).environment(marks)
        }
        .sheet(isPresented: $showOutcome) {
            if let outcome = model.outcome {
                NavigationStack {
                    ImportOutcomeView(outcome: outcome).environment(marks)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showOutcome = false } } }
                }
            }
        }
        .alert("Keep your map close", isPresented: $showWidgetHelp) {
            Button("Got it") {}
        } message: {
            Text("After closing Mapsake, touch and hold your Home Screen, tap Edit, then Add Widget. Search for Mapsake to add your atlas, progress, or achievement widget.")
        }
    }

    private func celebrationNextStep(title: LocalizedStringKey, icon: String,
                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.88))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.pressableSoft)
    }

    private func stat(value: Int, total: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text("\(value)").foregroundColor(.orange) + Text(" / \(total)").foregroundColor(.secondary))
                .font(.title2.weight(.bold))
            Text(label).font(.caption).foregroundStyle(.orange.opacity(0.8))
        }
    }
}

private struct ProgressRing: View {
    let fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animated = false
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 7)
            Circle().trim(from: 0, to: animated ? fraction : 0)
                .stroke(.orange, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : Animation.easeOut(duration: 0.9).delay(0.2), value: animated)
        }
        .onAppear { animated = true }
    }
}

/// Falling confetti, played once on appear.
struct ConfettiView: View {
    private struct Piece: Identifiable {
        let id = UUID()
        let x: CGFloat = .random(in: 0...1)
        let color: Color = [.orange, .red, .green, .blue, .purple, .yellow, .pink].randomElement()!
        let size: CGFloat = .random(in: 5...10)
        let delay: Double = .random(in: 0...0.7)
        let duration: Double = .random(in: 1.8...3.0)
        let spin: Double = .random(in: 180...720)
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pieces = (0..<70).map { _ in Piece() }
    @State private var on = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if !reduceMotion {
                    ForEach(pieces) { p in
                        Rectangle()
                            .fill(p.color)
                            .frame(width: p.size, height: p.size * 0.5)
                            .rotationEffect(.degrees(on ? p.spin : 0))
                            .position(x: p.x * geo.size.width, y: on ? geo.size.height + 30 : -30)
                            .opacity(on ? 0 : 1)
                            .animation(.easeIn(duration: p.duration).delay(p.delay), value: on)
                    }
                }
            }
        }
        .onAppear { on = true }
    }
}

/// The rendered, social-ready share card.
struct ShareCard: View {
    let percent: Int
    let countries: Int
    let continents: Int
    let total: Int
    let visited: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            (Text("I've been to ").foregroundColor(.white)
             + Text("\(percent)%").foregroundColor(.orange)
             + Text("\nof the world").foregroundColor(.white))
                .font(.title2.bold())

            WorldMapCanvas(visited: visited, land: Color(white: 0.28), visitedColor: .orange)
                .aspectRatio(2, contentMode: .fit)

            HStack {
                (Text("\(countries)").foregroundColor(.orange) + Text(" / \(total)").foregroundColor(.secondary))
                    .font(.headline)
                Text("Countries").font(.caption).foregroundStyle(.orange.opacity(0.8))
                Spacer()
                (Text("\(continents)").foregroundColor(.orange) + Text(" / 7").foregroundColor(.secondary))
                    .font(.headline)
                Text("Continents").font(.caption).foregroundStyle(.orange.opacity(0.8))
            }

            HStack {
                Text(Date.now.formatted(.dateTime.month().day().year()))
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Label("Mapsake", systemImage: "globe.europe.africa.fill")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.orange)
            }
        }
        .padding(22)
        .frame(width: 360)
        .background(Color(white: 0.08))
    }
}
