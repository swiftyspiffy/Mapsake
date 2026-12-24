//
//  FriendFeaturedDestinationsView.swift
//  Mapsake
//

import SwiftUI

struct FriendFeaturedDestinationsView: View {
    let friendName: String
    let statuses: [String: Set<TravelStatus>]

    private var destinations: [FeaturedDestination] {
        FeaturedDestinationCatalog.destinations
            .filter { statuses[$0.id]?.isEmpty == false }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            if destinations.isEmpty {
                ContentUnavailableView(
                    "No shared parks or heritage places",
                    systemImage: "leaf",
                    description: Text("\(friendName) has not shared a marked catalog place yet."))
            } else {
                ForEach(destinations) { destination in
                    HStack(spacing: 12) {
                        FeaturedDestinationIcon(destination: destination, size: 20)
                            .foregroundStyle(.green)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: destination.name).font(.headline)
                            Text(verbatim: countryFlag(destination.countryISO2))
                                .font(.caption)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            ForEach(TravelStatus.allCases.filter {
                                statuses[destination.id]?.contains($0) == true
                            }) { status in
                                Image(systemName: status.systemImage)
                                    .foregroundStyle(status.defaultAccent)
                                    .accessibilityLabel(status.localizedTitle)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Parks & Heritage")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CompareFeaturedDestinationsView: View {
    let friendName: String
    let you: Set<String>
    let them: Set<String>

    var body: some View {
        List {
            section("Both", ids: you.intersection(them), icon: "person.2.fill", color: .green)
            section("Only you", ids: you.subtracting(them), icon: "person.fill", color: .blue)
            section("Only \(friendName)", ids: them.subtracting(you), icon: "person.fill", color: .purple)
        }
        .navigationTitle("Compare Parks & Heritage")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, ids: Set<String>, icon: String, color: Color) -> some View {
        if !ids.isEmpty {
            Section(title) {
                ForEach(FeaturedDestinationCatalog.destinations
                    .filter { ids.contains($0.id) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { destination in
                    Label {
                        Text(verbatim: destination.name)
                    } icon: {
                        FeaturedDestinationIcon(destination: destination, size: 18)
                            .foregroundStyle(color)
                    }
                }
            }
        }
    }
}
