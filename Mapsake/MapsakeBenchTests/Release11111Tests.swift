//
//  Release11111Tests.swift
//  MapsakeBenchTests
//
//  Cold-launch crash and Travel History rename regressions for 1.11.11.
//

import XCTest
import SwiftData
@testable import Mapsake

final class Release11111Tests: XCTestCase {
    func testSpotlightColdLaunchDefersBackgroundSubmissionUntilRegistration() {
        var gate = BackgroundTaskSubmissionGate()

        XCTAssertEqual(gate.decision(hasWork: true), .deferUntilRegistration)
        XCTAssertFalse(gate.isRegistered)
        XCTAssertTrue(gate.hasDeferredSubmission)
        XCTAssertTrue(gate.completeRegistration(succeeded: true))
        XCTAssertTrue(gate.isRegistered)
        XCTAssertFalse(gate.hasDeferredSubmission)
        XCTAssertEqual(gate.decision(hasWork: true), .submit)
    }

    func testEveryPreRegistrationLaunchSourceCoalescesIntoOneSafeSubmission() {
        var gate = BackgroundTaskSubmissionGate()

        // Remote AI configuration, configuration sync, Spotlight, an App Shortcut, and a silent
        // notification can all reach scheduling during a cold/background launch. None may submit
        // before registration, and all requests collapse into one post-registration flush.
        for _ in 0..<5 {
            XCTAssertEqual(gate.decision(hasWork: true), .deferUntilRegistration)
        }
        XCTAssertTrue(gate.completeRegistration(succeeded: true))
        XCTAssertFalse(gate.completeRegistration(succeeded: true))
        XCTAssertEqual(gate.decision(hasWork: true), .submit)
    }

    func testDisabledWorkAndFailedRegistrationNeverPermitSubmission() {
        var disabled = BackgroundTaskSubmissionGate()
        XCTAssertEqual(disabled.decision(hasWork: true), .deferUntilRegistration)
        XCTAssertEqual(disabled.decision(hasWork: false), .skip)
        XCTAssertFalse(disabled.completeRegistration(succeeded: true))

        var failed = BackgroundTaskSubmissionGate()
        XCTAssertEqual(failed.decision(hasWork: true), .deferUntilRegistration)
        XCTAssertFalse(failed.completeRegistration(succeeded: false))
        XCTAssertEqual(failed.decision(hasWork: true), .deferUntilRegistration)
        XCTAssertTrue(failed.completeRegistration(succeeded: true))
    }

    @MainActor
    func testTravelHistoryRenameChangesOnlyTheExactSelectedPlace() throws {
        let schema = Schema([PlaceMark.self, Profile.self, PhotoImportBatch.self, Friend.self,
                             PassportStamp.self, PassportBook.self, SyncedConfigurationRecord.self,
                             MaplightChunk.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(
                schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let oldVisit = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE", regionCode: "DE.16",
            startDate: Date(timeIntervalSince1970: 1_577_836_800),
            endDate: Date(timeIntervalSince1970: 1_578_009_600), note: "Keep old visit",
            presenceDays: [Date(timeIntervalSince1970: 1_577_836_800)], photoCount: 14,
            source: .imported)
        let selected = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            subtitle: "Berlin, Germany", latitude: 52.52, longitude: 13.405,
            countryISO2: "DE", regionCode: "DE.16", continentCode: "EU",
            startDate: Date(timeIntervalSince1970: 1_735_689_600),
            endDate: Date(timeIntervalSince1970: 1_736_035_200), note: "Keep selected visit",
            presenceDays: [Date(timeIntervalSince1970: 1_735_689_600)], photoCount: 27,
            source: .manual)
        context.insert(oldVisit)
        context.insert(selected)
        try context.save()
        let oldBefore = BackupService.MarkDTO(oldVisit)
        let selectedBefore = BackupService.MarkDTO(selected)

        try MarkController.updateExactDetails(
            selected, context: context, startDate: selected.startDate, endDate: selected.endDate,
            note: selected.note, dayCountOverride: selected.dayCountOverride,
            displayName: "  Berlin Mitte  ")

        XCTAssertEqual(selected.name, "Berlin Mitte")
        XCTAssertEqual(oldVisit.name, "Berlin")
        XCTAssertEqual(BackupService.MarkDTO(oldVisit), oldBefore)
        let after = BackupService.MarkDTO(selected)
        XCTAssertEqual(after.id, selectedBefore.id)
        XCTAssertEqual(after.gazetteerID, selectedBefore.gazetteerID)
        XCTAssertEqual(after.status, selectedBefore.status)
        XCTAssertEqual(after.kind, selectedBefore.kind)
        XCTAssertEqual(after.subtitle, selectedBefore.subtitle)
        XCTAssertEqual(after.latitude, selectedBefore.latitude)
        XCTAssertEqual(after.longitude, selectedBefore.longitude)
        XCTAssertEqual(after.countryISO2, selectedBefore.countryISO2)
        XCTAssertEqual(after.regionCode, selectedBefore.regionCode)
        XCTAssertEqual(after.continentCode, selectedBefore.continentCode)
        XCTAssertEqual(after.startDate, selectedBefore.startDate)
        XCTAssertEqual(after.endDate, selectedBefore.endDate)
        XCTAssertEqual(after.note, selectedBefore.note)
        XCTAssertEqual(after.source, selectedBefore.source)
        XCTAssertEqual(after.presenceDays, selectedBefore.presenceDays)
        XCTAssertEqual(after.photoCount, selectedBefore.photoCount)
    }

    @MainActor
    func testTravelHistoryRenameRejectsBlankWithoutChangingAnyData() throws {
        let schema = Schema([PlaceMark.self, Profile.self, PhotoImportBatch.self, Friend.self,
                             PassportStamp.self, PassportBook.self, SyncedConfigurationRecord.self,
                             MaplightChunk.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(
                schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2643743", name: "London",
            countryISO2: "GB", startDate: .now, note: "Durable manual note", source: .manual)
        context.insert(mark)
        try context.save()
        let before = BackupService.MarkDTO(mark)

        XCTAssertThrowsError(try MarkController.updateExactDetails(
            mark, context: context, startDate: mark.startDate, endDate: mark.endDate,
            note: mark.note, dayCountOverride: mark.dayCountOverride,
            displayName: "   "))
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testBackgroundSubmissionGatePerformance() {
        guard BenchTiers.includes(.small) else { return }
        var submitted = 0
        let result = Bench.measure(
            "backgroundTask.submissionGate@small",
            op: "backgroundTask.submissionGate", tier: .small,
            iterations: 15, batch: 10_000
        ) {
            var gate = BackgroundTaskSubmissionGate()
            _ = gate.decision(hasWork: true)
            _ = gate.completeRegistration(succeeded: true)
            if gate.decision(hasWork: true) == .submit { submitted += 1 }
        }
        XCTAssertGreaterThan(submitted, 0)
        XCTAssertLessThan(result.p95, 0.05)
    }

    func testPhotoRoutesFollowExactChronologyAndBreakAcrossTripGaps() throws {
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        let points = [
            PhotoRoutePoint(id: "third", latitude: 52.52, longitude: 13.405,
                            date: base.addingTimeInterval(2 * 3_600)),
            PhotoRoutePoint(id: "first", latitude: 48.8566, longitude: 2.3522, date: base),
            PhotoRoutePoint(id: "separate-trip", latitude: 41.9028, longitude: 12.4964,
                            date: base.addingTimeInterval(10 * 86_400)),
            PhotoRoutePoint(id: "second", latitude: 50.1109, longitude: 8.6821,
                            date: base.addingTimeInterval(3_600)),
        ]
        let before = points

        let segments = PhotoRouteProjection.segments(
            points: points, maximumGap: PhotoRouteMaximumGap.oneWeek.seconds)

        XCTAssertEqual(segments.map(\.id), ["first->second", "second->third"])
        XCTAssertEqual(segments.first?.startDate, base)
        XCTAssertGreaterThan(try XCTUnwrap(segments.first?.distanceMeters), 400_000)
        XCTAssertEqual(points, before, "the read-only route projection must not mutate photo input")
    }

    func testPhotoRoutesHandleNoPhotosUndatedPhotosAndDenseStationaryBursts() {
        XCTAssertTrue(PhotoRouteProjection.segments(points: [], maximumGap: 86_400).isEmpty)
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        let points = [
            PhotoRoutePoint(id: "undated", latitude: 52.52, longitude: 13.405, date: nil),
            PhotoRoutePoint(id: "a", latitude: 52.52000, longitude: 13.40500, date: base),
            PhotoRoutePoint(id: "b", latitude: 52.52001, longitude: 13.40501,
                            date: base.addingTimeInterval(60)),
        ]
        XCTAssertTrue(PhotoRouteProjection.segments(
            points: points, maximumGap: 86_400).isEmpty)
    }

    func testPhotoRoutesRejectInvalidCoordinatesWithoutLosingValidLegs() {
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        let points = [
            PhotoRoutePoint(id: "invalid", latitude: 120, longitude: 0, date: base),
            PhotoRoutePoint(id: "berlin", latitude: 52.52, longitude: 13.405,
                            date: base.addingTimeInterval(60)),
            PhotoRoutePoint(id: "hamburg", latitude: 53.5511, longitude: 9.9937,
                            date: base.addingTimeInterval(3_600)),
        ]
        XCTAssertEqual(PhotoRouteProjection.segments(
            points: points, maximumGap: 86_400).map(\.id), ["berlin->hamburg"])
    }

    func testPhotoRoutesSplitBothDirectionsAtTheAntimeridian() throws {
        let date = Date(timeIntervalSince1970: 1_735_689_600)
        for (start, end) in [(179.5, -179.5), (-179.5, 179.5)] {
            let segment = try XCTUnwrap(PhotoRouteProjection.segments(points: [
                PhotoRoutePoint(id: "a", latitude: -17.7, longitude: start, date: date),
                PhotoRoutePoint(id: "b", latitude: -17.8, longitude: end,
                                date: date.addingTimeInterval(3_600)),
            ], maximumGap: 86_400).first)
            let paths = PhotoRouteProjection.renderPaths(for: segment)
            XCTAssertEqual(paths.count, 2)
            XCTAssertTrue(paths.flatMap { $0 }.contains { abs(abs($0.longitude) - 180) < 0.0001 })
            XCTAssertTrue(abs(PhotoRouteProjection.midpoint(of: segment).longitude) > 179)
        }
    }

    func testPhotoRoutesUseStableOrderingAndHonorTheGlobalProjectionBudget() {
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        var points: [PhotoRoutePoint] = []
        points.reserveCapacity(2_000)
        for index in 0..<2_000 {
            let latitude = 35.0 + Double(index % 100) * 0.002
            let longitude = 135.0 + Double(index / 100) * 0.002
            let date = base.addingTimeInterval(Double(index * 60))
            points.append(PhotoRoutePoint(
                id: String(format: "%05d", index),
                latitude: latitude, longitude: longitude, date: date))
        }
        let first = PhotoRouteProjection.segments(
            points: Array(points.reversed()), maximumGap: 86_400, maximumSegments: 120)
        let second = PhotoRouteProjection.segments(
            points: points.shuffled(), maximumGap: 86_400, maximumSegments: 120)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 120)
        XCTAssertEqual(MapKitAtlasView.Coordinator.maximumPhotoRouteLegs, 180)
        XCTAssertEqual(MapKitAtlasView.Coordinator.maximumPhotoRouteLabels, 28)
    }

    @MainActor
    func testGermanPhotoRouteLabelsUseLocalizedMetricInformation() throws {
        let segment = PhotoRouteSegment(
            id: "berlin-hamburg",
            start: PhotoRouteCoordinate(latitude: 52.52, longitude: 13.405),
            end: PhotoRouteCoordinate(latitude: 53.5511, longitude: 9.9937),
            startDate: Date(timeIntervalSince1970: 1_735_689_600),
            endDate: Date(timeIntervalSince1970: 1_735_700_400),
            distanceMeters: 255_300)
        let label = try XCTUnwrap(PhotoRouteLabelFormatter.label(
            for: segment, style: .distanceAndElapsed,
            locale: Locale(identifier: "de_DE")))
        XCTAssertTrue(label.contains("km"))
        XCTAssertTrue(label.contains("255"))
        XCTAssertFalse(label.contains("mi"))
    }

    func testPhotoRouteProjectionPerformanceAtLargeLibraryScale() {
        guard BenchTiers.includes(.stress) else { return }
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        var points: [PhotoRoutePoint] = []
        points.reserveCapacity(100_000)
        for index in 0..<100_000 {
            let latitude = 30.0 + Double(index % 1_000) * 0.0003
            let longitude = -120.0 + Double(index % 2_000) * 0.0003
            let date = base.addingTimeInterval(Double(index * 90))
            points.append(PhotoRoutePoint(
                id: "photo-\(index)", latitude: latitude, longitude: longitude, date: date))
        }
        var count = 0
        let result = Bench.measure(
            "photoRoutes.project@stress", op: "photoRoutes.project", tier: .stress,
            iterations: 5, batch: 1
        ) {
            count = PhotoRouteProjection.segments(
                points: points, maximumGap: PhotoRouteMaximumGap.oneWeek.seconds,
                maximumLegMeters: 100_000).count
        }
        XCTAssertGreaterThan(count, 0)
        XCTAssertLessThanOrEqual(count, PhotoRouteProjection.maximumProjectedSegments)
        XCTAssertLessThan(result.p95, 750)
    }
}
