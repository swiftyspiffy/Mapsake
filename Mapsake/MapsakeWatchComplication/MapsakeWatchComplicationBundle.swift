//
//  MapsakeWatchComplicationBundle.swift
//  MapsakeWatchComplication
//
//

import WidgetKit
import SwiftUI

@main
struct MapsakeWatchComplicationBundle: WidgetBundle {
    var body: some Widget {
        MapsakeWatchComplication()
        MaplightWatchComplication()
        NextDestinationWatchComplication()
    }
}
