import SwiftUI

/// TV presentation only. Cards use the system focus engine and never invent a second cursor.
enum TVDesign {
    static let margin: CGFloat = 64
    static let columns = [GridItem(.adaptive(minimum: 340), spacing: 32)]
    static let wideColumns = [GridItem(.adaptive(minimum: 480), spacing: 32)]
}

/// Scope custom controls to tab content. Styling the TabView itself also styles its native
/// sidebar labels, hiding the native highlight when focus moves between menu rows.
struct TVContentStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .buttonStyle(TVControlButtonStyle())
            .foregroundStyle(Theme.text)
    }
}

struct TVPage<Content: View>: View {
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 54
    let title: LocalizedStringKey
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(title).font(.system(size: titleSize, weight: .bold, design: .rounded))
                    if let subtitle {
                        Text(verbatim: subtitle).font(.title3).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content()
            }
            .padding(TVDesign.margin)
            .frame(maxWidth: 1800, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .focusSection()
        .background(TVBackdrop())
    }
}

struct TVBackdrop: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Theme.background
            RadialGradient(colors: [appState.accent.opacity(scheme == .dark ? 0.13 : 0.07), .clear],
                           center: .topTrailing, startRadius: 20, endRadius: 1200)
        }.ignoresSafeArea()
    }
}

struct TVTile: View {
    @Environment(\.isFocused) private var focused
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    let title: String
    var subtitle: String = ""
    var icon: String = "globe.americas.fill"
    var value: String? = nil
    var color: Color = .orange
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(systemName: icon).font(.system(size: 34, weight: .medium)).foregroundStyle(color)
                Spacer()
                Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundStyle(.secondary)
            }
            if let value {
                Text(verbatim: value).font(.system(size: 58, weight: .bold, design: .rounded))
                    .monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
            }
            Text(verbatim: title).font(.title2.weight(.semibold)).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if !subtitle.isEmpty {
                Text(verbatim: subtitle).font(.body).foregroundStyle(.secondary).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(30).frame(maxWidth: .infinity, minHeight: value == nil ? 220 : 280, alignment: .topLeading)
        .background(reduceTransparency ? AnyShapeStyle(Theme.surface) : AnyShapeStyle(.regularMaterial),
                    in: RoundedRectangle(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).stroke(focused || contrast == .increased ? Theme.text.opacity(0.8) : .clear, lineWidth: 3) }
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.65)).frame(height: 3).padding(.horizontal, 30)
        }
        .accessibilityElement(children: .combine)
    }
}

struct TVSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text(title).font(.system(size: 34, weight: .bold, design: .rounded))
            content()
        }.focusSection()
    }
}

struct TVEmptyState: View {
    var title: LocalizedStringKey = "No places yet"
    var message: LocalizedStringKey = "Sign in to the same iCloud account you use on your iPhone. New places can take a few minutes to sync to Apple TV."
    var icon = "icloud.and.arrow.down"
    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: icon).font(.system(size: 64)).foregroundStyle(.secondary)
            Text(title).font(.title.weight(.bold))
            Text(message).font(.title3).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 850)
        }
        .padding(50).frame(maxWidth: .infinity, minHeight: 400)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 32))
    }
}

func tvDateRange(_ start: Date?, _ end: Date?) -> String {
    guard let start else { return "" }
    let style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
    guard let end, !Calendar.current.isDate(start, inSameDayAs: end) else { return start.formatted(style) }
    return "\(start.formatted(style)) · \(end.formatted(style))"
}

/// Explicit foregrounds keep controls legible across tvOS SDK/runtime tint differences.
struct TVControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { TVControlLabel(configuration: configuration) }

    private struct TVControlLabel: View {
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
        @AppStorage("tv.reduceMotion") private var tvReduceMotion = false
        private var reduceMotion: Bool { systemReduceMotion || tvReduceMotion }
        let configuration: ButtonStyleConfiguration
        var body: some View {
            configuration.label
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(focused ? Color.black : Theme.text)
                .padding(.horizontal, 26).padding(.vertical, 18)
                .frame(minWidth: 90, minHeight: 64)
                .background(focused ? Color.white : Theme.surface, in: RoundedRectangle(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).stroke(Theme.text.opacity(focused ? 0.65 : 0.15), lineWidth: focused ? 3 : 1) }
                .shadow(color: .black.opacity(focused ? 0.25 : 0), radius: 16, y: 8)
                .scaleEffect(configuration.isPressed ? 0.97 : focused ? 1.04 : 1)
                .opacity(enabled ? 1 : 0.4)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
        }
    }
}
