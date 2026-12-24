import SwiftUI
import OSLog

/// Keep one map alive while controls move out of the active fold. The flat/outer
/// canvas retains its ordinary overlays so transparent space passes map gestures.
struct AdaptiveAtlasCanvas<MapContent: View, Header: View, Controls: View, TrailingRail: View>: View {
    var usesDarkMap = false
    @ViewBuilder var map: MapContent
    @ViewBuilder var header: Header
    @ViewBuilder var controls: Controls
    /// Full-screen layer for controls that live in the closed Duo's trailing rail. It positions
    /// itself; empty space passes touches to the map.
    @ViewBuilder var trailingRail: TrailingRail
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 27.1, *) {
            GeometryReader { geometry in
                let folded = geometry.reservedRegions(kind: .division).contains { $0.isActive }
                ArrangementView {
                    if folded {
                        ScrollView {
                            VStack(spacing: 16) { header; controls }
                                .frame(maxWidth: .infinity)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .background(.regularMaterial)
                        .overlayArrangementEdge(.bottom)
                    } else {
                        // An overlay arrangement's primary hosting view must not intercept
                        // empty map space. Keep the ordinary chrome with the secondary map.
                        Color.clear.frame(width: 0, height: 0).allowsHitTesting(false)
                    }
                } secondary: {
                    canvas(showsControls: !folded)
                }
                .arrangementViewStyle(.overlay)
                .onChange(of: folded) { _, active in
                    Log.atlas.debug("Atlas active fold changed: \(active)")
                }
            }
        } else {
            canvas(showsControls: true)
        }
        #else
        canvas(showsControls: true)
        #endif
    }

    private func canvas(showsControls: Bool) -> some View {
        ZStack(alignment: .bottom) {
            map
            if showsControls { controls }
        }
        .overlay(alignment: .top) {
            if showsControls { header }
        }
        .overlay {
            if showsControls { trailingRail }
        }
        // Satellite's black sky needs light labels even in Light appearance.
        // The separate folded control pane keeps the user's chosen appearance.
        .environment(\.colorScheme, usesDarkMap ? .dark : colorScheme)
    }
}
