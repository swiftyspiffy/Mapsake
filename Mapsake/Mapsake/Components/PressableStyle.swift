//
//  PressableStyle.swift
//  Mapsake
//
//  Small, shared UI-polish helpers: a tactile button style that scales + dims
//  on press, and a tvOS-safe wrapper so callers don't have to repeat the spring.
//  Pure presentation, no logic. Works in light + dark (it only animates scale /
//  opacity, never colors) and on every platform (the spring is fine on tvOS too).
//

import SwiftUI

/// A button style that gives a gentle press response: the label scales down a
/// touch and dims slightly while held, springing back on release. Use it on
/// custom (`.plain`-style) controls that otherwise have no press feedback.
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    var dim: Double = 0.85
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("settings.accessibility.mapAnimation") private var appAnimation = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(systemReduceMotion || !appAnimation ? 1 : configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? dim : 1)
            .animation(systemReduceMotion || !appAnimation
                       ? nil : .spring(response: 0.3, dampingFraction: 0.6),
                       value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    /// Tactile press feedback (scale + dim) for custom buttons.
    static var pressable: PressableButtonStyle { PressableButtonStyle() }

    /// A softer press (less scale) for large hero buttons / cards.
    static var pressableSoft: PressableButtonStyle { PressableButtonStyle(scale: 0.98, dim: 0.9) }
}

private struct MapsakeSensoryFeedbackModifier<Trigger: Equatable>: ViewModifier {
    let feedback: SensoryFeedback
    let trigger: Trigger
    let condition: (Trigger, Trigger) -> Bool
    @AppStorage("settings.accessibility.haptics") private var hapticsEnabled = true

    func body(content: Content) -> some View {
        content.sensoryFeedback(feedback, trigger: trigger) { old, new in
            hapticsEnabled && condition(old, new)
        }
    }
}

extension View {
    /// App-wide sensory feedback that honors Mapsake's Accessibility & Motion preference.
    func mapsakeSensoryFeedback<Trigger: Equatable>(
        _ feedback: SensoryFeedback, trigger: Trigger,
        condition: @escaping (Trigger, Trigger) -> Bool = { _, _ in true }
    ) -> some View {
        modifier(MapsakeSensoryFeedbackModifier(
            feedback: feedback, trigger: trigger, condition: condition))
    }
}
