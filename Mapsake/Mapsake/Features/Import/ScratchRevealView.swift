//
//  ScratchRevealView.swift
//  Mapsake
//
//  Stage 4a: a playful scratch card. A glossy foil cover sits over the real map; dragging scratches
//  it away with a glowing edge (and light haptics). When enough is uncovered, the rest of the foil
//  dissolves away on its own for a satisfying full reveal.
//

import SwiftUI
import UIKit

struct ScratchRevealView: View {
    let visitedCountries: Set<String>
    var onComplete: () -> Void
    var onClose: () -> Void

    @State private var strokes: [CGPoint] = []
    @State private var touchedCells: Set<Int> = []
    @State private var didStart = false
    @State private var done = false
    @State private var coverVisible = true
    @State private var hintPulse = false
    @State private var strokeCount = 0
    @AppStorage("settings.accessibility.haptics") private var hapticsEnabled = true

    private let gridN = 12
    private let completeFraction = 0.5
    private let brushRadius: CGFloat = 30
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    var body: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                            .frame(width: 36, height: 36).background(.white.opacity(0.12), in: Circle())
                    }
                }
                Text("Your world is ready to be uncovered.")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white.opacity(0.9))

                GeometryReader { geo in
                    ZStack {
                        // Revealed: the real map underneath.
                        WorldMapCanvas(visited: visitedCountries,
                                       land: Color(white: 0.3), visitedColor: .orange,
                                       background: Color(white: 0.08))

                        // Glossy foil cover, scratched away with a glowing edge.
                        Canvas { ctx, size in
                            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                                     with: .linearGradient(
                                        Gradient(colors: [Color(red: 1.0, green: 0.62, blue: 0.22),
                                                          Color(red: 0.95, green: 0.44, blue: 0.10)]),
                                        startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                            // A soft glow ring around each scratch so the path looks like foil tearing.
                            for p in strokes {
                                let r = brushRadius + 8
                                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                                         with: .color(.white.opacity(0.16)))
                            }
                            // Erase the centres to reveal the map.
                            ctx.blendMode = .clear
                            for p in strokes {
                                ctx.fill(Path(ellipseIn: CGRect(x: p.x - brushRadius, y: p.y - brushRadius,
                                                                width: brushRadius * 2, height: brushRadius * 2)),
                                         with: .color(.black))
                            }
                        }
                        .overlay {
                            // Faint map silhouette on the foil, hinting at what's underneath.
                            WorldMapCanvas(visited: [], land: .orange.opacity(0.55), visitedColor: .orange)
                                .allowsHitTesting(false)
                                .blendMode(.softLight)
                                .opacity(strokes.isEmpty ? 0.8 : 0.3)
                        }
                        .opacity(coverVisible ? 1 : 0)
                        .scaleEffect(coverVisible ? 1 : 1.07)
                        .blur(radius: coverVisible ? 0 : 8)

                        if !didStart {
                            VStack(spacing: 8) {
                                Image(systemName: "hand.point.up.left.fill").font(.system(size: 40))
                                    .foregroundStyle(.white)
                                    .scaleEffect(hintPulse ? 1.12 : 0.94)
                                Text("Scratch to reveal").font(.caption).foregroundStyle(.white)
                            }
                            .onAppear {
                                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { hintPulse = true }
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard coverVisible else { return }   // stop once it's dissolving
                                didStart = true
                                strokes.append(value.location)
                                strokeCount += 1
                                if hapticsEnabled, strokeCount % 6 == 0 {
                                    haptic.impactOccurred(intensity: 0.5)
                                }
                                let col = Int(value.location.x / geo.size.width * CGFloat(gridN))
                                let row = Int(value.location.y / geo.size.height * CGFloat(gridN))
                                touchedCells.insert(row * gridN + col)
                                if !done, Double(touchedCells.count) / Double(gridN * gridN) >= completeFraction {
                                    complete()
                                }
                            }
                    )
                }
                .aspectRatio(1.15, contentMode: .fit)

                Text("Scratch the card to reveal your map")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(22)
            .background(Color(white: 0.1), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .padding(.horizontal, 8)
        .background(
            RadialGradient(colors: [.orange.opacity(0.25), .black], center: .center, startRadius: 5, endRadius: 500)
                .ignoresSafeArea()
        )
        .onAppear { if hapticsEnabled { haptic.prepare() } }
    }

    /// Enough scratched: a success haptic, then the rest of the foil dissolves away (fade + scale +
    /// blur) before handing off to the celebration.
    private func complete() {
        done = true
        if hapticsEnabled {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        withAnimation(.easeOut(duration: 0.7)) { coverVisible = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { onComplete() }
    }
}
