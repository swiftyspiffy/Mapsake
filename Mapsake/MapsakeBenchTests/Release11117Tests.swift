//
//  Release11117Tests.swift
//  MapsakeBenchTests
//
//  1.11.17 regression contracts for the Atlas projection selector. These tests deliberately
//  include memory-pressure and interactive/decorative variants: presentation safeguards may
//  reduce optional map detail, but must never silently replace a requested globe with a flat map
//  or mutate the user's irreplaceable manually entered records.
//

import XCTest
@testable import Mapsake

@MainActor
final class Release11117Tests: XCTestCase {
    func testGlobeSelectionAlwaysResolvesToARealisticGlobeConfiguration() {
        for interactive in [false, true] {
            for memoryConstrained in [false, true] {
                for showDetailLabels in [false, true] {
                    let kind = AtlasMapConfigurationPolicy.kind(
                        baseMapStyle: .globe,
                        showDetailLabels: showDetailLabels,
                        memoryConstrained: memoryConstrained,
                        interactive: interactive)
                    let expected: AtlasMapConfigurationKind =
                        showDetailLabels && !memoryConstrained
                        ? .realisticHybridGlobe : .realisticImageryGlobe

                    XCTAssertEqual(kind, expected)
                    XCTAssertTrue(
                        kind.rendersGlobe,
                        "Globe became flat (interactive=\(interactive), memory=\(memoryConstrained), details=\(showDetailLabels))")
                    XCTAssertNotEqual(kind, .flatStandard)
                }
            }
        }
    }

    func testFlatMapSelectionNeverAccidentallyUsesTheGlobeConfiguration() {
        for interactive in [false, true] {
            for memoryConstrained in [false, true] {
                for showDetailLabels in [false, true] {
                    let kind = AtlasMapConfigurationPolicy.kind(
                        baseMapStyle: .standard,
                        showDetailLabels: showDetailLabels,
                        memoryConstrained: memoryConstrained,
                        interactive: interactive)

                    XCTAssertEqual(kind, .flatStandard)
                    XCTAssertFalse(kind.rendersGlobe)
                }
            }
        }
    }

    func testMemoryPressureReducesGlobeDetailWithoutChangingProjectionOrManualData() {
        let mark = PlaceMark(
            status: .lived,
            kind: .city,
            gazetteerID: "manual-globe-regression",
            name: "Manually entered home",
            latitude: 48.137,
            longitude: 11.575,
            countryISO2: "DE",
            note: "Never rewrite or discard this note",
            source: .manual)
        let before = BackupService.MarkDTO(mark)

        let ordinary = AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .globe,
            showDetailLabels: true,
            memoryConstrained: false,
            interactive: true)
        let constrained = AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .globe,
            showDetailLabels: true,
            memoryConstrained: true,
            interactive: true)

        XCTAssertEqual(ordinary, .realisticHybridGlobe)
        XCTAssertEqual(constrained, .realisticImageryGlobe)
        XCTAssertTrue(constrained.rendersGlobe)
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testRepeatedProjectionDecisionsAreDeterministicAndReadOnly() {
        let marks = (0..<250).map { index in
            PlaceMark(
                status: TravelStatus.allCases[index % TravelStatus.allCases.count],
                kind: .city,
                gazetteerID: "manual-projection-\(index)",
                name: "Manual place \(index)",
                latitude: Double(index % 80) - 40,
                longitude: Double(index % 170) - 85,
                countryISO2: index.isMultiple(of: 2) ? "DE" : "CA",
                note: "Durable manual note \(index)",
                source: .manual)
        }
        let before = marks.map(BackupService.MarkDTO.init)

        for iteration in 0..<10_000 {
            let style: AtlasBaseMapStyle = iteration.isMultiple(of: 2) ? .globe : .standard
            let kind = AtlasMapConfigurationPolicy.kind(
                baseMapStyle: style,
                showDetailLabels: iteration.isMultiple(of: 3),
                memoryConstrained: iteration.isMultiple(of: 5),
                interactive: iteration.isMultiple(of: 7))
            XCTAssertEqual(kind.rendersGlobe, style == .globe)
        }

        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testBackgroundLifecycleRecreatesOnlyTheVisibleAtlasWithoutTouchingManualData() {
        let mark = PlaceMark(
            status: .visited,
            kind: .city,
            gazetteerID: "manual-lifecycle-regression",
            name: "Irreplaceable manual stop",
            latitude: 50.1109,
            longitude: 8.6821,
            countryISO2: "DE",
            note: "Keep this exact note across background and foreground",
            source: .manual)
        let before = BackupService.MarkDTO(mark)

        XCTAssertTrue(AtlasMapSurfaceLifecyclePolicy.shouldPresent(
            isSelected: true, isActive: true))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldPresent(
            isSelected: true, isActive: false))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldPresent(
            isSelected: false, isActive: true))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldPresent(
            isSelected: false, isActive: false))

        XCTAssertTrue(AtlasMapSurfaceLifecyclePolicy.shouldCompleteDelayedRebuild(
            isSelected: true, isActive: true, mapSurfacePresented: false,
            currentGeneration: 7, retiringGeneration: 7))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldCompleteDelayedRebuild(
            isSelected: true, isActive: false, mapSurfacePresented: false,
            currentGeneration: 7, retiringGeneration: 7))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldCompleteDelayedRebuild(
            isSelected: true, isActive: true, mapSurfacePresented: true,
            currentGeneration: 8, retiringGeneration: 7))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldCompleteDelayedRebuild(
            isSelected: true, isActive: true, mapSurfacePresented: false,
            currentGeneration: 8, retiringGeneration: 7))
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }
}
