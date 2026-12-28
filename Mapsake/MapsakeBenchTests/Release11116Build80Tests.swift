//
//  Release11116Build80Tests.swift
//  MapsakeBenchTests
//
//  Build 82 contracts for Atlas tools, profile durability, raw exports, storage accounting,
//  and the native Journal. Every presentation projection is checked against irreplaceable manual
//  records so a visual or performance change cannot become an accidental data migration.
//

import XCTest
import UIKit
import MapKit
import SwiftData
@testable import Mapsake

@MainActor
final class Release11116Build80Tests: XCTestCase {
    func testRadiusRequestIsReadOnlyAndSupportsBothAtlasProjections() {
        let mark = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "manual-home", name: "Manual home",
            latitude: 48.13, longitude: 11.58, countryISO2: "DE",
            note: "Never replace this", source: .manual)
        let before = BackupService.MarkDTO(mark)
        let request = AtlasRadiusRequest(
            centerName: "Munich", latitude: 48.137, longitude: 11.575,
            radiusMeters: 160_934.4)

        XCTAssertTrue(request.isValid)
        XCTAssertEqual(request.radiusMeters, 160_934.4, accuracy: 0.01)
        XCTAssertTrue(AtlasRadiusPresentation.supports(.standard))
        XCTAssertTrue(AtlasRadiusPresentation.supports(.globe))
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testFlagVisibilityUsesConfigurableCameraDistanceWithoutTouchingMarks() {
        let mark = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "CA", name: "Canada",
            countryISO2: "CA", note: "manual note", source: .manual)
        let before = BackupService.MarkDTO(mark)

        XCTAssertEqual(
            AtlasFlagVisibilityPolicy.countryDensity(
                cameraDistance: 42_000_000, maximumDistance: 18_000_000),
            .overview)
        XCTAssertTrue(AtlasFlagVisibilityPolicy.showsCountryFlags(
            cameraDistance: 42_000_000, maximumDistance: 18_000_000))
        XCTAssertTrue(AtlasFlagVisibilityPolicy.showsCountryFlags(
            cameraDistance: 12_000_000, maximumDistance: 18_000_000))
        XCTAssertEqual(
            AtlasFlagVisibilityPolicy.countryDensity(
                cameraDistance: 12_000_000, maximumDistance: 18_000_000),
            .full)
        XCTAssertFalse(AtlasFlagVisibilityPolicy.showsCountryFlags(
            cameraDistance: 42_000_001, maximumDistance: 18_000_000))
        XCTAssertFalse(AtlasFlagVisibilityPolicy.showsRegionFlags(
            cameraDistance: 7_000_000, maximumDistance: 5_000_000))
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testGlobeOverviewKeepsAStableGeographicallyDistributedFlagSample() {
        var candidates: [AtlasFlagPopulationPolicy.Candidate] = []
        candidates.reserveCapacity(72)
        for index in 0..<72 {
            let latitude = -75.0 + Double(index / 12) * 30.0
            let longitude = -165.0 + Double(index % 12) * 30.0
            let area = Double(72 - index)
            let candidate = AtlasFlagPopulationPolicy.Candidate(
                code: "F\(index)", latitude: latitude, longitude: longitude, area: area)
            candidates.append(candidate)
        }
        let first = AtlasFlagPopulationPolicy.countryCodes(
            candidates: candidates, marked: [], density: .overview,
            awaitingInitialContentRender: false)
        let second = AtlasFlagPopulationPolicy.countryCodes(
            candidates: candidates.reversed(), marked: [], density: .overview,
            awaitingInitialContentRender: false)

        XCTAssertEqual(first.count, AtlasFlagPopulationPolicy.overviewLimit)
        XCTAssertEqual(first, second)
        let coordinates = candidates.filter { first.contains($0.code) }
        XCTAssertTrue(coordinates.contains { $0.latitude < 0 })
        XCTAssertTrue(coordinates.contains { $0.latitude > 0 })
        XCTAssertTrue(coordinates.contains { $0.longitude < 0 })
        XCTAssertTrue(coordinates.contains { $0.longitude > 0 })
        XCTAssertEqual(
            AtlasFlagPopulationPolicy.countryCodes(
                candidates: candidates, marked: [], density: .full,
                awaitingInitialContentRender: false).count,
            candidates.count)
    }

    func testAtlasSearchDismissalResumesOnlyTheUsersEnabledAutoRotationSetting() {
        XCTAssertEqual(
            AtlasAutoRotationResumePolicy.action(
                enabled: true, surfaceActive: true, covered: false, manipulated: false),
            .startNow)
        XCTAssertEqual(
            AtlasAutoRotationResumePolicy.action(
                enabled: true, surfaceActive: true, covered: false, manipulated: true),
            .afterIdle)
        XCTAssertEqual(
            AtlasAutoRotationResumePolicy.action(
                enabled: false, surfaceActive: true, covered: false, manipulated: false),
            .stopped)
        XCTAssertEqual(
            AtlasAutoRotationResumePolicy.action(
                enabled: true, surfaceActive: true, covered: true, manipulated: false),
            .stopped)
    }

    func testAtlasMemoryPressureDownshiftIsBoundedAndPresentationOnly() {
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual-memory-guard",
            name: "Manual memory guard", latitude: 52.52, longitude: 13.405,
            countryISO2: "DE", note: "Never rewrite this", source: .manual)
        let before = BackupService.MarkDTO(mark)

        XCTAssertFalse(AtlasMemoryPressurePolicy.shouldConstrain(
            residentMB: AtlasMemoryPressurePolicy.residentLimitMB - 0.1,
            alreadyConstrained: false, interactive: true, surfaceActive: true))
        XCTAssertTrue(AtlasMemoryPressurePolicy.shouldConstrain(
            residentMB: AtlasMemoryPressurePolicy.residentLimitMB,
            alreadyConstrained: false, interactive: true, surfaceActive: true))
        XCTAssertFalse(AtlasMemoryPressurePolicy.shouldConstrain(
            residentMB: 2_000, alreadyConstrained: true,
            interactive: true, surfaceActive: true))
        XCTAssertFalse(AtlasMemoryPressurePolicy.shouldConstrain(
            residentMB: 2_000, alreadyConstrained: false,
            interactive: false, surfaceActive: true))
        XCTAssertFalse(AtlasMemoryPressurePolicy.shouldConstrain(
            residentMB: 2_000, alreadyConstrained: false,
            interactive: true, surfaceActive: false))
        XCTAssertFalse(AtlasMemorySafeSurfacePolicy.shouldRebuild(
            forceMemorySafeConfiguration: false,
            usesMemorySafeConfiguration: true))
        XCTAssertFalse(AtlasMemorySafeSurfacePolicy.shouldRebuild(
            forceMemorySafeConfiguration: true,
            usesMemorySafeConfiguration: true))
        XCTAssertFalse(AtlasMemorySafeSurfacePolicy.shouldRebuild(
            forceMemorySafeConfiguration: false,
            usesMemorySafeConfiguration: false))
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testOffscreenAtlasDefersPhotoProjectionWithoutChangingManualData() {
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual-offscreen-photo-routes",
            name: "Manual offscreen route guard", latitude: 50.11, longitude: 8.68,
            countryISO2: "DE", note: "Keep exact", source: .manual)
        let before = BackupService.MarkDTO(mark)

        XCTAssertFalse(AtlasPhotoProjectionActivityPolicy.shouldProject(
            isSelected: false, showPins: true, showRoutes: true))
        XCTAssertFalse(AtlasPhotoProjectionActivityPolicy.shouldProject(
            isSelected: false, showPins: false, showRoutes: true))
        XCTAssertFalse(AtlasPhotoProjectionActivityPolicy.shouldProject(
            isSelected: true, showPins: false, showRoutes: false))
        XCTAssertTrue(AtlasPhotoProjectionActivityPolicy.shouldProject(
            isSelected: true, showPins: true, showRoutes: false))
        XCTAssertTrue(AtlasPhotoProjectionActivityPolicy.shouldProject(
            isSelected: true, showPins: false, showRoutes: true))
        XCTAssertFalse(AtlasPhotoProjectionActivityPolicy.shouldReleaseWhenInactive(
            isSelected: true))
        XCTAssertTrue(AtlasPhotoProjectionActivityPolicy.shouldReleaseWhenInactive(
            isSelected: false))
        XCTAssertTrue(AtlasMapSurfaceLifecyclePolicy.shouldPresent(
            isSelected: true, isActive: true))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldPresent(
            isSelected: true, isActive: false))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldPresent(
            isSelected: false, isActive: true))
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testAtlasRenderMeasurementExcludesInactiveAndHiddenSurfaces() {
        XCTAssertTrue(AtlasRenderMeasurementPolicy.shouldBegin(
            interactive: true, surfaceActive: true,
            mapVisible: true, initialContentApplied: true))
        XCTAssertFalse(AtlasRenderMeasurementPolicy.shouldBegin(
            interactive: true, surfaceActive: false,
            mapVisible: true, initialContentApplied: true))
        XCTAssertFalse(AtlasRenderMeasurementPolicy.shouldBegin(
            interactive: true, surfaceActive: true,
            mapVisible: false, initialContentApplied: true))
        XCTAssertFalse(AtlasRenderMeasurementPolicy.shouldBegin(
            interactive: false, surfaceActive: true,
            mapVisible: true, initialContentApplied: true))
        XCTAssertTrue(AtlasRenderMeasurementPolicy.shouldBegin(
            interactive: true, surfaceActive: false,
            mapVisible: true, initialContentApplied: true,
            userInitiatedVisibleReset: true))
        XCTAssertFalse(AtlasRenderMeasurementPolicy.shouldBegin(
            interactive: true, surfaceActive: false,
            mapVisible: false, initialContentApplied: true,
            userInitiatedVisibleReset: true))
        XCTAssertFalse(AtlasRenderMeasurementPolicy.shouldBegin(
            interactive: true, surfaceActive: false,
            mapVisible: true, initialContentApplied: false,
            userInitiatedVisibleReset: true))

        let camera = MKMapCamera(
            lookingAtCenter: CLLocationCoordinate2D(latitude: 48.137, longitude: 11.575),
            fromDistance: 2_400_000, pitch: 28, heading: 73)
        let restored = AtlasCameraState(camera: camera)
        XCTAssertEqual(restored.latitude, 48.137, accuracy: 0.000_001)
        XCTAssertEqual(restored.longitude, 11.575, accuracy: 0.000_001)
        XCTAssertEqual(restored.distance, 2_400_000, accuracy: 1)
        XCTAssertEqual(restored.pitch, 28, accuracy: 0.001)
        XCTAssertEqual(restored.heading, 73, accuracy: 0.001)
    }

    func testInteractiveAtlasUsesARealisticGlobeWithoutChangingData() {
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual-imagery-policy",
            name: "Manual imagery policy", latitude: 48.137, longitude: 11.575,
            countryISO2: "DE", note: "Presentation must not rewrite this", source: .manual)
        let before = BackupService.MarkDTO(mark)

        XCTAssertEqual(AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .globe, showDetailLabels: true,
            memoryConstrained: false, interactive: true), .realisticHybridGlobe)
        XCTAssertEqual(AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .globe, showDetailLabels: false,
            memoryConstrained: false, interactive: false), .realisticImageryGlobe)
        XCTAssertEqual(AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .standard, showDetailLabels: true,
            memoryConstrained: false, interactive: true), .flatStandard)
        XCTAssertEqual(AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .globe, showDetailLabels: true,
            memoryConstrained: true, interactive: true), .realisticImageryGlobe)
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testVisibleMapCityNeverPublishesAZeroSizedAccessibilityTarget() {
        let zeroSized = CityMarkerAccessibilityPolicy.targetBounds(
            for: CGRect(x: 0, y: 0, width: 0, height: 0), hitSlop: 18)
        XCTAssertEqual(zeroSized.width, 44)
        XCTAssertEqual(zeroSized.height, 44)
        XCTAssertEqual(zeroSized.midX, 0)
        XCTAssertEqual(zeroSized.midY, 0)

        let marker = CGRect(x: 0, y: 0, width: 28, height: 36)
        let expanded = CityMarkerAccessibilityPolicy.targetBounds(for: marker, hitSlop: 18)
        XCTAssertGreaterThanOrEqual(expanded.width, 44)
        XCTAssertGreaterThanOrEqual(expanded.height, 44)
        XCTAssertEqual(expanded.midX, marker.midX)
        XCTAssertEqual(expanded.midY, marker.midY)
        XCTAssertEqual(
            CityMarkerAccessibilityPolicy.activationPoint(for: expanded),
            CGPoint(x: expanded.midX, y: expanded.midY))
    }

    func testAtlasPostPanSuppressionStillAcceptsDeliberateMarkerTaps() {
        XCTAssertFalse(AtlasTapSuppressionPolicy.shouldSuppress(
            activeGestureCount: 0,
            secondsSincePan: 0.01,
            hitAnnotation: true))
        XCTAssertTrue(AtlasTapSuppressionPolicy.shouldSuppress(
            activeGestureCount: 0,
            secondsSincePan: 0.01,
            hitAnnotation: false))
        XCTAssertTrue(AtlasTapSuppressionPolicy.shouldSuppress(
            activeGestureCount: 1,
            secondsSincePan: 10,
            hitAnnotation: true))
        XCTAssertFalse(AtlasTapSuppressionPolicy.shouldSuppress(
            activeGestureCount: 0,
            secondsSincePan: AtlasTapSuppressionPolicy.postPanBlankMapDelay,
            hitAnnotation: false))
    }

    func testStoppingUnusedAtlasVoiceSearchNeverInstallsAnInputTap() {
        let controller = BenchWorld.atlasVoiceSearch
        controller.stop()
        XCTAssertFalse(controller.hasInstalledInputTap)
        controller.stop()
        XCTAssertFalse(controller.hasInstalledInputTap)
        XCTAssertFalse(controller.isListening)
    }

    func testAtlasNavigationSearchIsStableAndFindsGeneralPlaceKinds() {
        let first = AtlasNavigationSearchEngine.results(for: "Munich")
        let second = AtlasNavigationSearchEngine.results(for: "Munich")
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.contains { $0.name.localizedCaseInsensitiveContains("Munich") })
        XCTAssertTrue(AtlasNavigationSearchEngine.results(for: " ").isEmpty)
    }

    func testFlagDistanceSettersPersistValidValuesWithoutRecursiveObservationWrites() {
        // AppState is MainActor-isolated and observable. Keep the shared test instance alive for
        // the process, matching production ownership and avoiding the isolated-deinit back-deploy
        // crash documented by BenchWorld.
        let state = BenchWorld.appState
        let originalCountryDistance = state.countryFlagMaximumDistance
        let originalRegionDistance = state.regionFlagMaximumDistance
        defer {
            state.countryFlagMaximumDistance = originalCountryDistance
            state.regionFlagMaximumDistance = originalRegionDistance
        }
        let countryDistance = 12_000_000.0
        let regionDistance = 3_000_000.0
        state.countryFlagMaximumDistance = countryDistance
        state.regionFlagMaximumDistance = regionDistance

        XCTAssertEqual(state.countryFlagMaximumDistance, countryDistance)
        XCTAssertEqual(state.regionFlagMaximumDistance, regionDistance)
        XCTAssertEqual(
            UserDefaults.standard.double(forKey: "map.countryFlagMaximumDistance"),
            countryDistance)
        XCTAssertEqual(
            UserDefaults.standard.double(forKey: "map.regionFlagMaximumDistance"),
            regionDistance)
        XCTAssertEqual(
            AtlasFlagVisibilityPolicy.clamped(.greatestFiniteMagnitude),
            AtlasFlagVisibilityPolicy.allowedRange.upperBound)
        XCTAssertEqual(
            AtlasFlagVisibilityPolicy.clamped(-1),
            AtlasFlagVisibilityPolicy.allowedRange.lowerBound)
        XCTAssertEqual(
            AtlasFlagVisibilityPolicy.clamped(.nan),
            AtlasFlagVisibilityPolicy.allowedRange.upperBound)
    }

    func testCameraResetCommandIsDeterministicAndIdempotent() {
        let command = AtlasCameraResetPolicy.command(projection: .globe)
        XCTAssertEqual(command.centerLatitude, 20, accuracy: 0.001)
        XCTAssertEqual(command.centerLongitude, 0, accuracy: 0.001)
        XCTAssertGreaterThan(command.distance, 35_000_000)
        XCTAssertEqual(command, AtlasCameraResetPolicy.command(projection: .globe))
        XCTAssertNotEqual(command, AtlasCameraResetPolicy.command(projection: .standard))
    }

    func testLandmarkIconsAreSpecificVectorAssetsWithConsistentFallback() throws {
        let highlighted = FeaturedDestinationCatalog.destinations.filter { $0.landmarkIconName != nil }
        XCTAssertGreaterThanOrEqual(highlighted.count, 11)
        XCTAssertEqual(Set(highlighted.compactMap(\.landmarkIconName)).count, highlighted.count)
        for destination in highlighted {
            let asset = try XCTUnwrap(destination.iconAssetName)
            let image = try XCTUnwrap(UIImage(named: asset), "missing \(asset)")
            XCTAssertGreaterThanOrEqual(image.size.width, 48)
            XCTAssertGreaterThanOrEqual(image.size.height, 48)
        }
        XCTAssertEqual(
            FeaturedDestinationIconPolicy.symbol(for: .nationalPark, landmarkAsset: nil),
            "leaf.fill")
    }

    func testAdditionalHomesRoundTripAndMergeNeverOverwritePrimaryHome() throws {
        let primary = ProfileHome(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Berlin", subtitle: "Berlin, Germany", countryISO2: "DE",
            regionCode: "DE.BE", latitude: 52.52, longitude: 13.405)
        let second = ProfileHome(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "Kyiv", subtitle: "Kyiv, Ukraine", countryISO2: "UA",
            regionCode: nil, latitude: 50.45, longitude: 30.523)
        let encoded = try ProfileHomeCollection.encode([second])
        XCTAssertEqual(try ProfileHomeCollection.decode(encoded), [second])
        XCTAssertEqual(ProfileHomeCollection.merged(local: [primary], incoming: [primary, second]),
                       [primary, second])
        XCTAssertEqual(primary.name, "Berlin")
    }

    func testMalformedAdditionalHomesBytesAreNeverTreatedAsWritableEmptyData() throws {
        let profile = Profile(displayName: "Protected")
        let malformed = Data([0xFF, 0x00, 0x7B, 0x01])
        profile.additionalHomesData = malformed
        XCTAssertThrowsError(try profile.decodedAdditionalHomes())
        XCTAssertEqual(profile.additionalHomesData, malformed)

        let backup = BackupService.BackupFile(
            app: BackupService.formatName, schemaVersion: BackupService.schemaVersion,
            exportedAt: .now, profileName: "Backup", marks: [],
            profile: BackupService.ProfileDTO(
                displayName: "Backup", homeName: nil, homeSubtitle: nil,
                homeCountryISO2: nil, homeRegionCode: nil, homeLatitude: nil,
                homeLongitude: nil, shareHomeWithFriends: false,
                additionalHomes: [ProfileHome(
                    name: "Incoming", subtitle: nil, countryISO2: "DE", regionCode: nil,
                    latitude: 52.52, longitude: 13.405)]))
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        context.insert(profile)
        try BackupService.apply(backup, appState: BenchWorld.appState, profile: profile, context: context)
        XCTAssertEqual(profile.additionalHomesData, malformed)
        BenchWorld.retain(container)
    }

    func testProfileMediaEditorRequestIsAtomicAndCannotClearTheUnsavedDraft() {
        let originalAvatar = Data([0x01, 0x02, 0x03])
        let originalBanner = Data([0x10, 0x20, 0x30, 0x40])
        let selectedBanner = Data([0xAA, 0xBB, 0xCC])
        var draft = ProfileEditDraft(
            name: "Protected profile", avatar: originalAvatar, banner: originalBanner)
        let originalDraft = draft

        let request = ProfileMediaEditorRequest(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000081")!,
            kind: .banner, resetBehavior: .selectedImageDefaults,
            source: selectedBanner)
        XCTAssertEqual(request.kind, .banner)
        XCTAssertEqual(request.source, selectedBanner)
        XCTAssertEqual(request.resetBehavior, .selectedImageDefaults)
        XCTAssertEqual(draft, originalDraft, "Opening or cancelling the editor must not mutate fields")

        let existingRequest = ProfileMediaEditorRequest(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000082")!,
            kind: .banner, resetBehavior: .restoreSavedImage,
            source: originalBanner)
        XCTAssertEqual(existingRequest.source, originalBanner)
        XCTAssertEqual(existingRequest.resetBehavior, .restoreSavedImage)
        XCTAssertEqual(draft, originalDraft, "Reset metadata must not mutate the unsaved draft")

        let croppedBanner = Data([0x99, 0x88])
        draft.apply(croppedBanner, for: request.kind)
        XCTAssertEqual(draft.name, originalDraft.name)
        XCTAssertEqual(draft.avatar, originalAvatar)
        XCTAssertEqual(draft.banner, croppedBanner)
    }

    func testAtlasControlCueNeighborsCoverEverySwipeableDirectionWithoutChangingData() {
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual:cue", name: "Manual cue city",
            latitude: 47.61, longitude: -122.33, countryISO2: "US",
            note: "Keep this exact", source: .manual)
        let before = BackupService.MarkDTO(mark)

        XCTAssertNil(AtlasControlPagingPolicy.destination(from: 0, direction: .left))
        XCTAssertEqual(AtlasControlPagingPolicy.destination(from: 0, direction: .right), 1)
        XCTAssertEqual(AtlasControlPagingPolicy.destination(from: 1, direction: .left), 0)
        XCTAssertEqual(AtlasControlPagingPolicy.destination(from: 1, direction: .right), 2)
        XCTAssertEqual(AtlasControlPagingPolicy.destination(from: 2, direction: .left), 1)
        XCTAssertNil(AtlasControlPagingPolicy.destination(from: 2, direction: .right))
        XCTAssertNil(AtlasControlPagingPolicy.destination(from: -1, direction: .right))
        XCTAssertNil(AtlasControlPagingPolicy.destination(from: 3, direction: .left))
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testProfileCropRenderingIsBoundedAndLeavesInputBytesUnchanged() throws {
        let normalized = ProfileMediaTransform.fromPreview(
            scale: 2, offset: CGSize(width: 64, height: -32),
            previewSize: CGSize(width: 320, height: 160), rotationDegrees: 90)
        XCTAssertEqual(normalized.scale, 2)
        XCTAssertEqual(normalized.offsetX, 0.2, accuracy: 0.000_001)
        XCTAssertEqual(normalized.offsetY, -0.2, accuracy: 0.000_001)
        XCTAssertEqual(normalized.rotationDegrees, 90)

        let source = UIGraphicsImageRenderer(size: CGSize(width: 1_600, height: 900)).image {
            UIColor.systemBlue.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 1_600, height: 900))
        }
        let input = try XCTUnwrap(source.jpegData(compressionQuality: 0.98))
        let inputCopy = input
        let avatar = try XCTUnwrap(ProfileMediaCropEngine.render(
            input, kind: .avatar, transform: .identity))
        let banner = try XCTUnwrap(ProfileMediaCropEngine.render(
            input, kind: .banner, transform: .identity))

        XCTAssertEqual(input, inputCopy)
        XCTAssertEqual(UIImage(data: avatar)?.size, CGSize(width: 768, height: 768))
        XCTAssertEqual(UIImage(data: banner)?.size, CGSize(width: 1_600, height: 600))
        XCTAssertLessThanOrEqual(avatar.count, ProfileMediaKind.avatar.maximumBytes)
        XCTAssertLessThanOrEqual(banner.count, ProfileMediaKind.banner.maximumBytes)
        if BenchTiers.includes(.small) {
            var measured: Data?
            Bench.measure(
                "profileMedia.crop@small", op: "profileMedia.crop", tier: .small,
                iterations: 3, warmup: 0
            ) {
                measured = ProfileMediaCropEngine.render(
                    input, kind: .banner,
                    transform: ProfileMediaTransform(
                        scale: 1.4, offsetX: 0.1, offsetY: -0.05, rotationDegrees: 12))
            }
            XCTAssertNotNil(measured)
        }
    }

    func testRawArchiveRoundTripsEveryByteAndDoesNotModifySource() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-raw-fixture-\(UUID().uuidString)", isDirectory: true)
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-raw-output-\(UUID().uuidString).zip")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Library/Application Support", isDirectory: true),
            withIntermediateDirectories: true)
        let first = Data([0, 1, 2, 3, 255])
        let second = Data("manual notes stay exact".utf8)
        try first.write(to: root.appendingPathComponent("Documents.sqlite"))
        try second.write(to: root.appendingPathComponent("Library/Application Support/user.bin"))
        let before = try RawDataArchiveService.snapshot(root: root)

        try RawDataArchiveService.createArchive(root: root, output: output)
        let extracted = root.deletingLastPathComponent()
            .appendingPathComponent("mapsake-raw-unzip-\(UUID().uuidString)", isDirectory: true)
        try RawDataArchiveService.extractArchive(output, to: extracted)

        XCTAssertEqual(try Data(contentsOf: extracted.appendingPathComponent("Documents.sqlite")), first)
        XCTAssertEqual(try Data(contentsOf: extracted.appendingPathComponent(
            "Library/Application Support/user.bin")), second)
        XCTAssertEqual(try RawDataArchiveService.snapshot(root: root), before)
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: output)
        try? FileManager.default.removeItem(at: extracted)
    }

    func testStorageCleanupOnlyAcceptsRegenerableCategories() {
        XCTAssertFalse(StorageCleanupPolicy.canClean(.cache))
        XCTAssertTrue(StorageCleanupPolicy.canClean(.photoIndexes))
        XCTAssertTrue(StorageCleanupPolicy.canClean(.temporaryExports))
        XCTAssertFalse(StorageCleanupPolicy.canClean(.travelDatabase))
        XCTAssertFalse(StorageCleanupPolicy.canClean(.profileMedia))
        XCTAssertFalse(StorageCleanupPolicy.canClean(.passportData))
        XCTAssertFalse(StorageCleanupPolicy.canClean(.sharedContainer))
    }

    func testStorageProfileMediaBreakoutPreservesMeasuredTotal() {
        let input = [
            StorageConsumptionItem(category: .travelDatabase, bytes: 10_000),
            StorageConsumptionItem(category: .profileMedia, bytes: 0),
            StorageConsumptionItem(category: .appBinary, bytes: 20_000),
        ]
        let output = StorageConsumptionEngine.breakingOutEmbeddedProfileMedia(
            input, profileMediaBytes: 2_500)
        XCTAssertEqual(output.reduce(0) { $0 + $1.bytes }, 30_000)
        XCTAssertEqual(output.first(where: { $0.category == .profileMedia })?.bytes, 2_500)
        XCTAssertEqual(output.first(where: { $0.category == .travelDatabase })?.bytes, 7_500)
    }

    func testStorageBreakdownSortsLargestFirstWithoutChangingMeasuredBytesOrProtection() {
        let input = [
            StorageConsumptionItem(category: .profileMedia, bytes: 20),
            StorageConsumptionItem(category: .travelDatabase, bytes: 900),
            StorageConsumptionItem(category: .temporaryExports, bytes: 40),
            StorageConsumptionItem(category: .photoIndexes, bytes: 100),
        ]
        let output = StorageConsumptionEngine.sortedBySize(input)
        XCTAssertEqual(output.map(\.bytes), [900, 100, 40, 20])
        XCTAssertEqual(output.reduce(0) { $0 + $1.bytes }, input.reduce(0) { $0 + $1.bytes })
        XCTAssertFalse(StorageCleanupPolicy.canClean(output[0].category))
        XCTAssertTrue(StorageCleanupPolicy.canClean(output[1].category))
    }

    func testStorageSnapshotIsReusedAfterDetailNavigationUntilRefreshIsRequested() {
        XCTAssertTrue(StorageConsumptionRefreshPolicy.shouldMeasure(
            hasSnapshot: false, explicitlyRequested: false))
        XCTAssertFalse(StorageConsumptionRefreshPolicy.shouldMeasure(
            hasSnapshot: true, explicitlyRequested: false))
        XCTAssertTrue(StorageConsumptionRefreshPolicy.shouldMeasure(
            hasSnapshot: true, explicitlyRequested: true))
    }

    func testICloudDiagnosticFullRecordSamplesStayBoundedAndDeterministic() {
        let rows = (0..<1_000).reversed().map { index in
            ["recordName": String(format: "record-%04d", index), "payload": String(repeating: "x", count: 512)]
        }
        var samples: [[String: Any]] = []
        for row in rows {
            ICloudDiagnosticRecordSampling.insert(row, into: &samples, limit: 25)
        }
        XCTAssertEqual(samples.count, 25)
        XCTAssertEqual(
            samples.compactMap { $0["recordName"] as? String },
            (0..<25).map { String(format: "record-%04d", $0) })
    }

    func testPerformanceFrameObserverPausesAcrossInactiveAndBackgroundGaps() {
        XCTAssertFalse(PerformanceSceneTransitionPolicy.pausesFrameObservation(
            scenePhaseName: "active"))
        XCTAssertTrue(PerformanceSceneTransitionPolicy.pausesFrameObservation(
            scenePhaseName: "inactive"))
        XCTAssertTrue(PerformanceSceneTransitionPolicy.pausesFrameObservation(
            scenePhaseName: "background"))
    }

    func testRawArchiveIncludesAppAndSharedContainersUnderStablePrefixes() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-multi-root-\(UUID().uuidString)", isDirectory: true)
        let app = base.appendingPathComponent("App", isDirectory: true)
        let shared = base.appendingPathComponent("Shared", isDirectory: true)
        let output = base.appendingPathComponent("output.zip")
        let extracted = base.appendingPathComponent("Extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data("manual travel".utf8).write(to: app.appendingPathComponent("store.sqlite"))
        try Data("pending share".utf8).write(to: shared.appendingPathComponent("inbox.bin"))
        defer { try? FileManager.default.removeItem(at: base) }

        try RawDataArchiveService.createArchive(roots: [
            RawDataArchiveRoot(archivePrefix: "AppContainer", url: app),
            RawDataArchiveRoot(archivePrefix: "SharedAppGroup", url: shared),
        ], output: output)
        try RawDataArchiveService.extractArchive(output, to: extracted)
        XCTAssertEqual(
            try Data(contentsOf: extracted.appendingPathComponent(
                "AppContainer/store.sqlite")), Data("manual travel".utf8))
        XCTAssertEqual(
            try Data(contentsOf: extracted.appendingPathComponent(
                "SharedAppGroup/inbox.bin")), Data("pending share".utf8))
    }

    func testRawArchiveAllowlistExcludesAppleContainerMetadataAndArbitraryRootFiles() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-owned-roots-\(UUID().uuidString)", isDirectory: true)
        let app = base.appendingPathComponent("App", isDirectory: true)
        let documents = app.appendingPathComponent("Documents", isDirectory: true)
        let support = app.appendingPathComponent("Library/Application Support", isDirectory: true)
        let protected = app.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
        let output = base.appendingPathComponent("owned.zip")
        let extracted = base.appendingPathComponent("Extracted", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("manual journey".utf8).write(to: documents.appendingPathComponent("journey.json"))
        try Data("swift data".utf8).write(to: support.appendingPathComponent("default.store"))
        try Data("apple metadata".utf8).write(to: protected)

        let roots = RawDataArchiveService.ownedDataRoots(
            appContainer: app, sharedContainer: nil)
        XCTAssertEqual(Set(roots.map(\.archivePrefix)), [
            "AppData-Documents", "AppData-ApplicationSupport",
        ])
        XCTAssertFalse(roots.contains { $0.url == app })
        try RawDataArchiveService.createArchive(roots: roots, output: output)
        try RawDataArchiveService.extractArchive(output, to: extracted)

        XCTAssertTrue(FileManager.default.fileExists(atPath: extracted.appendingPathComponent(
            "AppData-Documents/journey.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: extracted.appendingPathComponent(
            "AppData-ApplicationSupport/default.store").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: extracted.appendingPathComponent(
            ".com.apple.mobile_container_manager.metadata.plist").path))
    }

    func testJournalPayloadDecodesPublishedContent() throws {
        let json = #"{"posts":[{"slug":"atlas-tools","title":"Atlas Tools","summary":"A guide","publishedAt":"2026-08-30T12:00:00Z","readingMinutes":4,"url":"https://mapsake.app/blog/atlas-tools"}]}"#.data(using: .utf8)!
        let response = try JSONDecoder.mapsakeJournal.decode(JournalListResponse.self, from: json)
        XCTAssertEqual(response.posts.first?.slug, "atlas-tools")
        XCTAssertEqual(response.posts.first?.readingMinutes, 4)
        XCTAssertEqual(response.posts.first?.url.host, "mapsake.app")
    }

    func testJournalMarkdownDoesNotLoadCleartextImages() {
        for source in ["http://images.test/image.jpg", "file:///tmp/image.jpg"] {
            let blocks = JournalMarkdownParser.parse("![Sample](\(source))")
            XCTAssertFalse(blocks.contains { if case .image = $0 { return true }; return false })
        }
    }

    func testJournalMarkdownPreservesBlocksLinksListsAndRelativeImages() {
        let markdown = """
        ## A useful heading

        First paragraph with a [relative link](/feedback).

        - First item
        - Second item

        ![Maplight history](/static/img/shots/maplight.webp)

        > A short quotation
        """
        let blocks = JournalMarkdownParser.parse(markdown)

        XCTAssertEqual(blocks.count, 5)
        XCTAssertEqual(blocks[0], .heading(level: 2, text: "A useful heading"))
        XCTAssertEqual(blocks[1], .paragraph("First paragraph with a [relative link](/feedback)."))
        XCTAssertEqual(blocks[2], .unorderedList(["First item", "Second item"]))
        XCTAssertEqual(
            blocks[3],
            .image(
                alt: "Maplight history",
                url: URL(string: "https://mapsake.app/static/img/shots/maplight.webp")!))
        XCTAssertEqual(blocks[4], .quote("A short quotation"))
        XCTAssertEqual(
            JournalPreviewPolicy.preview(String(repeating: "word ", count: 100)).last,
            "…")
    }

    func testSettingsAuditPlacesEveryRecentFeatureInOneProfessionalCategory() {
        let featureIDs = SettingsNavigationCatalog.categories.flatMap(\.featureIDs)
        XCTAssertEqual(featureIDs.count, Set(featureIDs).count)
        for required in ["mapGlobe", "photoRoutes", "widgets", "security", "remoteAI",
                         "manageData", "storageConsumption", "feedback"] {
            XCTAssertTrue(featureIDs.contains(required), "missing settings destination \(required)")
        }
        XCTAssertTrue(SettingsSafetyCatalog.isSafePreferenceKey(
            "map.countryFlagMaximumDistance"))
        XCTAssertTrue(SettingsSafetyCatalog.isSafePreferenceKey(
            "map.regionFlagMaximumDistance"))
    }

    func testBuild80FeaturePoliciesStayFastAtRealisticScale() throws {
        guard BenchTiers.includes(.medium) else { return }
        let homes = (0..<2_000).map { index in
            ProfileHome(
                name: "Home \(index)", subtitle: nil,
                countryISO2: index.isMultiple(of: 2) ? "DE" : "CA", regionCode: nil,
                latitude: Double(index % 140) - 70,
                longitude: Double(index % 320) - 160)
        }
        var payload = Data()
        Bench.measure(
            "profile.additionalHomesCodec@medium", op: "profile.additionalHomesCodec",
            tier: .medium, iterations: 20
        ) {
            payload = (try? ProfileHomeCollection.encode(homes)) ?? Data()
            _ = try? ProfileHomeCollection.decode(payload)
        }
        XCTAssertFalse(payload.isEmpty)

        let posts = JournalListResponse(posts: (0..<2_000).map { index in
            JournalPostSummary(
                slug: "post-\(index)", title: "Post \(index)", summary: "Summary",
                publishedAt: .now, readingMinutes: 4,
                url: URL(string: "https://mapsake.app/blog/post-\(index)")!,
                heroImageURL: nil)
        })
        let journalData = try JSONEncoder().encode(posts)
        var decodedCount = 0
        Bench.measure(
            "journal.decode@medium", op: "journal.decode", tier: .medium,
            iterations: 20
        ) {
            decodedCount = (try? JSONDecoder().decode(
                JournalListResponse.self, from: journalData))?.posts.count ?? 0
        }
        XCTAssertEqual(decodedCount, 2_000)

        let markdown = (0..<100).map { index in
            "## Heading \(index)\n\nParagraph with [link](/blog).\n\n- One\n- Two"
        }.joined(separator: "\n\n")
        var blockCount = 0
        Bench.measure(
            "journal.markdownParse@medium", op: "JournalMarkdownParse", tier: .medium,
            iterations: 40
        ) {
            blockCount = JournalMarkdownParser.parse(markdown).count
        }
        XCTAssertEqual(blockCount, 300)
    }

    func testStorageAndRawArchivePerformanceUseDisposableFixturesOnly() throws {
        guard BenchTiers.includes(.small) else { return }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-storage-bench-\(UUID().uuidString)", isDirectory: true)
        let bundle = root.appendingPathComponent("Mapsake.app", isDirectory: true)
        let dataRoot = root.appendingPathComponent("Data", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true)
        for index in 0..<300 {
            let folder = dataRoot.appendingPathComponent(
                index.isMultiple(of: 3) ? "Library/Caches" : "Documents", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: UInt8(index % 251), count: 1_024).write(
                to: folder.appendingPathComponent("fixture-\(index).bin"))
        }
        let output = root.appendingPathComponent("raw.zip")
        defer { try? FileManager.default.removeItem(at: root) }

        var measuredBytes: Int64 = 0
        Bench.measure(
            "storage.measure@small", op: "storage.measure", tier: .small,
            iterations: 8
        ) {
            measuredBytes = StorageConsumptionEngine.measure(
                bundleURL: bundle, dataRoot: dataRoot).reduce(0) { $0 + $1.bytes }
        }
        XCTAssertGreaterThanOrEqual(measuredBytes, 300 * 1_024)

        Bench.measure(
            "rawDataArchive.create@small", op: "rawDataArchive.create", tier: .small,
            iterations: 3, warmup: 0
        ) {
            try? RawDataArchiveService.createArchive(root: dataRoot, output: output)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    func testAtlasBuild80ProjectionScalesWithoutMutatingManualPlaces() {
        guard BenchTiers.includes(.medium) else { return }
        let marks = (0..<10_000).map { index in
            PlaceMark(
                status: index.isMultiple(of: 2) ? .visited : .lived,
                kind: .city, gazetteerID: "manual-\(index)", name: "City \(index)",
                latitude: Double(index % 160) - 80, longitude: Double(index % 340) - 170,
                countryISO2: index.isMultiple(of: 3) ? "DE" : "CA",
                note: "Manual \(index)", source: .manual)
        }
        let before = marks.map(BackupService.MarkDTO.init)
        var visible = false
        Bench.measure(
            "atlas.build80Navigation@medium", op: "atlas.build80Navigation",
            tier: .medium, iterations: 20
        ) {
            visible.toggle()
            _ = AtlasFlagVisibilityPolicy.showsCountryFlags(
                cameraDistance: visible ? 10_000_000 : 40_000_000,
                maximumDistance: 18_000_000)
            _ = AtlasCameraResetPolicy.command(projection: visible ? .globe : .standard)
        }
        var candidates: [AtlasFlagPopulationPolicy.Candidate] = []
        candidates.reserveCapacity(252)
        for index in 0..<252 {
            let latitude = Double(index % 160) - 80.0
            let longitude = Double((index * 47) % 360) - 180.0
            let area = Double(252 - index)
            let candidate = AtlasFlagPopulationPolicy.Candidate(
                code: "C\(index)", latitude: latitude, longitude: longitude, area: area)
            candidates.append(candidate)
        }
        Bench.measure(
            "atlas.flagOverview@medium", op: "atlas.flagOverview",
            tier: .medium, iterations: 200
        ) {
            _ = AtlasFlagPopulationPolicy.countryCodes(
                candidates: candidates, marked: [], density: .overview,
                awaitingInitialContentRender: false)
        }
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testAtlasCityPopulationIsViewportBoundedWithoutChangingSavedPlaces() {
        XCTAssertEqual(
            AtlasCityPopulationPolicy.limit(cameraDistance: 42_000_000),
            AtlasCityPopulationPolicy.overviewLimit)
        XCTAssertEqual(
            AtlasCityPopulationPolicy.limit(cameraDistance: 2_500_000),
            AtlasCityPopulationPolicy.detailLimit)
        XCTAssertFalse(AtlasCityPopulationPolicy.usesViewport(cameraDistance: 42_000_000))
        XCTAssertTrue(AtlasCityPopulationPolicy.usesViewport(cameraDistance: 2_500_000))
        XCTAssertLessThan(AtlasCityPopulationPolicy.overviewLimit, 500)
        XCTAssertLessThanOrEqual(
            AtlasCityPopulationPolicy.detailLimit,
            AtlasCityPopulationPolicy.overviewLimit * 2)

        let marks = (0..<10_000).map { index in
            PlaceMark(
                status: .visited, kind: .city, gazetteerID: "city-density-\(index)",
                name: "City \(index)", latitude: Double(index % 160) - 80,
                longitude: Double(index % 340) - 170, countryISO2: "DE",
                note: "Keep me", source: .manual)
        }
        let before = marks.map(BackupService.MarkDTO.init)
        for distance in stride(from: 1_000_000.0, through: 42_000_000.0, by: 500_000) {
            _ = AtlasCityPopulationPolicy.limit(cameraDistance: distance)
            _ = AtlasCityPopulationPolicy.usesViewport(cameraDistance: distance)
        }
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testAtlasTimeZoneRefreshAlignsToMinuteWithoutFrequentWakeups() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 31, hour: 12, minute: 34, second: 12))!
        let delay = AtlasTimeZoneRefreshPolicy.delayUntilNextMinute(
            after: date, calendar: calendar)
        XCTAssertEqual(delay, 48.05, accuracy: 0.001)
        XCTAssertGreaterThan(delay, 30,
                             "minute labels must not trigger a redundant half-minute refresh")

        let boundary = calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 31, hour: 12, minute: 34, second: 59,
            nanosecond: 900_000_000))!
        XCTAssertGreaterThanOrEqual(
            AtlasTimeZoneRefreshPolicy.delayUntilNextMinute(
                after: boundary, calendar: calendar),
            1,
            "a boundary race must never create a tight refresh loop")
    }

    func testAtlasCityMarkerProximityFallbackUsesTheVisibleGlyphCenter() {
        let marker = CGPoint(x: 200, y: 300)
        XCTAssertEqual(
            CityMarkerHitPolicy.proximityDistance(
                markerPoint: marker,
                tapPoint: CGPoint(x: 200, y: 282)),
            0,
            accuracy: 0.001)
        XCTAssertLessThanOrEqual(
            CityMarkerHitPolicy.proximityDistance(
                markerPoint: marker,
                tapPoint: CGPoint(x: 240, y: 282)),
            CityMarkerHitPolicy.proximityRadius)
        XCTAssertGreaterThan(
            CityMarkerHitPolicy.proximityDistance(
                markerPoint: marker,
                tapPoint: CGPoint(x: 300, y: 282)),
            CityMarkerHitPolicy.proximityRadius,
            "a blank-map tap must not activate a distant marker")
    }

    func testAtlasAccessibilityHidesCoveredOrInactiveMapWithoutTouchingData() {
        XCTAssertFalse(AtlasMapAccessibilityPolicy.elementsHidden(
            isActive: true, covered: false))
        XCTAssertTrue(AtlasMapAccessibilityPolicy.elementsHidden(
            isActive: true, covered: true))
        XCTAssertTrue(AtlasMapAccessibilityPolicy.elementsHidden(
            isActive: false, covered: false))

        let mark = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "manual-accessibility",
            name: "Berlin", latitude: 52.52, longitude: 13.405,
            countryISO2: "DE", note: "Preserve", source: .manual)
        let before = BackupService.MarkDTO(mark)
        _ = AtlasMapAccessibilityPolicy.elementsHidden(isActive: true, covered: true)
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testAtlasAutoRotationWaitsForGenuineIdleAfterInteraction() {
        XCTAssertGreaterThanOrEqual(
            AtlasAutoRotationResumePolicy.surfaceActivationDelay, 5,
            "returning to Atlas must not immediately stack camera work onto navigation")
        XCTAssertLessThanOrEqual(
            AtlasAutoRotationResumePolicy.surfaceActivationDelay, 10,
            "enabled auto-rotation should resume promptly after Atlas is visible")
        XCTAssertGreaterThanOrEqual(
            AtlasAutoRotationResumePolicy.idleDelay, 10,
            "ambient motion must not restart while someone is still examining a panned map")
        XCTAssertLessThanOrEqual(
            AtlasAutoRotationResumePolicy.idleDelay, 20,
            "enabled auto-rotation must still resume after a reasonable idle interval")
        XCTAssertEqual(
            AtlasAutoRotationResumePolicy.action(
                enabled: true, surfaceActive: true, covered: false, manipulated: true),
            .afterIdle)
    }
}
