import SwiftUI

struct TVToolsView: View {
    private let tools: [MapsakeTool] = [.photoExplorer, .worldClock, .meetingPlanner, .sunMoon, .multiCityClock, .compass, .currencyConverter, .tipCalculator]
    var body: some View {
        TVPage(title: "Tools") {
            LazyVGrid(columns: TVDesign.wideColumns, spacing: 32) {
                ForEach(tools) { tool in
                    NavigationLink {
                        if tool == .photoExplorer { TVPhotosView() }
                        else { TravelToolDestination(tool: tool) }
                    } label: {
                        TVTile(title: tool.title, subtitle: tool.detail, icon: tool.symbol, color: .teal)
                    }.buttonStyle(.card).accessibilityIdentifier("tools.\(tool.rawValue)")
                }
            }
        }
    }
}
