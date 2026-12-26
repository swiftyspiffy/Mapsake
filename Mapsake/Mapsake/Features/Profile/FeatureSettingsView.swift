//
//  FeatureSettingsView.swift
//  Mapsake
//
//  The Features hub (Settings > Features): the per-feature switches with their full
//  explanations intact — Wikipedia place info, the On This Day reminder, Constellations
//  photo study, and the stamp-edit default. Pushed inside the Settings NavigationStack.
//

import SwiftUI
import OSLog

struct FeatureSettingsView: View {
    @Environment(AppState.self) private var appState
    @AppStorage(FlightLog.setting) private var reviewConnections = true
    @State private var digestFrequency = SyncSettings.atlasDigestFrequency
    @State private var constellationIndexing = SyncSettings.constellationIndexEnabled
    @AppStorage("travelGames.wikipediaTriviaEnabled") private var wikipediaTriviaEnabled = false
    @AppStorage("passport.insightSource") private var insightSourceRaw = PassportInsightSource.both.rawValue
    @AppStorage("worldClock.weatherEnabled") private var worldClockWeatherEnabled = false
    @AppStorage(ImportLiveActivityController.defaultsKey) private var importLiveActivityEnabled = true
    #if !os(tvOS) && !APPCLIP
    @State private var stampEditDefault: StampEditAction? = StampEditSettings.defaultAction
    #endif

    var body: some View {
        List {
            #if !os(tvOS) && !APPCLIP
            Section {
                NavigationLink {
                    CalendarNextView()
                } label: {
                    Label("Calendar destinations", systemImage: "calendar.badge.plus")
                }
            }
            #endif
            Section {
                Toggle(isOn: $reviewConnections) {
                    Label("Flight connections", systemImage: "airplane")
                }
            } footer: {
                Text("Review possible connections in new Flighty and FlightRadar24 imports. Turn off to count every stop as a visit.")
            }
            passportSection
            placeInfoSection
            memoriesSection
            #if !targetEnvironment(macCatalyst)
            importsSection
            #endif
            constellationsSection
            #if !os(tvOS) && !APPCLIP
            stampsSection
            #endif
        }
        .navigationTitle("Features")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var passportSection: some View {
        Section {
            Picker(selection: $insightSourceRaw) {
                ForEach(PassportInsightSource.allCases) { source in
                    Text(source.title).tag(source.rawValue)
                }
            } label: {
                Label("Maplight and Body Clock", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
            }
            .pickerStyle(.menu)
            .onChange(of: insightSourceRaw) { _, value in
                Log.data.info("Passport insight source setting: \(value, privacy: .public)")
            }
        } header: {
            Text("Passport")
        } footer: {
            Text("Choose whether Maplight and Body Clock use photos, added places, or both. Both is the default.")
        }
    }

    private var placeInfoSection: some View {
        @Bindable var appState = appState
        return Section {
            Toggle(isOn: $appState.wikiInfoEnabled) {
                Label("Place info from Wikipedia", systemImage: "book")
            }
            .mapsakeSensoryFeedback(.selection, trigger: appState.wikiInfoEnabled)
            .onChange(of: appState.wikiInfoEnabled) { _, _ in appState.wikiInfoAsked = true }
            Toggle(isOn: $appState.oecInfoEnabled) {
                Label("Economic insights from OEC", systemImage: "chart.bar.xaxis")
            }
            .mapsakeSensoryFeedback(.selection, trigger: appState.oecInfoEnabled)
            .onChange(of: appState.oecInfoEnabled) { _, _ in appState.oecInfoAsked = true }
            Toggle(isOn: $appState.weatherInfoEnabled) {
                Label("Current capital weather", systemImage: "thermometer.sun.fill")
            }
            .mapsakeSensoryFeedback(.selection, trigger: appState.weatherInfoEnabled)
            .onChange(of: appState.weatherInfoEnabled) { _, _ in
                appState.weatherInfoAsked = true
                appState.weatherAutoPromptVersion = CapitalWeatherPromptPolicy.currentVersion
                if !appState.weatherInfoEnabled { worldClockWeatherEnabled = false }
            }
            Toggle(isOn: $worldClockWeatherEnabled) {
                Label("Weather on favorite city clocks", systemImage: "cloud.sun.fill")
            }
            .disabled(!appState.weatherInfoEnabled)
            .mapsakeSensoryFeedback(.selection, trigger: worldClockWeatherEnabled)
            Toggle(isOn: $wikipediaTriviaEnabled) {
                Label("Wikipedia Travel Trivia", systemImage: "books.vertical.fill")
            }
            .mapsakeSensoryFeedback(.selection, trigger: wikipediaTriviaEnabled)
            Toggle(isOn: $appState.currencyRatesEnabled) {
                Label("Currency rates from Frankfurter", systemImage: "dollarsign.arrow.circlepath")
            }
            .onChange(of: appState.currencyRatesEnabled) { _, enabled in
                appState.currencyRatesAsked = true
                Log.app.info("Frankfurter connection permission: \(enabled, privacy: .public)")
            }
        } header: {
            Text("Online connections")
        } footer: {
            Text("Wikipedia can show photos and short summaries. OEC can show country-level economic data. Weather sends only the bundled coordinate for a country capital you open or a favorite clock city to Open-Meteo. It never sends your device location. Travel Trivia sends a marked place title to Wikipedia only after you start its game.")
            Text("Frankfurter downloads the public rate table only when you refresh. Your amount, selected currencies and travel data are not sent. Cached rates remain available when this connection is off.")
        }
    }

    private var memoriesSection: some View {
        Section {
            Picker(selection: $digestFrequency) {
                ForEach(AtlasDigestFrequency.allCases) { frequency in
                    Text(frequency.label).tag(frequency)
                }
            } label: {
                Label("Atlas Digest", systemImage: "calendar.badge.clock")
            }
            .pickerStyle(.menu)
            .mapsakeSensoryFeedback(.selection, trigger: digestFrequency)
            .onChange(of: digestFrequency) { _, frequency in
                SyncSettings.atlasDigestFrequency = frequency
                Log.atlas.info("Atlas Digest frequency: \(frequency.rawValue)")
                Task {
                    if frequency != .off { await NotificationService.requestAuthorization() }
                    BackgroundSyncService.shared.scheduleMemoryNotification()
                }
            }
        } header: {
            Text("Atlas Digest")
        } footer: {
            Text("Choose important map discoveries, a weekly memory roundup, or daily On This Day memories. Everything is selected and scheduled on this device.")
        }
    }

    private var constellationsSection: some View {
        Section {
            Toggle(isOn: $constellationIndexing) {
                Label("Study photos for constellations", systemImage: "sparkles")
            }
            .mapsakeSensoryFeedback(.selection, trigger: constellationIndexing)
            .onChange(of: constellationIndexing) { _, on in
                SyncSettings.constellationIndexEnabled = on
                Log.constellations.info("Constellation indexing \(on ? "enabled" : "disabled", privacy: .public)")
            }
        } header: {
            Text("Constellations")
        } footer: {
            Text("Constellations studies the photos already on your map to connect distant places by what you photograph. Every photo is studied on this device, and nothing about your pictures ever leaves it.")
        }
    }

    private var importsSection: some View {
        Section {
            Toggle(isOn: $importLiveActivityEnabled) {
                Label("Background import progress", systemImage: "platter.filled.top.iphone")
            }
            .mapsakeSensoryFeedback(.selection, trigger: importLiveActivityEnabled)
            .onChange(of: importLiveActivityEnabled) { _, enabled in
                if !enabled { ImportLiveActivityController.shared.end(nil, immediately: true) }
            }
        } header: {
            Text("Imports")
        } footer: {
            Text("Show active import progress in the Dynamic Island and on the Lock Screen. Only a generic source, percentage, and aggregate counts are shown, never places, filenames, or photo details.")
        }
    }

    #if !os(tvOS) && !APPCLIP
    private var stampsSection: some View {
        Section {
            Picker(selection: $stampEditDefault) {
                Text("Ask each time").tag(StampEditAction?.none)
                ForEach(StampEditAction.allCases) { Text($0.title).tag(Optional($0)) }
            } label: {
                Label("When you edit a stamp photo", systemImage: "wand.and.stars")
            }
            .pickerStyle(.menu)
            .onChange(of: stampEditDefault) { StampEditSettings.defaultAction = stampEditDefault }
        } header: {
            Text("Passport stamps")
        } footer: {
            Text("How to save a cropped, rotated, or censored stamp photo: overwrite the original (revertable in Photos), save a new copy, or show the edit on this device only.")
        }
    }
    #endif
}
