//
//  ImportSources.swift
//  Mapsake
//
//  Shared import-source descriptors used by both the Record tab and the first-run
//  "Build visited travel map" screen: the guided third-party export tutorials (`HelpApp`)
//  and the file-picker targets (`FileTarget`). Lifted out of RecordView so multiple
//  surfaces can drive the same import flows without duplicating content.
//

import Foundation
import UniformTypeIdentifiers

/// Apps that need a guided "how to export" tutorial before the file picker.
enum HelpApp: String, Identifiable {
    case visited, been, flighty, flightradar24, foreflight, tripIt = "tripit", tripsy, airbnb
    var id: String { rawValue }
    var name: String {
        switch self {
        case .visited: "Visited"
        case .been: "Been"
        case .flighty: "Flighty"
        case .flightradar24: "FlightRadar24"
        case .foreflight: "ForeFlight"
        case .tripIt: "TripIt"
        case .tripsy: "Tripsy"
        case .airbnb: "Airbnb"
        }
    }
    var requestURL: URL? {
        guard self == .tripIt else { return nil }
        var url = URLComponents()
        url.scheme = "mailto"
        url.path = "support@tripit.com"
        url.queryItems = [
            URLQueryItem(name: "subject", value: String(localized: "TripIt JSON export")),
            URLQueryItem(name: "body", value: String(localized: "Hi, could you send me my complete TripIt history, including all trips and plans, in JSON format? Thank you!"))
        ]
        return url.url
    }
    var fileTarget: FileTarget {
        switch self {
        case .visited: .visited
        case .been: .been
        case .flighty: .flighty
        case .flightradar24: .flightRadar
        case .foreflight: .foreFlight
        case .tripIt: .tripIt
        case .tripsy: .tripsy
        case .airbnb: .airbnb
        }
    }
    var intro: String {
        switch self {
        case .visited: String(localized: "Export your places from the Visited app, save the file to Files, then come back and pick it here.")
        case .been: String(localized: "Download a plain-text copy of your places from Been, save it to Files, then come back and pick it here.")
        case .flighty: String(localized: "Flighty emails you a .csv export. Follow these steps, save the emailed file to Files, then come back and pick it here.")
        case .flightradar24: String(localized: "Export your flight history from my.flightradar24.com as a CSV (flights become countries), save it to Files, then come back and pick it here.")
        case .foreflight: String(localized: "ForeFlight exports your pilot logbook as a .csv. We read the airports in your flights. Follow these steps, save the file to Files, then come back and pick it here.")
        case .tripIt: String(localized: "Import your TripIt history on this device. Future stops go to Next.")
        case .tripsy: String(localized: "Tripsy exports a .zip backup. Follow these steps, save it to Files, then come back and pick it here.")
        case .airbnb: String(localized: "For best results, request your Airbnb data in JSON or HTML format. Excel is also supported, but its search history may be incomplete.")
        }
    }
    var steps: [String] {
        switch self {
        case .visited: [
            String(localized: "In the Visited app, tap More in the bottom bar."),
            String(localized: "Tap Download My Data."),
            String(localized: "Tap Save to Files and choose a location you'll remember."),
        ]
        case .been: [
            String(localized: "In Been, open Settings and find the data export section."),
            String(localized: "Download the plain-text copy of your data, then save the generated text file to Files."),
        ]
        case .flighty: [
            String(localized: "In Flighty, tap your profile picture (top-right of Passport)."),
            String(localized: "Tap Settings."),
            String(localized: "Under Manage, tap Account Data."),
            String(localized: "Tap Export Your Flights."),
            String(localized: "Enter your email. Flighty emails you a .csv. Open it, tap Save to Files, then choose it below."),
        ]
        case .flightradar24: [
            String(localized: "On my.flightradar24.com, once logged in, click Settings in the top menu."),
            String(localized: "In the left side menu, click Export."),
            String(localized: "Click Download CSV, save it to Files, then come back and pick it below."),
        ]
        case .foreflight: [
            String(localized: "In ForeFlight, open Logbook from the More menu."),
            String(localized: "Tap your name at the top to open logbook settings, then tap Export."),
            String(localized: "Choose the ForeFlight Logbook (CSV) format. ForeFlight emails you the file."),
            String(localized: "Open the email, save the .csv to Files, then come back and pick it below."),
        ]
        case .tripIt: [
            String(localized: "From your TripIt account email, ask support@tripit.com for your complete travel history in JSON format."),
            String(localized: "Save the JSON file to Files. If it arrives as a ZIP, unzip it first."),
        ]
        case .tripsy: [
            String(localized: "In Tripsy, tap your profile picture."),
            String(localized: "Scroll to Customize and tap Storage and Data."),
            String(localized: "Scroll to the bottom and tap Export All Data, then Save to Files."),
        ]
        case .airbnb: [
            String(localized: "On airbnb.com or in the Airbnb app, open your profile and tap Account."),
            String(localized: "Tap Privacy and Sharing, then under Your personal data tap Request your data."),
            String(localized: "Confirm the request. Airbnb emails you a download link, usually within a day or two."),
            String(localized: "Open the email, download the .zip, tap Save to Files, then come back and pick it below."),
        ]
        }
    }
}

/// A file the user picks from Files, mapped to the parser that handles it.
enum FileTarget {
    case backup, visited, been, flighty, flightRadar, foreFlight, tripIt, tripsy, polarsteps, airbnb
    var types: [UTType] {
        switch self {
        case .backup:
            var types: [UTType] = [.json, .commaSeparatedText, .html, .plainText]
            if let xlsx = UTType(filenameExtension: "xlsx") { types.append(xlsx) }
            return types
        case .tripIt: return [.json, .data]
        case .been: return [.plainText, .data]
        case .tripsy, .polarsteps, .airbnb: return [.zip, .data]
        default: return [.commaSeparatedText, .plainText, .data]   // .csv (visited / flighty / flightRadar / foreFlight)
        }
    }
    func source(_ url: URL) -> ImportSource {
        switch self {
        case .backup: .backup(url)
        case .visited: .visited(url)
        case .been: .been(url)
        case .flighty: .flighty(url)
        case .flightRadar: .flightRadar(url)
        case .foreFlight: .foreFlight(url)
        case .tripIt: .tripIt(url)
        case .tripsy: .tripsy(url)
        case .polarsteps: .polarsteps(url)
        case .airbnb: .airbnb(url)
        }
    }
}
