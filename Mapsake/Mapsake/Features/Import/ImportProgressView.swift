//
//  ImportProgressView.swift
//  Mapsake
//
//  Stage 1 of the import celebration: a pannable realistic globe with discovered
//  countries glowing as they're found, flags popping in above it, and a progress bar.
//

import SwiftUI

struct ImportProgressView: View {
    @Bindable var model: ImportModel
    @Environment(AppState.self) private var appState
    var onClose: () -> Void
    /// When set, shows a minimize control that hides this UI while the import keeps running.
    var onMinimize: (() -> Void)? = nil
    @State private var confirmCancel = false

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.04, green: 0.06, blue: 0.12), .black],
                           center: .center, startRadius: 5, endRadius: 520)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    if let onMinimize {
                        Button(action: onMinimize) {
                            Image(systemName: "chevron.down")
                                .font(.headline).foregroundStyle(.white)
                                .frame(width: 40, height: 40).background(.white.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("Minimize import")
                    }
                    Spacer()
                    Button {
                        // A long scan is easy to nuke by accident, so confirm while it's running.
                        if model.phase == .importing { confirmCancel = true } else { onClose() }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Stop import")
                    .confirmationDialog("Stop importing?", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("Stop import", role: .destructive) { onClose() }
                        Button("Keep importing", role: .cancel) {}
                    } message: {
                        Text("Your scan is still running. Stopping discards its progress, and nothing has been added to your map yet.")
                    }
                }

                Spacer().frame(height: 36)

                Text("Mapping locations from\nyour \(model.source.sourceNoun)")
                    .font(.title.bold())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                Text(onMinimize != nil
                     ? "Hang tight! We're mapping your visits. You can minimize this and keep using the app, the import keeps running."
                     : "Hang tight! We're mapping your visits. Drag to spin the globe. Stay on this page. Closing it will lose your progress.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                    .padding(.top, 14)

                VStack(spacing: 8) {
                    ProgressView(value: model.progress).tint(.orange)
                    HStack {
                        Text("\(model.progressPercent)%")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .contentTransition(.numericText())
                        Spacer()
                        if let detail = model.progressDetail {
                            Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.6))
                        } else if let eta = model.etaText {
                            Text(eta).font(.subheadline).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .contentTransition(.numericText())
                    if let detail = model.progressDetail, model.etaText != nil {
                        HStack {
                            Spacer()
                            Text(model.etaText ?? "").font(.caption).foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    if let note = model.largeLibraryNote {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "icloud.and.arrow.down")
                                .font(.caption2).foregroundStyle(.white.opacity(0.5))
                            Text(note)
                                .font(.caption2).foregroundStyle(.white.opacity(0.5))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 4)
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .animation(.easeInOut, value: model.largeLibraryNote != nil)

                FlagsRow(countries: model.detectedCountries)
                    .padding(.top, 24)

                RealisticGlobeView(highlighted: Set(model.detectedCountries), theme: appState.globeTheme,
                                   atmosphereColor: appState.atmosphereColor, glowIntensity: appState.globeGlowIntensity,
                                   progressiveHighlights: true)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: .infinity)
            }
            .padding()
        }
    }
}

/// The row of detected-country flags that pop in (newest on the right).
private struct FlagsRow: View {
    let countries: [String]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(countries.suffix(8)), id: \.self) { iso in
                Text(countryFlag(iso))
                    .font(.system(size: 28))
                    .frame(width: 42, height: 30)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            }
        }
        .frame(height: 34)
        .animation(.spring(response: 0.35, dampingFraction: 0.65), value: countries.count)
    }
}
