//
//  LensPalette.swift
//  Mapsake
//
//  Curated one-tap color sets for the three lenses (visited / lived / next). Applying a palette
//  just sets the existing per-lens accent colors in AppState, so it recolors the whole app (map,
//  globe, chips, passport) the same way the individual color pickers do.
//

import SwiftUI

struct LensPalette: Identifiable {
    let name: LocalizedStringKey
    let key: String          // stable id (not localized)
    let visited: Color
    let lived: Color
    let next: Color
    var id: String { key }

    static let all: [LensPalette] = [
        LensPalette(name: "Default", key: "default",
                    visited: TravelStatus.visited.defaultAccent,
                    lived: TravelStatus.lived.defaultAccent,
                    next: TravelStatus.next.defaultAccent),
        LensPalette(name: "Sunset", key: "sunset",
                    visited: Color(red: 0.98, green: 0.45, blue: 0.28),
                    lived: Color(red: 0.99, green: 0.74, blue: 0.20),
                    next: Color(red: 0.70, green: 0.36, blue: 0.78)),
        LensPalette(name: "Ocean", key: "ocean",
                    visited: Color(red: 0.10, green: 0.74, blue: 0.78),
                    lived: Color(red: 0.18, green: 0.55, blue: 0.92),
                    next: Color(red: 0.39, green: 0.36, blue: 0.80)),
        LensPalette(name: "Forest", key: "forest",
                    visited: Color(red: 0.30, green: 0.69, blue: 0.31),
                    lived: Color(red: 0.55, green: 0.76, blue: 0.29),
                    next: Color(red: 0.00, green: 0.60, blue: 0.53)),
        LensPalette(name: "Candy", key: "candy",
                    visited: Color(red: 1.00, green: 0.34, blue: 0.55),
                    lived: Color(red: 1.00, green: 0.80, blue: 0.30),
                    next: Color(red: 0.31, green: 0.74, blue: 1.00)),
        LensPalette(name: "Berry", key: "berry",
                    visited: Color(red: 0.85, green: 0.18, blue: 0.45),
                    lived: Color(red: 0.60, green: 0.24, blue: 0.70),
                    next: Color(red: 0.27, green: 0.32, blue: 0.72)),
        LensPalette(name: "Earthy", key: "earthy",
                    visited: Color(red: 0.80, green: 0.50, blue: 0.27),
                    lived: Color(red: 0.55, green: 0.62, blue: 0.40),
                    next: Color(red: 0.36, green: 0.55, blue: 0.62)),
        LensPalette(name: "Mono", key: "mono",
                    visited: Color(white: 0.90),
                    lived: Color(white: 0.62),
                    next: Color(white: 0.40)),
    ]
}

extension AppState {
    /// Apply a palette to the three lens accents (each setter persists).
    func applyLensPalette(_ p: LensPalette) {
        visitedColor = p.visited
        livedColor = p.lived
        nextColor = p.next
    }
}
