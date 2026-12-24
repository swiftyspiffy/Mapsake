//
//  Release1120Support.swift
//  Mapsake
//
//  Read-only projection engines introduced for 1.12.0. These deliberately accept immutable value
//  copies so calendar, motion, PDF, and Atlas presentation work can never rewrite travel records.
//

import Foundation
import UIKit

// MARK: - Profile and inventory projections

enum ProfileFeatureKind: String, Equatable, Sendable {
    case memories, travelDNA, stamps, travelGames
}

enum ProfileFeatureGridLayout {
    static let columnCount = 2
    static let rows: [[ProfileFeatureKind]] = [
        [.memories, .travelDNA],
        [.stamps, .travelGames],
    ]
}

nonisolated struct ProfileRecordedPlaceInput: Equatable, Sendable {
    let startDate: Date?
    let presenceDays: [Date]
    let createdAt: Date

    @MainActor init(_ mark: PlaceMark) {
        startDate = mark.startDate
        presenceDays = mark.presenceDays
        createdAt = mark.createdAt
    }
}

nonisolated enum ProfileSummaryProjection {
    /// The earliest concrete evidence wins. `createdAt` keeps manually-entered, undated places
    /// represented without writing an inferred travel date back into the user's record.
    static func earliestRecordedDate(_ places: [ProfileRecordedPlaceInput]) -> Date? {
        places.flatMap { place in
            [place.startDate, place.presenceDays.min(), place.createdAt].compactMap { $0 }
        }.min()
    }
}

struct ProfileHomePresentationResult: Equatable, Sendable {
    let visible: [ProfileHome]
    let additionalCount: Int
}

enum ProfileHomePresentation {
    static let visibleLimit = 2

    static func project(_ homes: [ProfileHome]) -> ProfileHomePresentationResult {
        ProfileHomePresentationResult(
            visible: Array(homes.prefix(visibleLimit)),
            additionalCount: max(0, homes.count - visibleLimit))
    }
}

enum ProfileCountryListProjection {
    /// Visibility is independent of the user's country-total preferences.
    static func recordedCountryCodes(selected: Set<String>) -> Set<String> {
        Set(selected.compactMap {
            CanonicalPlaceResolver.canonicalCountryISO2(rawIdentifier: $0, fallbackName: $0)
        })
    }

    static func countryCodes(
        selected: Set<String>, mode: CountMode, overrides: [String: Bool]
    ) -> Set<String> {
        let canonical = recordedCountryCodes(selected: selected)
        return WorldCount.countedCountries(canonical, mode: mode, overrides: overrides)
    }

    static func displayName(for code: String) -> String {
        let normalized = normalizedISO2(code)
        return WorldCount.optionalEntityByID[normalized]?.localizedName
            ?? PlaceNameLocalization.countryName(iso2: normalized)
    }
}

// MARK: - Stable photo presentation

nonisolated enum PhotoBubbleSelectionPolicy {
    static func identity(assetIDs: [String]) -> String {
        Array(Set(assetIDs)).sorted().joined(separator: "|")
    }

    /// SwiftUI must never receive a second sheet identity while the first photo sheet is active.
    static func shouldPresent(currentID: String?, candidateID: String) -> Bool {
        currentID == nil && !candidateID.isEmpty
    }
}

// MARK: - Featured-destination photos

nonisolated struct GeoCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

nonisolated struct DestinationPhotoPoint: Equatable, Sendable {
    let id: String
    let latitude: Double
    let longitude: Double
    let date: Date?

    init(id: String, latitude: Double, longitude: Double, date: Date?) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.date = date
    }

    init(_ value: (id: String, meta: PhotoMeta)) {
        self.init(
            id: value.id, latitude: value.meta.lat,
            longitude: value.meta.lon, date: value.meta.date)
    }
}

nonisolated enum FeaturedDestinationPhotoProjection {
    static func assetIDs(
        points: [DestinationPhotoPoint], rings: [[GeoCoordinate]]
    ) -> [String] {
        guard !rings.isEmpty else { return [] }
        return points.filter { point in
            guard point.latitude.isFinite, point.longitude.isFinite else { return false }
            // GeoJSON polygon holes follow even-odd fill semantics. The same calculation also
            // handles multi-polygons and normalizes each ring around the point at the date line.
            return rings.reduce(false) { inside, ring in
                contains(point: point, ring: ring) ? !inside : inside
            }
        }
        .sorted {
            if $0.date == $1.date { return $0.id < $1.id }
            return ($0.date ?? .distantPast) > ($1.date ?? .distantPast)
        }
        .map(\.id)
    }

    private static func contains(
        point: DestinationPhotoPoint, ring: [GeoCoordinate]
    ) -> Bool {
        guard ring.count >= 3 else { return false }
        var inside = false
        var previous = ring[ring.count - 1]
        for current in ring {
            let previousLongitude = longitude(previous.longitude, near: point.longitude)
            let currentLongitude = longitude(current.longitude, near: point.longitude)
            let crossesLatitude = (current.latitude > point.latitude)
                != (previous.latitude > point.latitude)
            if crossesLatitude {
                let intersection = (previousLongitude - currentLongitude)
                    * (point.latitude - current.latitude)
                    / (previous.latitude - current.latitude) + currentLongitude
                if point.longitude < intersection { inside.toggle() }
            }
            previous = current
        }
        return inside
    }

    private static func longitude(_ value: Double, near reference: Double) -> Double {
        var adjusted = value
        while adjusted - reference > 180 { adjusted -= 360 }
        while adjusted - reference < -180 { adjusted += 360 }
        return adjusted
    }
}

// MARK: - Travel regressions

enum FlightRouteMapBaseStyle: Equatable, Sendable { case standard, hybrid }

enum FlightRouteMapPresentation: String, CaseIterable, Identifiable, Sendable {
    case map, globe
    var id: String { rawValue }
    var baseStyle: FlightRouteMapBaseStyle { self == .globe ? .hybrid : .standard }
    var usesRealisticElevation: Bool { self == .globe }
}

struct AtlasBoundaryFlagComponents: Equatable {
    let drawsFlag: Bool
    let flagAlpha: CGFloat
    let lensAlpha: CGFloat
    let strokeWidth: CGFloat
}

@MainActor
enum AtlasBoundaryFlagStyle {
    static func components(
        presentation: MapFlagPresentation, flagAvailable: Bool, lensColor: UIColor
    ) -> AtlasBoundaryFlagComponents {
        let hasLensColor = lensColor.cgColor.alpha > 0.001
        return AtlasBoundaryFlagComponents(
            drawsFlag: presentation == .boundary && flagAvailable,
            flagAlpha: presentation == .boundary && flagAvailable ? 0.84 : 0,
            lensAlpha: hasLensColor ? (presentation == .boundary ? 0.27 : 0.50) : 0,
            strokeWidth: hasLensColor ? (presentation == .boundary ? 2.2 : 1.0) : 0.55)
    }
}

// MARK: - Featured destination Wikipedia

struct FeaturedDestinationWikiRequest: Equatable, Sendable {
    let title: String
    let countryISO2: String
}

enum FeaturedDestinationWikiPolicy {
    static func request(
        enabled: Bool, title: String, countryISO2: String
    ) -> FeaturedDestinationWikiRequest? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !cleanTitle.isEmpty else { return nil }
        return FeaturedDestinationWikiRequest(
            title: cleanTitle, countryISO2: normalizedISO2(countryISO2))
    }
}

// MARK: - Travel Calendar

nonisolated struct TravelCalendarPlaceInput: Equatable, Sendable {
    let id: UUID
    let statusRaw: String
    let countryISO2: String?
    let startDate: Date?
    let endDate: Date?
    let presenceDays: [Date]

    @MainActor init(_ mark: PlaceMark) {
        id = mark.id
        statusRaw = mark.statusRaw
        countryISO2 = mark.countryISO2
        startDate = mark.startDate
        endDate = mark.endDate
        presenceDays = mark.hasVisitRange ? [] : mark.presenceDays
    }
}

nonisolated struct TravelCalendarCountryDay: Equatable, Identifiable, Sendable {
    let day: Date
    let countryISO2: [String]
    var id: Date { day }
}

nonisolated struct TravelCalendarPhotoDay: Equatable, Identifiable, Sendable {
    let day: Date
    let count: Int
    var id: Date { day }
}

nonisolated struct TravelMemoryPhoto: Equatable, Sendable {
    let id: String
    let date: Date?
    let latitude: Double
    let longitude: Double
    let altitudeMeters: Double?
    let speedMetersPerSecond: Double?

    init(
        id: String, date: Date?, latitude: Double, longitude: Double,
        altitudeMeters: Double?, speedMetersPerSecond: Double?
    ) {
        self.id = id
        self.date = date
        self.latitude = latitude
        self.longitude = longitude
        self.altitudeMeters = altitudeMeters
        self.speedMetersPerSecond = speedMetersPerSecond
    }

    init(_ value: (id: String, meta: PhotoMeta)) {
        self.init(
            id: value.id, date: value.meta.date,
            latitude: value.meta.lat, longitude: value.meta.lon,
            altitudeMeters: value.meta.altitude,
            speedMetersPerSecond: value.meta.speed)
    }
}

nonisolated enum TravelCalendarProjection {
    static let maximumCountriesPerDay = 3

    static func countryDays(
        places: [TravelCalendarPlaceInput], interval: DateInterval,
        calendar: Calendar = .current
    ) -> [TravelCalendarCountryDay] {
        guard interval.duration > 0 else { return [] }
        var values: [Date: Set<String>] = [:]
        for place in places where place.statusRaw != TravelStatus.next.rawValue {
            guard let rawISO = place.countryISO2 else { continue }
            let iso = normalizedISO2(rawISO)
            guard iso.count == 2 else { continue }
            let candidateDays: [Date]
            if !place.presenceDays.isEmpty {
                candidateDays = place.presenceDays
            } else if let start = place.startDate {
                let lower = calendar.startOfDay(for: start)
                let upper = calendar.startOfDay(for: place.endDate ?? start)
                let visibleLower = calendar.startOfDay(for: interval.start)
                let visibleUpper = calendar.date(
                    byAdding: .day, value: -1,
                    to: calendar.startOfDay(for: interval.end)) ?? interval.end
                let rangeStart = lower > visibleLower ? lower : visibleLower
                let rangeEndCandidate = upper < visibleUpper ? upper : visibleUpper
                if rangeStart <= rangeEndCandidate {
                    let span = max(
                        0, calendar.dateComponents(
                            [.day], from: rangeStart, to: rangeEndCandidate).day ?? 0)
                    // A Calendar view asks for at most one visible year. Intersecting first avoids
                    // enumerating a decades-long Lived interval and keeps its later years visible.
                    candidateDays = (0...min(span, 366)).compactMap {
                        calendar.date(byAdding: .day, value: $0, to: rangeStart)
                    }
                } else {
                    candidateDays = []
                }
            } else {
                candidateDays = []
            }
            for rawDay in candidateDays {
                let day = calendar.startOfDay(for: rawDay)
                guard interval.contains(day) else { continue }
                values[day, default: []].insert(iso)
            }
        }
        return values.keys.sorted().map { day in
            TravelCalendarCountryDay(
                day: day,
                countryISO2: Array(values[day, default: []]).sorted().prefix(
                    maximumCountriesPerDay).map { $0 })
        }
    }

    static func photoCounts(
        photos: [TravelMemoryPhoto], interval: DateInterval,
        calendar: Calendar = .current
    ) -> [TravelCalendarPhotoDay] {
        var idsByDay: [Date: Set<String>] = [:]
        for photo in photos {
            guard let date = photo.date, interval.contains(date) else { continue }
            idsByDay[calendar.startOfDay(for: date), default: []].insert(photo.id)
        }
        return idsByDay.keys.sorted().map {
            TravelCalendarPhotoDay(day: $0, count: idsByDay[$0]?.count ?? 0)
        }
    }
}

// MARK: - Elevation and speed memories

enum MotionMemoryPeriod: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, year
    var id: String { rawValue }
}

nonisolated struct MotionMemoryPoint: Equatable, Identifiable, Sendable {
    let date: Date
    let value: Double
    let minimum: Double
    let maximum: Double
    let sampleCount: Int
    var id: Date { date }
}

nonisolated struct MotionMemorySeries: Equatable, Sendable {
    let interval: DateInterval?
    let altitude: [MotionMemoryPoint]
    let speed: [MotionMemoryPoint]

    static let empty = MotionMemorySeries(interval: nil, altitude: [], speed: [])
    var isEmpty: Bool { altitude.isEmpty && speed.isEmpty }
}

nonisolated enum MotionMemoryProjection {
    private struct WeightedSample {
        let date: Date
        let altitude: Double?
        let speed: Double?
        let weight: Double
    }

    static func series(
        photos: [TravelMemoryPhoto], period: MotionMemoryPeriod,
        containing date: Date, calendar: Calendar = .current
    ) -> MotionMemorySeries {
        guard let interval = interval(period, containing: date, calendar: calendar) else {
            return .empty
        }
        let dated = photos.compactMap { photo -> TravelMemoryPhoto? in
            guard let timestamp = photo.date, interval.contains(timestamp),
                  photo.altitudeMeters != nil || photo.speedMetersPerSecond != nil else { return nil }
            return photo
        }.sorted {
            if $0.date != $1.date { return ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            return $0.id < $1.id
        }
        guard !dated.isEmpty else {
            return MotionMemorySeries(interval: interval, altitude: [], speed: [])
        }
        let weighted = weightedSamples(dated, calendar: calendar)
        let component: Calendar.Component = period == .day ? .hour : .day
        return MotionMemorySeries(
            interval: interval,
            altitude: aggregate(weighted, component: component, calendar: calendar, value: \.altitude),
            speed: aggregate(weighted, component: component, calendar: calendar, value: \.speed))
    }

    private static func interval(
        _ period: MotionMemoryPeriod, containing date: Date, calendar: Calendar
    ) -> DateInterval? {
        switch period {
        case .day: calendar.dateInterval(of: .day, for: date)
        case .week: calendar.dateInterval(of: .weekOfYear, for: date)
        case .month: calendar.dateInterval(of: .month, for: date)
        case .year: calendar.dateInterval(of: .year, for: date)
        }
    }

    private static func weightedSamples(
        _ photos: [TravelMemoryPhoto], calendar: Calendar
    ) -> [WeightedSample] {
        photos.enumerated().compactMap { index, photo in
            guard let date = photo.date else { return nil }
            let sameDayPrevious = index > 0
                && photos[index - 1].date.map { calendar.isDate($0, inSameDayAs: date) } == true
                ? photos[index - 1].date : nil
            let sameDayNext = index + 1 < photos.count
                && photos[index + 1].date.map { calendar.isDate($0, inSameDayAs: date) } == true
                ? photos[index + 1].date : nil
            let before = sameDayPrevious.map { date.timeIntervalSince($0) / 2 } ?? 300
            let after = sameDayNext.map { $0.timeIntervalSince(date) / 2 } ?? 300
            let weight = max(60, min(21_600, before + after))
            return WeightedSample(
                date: date, altitude: photo.altitudeMeters,
                speed: photo.speedMetersPerSecond, weight: weight)
        }
    }

    private static func aggregate(
        _ samples: [WeightedSample], component: Calendar.Component, calendar: Calendar,
        value: KeyPath<WeightedSample, Double?>
    ) -> [MotionMemoryPoint] {
        let grouped = Dictionary(grouping: samples) { sample -> Date in
            if component == .hour {
                return calendar.dateInterval(of: .hour, for: sample.date)?.start ?? sample.date
            }
            return calendar.startOfDay(for: sample.date)
        }
        return grouped.keys.sorted().compactMap { key in
            let values = grouped[key, default: []].compactMap { sample -> (Double, Double)? in
                sample[keyPath: value].map { ($0, sample.weight) }
            }
            guard !values.isEmpty else { return nil }
            let totalWeight = values.reduce(0) { $0 + $1.1 }
            let mean = values.reduce(0) { $0 + $1.0 * $1.1 } / max(totalWeight, 1)
            return MotionMemoryPoint(
                date: key, value: mean,
                minimum: values.map(\.0).min() ?? mean,
                maximum: values.map(\.0).max() ?? mean,
                sampleCount: values.count)
        }
    }
}

// MARK: - Photo bubble overlay

nonisolated struct PhotoBubblePoint: Equatable, Sendable {
    let id: String
    let latitude: Double
    let longitude: Double
    let date: Date?

    init(id: String, latitude: Double, longitude: Double, date: Date?) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.date = date
    }

    init(_ photo: TravelMemoryPhoto) {
        self.init(
            id: photo.id, latitude: photo.latitude,
            longitude: photo.longitude, date: photo.date)
    }
}

nonisolated struct PhotoBubbleCluster: Equatable, Identifiable, Sendable {
    let id: String
    let latitude: Double
    let longitude: Double
    let count: Int
    let representativeAssetID: String
    let assetIDs: [String]
}

nonisolated struct PhotoBubbleViewport: Equatable, Sendable {
    let minimumLatitude: Double
    let maximumLatitude: Double
    let westernLongitude: Double
    let easternLongitude: Double
    let crossesDateLine: Bool

    func contains(latitude: Double, longitude: Double) -> Bool {
        guard latitude >= minimumLatitude, latitude <= maximumLatitude else { return false }
        if crossesDateLine { return longitude >= westernLongitude || longitude <= easternLongitude }
        return longitude >= westernLongitude && longitude <= easternLongitude
    }
}

nonisolated enum PhotoBubbleProjection {
    static let maximumClusters = 160
    static let maximumAssetIDsPerCluster = 100
    private static let coordinateScale = 1_000_000.0

    private struct Accumulator {
        // Fixed-point totals make the result independent of PhotoKit enumeration order.
        // Six decimal places is substantially more precise than the rendered bubble.
        var latitudeMicrodegrees: Int64 = 0
        var longitudeMicrodegrees: Int64 = 0
        var count = 0
        var representative = ""
        var assetIDs: [String] = []
    }

    static func clusters<S: Sequence>(
        points: S, cameraDistance: Double, viewport: PhotoBubbleViewport? = nil
    ) -> [PhotoBubbleCluster] where S.Element == PhotoBubblePoint {
        let cell = cellSizeDegrees(cameraDistance: cameraDistance)
        var grouped: [String: Accumulator] = [:]
        for point in points where point.latitude.isFinite && point.longitude.isFinite {
            let latitude = max(-90, min(90, point.latitude))
            var longitude = point.longitude.truncatingRemainder(dividingBy: 360)
            if longitude < -180 { longitude += 360 }
            if longitude >= 180 { longitude -= 360 }
            guard viewport?.contains(latitude: latitude, longitude: longitude) ?? true else {
                continue
            }
            let row = Int(floor((latitude + 90) / cell))
            let column = Int(floor((longitude + 180) / cell))
            let key = "\(row):\(column)"
            var accumulator = grouped[key] ?? Accumulator()
            accumulator.latitudeMicrodegrees += Int64(
                (latitude * coordinateScale).rounded())
            accumulator.longitudeMicrodegrees += Int64(
                (longitude * coordinateScale).rounded())
            accumulator.count += 1
            if accumulator.representative.isEmpty || point.id < accumulator.representative {
                accumulator.representative = point.id
            }
            if accumulator.assetIDs.count < maximumAssetIDsPerCluster {
                accumulator.assetIDs.append(point.id)
            } else if let largest = accumulator.assetIDs.indices.max(
                by: { accumulator.assetIDs[$0] < accumulator.assetIDs[$1] }),
                      point.id < accumulator.assetIDs[largest] {
                // Retain the same lexicographically-smallest bounded sample regardless of
                // source order. This avoids retaining every identifier for huge libraries.
                accumulator.assetIDs[largest] = point.id
            }
            grouped[key] = accumulator
        }
        let projected = grouped.map { key, value in
            return PhotoBubbleCluster(
                id: key,
                latitude: Double(value.latitudeMicrodegrees)
                    / coordinateScale / Double(max(value.count, 1)),
                longitude: Double(value.longitudeMicrodegrees)
                    / coordinateScale / Double(max(value.count, 1)),
                count: value.count,
                representativeAssetID: value.representative,
                assetIDs: value.assetIDs.sorted())
        }
        return projected.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.id < $1.id
        }.prefix(maximumClusters).sorted { $0.id < $1.id }
    }

    static func cellSizeDegrees(cameraDistance: Double) -> Double {
        switch max(0, cameraDistance) {
        case 18_000_000...: 45
        case 8_000_000...: 20
        case 3_000_000...: 8
        case 1_000_000...: 3
        case 350_000...: 0.5
        case 100_000...: 0.12
        default: 0.035
        }
    }

    static func bubbleDiameter(cameraDistance: Double) -> Double {
        switch max(0, cameraDistance) {
        case 18_000_000...: 72
        case 8_000_000...: 66
        case 3_000_000...: 60
        case 1_000_000...: 54
        default: 46
        }
    }
}

// MARK: - Shareable PDF report

nonisolated struct PDFTravelReportOptions: Codable, Equatable, Sendable {
    var summary: Bool
    var countryVisits: Bool
    var regionsCitiesAirports: Bool
    var travelTimeline: Bool
    var parksHeritage: Bool
    var photoStatistics: Bool
    var notes: Bool
    var coordinates: Bool
    var dataSources: Bool

    static let `default` = PDFTravelReportOptions(
        summary: true, countryVisits: true, regionsCitiesAirports: true,
        travelTimeline: true, parksHeritage: true, photoStatistics: true,
        notes: false, coordinates: false, dataSources: false)
}

nonisolated struct PDFTravelReportColors: Equatable, Sendable {
    let visitedHex: String
    let livedHex: String
    let nextHex: String
}

nonisolated struct PDFTravelReportMark: Equatable, Sendable {
    let status: String
    let kind: String
    let name: String
    let countryISO2: String?
    let startDate: Date?
    let endDate: Date?
    let note: String?
    let latitude: Double?
    let longitude: Double?
    let source: String
    let photoCount: Int
    let isFeaturedDestination: Bool
    let presenceDays: [Date]

    @MainActor init(_ mark: PlaceMark) {
        self.init(
            status: mark.statusRaw, kind: mark.kindRaw, name: mark.name,
            countryISO2: mark.countryISO2, startDate: mark.startDate,
            endDate: mark.endDate, note: mark.note,
            latitude: mark.latitude, longitude: mark.longitude,
            source: mark.sourceRaw, photoCount: mark.photoCount,
            isFeaturedDestination: mark.gazetteerID?.hasPrefix("destination:") == true,
            presenceDays: mark.presenceDays)
    }

    init(
        status: String, kind: String, name: String, countryISO2: String?,
        startDate: Date?, endDate: Date?, note: String?, latitude: Double?,
        longitude: Double?, source: String, photoCount: Int,
        isFeaturedDestination: Bool = false, presenceDays: [Date] = []
    ) {
        self.status = status
        self.kind = kind
        self.name = name
        self.countryISO2 = countryISO2
        self.startDate = startDate
        self.endDate = endDate
        self.note = note
        self.latitude = latitude
        self.longitude = longitude
        self.source = source
        self.photoCount = photoCount
        self.isFeaturedDestination = isFeaturedDestination
        self.presenceDays = presenceDays
    }
}

nonisolated struct PDFTravelReportSnapshot: Equatable, Sendable {
    let profileName: String
    let generatedAt: Date
    let marks: [PDFTravelReportMark]
    /// Distinct, currently viewable photo assets. Place totals are hierarchical and must not be
    /// added together or a country/region/city/airport chain would count one photo four times.
    let indexedPhotoCount: Int
    /// The same already-canonicalized, count-setting-aware country projection shown by Profile.
    /// Computing this before detaching PDF rendering keeps the exported headline exactly aligned
    /// with the lens the user was viewing and avoids performing gazetteer work off actor.
    let countedCountryCodes: Set<String>

    init(
        profileName: String, generatedAt: Date, marks: [PDFTravelReportMark],
        indexedPhotoCount: Int? = nil, countedCountryCodes: Set<String>? = nil
    ) {
        self.profileName = profileName
        self.generatedAt = generatedAt
        self.marks = marks
        self.indexedPhotoCount = indexedPhotoCount ?? (marks.map(\.photoCount).max() ?? 0)
        self.countedCountryCodes = countedCountryCodes ?? Set(marks.compactMap {
            PDFTravelReportRenderer.countryBadge($0.countryISO2)
        })
    }
}

nonisolated enum PDFTravelReportRenderer {
    static let maximumPageCount = 1
    /// Quartz PDF contexts do not reliably embed regional-indicator emoji, which can turn a flag
    /// into two missing-glyph boxes on another device or PDF viewer. A short ISO badge is compact,
    /// vector-rendered, and remains legible in print.
    static func countryBadge(_ rawCode: String?) -> String? {
        guard let rawCode else { return nil }
        let code = normalizedISO2(rawCode)
        guard code.count == 2, code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        return code
    }

    static func summaryCountryCount(_ snapshot: PDFTravelReportSnapshot) -> Int {
        snapshot.countedCountryCodes.count
    }

    static func highlightCountryCodes(_ snapshot: PDFTravelReportSnapshot) -> [String] {
        snapshot.countedCountryCodes.sorted()
    }

    static func render(
        snapshot: PDFTravelReportSnapshot, options: PDFTravelReportOptions,
        colors: PDFTravelReportColors
    ) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: String(localized: "My Mapsake travel story"),
            kCGPDFContextCreator as String: "Mapsake",
            kCGPDFContextAuthor as String: snapshot.profileName,
        ]
        return UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { renderer in
            renderer.beginPage()
            PDFShareCardWriter(
                context: renderer.cgContext, page: page, colors: colors
            ).draw(snapshot: snapshot, options: options)
        }
    }
}

/// A deliberately bounded social card. Large libraries change the selected highlights, never the
/// number of pages, so a 100-place and 100,000-place account are equally easy to share.
nonisolated private final class PDFShareCardWriter {
    private let context: CGContext
    private let page: CGRect
    private let colors: PDFTravelReportColors
    private let margin: CGFloat = 42
    private let white = UIColor(red: 0.98, green: 0.99, blue: 1, alpha: 1)
    private let muted = UIColor(red: 0.79, green: 0.83, blue: 0.91, alpha: 1)

    init(context: CGContext, page: CGRect, colors: PDFTravelReportColors) {
        self.context = context
        self.page = page
        self.colors = colors
    }

    func draw(snapshot: PDFTravelReportSnapshot, options: PDFTravelReportOptions) {
        drawBackground()
        text(
            "MAPSAKE", font: .systemFont(ofSize: 12, weight: .heavy), color: muted,
            rect: CGRect(x: margin, y: 38, width: 220, height: 18), tracking: 2.4)
        text(
            String(localized: "My travel story"),
            font: .systemFont(ofSize: 34, weight: .heavy), color: white,
            rect: CGRect(x: margin, y: 68, width: page.width - margin * 2, height: 45))
        text(
            snapshot.profileName, font: .systemFont(ofSize: 17, weight: .semibold),
            color: muted,
            rect: CGRect(x: margin, y: 116, width: page.width - margin * 2, height: 24))

        if options.summary { drawStats(snapshot: snapshot, top: 166) }
        drawHighlights(snapshot: snapshot, options: options, top: options.summary ? 368 : 170)

        text(
            snapshot.generatedAt.formatted(date: .long, time: .omitted),
            font: .systemFont(ofSize: 10, weight: .medium), color: muted,
            rect: CGRect(x: margin, y: 748, width: 280, height: 16))
        text(
            "mapsake.app", font: .systemFont(ofSize: 10, weight: .bold), color: white,
            rect: CGRect(x: page.width - margin - 180, y: 748, width: 180, height: 16),
            alignment: .right)
    }

    private func drawBackground() {
        let upper = UIColor(red: 0.055, green: 0.075, blue: 0.16, alpha: 1)
        let lower = UIColor(red: 0.025, green: 0.035, blue: 0.085, alpha: 1)
        let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [upper.cgColor, lower.cgColor] as CFArray,
            locations: [0, 1])!
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: page.width, y: page.height), options: [])
        let accent = Self.color(colors.visitedHex, fallback: .systemBlue)
        context.setFillColor(accent.withAlphaComponent(0.18).cgColor)
        context.fillEllipse(in: CGRect(x: 390, y: -95, width: 300, height: 300))
    }

    private func drawStats(snapshot: PDFTravelReportSnapshot, top: CGFloat) {
        let calendar = Calendar(identifier: .gregorian)
        let countries = PDFTravelReportRenderer.summaryCountryCount(snapshot)
        let dayValues = snapshot.marks.flatMap { mark in
            mark.presenceDays + (mark.startDate.map { [$0] } ?? [])
        }
        let travelDays = Set(dayValues.map { calendar.startOfDay(for: $0) }).count
        let stats = [
            ("\(countries)", String(localized: "countries"), colors.visitedHex),
            ("\(snapshot.marks.count)", String(localized: "places"), colors.livedHex),
            ("\(travelDays)", String(localized: "travel days"), colors.nextHex),
            ("\(snapshot.indexedPhotoCount)", String(localized: "photos"), colors.visitedHex),
        ]
        let gap: CGFloat = 12
        let width = (page.width - margin * 2 - gap) / 2
        for (index, stat) in stats.enumerated() {
            let column = CGFloat(index % 2)
            let row = CGFloat(index / 2)
            let rect = CGRect(
                x: margin + column * (width + gap), y: top + row * 86,
                width: width, height: 74)
            let accent = Self.color(stat.2, fallback: .systemBlue)
            context.setFillColor(UIColor.white.withAlphaComponent(0.075).cgColor)
            UIBezierPath(roundedRect: rect, cornerRadius: 16).fill()
            context.setFillColor(accent.cgColor)
            context.fill(CGRect(x: rect.minX, y: rect.minY, width: 5, height: rect.height))
            text(
                stat.0, font: .systemFont(ofSize: 23, weight: .bold), color: white,
                rect: CGRect(x: rect.minX + 18, y: rect.minY + 13, width: 110, height: 28))
            text(
                stat.1, font: .systemFont(ofSize: 10.5, weight: .semibold), color: muted,
                rect: CGRect(x: rect.minX + 18, y: rect.minY + 45, width: rect.width - 30, height: 15))
        }
    }

    private func drawHighlights(
        snapshot: PDFTravelReportSnapshot, options: PDFTravelReportOptions, top: CGFloat
    ) {
        text(
            String(localized: "Highlights"), font: .systemFont(ofSize: 18, weight: .bold),
            color: white,
            rect: CGRect(x: margin, y: top, width: page.width - margin * 2, height: 24))
        var lines: [(String, String)] = []

        if options.countryVisits {
            let codes = PDFTravelReportRenderer.highlightCountryCodes(snapshot)
            if !codes.isEmpty {
                let shown = codes.prefix(10).joined(separator: "  ")
                let suffix = codes.count > 10 ? "  +\(codes.count - 10)" : ""
                lines.append((String(localized: "Countries"), shown + suffix))
            }
        }
        if options.photoStatistics,
           let favorite = snapshot.marks.filter({ $0.photoCount > 0 }).max(by: {
               $0.photoCount == $1.photoCount
                   ? $0.name.localizedStandardCompare($1.name) == .orderedDescending
                   : $0.photoCount < $1.photoCount
           }) {
            lines.append((String(localized: "Top photo place"),
                          "\(favorite.name)  •  \(favorite.photoCount)"))
        }
        if options.regionsCitiesAirports {
            let names = snapshot.marks
                .filter { ["region", "city", "airport"].contains($0.kind) }
                .sorted {
                    $0.photoCount == $1.photoCount
                        ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                        : $0.photoCount > $1.photoCount
                }
                .prefix(3).map(\.name)
            if !names.isEmpty {
                lines.append((String(localized: "Favorite places"), names.joined(separator: "  •  ")))
            }
        }
        if options.parksHeritage {
            let count = snapshot.marks.filter(\.isFeaturedDestination).count
            if count > 0 { lines.append((String(localized: "Parks & Heritage"), "\(count)")) }
        }
        if options.travelTimeline,
           let recent = snapshot.marks.filter({ $0.startDate != nil }).max(by: {
               ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast)
           }) {
            lines.append((String(localized: "Latest journey"),
                          "\(recent.name)  •  \(recent.startDate!.formatted(date: .abbreviated, time: .omitted))"))
        }
        if options.notes || options.coordinates || options.dataSources {
            var details: [String] = []
            if options.notes { details.append(String(localized: "notes")) }
            if options.coordinates { details.append(String(localized: "coordinates")) }
            if options.dataSources { details.append(String(localized: "sources")) }
            lines.append((String(localized: "Included details"), details.joined(separator: "  •  ")))
        }

        var y = top + 38
        for line in lines.prefix(6) {
            let rect = CGRect(x: margin, y: y, width: page.width - margin * 2, height: 48)
            context.setFillColor(UIColor.white.withAlphaComponent(0.055).cgColor)
            UIBezierPath(roundedRect: rect, cornerRadius: 12).fill()
            text(
                line.0, font: .systemFont(ofSize: 10.5, weight: .semibold), color: muted,
                rect: CGRect(x: rect.minX + 14, y: rect.minY + 8, width: rect.width - 28, height: 14))
            text(
                line.1, font: .systemFont(ofSize: 12.5, weight: .semibold), color: white,
                rect: CGRect(x: rect.minX + 14, y: rect.minY + 25, width: rect.width - 28, height: 16))
            y += 56
        }
    }

    private func text(
        _ value: String, font: UIFont, color: UIColor, rect: CGRect,
        alignment: NSTextAlignment = .left, tracking: CGFloat = 0
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        (value as NSString).draw(
            in: rect,
            withAttributes: [
                .font: font, .foregroundColor: color,
                .paragraphStyle: paragraph, .kern: tracking,
            ])
    }

    private static func color(_ raw: String, fallback: UIColor) -> UIColor {
        let hex = raw.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard (hex.count == 6 || hex.count == 8), let value = UInt64(hex, radix: 16) else {
            return fallback
        }
        let red = CGFloat((value >> (hex.count == 8 ? 24 : 16)) & 0xff) / 255
        let green = CGFloat((value >> (hex.count == 8 ? 16 : 8)) & 0xff) / 255
        let blue = CGFloat((value >> (hex.count == 8 ? 8 : 0)) & 0xff) / 255
        let alpha = hex.count == 8 ? CGFloat(value & 0xff) / 255 : 1
        return UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}
