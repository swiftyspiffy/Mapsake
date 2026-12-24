//
//  ColorHex.swift
//  Mapsake
//
//  Color ↔ hex string conversion, used to persist the user's customized lens
//  colors (visited / lived / next) in UserDefaults.
//

import SwiftUI
import UIKit

extension Color {
    /// Parse an 8-digit RRGGBBAA hex string (with or without leading '#').
    init?(hexRGBA hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        self = Color(
            .sRGB,
            red: Double((v >> 24) & 0xff) / 255,
            green: Double((v >> 16) & 0xff) / 255,
            blue: Double((v >> 8) & 0xff) / 255,
            opacity: Double(v & 0xff) / 255
        )
    }

    /// Serialize to an 8-digit RRGGBBAA hex string.
    var hexRGBA: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func ch(_ x: CGFloat) -> UInt32 { UInt32((max(0, min(1, x)) * 255).rounded()) }
        return String(format: "%02X%02X%02X%02X", ch(r), ch(g), ch(b), ch(a))
    }
}
