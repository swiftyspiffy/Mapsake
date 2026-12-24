//
//  FriendComponents.swift
//  Mapsake
//
//  Small shared pieces for the Friends surfaces: a circular avatar (the friend's shared profile
//  photo when they set one, else their initials on a per-friend hue) and a lens chip showing
//  which lenses a friend shares.
//

import SwiftUI
import UIKit

/// A circular avatar: the friend's shared profile photo if present, otherwise their initials on a
/// gradient derived from their stored hue.
struct FriendAvatar: View {
    let name: String
    let hue: Double
    /// The friend's shared profile photo (downscaled JPEG), if they set one. Nil → initials.
    var data: Data? = nil
    var size: CGFloat = 46

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map(String.init)
        let joined = letters.joined().uppercased()
        return joined.isEmpty ? "?" : joined
    }

    var body: some View {
        Group {
            if let data, let ui = UIImage(data: data) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(LinearGradient(
                        colors: [Color(hue: hue, saturation: 0.55, brightness: 0.92),
                                 Color(hue: hue, saturation: 0.72, brightness: 0.66)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: size, height: size)
                    .overlay(
                        Text(initials)
                            .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white))
            }
        }
        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
    }
}

/// A small pill naming a lens a friend shares, tinted by that lens's accent.
struct LensChip: View {
    let status: TravelStatus
    let color: Color

    var body: some View {
        Text(status.localizedTitle)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}
