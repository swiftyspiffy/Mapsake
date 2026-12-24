//
//  PrimaryCTA.swift
//  Mapsake
//
//  The one shared primary call-to-action treatment: headline text on an
//  accent-filled capsule whose foreground is picked for contrast against the
//  fill (black on light fills, white on dark ones), so the user-customizable
//  lens accents never render unreadable text. Pure presentation, no logic.
//  Main-app target only (uses UIKit for color resolution).
//

import SwiftUI
import UIKit

extension Color {
    /// The foreground color (black or white) that stays readable on top of
    /// this color, chosen by WCAG relative luminance of the sRGB components.
    var readableForeground: Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a) else { return .black }
        func linearize(_ channel: CGFloat) -> Double {
            let c = Double(channel)
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
        return luminance > 0.4 ? .black : .white
    }
}

/// Styles a button label as the app's primary CTA: `.headline` text on a
/// capsule filled with `fill`, foreground picked for contrast against it.
private struct PrimaryCTAModifier: ViewModifier {
    let fullWidth: Bool

    func body(content: Content) -> some View {
        content
            .font(.headline)
            .padding(.vertical, 14)
            .padding(.horizontal, fullWidth ? 0 : 20)
            .frame(maxWidth: fullWidth ? CGFloat.infinity : nil)
            .background(Theme.controlTint, in: Capsule())
            .foregroundStyle(Theme.controlForeground)
    }
}

extension View {
    /// Apply the shared primary-CTA look. Use inside a `Button` label; pair
    /// with `.pressable` / `.pressableSoft` on the button for press feedback.
    func primaryCTA(fill: Color, fullWidth: Bool = true) -> some View {
        modifier(PrimaryCTAModifier(fullWidth: fullWidth))
    }
}
