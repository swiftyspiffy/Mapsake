import SwiftUI

struct AdaptiveToolbarLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("settings.accessibility.toolbarLabels") private var labels = true

    init(_ title: LocalizedStringKey, symbol: String) { self.title = title; self.symbol = symbol }
    var body: some View {
        Label(title, systemImage: symbol)
            .labelStyle(AdaptiveToolbarLabelStyle(showsTitle: labels && sizeClass == .regular && !typeSize.isAccessibilitySize))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .help(Text(title))
    }
}

private struct AdaptiveToolbarLabelStyle: LabelStyle {
    let showsTitle: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if showsTitle { configuration.title.lineLimit(1) }
        }
    }
}
