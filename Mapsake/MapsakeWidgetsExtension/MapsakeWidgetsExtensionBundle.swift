//
//  MapsakeWidgetsExtensionBundle.swift
//  MapsakeWidgetsExtension
//
//

import WidgetKit
import SwiftUI

@main
struct MapsakeWidgetsExtensionBundle: WidgetBundle {
    var body: some Widget {
        MapsakeWidgetsExtension()
        NextDestinationWidget()
        TravelWorldClockWidget()
        AchievementsWidget()
        StatsAccessoryWidget()
        ImportLiveActivityWidget()
    }
}
