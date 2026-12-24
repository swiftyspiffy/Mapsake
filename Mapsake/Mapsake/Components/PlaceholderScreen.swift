//
//  PlaceholderScreen.swift
//  Mapsake
//
//  A calm, intentional placeholder for feature surfaces not yet filled in.
//  Used by the thin-slice screens so the shell still reads as a real product.
//

import SwiftUI

struct PlaceholderScreen: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 46, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
            Text(title)
                .font(.title2.weight(.semibold))
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(Theme.background)
    }
}

#Preview {
    PlaceholderScreen(
        icon: "sparkles",
        title: "Preview",
        message: "This surface is part of the thin slice and will be filled in next."
    )
}
