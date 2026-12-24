import SwiftUI

struct TravelToolDestination: View {
    let tool: MapsakeTool
    var body: some View {
        Group {
            switch tool {
            case .worldClock:
                #if os(tvOS)
                TVWorldClockView()
                #else
                WorldClockView()
                #endif
            case .meetingPlanner: TravelMeetingPlannerView()
            case .sunMoon: SunMoonToolView()
            case .multiCityClock: MultiCityClockToolView()
            case .compass: TravelCompassToolView()
            case .currencyConverter: CurrencyConverterToolView()
            case .tipCalculator: TipCalculatorToolView()
            case .photoExplorer, .passportNFC, .photoMapMaker, .photoLocationFinder, .flightDistanceCalculator, .visitedAreasMap, .mapRadiusCalculator:
                EmptyView() // Existing platform-specific tools keep their established presentation roots.
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tools.destination.\(tool.rawValue)")
    }
}
