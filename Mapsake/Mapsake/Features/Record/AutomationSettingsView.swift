//
//  AutomationSettingsView.swift
//  Mapsake
//
//  The "automation" sheet from the Record tab: opt into occasional background updates from
//  Photos / Immich / Nomads, choose how granular new-place notifications are, and sync now.
//  Everything is off by default; enabling a source asks for notification permission.
//

import SwiftUI
import Photos
import UIKit
import OSLog

struct AutomationSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    @AppStorage("sync.photos") private var photos = false
    @AppStorage("sync.immich") private var immich = false
    @AppStorage("sync.nomads") private var nomads = false
    @AppStorage("sync.notifyLevel") private var level = 1
    @AppStorage("nomad.username") private var nomadUser = ""
    @State private var syncing = false
    @AppStorage(PhotoLibraryScopeStore.revisionKey) private var photoScopeRevision = 0
    @State private var google = GoogleCalendarAuth.shared
    @State private var calendarOptions = CalendarNextOptions.current
    @State private var calendars: [CalendarNextCalendar] = []
    @State private var calendarError: String?
    @State private var loadingCalendars = false
    @State private var reviewCalendars = false
    @State private var statusRevision = 0
    @Environment(\.scenePhase) private var phase

    private var immichConfigured: Bool { ImmichConfig.isConfigured }
    private var calendarsConnected: Bool {
        google.connected || DeviceCalendarReader.shared.authorized || calendarOptions.hasCalendars
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { ImportOutcomeHistoryView() } label: { Label("Recent import results", systemImage: "checklist") }
                }
                Section {
                    Toggle(isOn: $photos) { Label("Photos", systemImage: "photo.on.rectangle") }
                    if photos {
                        NavigationLink {
                            PhotoLibraryScopeView(purpose: .automationSettings)
                        } label: {
                            LabeledContent("Photos to include", value: PhotoLibraryScopeStore.summary())
                        }
                        .id(photoScopeRevision)
                    }
                    Toggle(isOn: $immich) { Label("Immich server", systemImage: "server.rack") }
                        .disabled(!immichConfigured)
                    Toggle(isOn: $nomads) { Label("Nomads (NomadList)", systemImage: "airplane") }
                        .disabled(nomadUser.isEmpty)
                } header: {
                    Text("Keep my map up to date")
                } footer: {
                    Text("When on, the app occasionally checks each source for new locations and adds them to your map. iOS decides exactly when (often when charging on Wi-Fi). Immich and Nomads need a working connection, and only appear once they're set up. A source that keeps failing turns itself off.")
                }

                if calendarsConnected {
                    Section {
                        Toggle("Automatically add clear matches", isOn: Binding(
                            get: { calendarOptions.automatic },
                            set: { on in
                                if on { reviewCalendars = true }
                                else {
                                    var value = CalendarNextOptions.current; value.automatic = false
                                    CalendarNextOptions.current = value; calendarOptions = value
                                    BackgroundSyncService.shared.schedule()
                                    Log.feature("calendarNext.automation", "paused")
                                }
                            }))
                            .disabled(!calendarOptions.hasCalendars || loadingCalendars)
                            .accessibilityIdentifier("automation.calendars.enabled")
                        ForEach([CalendarNextSource.device, .google], id: \.rawValue) { source in
                            ForEach(calendars.filter { $0.source == source }) { calendar in
                                Toggle(isOn: Binding(get: { calendarSelected(calendar) }, set: { selectCalendar(calendar, $0) })) {
                                    VStack(alignment: .leading) {
                                        Text(verbatim: calendar.title)
                                        Text(verbatim: calendar.account).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .accessibilityIdentifier("automation.calendar.\(CalendarNextIdentity.digest([calendar.source.rawValue, calendar.id]))")
                            }
                        }
                        if loadingCalendars { ProgressView().accessibilityLabel("Loading") }
                        if let calendarError { Text(calendarError).foregroundStyle(.secondary) }
                        NavigationLink {
                            CalendarNextView().onDisappear { calendarOptions = .current }
                        } label: { Label("Preview destinations", systemImage: "calendar.badge.plus") }
                        .accessibilityIdentifier("automation.calendars.review")
                    } header: { Text("Calendar destinations") }
                      footer: { Text("Choose calendars, then review destinations to enable automatic additions to Next. Changing the selected calendars pauses automation. Calendar events are never changed.") }
                }

                Section {
                    Picker(selection: $level) {
                        ForEach(PlaceNotifyLevel.allCases) { Text($0.label).tag($0.rawValue) }
                    } label: {
                        Label("Notify me about", systemImage: "bell.badge")
                    }
                } header: {
                    Text("New place notifications")
                } footer: {
                    Text("Get a heads-up when a background update adds new places, from only new countries up to any new city or airport.")
                }

                Section {
                    Button {
                        Task { await syncNow() }
                    } label: {
                        HStack(spacing: 8) {
                            if syncing { ProgressView() }
                            Text(syncing
                                 ? String(localized: "Syncing…")
                                 : String(localized: "Sync now"))
                        }
                    }
                    .disabled(syncing || !(SyncSettings.anyEnabled || (calendarOptions.automatic && calendarOptions.hasCalendars)))
                    .mapsakeSensoryFeedback(.impact(weight: .light), trigger: syncing)
                    statusRow("Photos", "photos", photos)
                    if immichConfigured { statusRow("Immich", "immich", immich) }
                    if !nomadUser.isEmpty { statusRow("Nomads", "nomads", nomads) }
                    if calendarsConnected { statusRow("Calendar destinations", "calendarNext", calendarOptions.automatic && calendarOptions.hasCalendars) }
                } header: {
                    Text("Status")
                }
            }
            .navigationTitle("Automation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .navigationDestination(isPresented: $reviewCalendars) {
                CalendarNextView(startWithAutomation: true).onDisappear { calendarOptions = .current }
            }
            .task(id: google.connected) { await loadCalendars() }
            .onChange(of: phase) { _, value in if value == .active { statusRevision += 1 } }
            .onChange(of: photos) { _, on in if on { enableSideEffects() } else { BackgroundSyncService.shared.schedule() } }
            .onChange(of: immich) { _, on in if on { SyncSettings.setPausedAfterErrors("immich", false); enableSideEffects() } }
            .onChange(of: nomads) { _, on in if on { SyncSettings.setPausedAfterErrors("nomads", false); enableSideEffects() } }
        }
    }

    private func calendarSelected(_ calendar: CalendarNextCalendar) -> Bool {
        (calendar.source == .device ? calendarOptions.deviceCalendarIDs : calendarOptions.googleCalendarIDs).contains(calendar.id)
    }

    private func selectCalendar(_ calendar: CalendarNextCalendar, _ selected: Bool) {
        var value = CalendarNextOptions.current
        if calendar.source == .device {
            if selected { value.deviceCalendarIDs.insert(calendar.id) } else { value.deviceCalendarIDs.remove(calendar.id) }
        } else {
            if selected { value.googleCalendarIDs.insert(calendar.id) } else { value.googleCalendarIDs.remove(calendar.id) }
        }
        // A changed source selection needs a fresh review before automatic additions resume.
        value.automatic = false
        CalendarNextOptions.current = value; calendarOptions = value
        BackgroundSyncService.shared.schedule()
        Log.feature("calendarNext.automationSelection", "changed",
                    count: value.deviceCalendarIDs.count + value.googleCalendarIDs.count)
    }

    private func loadCalendars() async {
        google.restoreConnectionIfAvailable()
        calendarOptions = .current
        guard calendarsConnected else { return }
        loadingCalendars = true; defer { loadingCalendars = false }
        calendarError = nil
        var values: [CalendarNextCalendar] = []
        do {
            if DeviceCalendarReader.shared.authorized { values += try DeviceCalendarReader.shared.calendars() }
            if google.connected { values += try await GoogleCalendarReader().calendars() }
            try Task.checkCancellation()
            calendars = values
            Log.feature("calendarNext.automationCalendars", "succeeded", count: values.count)
        } catch is CancellationError { }
        catch {
            calendars = values
            calendarError = (error as? CalendarNextError)?.errorDescription ?? CalendarNextError.response.errorDescription
            Log.feature("calendarNext.automationCalendars", "failed")
        }
    }

    private func statusRow(_ name: LocalizedStringKey, _ key: String, _ on: Bool) -> some View {
        let denied = key == "photos" && [.denied, .restricted].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        let paused = !on && SyncSettings.pausedAfterErrors(key)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(name)
                Spacer()
                if denied { Label("Permission needed", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                else if paused { Label("Paused after errors", systemImage: "pause.circle").foregroundStyle(.orange) }
                else if !on { Text("Off").foregroundStyle(.secondary) }
                else if syncing { Text("Syncing…").foregroundStyle(.secondary) }
                else { Text("Waiting for iOS").foregroundStyle(.secondary) }
            }
            if let date = SyncSettings.lastSync(key) {
                Text("Updated \(date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
            }
            if denied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } else if paused || on {
                Button("Retry") {
                    if key == "immich" { immich = true; SyncSettings.immichFailures = 0 }
                    if key == "nomads" { nomads = true; SyncSettings.nomadsFailures = 0 }
                    SyncSettings.setPausedAfterErrors(key, false)
                    Task { await syncNow(); statusRevision += 1 }
                }.disabled(syncing)
                .accessibilityIdentifier("automation.retry.\(key)")
            }
            if key == "immich" { NavigationLink("Reconnect") { ImmichSettingsView() } }
            if key == "calendarNext" { NavigationLink("Reconnect") { CalendarNextView() } }
        }
        .font(.subheadline).id("\(key).\(statusRevision)")
    }

    private func enableSideEffects() {
        Task {
            await NotificationService.requestAuthorization()
            BackgroundSyncService.shared.schedule()
        }
    }

    private func syncNow() async {
        syncing = true
        defer { syncing = false }
        if SyncSettings.anyEnabled { await NotificationService.requestAuthorization() }
        await BackgroundSyncService.shared.runSync(reason: "manual")
    }
}
