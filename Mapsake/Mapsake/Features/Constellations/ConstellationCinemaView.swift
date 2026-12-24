//
//  ConstellationCinemaView.swift
//  Mapsake
//
//  The match-cut cinema: a thread's exemplar photo pairs played full screen as slow
//  crossfades, each photo drifting with a Ken Burns move anchored on its Vision saliency
//  focal point (the doorway dissolves into the doorway, not center into center). Tap the
//  right half to advance, left to go back; it auto-plays and loops. Reduce Motion drops the
//  drift and quickens the fades.
//

import SwiftUI
import OSLog
#if canImport(Vision)
import Vision
import CoreML
#endif

struct ConstellationCinemaView: View {
    @Environment(ConstellationModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let thread: ConstellationThread

    private struct Beat: Equatable {
        let assetKey: String
        let placeKey: String
    }

    @State private var beats: [Beat] = []
    @State private var index = 0
    @State private var images: [String: UIImage] = [:]
    @State private var anchors: [String: UnitPoint] = [:]
    @State private var years: [String: Int] = [:]
    @State private var zoomed = false
    @State private var playing = true

    private var beatDuration: Double { reduceMotion ? 2.2 : 3.6 }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if let beat = beats[safe: index] {
                    photoLayer(beat)
                        .id(beat.assetKey + "\(index)")
                        .transition(.opacity)
                }
                chrome
            }
            .preferredColorScheme(.dark)
            .statusBarHidden()
            .contentShape(Rectangle())
            .onTapGesture { location in
                let forward = location.x > geometry.size.width * 0.35
                withAnimation(.easeInOut(duration: reduceMotion ? 0.3 : 0.9)) {
                    advance(forward ? 1 : -1)
                }
            }
        }
        .task { await prepare() }
        .task(id: index) {
            guard playing else { return }
            try? await Task.sleep(for: .seconds(beatDuration))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: reduceMotion ? 0.3 : 1.1)) { advance(1) }
        }
        .mapsakeSensoryFeedback(.impact(weight: .light), trigger: index)
    }

    private func advance(_ delta: Int) {
        guard !beats.isEmpty else { return }
        index = (index + delta + beats.count) % beats.count
        zoomed = false
    }

    private func photoLayer(_ beat: Beat) -> some View {
        GeometryReader { geo in
            Group {
                if let image = images[beat.assetKey] {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(zoomed && !reduceMotion ? 1.16 : 1.02,
                                     anchor: anchors[beat.assetKey] ?? .center)
                        .clipped()
                        .onAppear {
                            withAnimation(.linear(duration: beatDuration + 1.2)) { zoomed = true }
                        }
                } else {
                    ProgressView().tint(.white.opacity(0.5))
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .ignoresSafeArea()
    }

    private var chrome: some View {
        VStack {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .accessibilityLabel(Text("Close"))
                Spacer()
                familyTitle
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.35), in: Capsule())
                Spacer()
                Color.clear.frame(width: 40, height: 40)
            }
            .padding(.horizontal)
            Spacer()
            if let beat = beats[safe: index] {
                VStack(spacing: 3) {
                    Text(verbatim: placeLine(beat.placeKey))
                        .font(.headline)
                        .foregroundStyle(.white)
                    if let year = years[beat.assetKey] {
                        Text(verbatim: String(year))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    HStack(spacing: 5) {
                        ForEach(beats.indices, id: \.self) { i in
                            Circle()
                                .fill(.white.opacity(i == index ? 0.95 : 0.3))
                                .frame(width: 5, height: 5)
                        }
                    }
                    .padding(.top, 6)
                }
                .padding(.bottom, 28)
                .shadow(color: .black.opacity(0.8), radius: 6)
            }
        }
        .padding(.vertical, 8)
    }

    private var familyTitle: Text {
        switch thread.family {
        case .motif(let m): Text(m.displayName)
        case .visualEcho: Text("A visual echo")
        case .ritual: Text("Same week every year")
        case .light(let l): Text(l.displayName)
        }
    }

    private func placeLine(_ key: String) -> String {
        model.places[key].map { ($0.countryISO2.map { countryFlag($0) + " " } ?? "") + $0.name } ?? ""
    }

    // MARK: Loading

    private func prepare() async {
        var sequence: [Beat] = []
        for pair in thread.pairs.prefix(4) {
            sequence.append(Beat(assetKey: pair.assetKeyA, placeKey: pair.placeKeyA))
            sequence.append(Beat(assetKey: pair.assetKeyB, placeKey: pair.placeKeyB))
        }
        beats = sequence
        let assets = ConstellationIndex.loadAssets()
        for beat in sequence {
            if let date = assets[beat.assetKey]?.date {
                years[beat.assetKey] = Calendar.current.component(.year, from: date)
            }
        }
        Log.constellations.info("Cinema opened: \(sequence.count) beats")
        for beat in sequence where images[beat.assetKey] == nil {
            if Task.isCancelled { return }
            guard let image = await PhotoImageLoader.fullImage(beat.assetKey) else { continue }
            images[beat.assetKey] = image
            if !reduceMotion, let cg = image.cgImage,
               let anchor = await ConstellationSaliency.anchor(cg) {
                anchors[beat.assetKey] = anchor
            }
        }
    }


}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
