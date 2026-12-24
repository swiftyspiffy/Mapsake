//
//  Theme.swift
//  Mapsake
//
//  Shared colors and typography.
//

import SwiftUI
import UIKit

enum Theme {
    static let cornerRadius: CGFloat = 20

    /// Dynamic color that resolves per the active light/dark appearance.
    private static func dynamic(dark: UIColor, light: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// Spatial app background: near-black in dark, near-white in light.
    static let background = dynamic(
        dark: UIColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1),
        light: UIColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1))

    /// Raised content surface (cards, trays).
    static let surface = dynamic(
        dark: UIColor(red: 0.10, green: 0.11, blue: 0.14, alpha: 1),
        light: UIColor.white)

    /// Primary text, adapts automatically.
    static let text = dynamic(
        dark: .white,
        light: UIColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1))

    /// App controls are intentionally neutral; lens colors remain reserved for map/data meaning.
    static let controlTint = dynamic(
        dark: .white,
        light: UIColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1))

    static let controlForeground = dynamic(
        dark: .black,
        light: .white)

    /// Native sidebars keep white selected labels. A white button tint used as the
    /// selection fill makes those labels disappear in dark mode. Keep chrome
    /// selection separate from ordinary neutral button/icon tint.
    static let sidebarSelectionTint = dynamic(
        dark: UIColor(white: 0.45, alpha: 1),
        light: UIColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1))

    /// Secondary/muted text.
    static let subtext = Color.secondary
    /// Concrete semantic color prevents nested secondary styles from dimming captions twice.
    static let explanatoryText = Color(uiColor: .secondaryLabel)

    /// Hairline separators / faint fills.
    static let hairline = dynamic(
        dark: UIColor(white: 1, alpha: 0.10),
        light: UIColor(white: 0, alpha: 0.10))

    /// Default land color for the maps/globe, scheme-aware (light ocean/sky vs dark space).
    static let mapLand = dynamic(
        dark: UIColor(white: 0.22, alpha: 1),
        light: UIColor(red: 0.80, green: 0.83, blue: 0.87, alpha: 1))
}

/// Soft, high-radius material card — the standard surface for content trays.
private struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding()
            .background(
                .ultraThinMaterial,
                in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
            )
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}
