//
//  ConstellationSkyView.swift
//  Mapsake
//
//  The Constellations surface: chrome, motif filter chips, the intro / charting overlay, and
//  the cards, wrapped around the 3D SceneKit universe (ConstellationSceneView). While charting,
//  places ignite on an invisible globe of their true positions; the reveal explodes that globe
//  into the constellation cloud; then it's an orbitable sky (drag to orbit, pinch to dolly,
//  tap nodes and threads). The Earth <-> Sky toggle animates the same 3D lerp back and forth.
//  Deliberately dark in both themes, like the DNA share / celebration surfaces.
//

import SwiftUI
import OSLog

struct ConstellationSkyView: View {
    @AppStorage(PhotoAccessSnapshotStore.revisionKey) private var photoAccessRevision = 0
    @Environment(ConstellationModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false

    /// 0 = Earth (globe positions), 1 = Sky (constellation cloud).
    @State private var dissolve: Double = 1
    @State private var showingEarth = false
    @State private var selectedThread: ConstellationThread?
    @State private var selectedPlaceKey: String?
    @State private var motifFilter: ConstellationMotif?
    @State private var shareMode: ConstellationShareMode?
    @State private var showIndexStatus = false

    var body: some View {
        ZStack {
            skyBackground
            if model.needsFirstChart || model.phase == .denied {
                ConstellationIntroView()
            } else {
                ConstellationSceneView(threads: model.threads,
                                       layout: model.layout,
                                       places: model.places,
                                       litKeys: model.litPlaceKeys,
                                       dissolve: dissolve,
                                       filter: motifFilter,
                                       nodeImages: model.nodeImages,
                                       revealStamp: model.revealStamp,
                                       reduceMotion: reduceMotion,
                                       isActive: isVisible && scenePhase == .active
                                           && selectedThread == nil && selectedPlaceKey == nil
                                           && shareMode == nil && !showIndexStatus,
                                       onTapPlace: { selectedPlaceKey = $0 },
                                       onTapThread: { selectedThread = $0 })
                    .ignoresSafeArea()
                chrome
                if model.isCharting {
                    ChartingOverlay()
                }
            }
        }
        .frameContext("constellations")
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .tabBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(.dark)
        .onAppear {
            isVisible = true
            model.refreshIfNeeded()
            model.refreshIndexStatus()
            if model.isCharting { showingEarth = true; dissolve = 0 }
            Log.constellations.info("Sky opened (\(model.threads.count) threads)")
            #if DEBUG
            // Headless capture hooks: start in Earth mode / auto-open the top thread card.
            if UserDefaults.standard.bool(forKey: "constellationEarth") {
                showingEarth = true; dissolve = 0
            }
            if UserDefaults.standard.bool(forKey: "constellationCard") {
                selectedThread = model.threads.first
            }
            if UserDefaults.standard.bool(forKey: "constellationShare") {
                shareMode = .sky
            }
            #endif
        }
        .onDisappear {
            isVisible = false
            model.markAllSeen()
        }
        .onChange(of: model.isCharting) { _, charting in
            if charting { showingEarth = true; dissolve = 0 }
        }
        .onChange(of: model.revealStamp) { _, stamp in
            guard stamp != nil else { return }
            showingEarth = false
            dissolve = 1   // the scene coordinator plays the full reveal choreography
        }
        .onChange(of: model.threads.count, initial: true) { _, _ in model.loadNodeImagesIfNeeded() }
        .onChange(of: photoAccessRevision) { _, _ in model.photoVisibilityChanged() }
        .sheet(item: $selectedThread) { thread in
            ConstellationThreadCard(thread: thread)
                .environment(model)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: Binding(get: { selectedPlaceKey.flatMap { model.places[$0] } },
                             set: { if $0 == nil { selectedPlaceKey = nil } })) { place in
            ConstellationNodeCard(place: place)
                .environment(model)
                .presentationDetents([.medium])
        }
        .sheet(item: $shareMode) { mode in
            ConstellationShareView(mode: mode)
                .environment(model)
        }
        .sheet(isPresented: $showIndexStatus) {
            ConstellationIndexStatusView()
                .environment(model)
                .presentationDetents([.height(300)])
        }
        .mapsakeSensoryFeedback(.success, trigger: model.revealStamp)
    }

    private var skyBackground: some View {
        LinearGradient(colors: [Color(red: 0.02, green: 0.03, blue: 0.09), .black],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }

    // MARK: Chrome

    private var chrome: some View {
        VStack {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .accessibilityLabel(Text("Close"))
                Spacer()
                Text("Constellations")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if !model.isCharting, model.indexTotal > 0 {
                    indexStatusButton
                }
                if !model.isCharting, !model.threads.isEmpty {
                    Button {
                        shareMode = .sky
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.white.opacity(0.12), in: Circle())
                    }
                    .accessibilityLabel(Text("Share"))
                }
                Button {
                    showingEarth.toggle()
                    dissolve = showingEarth ? 0 : 1
                    Log.constellations.debug("Dissolve toggled to \(showingEarth ? "earth" : "sky")")
                } label: {
                    Image(systemName: showingEarth ? "sparkles" : "globe.americas")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .accessibilityLabel(showingEarth ? Text("Show constellation") : Text("Show map positions"))
                .mapsakeSensoryFeedback(.impact(weight: .light), trigger: showingEarth)
            }
            .padding(.horizontal)
            Spacer()
            if !model.isCharting, !model.threads.isEmpty {
                motifChips
            }
        }
        .padding(.vertical, 8)
    }

    /// Small progress ring: how much of the library the index has studied. Tap for the sheet.
    private var indexStatusButton: some View {
        let fraction = model.indexTotal > 0 ? Double(model.indexDone) / Double(model.indexTotal) : 0
        return Button {
            model.refreshIndexStatus()
            showIndexStatus = true
        } label: {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.18), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: model.indexingComplete ? "checkmark" : "photo")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(width: 20, height: 20)
            .padding(9)
            .background(.white.opacity(0.12), in: Circle())
        }
        .accessibilityLabel(Text("Indexing status"))
    }

    private var presentMotifs: [ConstellationMotif] {
        var seen: Set<ConstellationMotif> = []
        var ordered: [ConstellationMotif] = []
        for thread in model.threads {
            if case .motif(let m) = thread.family, !seen.contains(m) {
                seen.insert(m); ordered.append(m)
            }
        }
        return ordered
    }

    private var motifChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(label: Text("All"), symbol: "sparkles", tint: .white, selected: motifFilter == nil) {
                    motifFilter = nil
                }
                ForEach(presentMotifs) { motif in
                    chip(label: Text(motif.displayName), symbol: motif.systemImage,
                         tint: motif.tint, selected: motifFilter == motif) {
                        motifFilter = motifFilter == motif ? nil : motif
                    }
                }
            }
            .padding(.horizontal)
        }
        .padding(.bottom, 4)
    }

    private func chip(label: Text, symbol: String, tint: Color, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.caption)
                label.font(.caption.weight(.medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(selected ? tint.opacity(0.35) : .white.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? tint : .white.opacity(0.2), lineWidth: 1))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .mapsakeSensoryFeedback(.selection, trigger: selected)
    }
}
