//
//  Release1120Tests.swift
//  MapsakeBenchTests
//
//  1.12.0 contracts for companion-trip identity, flag-filled Atlas presentation, Memories,
//  PDF sharing, optional-country counting, photo bubbles, and large-library performance.
//  Every projection is read-only: the irreplaceable PlaceMark records are fingerprinted before
//  and after the full suite so a presentation feature cannot become a data migration.
//

import XCTest
import CoreGraphics
import MapKit
import UIKit
@testable import Mapsake

@MainActor
final class Release1120Tests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.firstWeekday = 2
        return value
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour))!
    }

    private func fixturePhotos(count: Int, prefix: String) -> [TravelMemoryPhoto] {
        var result: [TravelMemoryPhoto] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let timestamp = date(
                2019 + index % 8, 1 + index % 12,
                1 + index % 27, index % 24)
            result.append(TravelMemoryPhoto(
                id: "\(prefix)-\(index)", date: timestamp,
                latitude: -70 + Double(index % 140),
                longitude: -179 + Double(index % 358),
                altitudeMeters: Double(index % 2_400),
                speedMetersPerSecond: Double(index % 60)))
        }
        return result
    }

    func testWhatsNewStartsAFresh112MinorCard() throws {
        let latest = try XCTUnwrap(WhatsNew.releases.first { $0.patchVersion == "1.12.0" })
        XCTAssertEqual(latest.patchVersion, "1.12.0")
        XCTAssertEqual(latest.patches.compactMap(\.version), ["1.12.0"])
        XCTAssertTrue(latest.items.contains {
            $0.title == String(localized: "Photos on the Atlas")
        })
        XCTAssertTrue(WhatsNew.releases.contains { $0.patchVersion == "1.11.17" })
    }

    func testWatchProjectionClaimsOneLegacyAutomaticGroupForOneSavedTrip() {
        let automatic = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE",
            startDate: date(2026, 8, 1), endDate: date(2026, 8, 3),
            note: "Manual note must survive", photoCount: 42, source: .photo)
        let before = BackupService.MarkDTO(automatic)
        let saved = CrossPlatformSavedTripInput(
            id: UUID(), stopIDs: [UUID()], title: "Berlin summer",
            startDate: date(2026, 8, 1), endDate: date(2026, 8, 3),
            isHiddenFromHistory: false, excludedStopIDs: [],
            createdAt: date(2026, 8, 4), updatedAt: date(2026, 8, 4))

        let projected = CrossPlatformExperienceProjection.recentTrips(
            from: [automatic], savedTrips: [saved])

        XCTAssertEqual(projected.count, 1)
        XCTAssertEqual(projected.first?.title, "Berlin summer")
        XCTAssertEqual(BackupService.MarkDTO(automatic), before)
    }

    func testWatchProjectionDoesNotOverclaimAmbiguousOverlappingSavedTrips() {
        let first = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE",
            startDate: date(2026, 8, 1), endDate: date(2026, 8, 3), source: .photo)
        let second = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2867714", name: "Munich",
            latitude: 48.14, longitude: 11.58, countryISO2: "DE",
            startDate: date(2026, 8, 1), endDate: date(2026, 8, 3), source: .photo)
        let saved = ["One", "Two"].map { title in
            CrossPlatformSavedTripInput(
                id: UUID(), stopIDs: [UUID()], title: title,
                startDate: date(2026, 8, 1), endDate: date(2026, 8, 3),
                isHiddenFromHistory: false, excludedStopIDs: [],
                createdAt: date(2026, 8, 4), updatedAt: date(2026, 8, 4))
        }

        let projected = CrossPlatformExperienceProjection.recentTrips(
            from: [first, second], savedTrips: saved)

        XCTAssertGreaterThanOrEqual(projected.count, 3)
        XCTAssertTrue(projected.contains { $0.title == "Berlin" || $0.title == "Munich" })
    }

    func testWatchProjectionDoesNotClaimAPartiallyOverlappingJourney() {
        let automatic = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE",
            startDate: date(2026, 8, 1), endDate: date(2026, 8, 2), source: .photo)
        let saved = CrossPlatformSavedTripInput(
            id: UUID(), stopIDs: [UUID()], title: "Different journey",
            startDate: date(2026, 8, 2), endDate: date(2026, 8, 3),
            isHiddenFromHistory: false, excludedStopIDs: [],
            createdAt: date(2026, 8, 4), updatedAt: date(2026, 8, 4))

        let result = CrossPlatformExperienceProjection.recentTrips(
            from: [automatic], savedTrips: [saved])

        XCTAssertEqual(Set(result.map(\.title)), ["Berlin", "Different journey"])
    }

    func testFlightRouteGlobeUsesARealisticGlobeCapableBaseStyle() {
        XCTAssertEqual(FlightRouteMapPresentation.globe.baseStyle, .hybrid)
        XCTAssertEqual(FlightRouteMapPresentation.map.baseStyle, .standard)
        XCTAssertTrue(FlightRouteMapPresentation.globe.usesRealisticElevation)
    }

    func testTimeZoneAmbientMotionKeepsPerformanceHeadroom() {
        let ordinary = AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: false, timeZones: false)
        let timeZones = AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: false, timeZones: true)
        let constrained = AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .fair, lowPower: true, timeZones: true)

        XCTAssertEqual(timeZones, 1)
        XCTAssertEqual(ordinary, 1)
        XCTAssertGreaterThan(
            AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
                thermal: .nominal, lowPower: false, timeZones: true,
                resourceMode: .normal),
            AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
                thermal: .nominal, lowPower: false, timeZones: false,
                resourceMode: .normal))
        XCTAssertEqual(constrained, 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .serious, lowPower: false, timeZones: true), 0)
    }

    func testTimeZoneEnergyPolicyDoesNotDependOnAsynchronousPaletteReadiness() {
        let loading = MapKitAtlasView(
            timeZoneColors: [:],
            timeZoneModeActive: true)

        XCTAssertTrue(loading.timeZoneModeActive)
        XCTAssertTrue(loading.timeZoneColors.isEmpty)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal,
            lowPower: false,
            timeZones: loading.timeZoneModeActive), 1)
    }

    func testFlagFillKeepsLensTintAndSupportsCountryAndRegionGeometry() {
        let visited = AtlasBoundaryFlagStyle.components(
            presentation: .boundary, flagAvailable: true,
            lensColor: .init(red: 0.08, green: 0.48, blue: 0.96, alpha: 1))
        XCTAssertTrue(visited.drawsFlag)
        XCTAssertGreaterThan(visited.flagAlpha, 0.5)
        XCTAssertGreaterThan(visited.lensAlpha, 0)
        XCTAssertGreaterThan(visited.strokeWidth, 1)
        XCTAssertFalse(AtlasBoundaryFlagStyle.components(
            presentation: .emoji, flagAvailable: true, lensColor: .clear).drawsFlag)
    }

    func testBoundaryFlagAssetsAreVectorBackedAndAvailableForRepresentativeRegions() {
        let country = countryFlagImage("US")
        let region = stateFlatFlagImage("US.IL")
        XCTAssertNotNil(country)
        XCTAssertNotNil(country?.cgImage, "MapKit renderer needs decoded country artwork")
        XCTAssertNotNil(region)

        let coordinates = [
            CLLocationCoordinate2D(latitude: 40, longitude: -75),
            CLLocationCoordinate2D(latitude: 41, longitude: -75),
            CLLocationCoordinate2D(latitude: 41, longitude: -74),
        ]
        let polygon = coordinates.withUnsafeBufferPointer {
            MKPolygon(coordinates: $0.baseAddress!, count: $0.count)
        }
        let overlay = ColoredMultiPolygon([polygon])
        overlay.fillUIColor = .systemBlue
        let renderer = FlagFilledMultiPolygonRenderer(
            overlay: overlay, flagImage: country!, style: .fill)
        XCTAssertTrue(renderer.overlay === overlay)
    }

    func testParkWikipediaIsOptInAndUsesTheParkTitle() {
        let disabled = FeaturedDestinationWikiPolicy.request(
            enabled: false, title: "Yellowstone National Park", countryISO2: "US")
        let enabled = FeaturedDestinationWikiPolicy.request(
            enabled: true, title: "Yellowstone National Park", countryISO2: "US")
        XCTAssertNil(disabled)
        XCTAssertEqual(enabled?.title, "Yellowstone National Park")
        XCTAssertEqual(enabled?.countryISO2, "US")
    }

    func testTravelCalendarSupportsThreeCountriesAndPhotoCountWithoutMutatingMarks() {
        let germany = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", startDate: date(2026, 8, 1), endDate: date(2026, 8, 2),
            note: "Keep exact", presenceDays: [date(2026, 8, 1), date(2026, 8, 2)],
            source: .manual)
        let france = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "FR", name: "France",
            countryISO2: "FR", startDate: date(2026, 8, 2), source: .manual)
        let belgium = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "BE", name: "Belgium",
            countryISO2: "BE", startDate: date(2026, 8, 2), source: .manual)
        let netherlands = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "NL", name: "Netherlands",
            countryISO2: "NL", startDate: date(2026, 8, 2), source: .manual)
        let marks = [germany, france, belgium, netherlands]
        let before = marks.map(BackupService.MarkDTO.init)
        let inputs = marks.map(TravelCalendarPlaceInput.init)
        let interval = DateInterval(start: date(2026, 8, 1, 0), end: date(2026, 9, 1, 0))
        let countries = TravelCalendarProjection.countryDays(
            places: inputs, interval: interval, calendar: calendar)
        let photos = TravelCalendarProjection.photoCounts(
            photos: [
                TravelMemoryPhoto(id: "a", date: date(2026, 8, 2, 8), latitude: 1,
                                  longitude: 1, altitudeMeters: nil, speedMetersPerSecond: nil),
                TravelMemoryPhoto(id: "b", date: date(2026, 8, 2, 9), latitude: 1,
                                  longitude: 1, altitudeMeters: nil, speedMetersPerSecond: nil),
            ], interval: interval, calendar: calendar)

        XCTAssertEqual(countries.first { calendar.isDate($0.day, inSameDayAs: date(2026, 8, 2)) }?.countryISO2.count, 3)
        XCTAssertEqual(photos.first { calendar.isDate($0.day, inSameDayAs: date(2026, 8, 2)) }?.count, 2)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testTravelCalendarIncludesLaterYearsOfALongLivedRange() {
        let lived = PlaceMark(
            status: .lived, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", startDate: date(2000, 1, 1),
            endDate: date(2025, 12, 31), source: .manual)
        let before = BackupService.MarkDTO(lived)
        let interval = DateInterval(
            start: date(2024, 1, 1, 0), end: date(2025, 1, 1, 0))
        let projected = TravelCalendarProjection.countryDays(
            places: [TravelCalendarPlaceInput(lived)], interval: interval,
            calendar: calendar)

        XCTAssertEqual(projected.count, 366)
        XCTAssertEqual(projected.first?.countryISO2, ["DE"])
        XCTAssertEqual(projected.last?.countryISO2, ["DE"])
        XCTAssertEqual(BackupService.MarkDTO(lived), before)
    }

    func testElevationSpeedProjectionUsesRecordedMetadataAndGracefullyHandlesMissingValues() {
        let photos = [
            TravelMemoryPhoto(id: "a", date: date(2026, 8, 2, 8), latitude: 1,
                              longitude: 1, altitudeMeters: 100, speedMetersPerSecond: nil),
            TravelMemoryPhoto(id: "b", date: date(2026, 8, 2, 10), latitude: 1,
                              longitude: 1, altitudeMeters: 300, speedMetersPerSecond: 20),
            TravelMemoryPhoto(id: "c", date: nil, latitude: 1, longitude: 1,
                              altitudeMeters: 9_000, speedMetersPerSecond: 200),
        ]
        let series = MotionMemoryProjection.series(
            photos: photos, period: .day, containing: date(2026, 8, 2), calendar: calendar)

        XCTAssertFalse(series.altitude.isEmpty)
        XCTAssertEqual(series.altitude.map(\.sampleCount).reduce(0, +), 2)
        XCTAssertEqual(series.speed.map(\.sampleCount).reduce(0, +), 1)
        XCTAssertTrue(MotionMemoryProjection.series(
            photos: [], period: .year, containing: date(2026, 8, 2), calendar: calendar
        ).isEmpty)
    }

    func testPhotoBubblesAreDeterministicBoundedAndIncreaseDetailWhenZooming() {
        let points = (0..<2_000).map { index in
            PhotoBubblePoint(
                id: String(format: "asset-%05d", index),
                latitude: 40 + Double(index % 80) * 0.01,
                longitude: -74 + Double(index % 100) * 0.01,
                date: date(2026, 8, 1).addingTimeInterval(Double(index)))
        }
        let world = PhotoBubbleProjection.clusters(points: points, cameraDistance: 30_000_000)
        let city = PhotoBubbleProjection.clusters(points: points, cameraDistance: 400_000)
        let reversed = PhotoBubbleProjection.clusters(
            points: points.reversed(), cameraDistance: 400_000)

        XCTAssertLessThanOrEqual(world.count, PhotoBubbleProjection.maximumClusters)
        XCTAssertLessThanOrEqual(city.count, PhotoBubbleProjection.maximumClusters)
        XCTAssertGreaterThan(city.count, world.count)
        XCTAssertEqual(city, reversed)
        XCTAssertEqual(city.map(\.count).reduce(0, +), points.count)
        XCTAssertLessThan(
            PhotoBubbleProjection.bubbleDiameter(cameraDistance: 400_000),
            PhotoBubbleProjection.bubbleDiameter(cameraDistance: 30_000_000))

        let viewport = PhotoBubbleViewport(
            minimumLatitude: 40.2, maximumLatitude: 40.4,
            westernLongitude: -73.8, easternLongitude: -73.5,
            crossesDateLine: false)
        let local = PhotoBubbleProjection.clusters(
            points: points, cameraDistance: 400_000, viewport: viewport)
        XCTAssertLessThan(local.map(\.count).reduce(0, +), points.count)
        XCTAssertTrue(local.allSatisfy {
            viewport.contains(latitude: $0.latitude, longitude: $0.longitude)
        })

        let dateLineViewport = PhotoBubbleViewport(
            minimumLatitude: -10, maximumLatitude: 10,
            westernLongitude: 170, easternLongitude: -170,
            crossesDateLine: true)
        let dateLine = PhotoBubbleProjection.clusters(
            points: [
                PhotoBubblePoint(id: "east", latitude: 0, longitude: 179, date: nil),
                PhotoBubblePoint(id: "west", latitude: 0, longitude: -179, date: nil),
                PhotoBubblePoint(id: "outside", latitude: 0, longitude: 20, date: nil),
            ], cameraDistance: 400_000, viewport: dateLineViewport)
        XCTAssertEqual(Set(dateLine.flatMap(\.assetIDs)), ["east", "west"])
    }

    func testOptionalCountryCatalogIsCompleteUniqueAlphabeticalAndGreenlandIsTranscontinental() {
        let definitions = WorldCount.optionalEntities
        let required = Set([
            "GL", "XK", "TW", "EH", "XA", "XO", "XT", "XN", "PS", "XS", "NU",
            "SJ", "CK", "TK", "XR", "BV", "XP", "XQ", "GG", "IM", "JE",
            "XAD", "XBAT", "XAC", "XCS", "XAAT", "XCP", "XBN", "XSE",
            "XBAK", "XHOW", "XJAR", "XJOH", "XKIN", "XMID", "XNAV", "XWAK",
        ])
        XCTAssertTrue(required.isSubset(of: Set(definitions.map(\.id))))
        XCTAssertEqual(Set(definitions.map(\.id)).count, definitions.count)
        XCTAssertEqual(definitions.map(\.name), definitions.map(\.name).sorted())
        XCTAssertFalse(definitions.first { $0.id == "XA" }!.defaultIncluded)
        XCTAssertTrue(definitions.first { $0.id == "XK" }!.defaultIncluded)
        XCTAssertTrue(WorldCount.defaultOverrides["PS"] == true)
        XCTAssertTrue(WorldCount.defaultOverrides["XK"] == true)
        XCTAssertTrue(WorldCount.defaultOverrides["TW"] == false)
        XCTAssertEqual(
            WorldCount.legacyOverrides(mode: .unPlus)["TW"],
            WorldCount.counts("TW", mode: .unPlus))
        XCTAssertEqual(WorldCount.continents(of: "XT", base: [:], choices: [:]), ["EU"])
        XCTAssertEqual(WorldCount.continents(of: "XS", base: [:], choices: [:]), ["AF"])
        XCTAssertEqual(WorldCount.continents(of: "XAD", base: [:], choices: [:]), ["AS"])
        XCTAssertEqual(WorldCount.continents(of: "XAC", base: [:], choices: [:]), ["OC"])
        XCTAssertEqual(WorldCount.continents(of: "XCP", base: [:], choices: [:]), ["NA"])
        XCTAssertFalse(WorldCount.defaultOverrides["XBAT"] ?? true)
        let breakdown = WorldCount.breakdown(
            visited: ["XT"], mode: .un, overrides: ["XT": true],
            base: ["DE": "EU"], names: ["EU": "Europe"], choices: [:])
        XCTAssertEqual(breakdown.first { $0.code == "EU" }?.visited, 1)
        let greenland = try! XCTUnwrap(WorldCount.transcontinental("GL"))
        XCTAssertEqual(greenland.continents, ["EU", "NA"])
        XCTAssertEqual(greenland.defaultChoice, "EU")
    }

    func testPDFSelectionDefaultsAvoidSensitiveDetailsAndProducesAValidDocument() throws {
        let options = PDFTravelReportOptions.default
        XCTAssertTrue(options.summary)
        XCTAssertTrue(options.countryVisits)
        XCTAssertFalse(options.coordinates)
        XCTAssertFalse(options.notes)
        XCTAssertFalse(options.dataSources)
        let featured = PlaceMark(
            status: .visited, kind: .custom,
            gazetteerID: "destination:us-yellowstone", name: "Yellowstone",
            source: .manual)
        let ordinary = PlaceMark(
            status: .visited, kind: .custom,
            gazetteerID: "custom-home-trail", name: "Private trail", source: .manual)
        XCTAssertTrue(PDFTravelReportMark(featured).isFeaturedDestination)
        XCTAssertFalse(PDFTravelReportMark(ordinary).isFeaturedDestination)
        let snapshot = PDFTravelReportSnapshot(
            profileName: "Traveler", generatedAt: date(2026, 8, 3),
            marks: [PDFTravelReportMark(
                status: "visited", kind: "city", name: "Berlin", countryISO2: "DE",
                startDate: date(2026, 8, 1), endDate: nil, note: "Private",
                latitude: 52.52, longitude: 13.405, source: "manual", photoCount: 12)])
        let data = PDFTravelReportRenderer.render(
            snapshot: snapshot, options: options,
            colors: .init(visitedHex: "#2F80ED", livedHex: "#9B51E0", nextHex: "#27AE60"))
        XCTAssertTrue(data.starts(with: Data("%PDF".utf8)))
        XCTAssertGreaterThan(data.count, 1_000)
        let preview = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        preview.name = "mapsake-1.12-travel-story.pdf"
        preview.lifetime = .keepAlways
        add(preview)
    }

    func testRelease1120LargeLibraryProjectionsStayBoundedAndReadOnly() {
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual-anchor", name: "Manual anchor",
            latitude: 48.14, longitude: 11.58, countryISO2: "DE",
            startDate: date(2020, 1, 1), note: "Irreplaceable", source: .manual)
        let before = BackupService.MarkDTO(manual)
        let photos = fixturePhotos(count: 44_000, prefix: "asset")
        var bubbles: [PhotoBubbleCluster] = []
        var motion = MotionMemorySeries.empty
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            bubbles = PhotoBubbleProjection.clusters(
                points: photos.map(PhotoBubblePoint.init), cameraDistance: 2_000_000)
            motion = MotionMemoryProjection.series(
                photos: photos, period: .year, containing: date(2026, 8, 2), calendar: calendar)
        }
        XCTAssertLessThanOrEqual(bubbles.count, PhotoBubbleProjection.maximumClusters)
        XCTAssertLessThanOrEqual(motion.altitude.count, 366)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testRelease1120NamedPerformanceScenariosPreserveManualData() {
        guard BenchTiers.includes(.medium) else { return }
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual-benchmark",
            name: "Manual benchmark", latitude: 48.14, longitude: 11.58,
            countryISO2: "DE", startDate: date(2026, 8, 1),
            note: "Byte-for-byte", source: .manual)
        let before = BackupService.MarkDTO(manual)
        let photos = fixturePhotos(count: 44_000, prefix: "release-112-photo")
        let bubblePoints = photos.map(PhotoBubblePoint.init)
        let placeInputs = [TravelCalendarPlaceInput(manual)]
        let interval = DateInterval(
            start: date(2026, 1, 1, 0), end: date(2027, 1, 1, 0))

        Bench.measure(
            "atlas.photoBubbles@medium", op: "atlas.photoBubbles",
            tier: .medium, iterations: 20
        ) {
            _ = PhotoBubbleProjection.clusters(
                points: bubblePoints, cameraDistance: 2_000_000)
        }
        Bench.measure(
            "memories.travelCalendar@medium", op: "memories.travelCalendar",
            tier: .medium, iterations: 20
        ) {
            _ = TravelCalendarProjection.photoCounts(
                photos: photos, interval: interval, calendar: calendar)
            _ = TravelCalendarProjection.countryDays(
                places: placeInputs, interval: interval, calendar: calendar)
        }
        Bench.measure(
            "memories.elevationSpeed@medium", op: "memories.elevationSpeed",
            tier: .medium, iterations: 20
        ) {
            _ = MotionMemoryProjection.series(
                photos: photos, period: .year,
                containing: date(2026, 6, 1), calendar: calendar)
        }
        Bench.measure(
            "countryCount.itemized@medium", op: "countryCount.itemized",
            tier: .medium, iterations: 200
        ) {
            _ = WorldCount.denominator(mode: .un, overrides: ["XK": true, "GL": false])
            _ = WorldCount.countedCountries(
                Set(WorldCount.optionalEntities.map(\.id)), mode: .un,
                overrides: ["XK": true, "TW": false])
        }
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testPDFRendererPerformanceUsesImmutableSnapshot() {
        guard BenchTiers.includes(.small) else { return }
        let marks = (0..<600).map { index in
            PDFTravelReportMark(
                status: "visited", kind: index.isMultiple(of: 4) ? "country" : "city",
                name: "Place \(index)", countryISO2: index.isMultiple(of: 2) ? "DE" : "CA",
                startDate: date(2026, 1 + index % 8, 1 + index % 27), endDate: nil,
                note: "Private \(index)", latitude: 1, longitude: 2,
                source: "manual", photoCount: index)
        }
        let snapshot = PDFTravelReportSnapshot(
            profileName: "Traveler", generatedAt: date(2026, 8, 3), marks: marks)
        Bench.measure(
            "pdf.travelReport@small", op: "pdf.travelReport",
            tier: .small, iterations: 5, warmup: 0
        ) {
            _ = PDFTravelReportRenderer.render(
                snapshot: snapshot, options: .default,
                colors: .init(
                    visitedHex: "#2F80ED", livedHex: "#9B51E0", nextHex: "#27AE60"))
        }
        XCTAssertEqual(snapshot.marks, marks)
    }

    func testPDFCountryBadgeAvoidsUnsupportedFlagEmojiGlyphs() {
        XCTAssertEqual(PDFTravelReportRenderer.countryBadge("de"), "DE")
        XCTAssertEqual(PDFTravelReportRenderer.countryBadge("UK"), "GB")
        XCTAssertNil(PDFTravelReportRenderer.countryBadge("destination:yellowstone"))
        XCTAssertFalse(PDFTravelReportRenderer.countryBadge("DE")!.unicodeScalars.contains {
            (0x1F1E6...0x1F1FF).contains($0.value)
        })
    }
}
