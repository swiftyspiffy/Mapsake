//
//  AppIconView.swift
//  Mapsake
//
//  Pick the Home Screen app icon. Alternates are declared in the asset catalog
//  (ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES) and switched via
//  UIApplication.setAlternateIconName (nil = the default dark icon).
//

import SwiftUI
import UIKit
import OSLog

struct AppIconView: View {
    @Environment(AppState.self) private var appState
    @State private var current = UIApplication.shared.alternateIconName

    private struct Option: Identifiable {
        let id = UUID()
        let name: String?    // nil = primary (default)
        let title: LocalizedStringKey
        let preview: String
    }

    private let options: [Option] = [
        Option(name: nil, title: "Dark (default)", preview: "app_logo"),
        Option(name: "AppIconLight", title: "Light", preview: "app_logo_light"),
    ]

    var body: some View {
        List {
            Section {
                ForEach(options) { option in
                    Button { select(option) } label: {
                        HStack(spacing: 14) {
                            Image(option.preview)
                                .resizable().frame(width: 58, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(current == option.name ? appState.accent.opacity(0.7) : .white.opacity(0.1),
                                                  lineWidth: current == option.name ? 2 : 1))
                            Text(option.title).foregroundStyle(.primary)
                            Spacer()
                            if current == option.name {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(appState.accent)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text("Choose how the app icon looks on your Home Screen.")
            }
        }
        .animation(.snappy, value: current)
        .mapsakeSensoryFeedback(.selection, trigger: current)
        .navigationTitle("App Icon")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func select(_ option: Option) {
        guard UIApplication.shared.alternateIconName != option.name else { return }
        UIApplication.shared.setAlternateIconName(option.name) { error in
            if let error {
                Log.app.error("setAlternateIconName failed: \(error.localizedDescription, privacy: .public)")
            } else {
                Log.app.info("App icon set to \(option.name ?? "default", privacy: .public)")
                current = option.name
            }
        }
    }
}
