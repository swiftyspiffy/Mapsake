//
//  AchievementsCelebrationView.swift
//  Mapsake
//
//  Shown the first time the user opens the Achievements tab after earning new ones: confetti,
//  a celebratory header, the freshly-unlocked achievements in a list, and a button into the
//  dedicated share UI (the Passport achievements card). Dismissing marks them seen.
//

import SwiftUI
import OSLog

struct AchievementsCelebrationView: View {
    let newAchievements: [Achievement]
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("settings.accessibility.confetti") private var confettiEnabled = true
    @AppStorage("settings.accessibility.haptics") private var hapticsEnabled = true
    @State private var shareKind: ShareCardKind?
    @State private var appear = false
    @State private var detail: Achievement?
    /// Medal tiers are relative to the full achievement families, so they come from the complete
    /// per-user list (computed once; the sheet shows the right medal, not none).
    @State private var tierMap: [String: MedalTier] = [:]

    private var accent: Color { appState.accent(for: .visited) }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.06, green: 0.07, blue: 0.13), .black],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()

            VStack(spacing: 16) {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                            .frame(width: 38, height: 38).background(.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.pressable)
                }

                rosette
                    .scaleEffect(reduceMotion || appear ? 1 : 0.6)
                    .animation(reduceMotion ? .easeIn(duration: 0.2)
                                            : .spring(response: 0.5, dampingFraction: 0.55), value: appear)
                Text(newAchievements.count == 1
                     ? String(localized: "Achievement unlocked!")
                     : String(localized: "\(newAchievements.count) achievements unlocked!"))
                    .font(.title.bold()).foregroundStyle(.white).multilineTextAlignment(.center)
                Text("Nice work. Here's what you just earned.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.7))

                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(Array(newAchievements.enumerated()), id: \.element.id) { idx, achievement in
                            Button {
                                Log.ui.debug("Celebration: opening detail for \(achievement.id, privacy: .public)")
                                detail = achievement
                            } label: {
                                row(achievement)
                            }
                            .buttonStyle(.pressableSoft)
                            .opacity(appear ? 1 : 0)
                            .offset(y: reduceMotion || appear ? 0 : 18)
                            .animation(reduceMotion ? .easeIn(duration: 0.2)
                                                    : .spring(duration: 0.5).delay(0.15 + Double(idx) * 0.07),
                                       value: appear)
                        }
                    }
                }
                .scrollIndicators(.hidden)

                Button { shareKind = .achievements } label: {
                    Label("Share these", systemImage: "square.and.arrow.up")
                        .primaryCTA(fill: accent)
                }
                .buttonStyle(.pressableSoft)
                Button("Done") { dismiss() }
                    .font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
            .padding(22)

            if confettiEnabled && !reduceMotion {
                ConfettiView().allowsHitTesting(false)
            }
        }
        .mapsakeSensoryFeedback(.success, trigger: appear) { _, now in now && hapticsEnabled }
        .onAppear { appear = true }
        .task { tierMap = Achievements.medalTiers(Achievements.forUser(marks, appState)) }
        // A sheet, not a cover: closing it lands back on this celebration.
        .sheet(item: $detail) { a in
            AchievementDetailView(achievement: a, accent: accent, tier: tierMap[a.id])
                .environment(appState)
                .environment(marks)
        }
        .fullScreenCover(item: $shareKind) { kind in
            PassportShareView(kind: kind, data: .visitedWorld(marks, appState),
                              breakdown: appState.continentBreakdown(marks.countryCodes(status: .visited)),
                              achievements: Achievements.forUser(marks, appState))
                .environment(appState)
        }
    }

    @ViewBuilder private var rosette: some View {
        let icon = Image(systemName: "rosette").font(.system(size: 54)).foregroundStyle(accent)
            .shadow(color: accent.opacity(0.5), radius: 18)
        if reduceMotion {
            icon
        } else {
            icon.symbolEffect(.bounce, options: .nonRepeating)
        }
    }

    private func row(_ a: Achievement) -> some View {
        HStack(spacing: 14) {
            AchievementIcon(achievement: a, point: 22, color: accent, hierarchical: false).frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).font(.headline).foregroundStyle(.white)
                Text(a.detail).font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Image(systemName: "checkmark.seal.fill").foregroundStyle(accent)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.35))
        }
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
