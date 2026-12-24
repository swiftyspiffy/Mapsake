//
//  TVProfileView.swift
//  MapsakeTV
//
//  A read-only profile + inventory summary for the TV: whose map this is (name, home) and a
//  tally of everything recorded, from the same MarkController the phone uses, so the numbers
//  match everywhere. The TV never edits the profile; settings live on the phone.
//

import SwiftUI
import SwiftData
import UIKit

struct TVProfileView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(TVReadModel.self) private var library
    @Environment(TVPhotoLibrary.self) private var media
    @AppStorage("tv.theme") private var theme = "synced"
    @AppStorage("tv.reduceMotion") private var reducedMotion = false
    @AppStorage("tv.ambientTimeout") private var ambientTimeout = 180
    @AppStorage("tv.ambient.interval") private var ambientInterval = 15
    @AppStorage("tv.ambient.captions") private var ambientCaptions = true
    @Query private var profiles: [Profile]
    @State private var syncStatus = DataSyncStatus.shared

    private var profile: Profile? { profiles.first(where: { $0.isActive }) ?? profiles.first }
    private let columns = [GridItem(.adaptive(minimum: 320), spacing: 28)]

    var body: some View {
        @Bindable var appState = appState
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                header
                if let issue = syncStatus.activeIssue {
                    syncWarning(issue)
                }
                TVSection(title: "Online connections") {
                    Toggle("Currency rates from Frankfurter", isOn: $appState.currencyRatesEnabled)
                        .onChange(of: appState.currencyRatesEnabled) { _, _ in appState.currencyRatesAsked = true }
                    Text("Frankfurter downloads the public rate table only when you refresh. Your amount, selected currencies and travel data are not sent. Cached rates remain available when this connection is off.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                TVSection(title: "This Apple TV") {
                    Picker("Appearance", selection: $theme) {
                        Text("Follow synced settings").tag("synced")
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    Toggle("Reduce motion", isOn: $reducedMotion)
                    Picker("Start Ambient after", selection: $ambientTimeout) {
                        Text("Never").tag(0)
                        Text("3 minutes").tag(180)
                        Text("5 minutes").tag(300)
                        Text("10 minutes").tag(600)
                    }
                    Picker("Ambient timing", selection: $ambientInterval) {
                        Text("10 seconds").tag(10)
                        Text("15 seconds").tag(15)
                        Text("30 seconds").tag(30)
                        Text("1 minute").tag(60)
                    }
                    Toggle("Ambient captions", isOn: $ambientCaptions)
                    Text("These viewing preferences apply only to this Apple TV.").foregroundStyle(.secondary)
                }
                TVSection(title: "Labs") {
                    Toggle("Movement", isOn: $appState.movementEnabled)
                        .accessibilityIdentifier("advanced.labs.movement")
                    Text("Try experimental Movement features on this device. Recording requires a separate opt-in. Turning this off hides Movement and pauses recording without deleting saved history.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                TVSection(title: "Sync and media") {
                    if let date = library.lastLoaded {
                        Text("Local data refreshed \(date.formatted(date: .abbreviated, time: .shortened))")
                    }
                    if let date = syncStatus.lastMirroringEventAt {
                        Text("Last iCloud activity \(date.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("Waiting for iCloud activity").foregroundStyle(.secondary)
                    }
                    if library.unreadableRecords > 0 {
                        Text("\(library.unreadableRecords) synced records could not be read. Other cached data is still available.")
                            .foregroundStyle(.orange)
                    }
                    NavigationLink { TVImmichView() } label: { Label("Immich", systemImage: "server.rack") }
                    NavigationLink { TVPhotosView() } label: { Label("Photos access", systemImage: "photo") }
                    Button("Refresh") {
                        marks.reload()
                        Task { await syncStatus.refreshIfStale(force: true); await media.refreshIfAuthorized() }
                    }
                    Text("Travel records are read-only on Apple TV. Changes made on your other devices appear after iCloud syncs.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                LazyVGrid(columns: columns, spacing: 28) {
                    card("\(marks.markCount)", "Places recorded", "mappin.and.ellipse", .visited)
                    card("\(marks.count(kind: .country, status: .visited))", "Countries", "globe.americas.fill", .visited)
                    card("\(marks.count(kind: .region, status: .visited))", "Regions & states", "map.fill", .visited)
                    card("\(marks.count(kind: .city, status: .visited))", "Cities", "building.2.fill", .visited)
                    card("\(marks.count(kind: .airport, status: .visited))", "Airports", "airplane", .visited)
                    card("\(marks.leafPlaceCount(status: .lived))", "Places lived", "house.fill", .lived)
                    card("\(marks.leafPlaceCount(status: .next))", "On the next list", "sparkles", .next)
                }
            }
            .padding(60)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
    }

    private func syncWarning(_ issue: DataSyncIssue) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(issue.title, systemImage: issue.symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.orange)
            Text(issue.message)
                .font(.body)
                .foregroundStyle(.secondary)
            Text("On Apple TV, open Settings, choose Users and Accounts, select your Apple Account, and confirm iCloud is available. Mapsake cannot override account-level iCloud settings.")
                .font(.body)
            if issue.requiresRestart {
                Text("After iCloud is available, close and reopen Mapsake.")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            Button {
                Task { await syncStatus.refreshIfStale(force: true) }
            } label: {
                Label("Check again", systemImage: "arrow.clockwise")
            }
        }
        .padding(28)
        .frame(maxWidth: 900, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(.orange.opacity(0.55), lineWidth: 2)
        }
    }

    private var header: some View {
        HStack(spacing: 28) {
            avatar
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: profile?.displayName ?? String(localized: "Me"))
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                if let home = profile?.homeName, !home.isEmpty {
                    Label(home, systemImage: "house.fill")
                        .font(.title3).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var avatar: some View {
        if let data = profile?.avatarData, let ui = UIImage(data: data) {
            Image(uiImage: ui).resizable().scaledToFill()
                .frame(width: 120, height: 120).clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 110)).foregroundStyle(appState.accent)
        }
    }

    private func card(_ value: String, _ label: LocalizedStringKey, _ icon: String, _ lens: TravelStatus) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: icon).font(.system(size: 38)).foregroundStyle(appState.accent(for: lens))
            Text(value).font(.system(size: 60, weight: .bold, design: .rounded))
            Text(label).font(.title3).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(32)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
