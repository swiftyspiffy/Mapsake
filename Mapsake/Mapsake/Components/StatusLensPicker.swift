//
//  StatusLensPicker.swift
//  Mapsake
//
//  The visited / lived / next lens switcher. Reused across Atlas and Add.
//

import SwiftUI

struct StatusLensPicker: View {
    @Binding var selection: TravelStatus
    @Environment(AppState.self) private var appState
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 6) {
            ForEach(TravelStatus.allCases) { status in
                let isSelected = status == selection
                let accent = appState.accent(for: status)
                Button {
                    withAnimation(.snappy) { selection = status }
                } label: {
                    Text(status.title)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(isSelected ? accent : Color.secondary)
                        .background {
                            // The selected pill glides between segments rather than popping.
                            if isSelected {
                                Capsule().fill(accent.opacity(0.18))
                                    .overlay(Capsule().strokeBorder(accent.opacity(0.6), lineWidth: 1))
                                    .matchedGeometryEffect(id: "statuspill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .mapsakeSensoryFeedback(.selection, trigger: selection)
    }
}

#Preview {
    StatusLensPicker(selection: .constant(.visited))
        .padding()
        .background(Theme.background)
        .environment(AppState())
}
