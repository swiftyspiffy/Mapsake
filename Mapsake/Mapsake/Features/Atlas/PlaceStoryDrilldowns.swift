//
//  PlaceStoryDrilldowns.swift
//  Mapsake
//
//  The Days screen keeps editable stays separate from the photo timeline. Photos and
//  Places use the same photo grid and forensic resolution as the place inspector.
//

import SwiftUI
import OSLog

// MARK: - Photos (all photos for a place)

/// A sheet of every photo that put a place on the map. Reuses `PlacePhotosGridView` (mark-driven),
/// passing a synthesized country mark for the country story so the whole country's photos show.
struct PlacePhotosSheet: View {
    let mark: PlaceMark
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PlacePhotosGridView(mark: mark)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Days (saved visits and dated photos)

/// One visit: a run of consecutive calendar days (a gap of 2+ days starts a new one), with the
/// photos taken in that window.
struct DayVisit: Identifiable {
    let start: Date
    let end: Date
    let photos: [ContributingPhoto]
    var id: String { "\(start.timeIntervalSince1970)-\(end.timeIntervalSince1970)" }
    var dayCount: Int { (Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0) + 1 }

    /// Group photos by day, merging calendar-consecutive days into one visit and splitting on any gap.
    static func group(_ photos: [ContributingPhoto]) -> [DayVisit] {
        let cal = Calendar.current
        let dated = photos.filter { $0.meta.date != nil }
        let days = Set(dated.map { cal.startOfDay(for: $0.meta.date!) }).sorted()
        guard !days.isEmpty else { return [] }
        var runs: [(Date, Date)] = []
        var runStart = days[0], prev = days[0]
        for d in days.dropFirst() {
            if (cal.dateComponents([.day], from: prev, to: d).day ?? 99) <= 1 { prev = d }      // consecutive
            else { runs.append((runStart, prev)); runStart = d; prev = d }                       // gap: new visit
        }
        runs.append((runStart, prev))
        return runs.map { (start, end) in
            let endExclusive = cal.date(byAdding: .day, value: 1, to: end) ?? end
            let ps = dated.filter { let d = $0.meta.date!; return d >= start && d < endExclusive }
                .sorted { ($0.meta.date ?? .distantPast) > ($1.meta.date ?? .distantPast) }
            return DayVisit(start: start, end: end, photos: ps)
        }.sorted { $0.start > $1.start }
    }

    /// A localized, day-precision label for the visit ("May 3 – 7, 2026" or a single date).
    var label: String {
        let f = DateIntervalFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: start, to: end)
    }
}

/// Keep saved visits editable independently of the days for which photos are available.
struct PlaceDaysView: View {
    let mark: PlaceMark
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @Environment(MarkController.self) private var marks
    @State private var visits: [DayVisit] = []
    @State private var loading = true

    var country: String? = nil

    private var records: [PlaceMark] {
        if let country {
            return marks.marks(status: mark.status).filter { CanonicalPlaceResolver.effectiveCountryISO2($0) == country }
        }
        return marks.visits(to: mark)
    }

    var body: some View {
        let group = records
        let countries = group.filter { $0.kind == .country }
        let editable = countries.isEmpty ? group : countries
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if group.count > 1 {
                    let days = country == nil ? VisitDuration.visits(group) : VisitDuration.country(group)
                    LabeledContent("Days spent", value: "\(days.total)")
                }
                if !editable.isEmpty {
                    Label("Edit visit", systemImage: "calendar").font(.headline)
                }
                // Keep draft state alive while the keyboard resizes the visible area.
                ForEach(editable, id: \.id) { visit in
                    Group {
                        if editable.count == 1 {
                            MarkDetailEditor(mark: visit, onSaved: { dismiss() })
                        } else {
                            DisclosureGroup {
                                MarkDetailEditor(mark: visit, onSaved: { dismiss() })
                            } label: {
                                LabeledContent {
                                    Text("\(visit.daysSpent) days")
                                } label: {
                                    Text(visit.localizedName)
                                    Text(PlacesDateRange.string(visit.startDate, visit.endDate)
                                         ?? String(localized: "No dates recorded"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding()
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if !visits.isEmpty {
                    Text("Days from imports").font(.headline)
                    LazyVStack(spacing: 12) {
                        ForEach(visits) { visit in
                            NavigationLink {
                                PlacePhotoListView(title: visit.label, photos: visit.photos)
                            } label: { row(visit) }
                            .buttonStyle(.plain)
                        }
                    }
                } else if mark.photoCount > 0 || group.isEmpty {
                    ContentUnavailableView("No dated photos", systemImage: "calendar.badge.exclamationmark",
                        description: Text("The photos here don't have dates, so they can't be grouped into visits."))
                }
            }
            .padding()
        }
        .background(Theme.background)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Days")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            visits = DayVisit.group(await LocaleForensics.contributors(to: mark).photos)
            loading = false
            Log.imports.info("Place days: \(mark.name, privacy: .public) -> \(visits.count) visit(s)")
        }
    }

    private func row(_ visit: DayVisit) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.16)).frame(width: 46, height: 46)
                Image(systemName: "calendar").font(.headline).foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(visit.label).font(.headline).foregroundStyle(.primary).lineLimit(1)
                HStack(spacing: 6) {
                    InfoChip(icon: "photo.fill", text: "\(visit.photos.count)")
                    InfoChip(icon: "calendar", text: "\(visit.dayCount)d")
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.18), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A plain grid of an already-resolved photo set (a visit, with metadata in hand), pushed inside a
/// sheet. (`PlacePhotosGridView` re-resolves from a mark; this takes the photos directly.)
struct PlacePhotoListView: View {
    let title: String
    let photos: [ContributingPhoto]

    var body: some View {
        ScrollView {
            let shown = Array(photos.prefix(300))
            PhotoGrid(assetIDs: shown.map(\.assetID),
                      metas: Dictionary(uniqueKeysWithValues: shown.map { ($0.assetID, $0.meta) }),
                      thumbSize: 110)
                .padding(12)
            if photos.count > 300 {
                Text("Showing the 300 most recent of \(photos.count).")
                    .font(.caption).foregroundStyle(.secondary).padding(.bottom)
            }
        }
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Places (the cities / regions / airports inside a country)

/// A sheet listing the places marked inside a country; tapping one opens that place's photos.
struct PlaceContainedSheet: View {
    let iso: String
    let status: TravelStatus
    let accent: Color
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss

    private var places: [PlaceMark] {
        marks.marks(status: status)
            .filter {
                ($0.countryISO2.map(normalizedISO2(_:)) ?? "") == iso
                    && ($0.kind == .region || $0.kind == .city || $0.kind == .airport)
            }
            .sorted { $0.photoCount > $1.photoCount }
    }

    var body: some View {
        NavigationStack {
            Group {
                if places.isEmpty {
                    ContentUnavailableView("No places yet", systemImage: "mappin.slash",
                                           description: Text("No cities, regions, or airports are marked in this country yet."))
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(places, id: \.id) { m in
                                NavigationLink {
                                    PlacePhotosGridView(mark: m)
                                } label: { PlaceRow(mark: m, accent: accent) }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding()
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
