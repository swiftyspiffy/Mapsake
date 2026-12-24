//
//  TravelAppIntents.swift
//  Mapsake
//
//  Siri / Shortcuts / Spotlight actions. Read-only summaries answer from the App-Group snapshot
//  (no SwiftData, so they work from the background); marking + opening a section route through the
//  app via a `mapsake://` deep link (reusing RootView's URL handling).
//

import AppIntents
import SwiftUI
import OSLog

// MARK: Parameter enums

enum IntentLens: String, AppEnum {
    case visited, lived, next
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Lens"
    static var caseDisplayRepresentations: [IntentLens: DisplayRepresentation] = [
        .visited: "Visited", .lived: "Lived", .next: "Want to visit",
    ]
    var status: TravelStatus { TravelStatus(rawValue: rawValue) ?? .visited }
}

enum IntentContinent: String, AppEnum {
    case AF, AS, EU, NA, OC, SA
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Continent"
    static var caseDisplayRepresentations: [IntentContinent: DisplayRepresentation] = [
        .AF: "Africa", .AS: "Asia", .EU: "Europe", .NA: "North America", .OC: "Oceania", .SA: "South America",
    ]
    var displayName: String {
        switch self { case .AF: String(localized: "Africa"); case .AS: String(localized: "Asia"); case .EU: String(localized: "Europe")
        case .NA: String(localized: "North America"); case .OC: String(localized: "Oceania"); case .SA: String(localized: "South America") }
    }
}

enum IntentSection: String, AppEnum {
    case atlas, passport, achievements, friends, profile
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Section"
    static var caseDisplayRepresentations: [IntentSection: DisplayRepresentation] = [
        .atlas: "Atlas", .passport: "Passport", .achievements: "Achievements", .friends: "Friends",
        .profile: "Profile",
    ]
    var navTab: AppNavTab { AppNavTab(rawValue: rawValue) ?? .atlas }
}

enum IntentAtlasMode: String, AppEnum {
    case maplight, timeZones, parks
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Atlas mode"
    static var caseDisplayRepresentations: [IntentAtlasMode: DisplayRepresentation] = [
        .maplight: "Maplight", .timeZones: "Time Zones", .parks: "Parks & Heritage",
    ]
    var navigation: AppNavigation {
        switch self {
        case .maplight: .maplight
        case .timeZones: .timeZones
        case .parks: .parks
        }
    }
}

// MARK: Read-only summaries (answer from the snapshot)

struct TravelSummaryIntent: AppIntent {
    static var title: LocalizedStringResource = "Travel summary"
    static var description = IntentDescription("How many countries you've visited, your world percentage, and continents.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let d = WidgetExport.readForIntents()
        let countries = d?.perLensCount["visited"] ?? 0
        let percent = d?.perLensPercent["visited"] ?? 0
        let continents = d?.perLensContinents["visited"] ?? 0
        let dialog = String(localized: "You've visited \(countries) countries, \(percent)% of the world, across \(continents) continents.")
        Log.app.info("Intent: travel summary")
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}

struct TravelCountIntent: AppIntent {
    static var title: LocalizedStringResource = "Count places"
    static var description = IntentDescription("How many countries you've visited, lived in, or want to visit, optionally in one continent.")

    @Parameter(title: "Lens") var lens: IntentLens
    @Parameter(title: "Continent (optional)") var continent: IntentContinent?

    static var parameterSummary: some ParameterSummary {
        Summary("Count countries I've \(\.$lens) in \(\.$continent)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let d = WidgetExport.readForIntents()
        let key = lens.rawValue
        let dialog: String
        if let c = continent {
            let n = d?.regionCount[key]?[c.rawValue] ?? 0
            switch lens {
            case .visited: dialog = String(localized: "You've visited \(n) countries in \(c.displayName).")
            case .lived: dialog = String(localized: "You've lived in \(n) countries in \(c.displayName).")
            case .next: dialog = String(localized: "You want to visit \(n) countries in \(c.displayName).")
            }
        } else {
            let n = d?.perLensCount[key] ?? 0
            switch lens {
            case .visited: dialog = String(localized: "You've visited \(n) countries.")
            case .lived: dialog = String(localized: "You've lived in \(n) countries.")
            case .next: dialog = String(localized: "You want to visit \(n) countries.")
            }
        }
        return .result(dialog: IntentDialog(stringLiteral: dialog))
    }
}

struct NextDestinationSummaryIntent: AppIntent {
    static var title: LocalizedStringResource = "Next destination"
    static var description = IntentDescription("Show the next country on your Mapsake list and its key travel details.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let destination = WidgetExport.readForIntents()?.nextDestinations.first else {
            return .result(dialog: "You do not have a Next destination yet.")
        }
        let details = [destination.capital.map { String(localized: "capital \($0)") }, destination.currency,
                       destination.plugTypes.map { String(localized: "plug types \($0)") }]
            .compactMap { $0 }.joined(separator: ", ")
        return .result(dialog: IntentDialog(
            stringLiteral: String(localized: "Your next destination is \(destination.countryName). \(details).")))
    }
}

struct RecentJourneySummaryIntent: AppIntent {
    static var title: LocalizedStringResource = "Recent journey"
    static var description = IntentDescription("Summarize the most recent journey in your travel history.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let trip = WidgetExport.readForIntents()?.recentTrips.first else {
            return .result(dialog: "You do not have a dated journey yet.")
        }
        let range = trip.startDate.formatted(.dateTime.month(.abbreviated).day().year())
        let stops = trip.stopNames.prefix(3).joined(separator: ", ")
        return .result(dialog: IntentDialog(
            stringLiteral: String(localized: "Your most recent journey was \(trip.title), starting \(range). Stops included \(stops).")))
    }
}

struct ParksAndHeritageSummaryIntent: AppIntent {
    static var title: LocalizedStringResource = "Parks and heritage summary"
    static var description = IntentDescription("Count the parks and heritage places you have marked.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let count = WidgetExport.readForIntents()?.featuredPlaces.count ?? 0
        return .result(dialog: IntentDialog(
            stringLiteral: String(localized: "You have marked \(count) parks and heritage places.")))
    }
}

// MARK: Open a section (routes via the mapsake:// deep link RootView already handles)

struct OpenSectionIntent: AppIntent {
    static var title: LocalizedStringResource = "Open a section"
    static var description = IntentDescription("Open the app to your Atlas, Passport, Achievements, or Friends.")
    static var openAppWhenRun = true

    @Parameter(title: "Section") var section: IntentSection
    @Parameter(title: "Lens (optional)") var lens: IntentLens?

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$section) in \(\.$lens)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        let url = DeepLink.url(.tab(section.navTab, lens: lens?.status))
        return .result(opensIntent: OpenURLIntent(url))
    }
}

struct OpenMaplightIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Maplight"
    static var description = IntentDescription("Open your private photo-lit world in the Atlas.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(DeepLink.url(.maplight)))
    }
}

struct OpenAtlasModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Open an Atlas mode"
    static var description = IntentDescription("Open Maplight, Time Zones, or Parks and Heritage in the Atlas.")
    static var openAppWhenRun = true

    @Parameter(title: "Atlas mode") var mode: IntentAtlasMode

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$mode)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(DeepLink.url(mode.navigation)))
    }
}

// MARK: Mark a place (opens the app to resolve + toggle)

struct MarkPlaceIntent: AppIntent {
    static var title: LocalizedStringResource = "Mark a place"
    static var description = IntentDescription("Mark a country, city, or airport as visited, lived, or want to visit.")
    static var openAppWhenRun = true

    @Parameter(title: "Place") var place: String
    @Parameter(title: "Lens") var lens: IntentLens

    static var parameterSummary: some ParameterSummary {
        Summary("Mark \(\.$place) as \(\.$lens)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        var c = URLComponents(); c.scheme = DeepLink.scheme; c.host = "mark"
        c.queryItems = [URLQueryItem(name: "q", value: place), URLQueryItem(name: "status", value: lens.rawValue)]
        let url = c.url ?? URL(string: "\(DeepLink.scheme)://mark?q=\(place)")!
        Log.app.info("Intent: mark place '\(place, privacy: .public)' as \(lens.rawValue, privacy: .public)")
        return .result(opensIntent: OpenURLIntent(url))
    }
}

// MARK: App Shortcuts (zero-setup phrases, shown in Spotlight)

struct MapsakeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TravelSummaryIntent(),
                    phrases: ["How many countries have I visited in \(.applicationName)",
                              "My \(.applicationName) summary"],
                    shortTitle: "Travel summary", systemImageName: "globe.americas.fill")
        AppShortcut(intent: OpenSectionIntent(),
                    phrases: ["Open my \(.applicationName) passport",
                              "Show my map in \(.applicationName)"],
                    shortTitle: "Open a section", systemImageName: "book.pages.fill")
        AppShortcut(intent: TravelCountIntent(),
                    phrases: ["Count my countries in \(.applicationName)"],
                    shortTitle: "Count places", systemImageName: "number")
        AppShortcut(intent: MarkPlaceIntent(),
                    phrases: ["Mark a place in \(.applicationName)"],
                    shortTitle: "Mark a place", systemImageName: "mappin.and.ellipse")
        AppShortcut(intent: OpenMaplightIntent(),
                    phrases: ["Open Maplight in \(.applicationName)",
                              "Show my lit world in \(.applicationName)"],
                    shortTitle: "Open Maplight", systemImageName: "sun.max.fill")
        AppShortcut(intent: OpenAtlasModeIntent(),
                    phrases: ["Open an Atlas mode in \(.applicationName)"],
                    shortTitle: "Open Atlas mode", systemImageName: "map.fill")
        AppShortcut(intent: NextDestinationSummaryIntent(),
                    phrases: ["What is next in \(.applicationName)"],
                    shortTitle: "Next destination", systemImageName: "sparkles")
        AppShortcut(intent: RecentJourneySummaryIntent(),
                    phrases: ["My recent journey in \(.applicationName)"],
                    shortTitle: "Recent journey", systemImageName: "calendar.badge.clock")
        AppShortcut(intent: ParksAndHeritageSummaryIntent(),
                    phrases: ["My parks in \(.applicationName)"],
                    shortTitle: "Parks and heritage", systemImageName: "leaf.fill")
    }
}
