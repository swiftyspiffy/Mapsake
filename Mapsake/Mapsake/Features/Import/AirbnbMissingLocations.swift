import SwiftUI

/// One optional correction pass, even when every automatic lookup failed.
struct AirbnbMissingLocations: View {
    let matches: AirbnbParser.Matches
    let review: ([Int: GazetteerPlace]) -> Void
    let cancel: () -> Void
    @State private var manual: [Int: GazetteerPlace] = [:]

    private var located: Int { matches.online + matches.offline + manual.count }

    private func locationLabel(_ place: GazetteerPlace) -> String {
        let name = place.localizedName
        let detail = place.localizedSubtitle
        if detail.isEmpty { return name }
        if detail == name || detail.hasPrefix(name + ", ") { return detail }
        return name + ", " + detail
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("Where did you stay?").font(.largeTitle.bold())
                    Group {
                        if matches.method == .online {
                            Text("Neither Airbnb listings nor your search history could locate these stays.")
                        } else {
                            Text("Your search history had no match for these stays. Mapsake didn’t contact Airbnb.")
                        }
                        Text("Choose a city or country for any stay you remember. Leave the rest blank to skip them.")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    ForEach(matches.missing, id: \.self) { index in
                        let stay = matches.archive.stays[index]
                        NavigationLink(value: index) {
                            HStack(spacing: 14) {
                                Image(systemName: manual[index] == nil ? "mappin.and.ellipse" : "checkmark.circle.fill")
                                    .foregroundStyle(manual[index] == nil ? Color.orange : .green)
                                    .font(.title3).frame(width: 26)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(stay.dateRange).font(.headline)
                                    if let place = manual[index] {
                                        Text(verbatim: locationLabel(place))
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("Choose a place").foregroundStyle(.orange)
                                    }
                                }
                                .font(.subheadline)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(16)
                            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 17))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressableSoft)
                        .accessibilityIdentifier("import.airbnb.stay.\(index)")
                    }
                }
                .frame(maxWidth: 520)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background(RadialGradient(colors: [.orange.opacity(0.15), .black],
                                       center: .top, startRadius: 0, endRadius: 380).ignoresSafeArea())
            .navigationTitle("Airbnb stays")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
            }
            .navigationDestination(for: Int.self) { index in
                AirbnbStayPicker(stay: matches.archive.stays[index], selection: $manual[index])
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 14) {
                    Text("Located \(located) of \(matches.archive.stays.count) stays")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Button("Review") { review(manual) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(Theme.controlTint)
                        .foregroundStyle(Theme.controlForeground)
                        .disabled(located == 0)
                        .accessibilityIdentifier("import.airbnb.review")
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.ultraThinMaterial)
            }
        }
    }
}

private extension AirbnbParser.Stay {
    var dateRange: String {
        (start..<checkout).formatted(.interval.month(.abbreviated).day().year())
    }
}

/// Only search the bundled gazetteer, including after an online lookup.
struct AirbnbStayPicker: View {
    let stay: AirbnbParser.Stay
    @Binding var selection: GazetteerPlace?
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [GazetteerPlace] = []
    @State private var searching = false

    var body: some View {
        List {
            if let selection, query.isEmpty {
                Section {
                    row(selection)
                    Button("Clear", role: .destructive) {
                        self.selection = nil
                        dismiss()
                    }
                }
            }
            ForEach(results) { place in
                Button {
                    selection = place
                    dismiss()
                } label: { row(place) }
                .buttonStyle(.plain)
            }
        }
        .overlay {
            if query.isEmpty && selection == nil {
                ContentUnavailableView("Search cities or countries", systemImage: "magnifyingglass")
            } else if searching {
                ProgressView()
            } else if !query.isEmpty && results.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .navigationTitle(stay.dateRange)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "City or country")
        .task(id: query) {
            results = []
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            searching = !needle.isEmpty
            guard searching else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            let places = await CancellableImportWork.run {
                GazetteerService.shared.search(needle).filter { ($0.kind == .city || $0.kind == .country) && $0.countryISO2 != nil }
            }
            guard !Task.isCancelled else { return }
            results = places
            searching = false
        }
    }

    private func row(_ place: GazetteerPlace) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: countryFlag(place.countryISO2 ?? "")).font(.title2)
            VStack(alignment: .leading) {
                Text(verbatim: place.localizedName).font(.headline)
                if !place.localizedSubtitle.isEmpty {
                    Text(verbatim: place.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if place.id == selection?.id { Image(systemName: "checkmark").foregroundStyle(.orange) }
        }
        .contentShape(Rectangle())
    }
}
