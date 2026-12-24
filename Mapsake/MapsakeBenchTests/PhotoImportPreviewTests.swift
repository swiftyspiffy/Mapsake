import XCTest
import SwiftUI
import SceneKit
@testable import Mapsake

@MainActor
final class PhotoImportPreviewTests: XCTestCase {
    // Match the shipping app's process-lifetime environment owner. Each import/model/globe
    // still gets created and destroyed; an artificial short-lived AppState is not this journey.
    private static let presentationState = AppState()
    override func setUpWithError() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Import preview tests require a disposable app container")
    }
    private func photo(_ lat: Double, _ lon: Double, screenshot: Bool = false) -> PhotoMeta {
        PhotoMeta(lat: lat, lon: lon, date: nil, device: nil, altitude: nil,
                  speed: nil, screenshot: screenshot, edited: false)
    }

    func testCountriesArriveInSeparateBatchesBeforeTheImportFinishes() async {
        let preview = PhotoImportCountryPreview()
        let first = await preview.consume(["paris": photo(48.8566, 2.3522)])
        XCTAssertEqual(first, ["FR"])
        let second = await preview.consume(["tokyo": photo(35.6762, 139.6503)])
        XCTAssertEqual(second, ["JP"])
        let repeated = await preview.consume(["paris-again": photo(48.8566, 2.3522)])
        XCTAssertTrue(repeated.isEmpty)
    }

    func testResumedPhotosRevealOnceAndANewScanHasIndependentState() async {
        let checkpoint = ["sf": photo(37.7749, -122.4194), "paris": photo(48.8566, 2.3522)]
        let resumed = PhotoImportCountryPreview()
        let recovered = await resumed.consume(checkpoint)
        XCTAssertEqual(Set(recovered), ["FR", "US"])
        let replay = await resumed.consume(checkpoint)
        XCTAssertTrue(replay.isEmpty)
        let fresh = await PhotoImportCountryPreview().consume(checkpoint)
        XCTAssertEqual(Set(fresh), ["FR", "US"])
    }

    func testPreviewRespectsPhotoFiltersAndExcludedCountries() async {
        let savedScreenshots = RecordSettings.excludeScreenshots
        let savedBlacklist = RecordSettings.blacklist
        RecordSettings.excludeScreenshots = true
        RecordSettings.addToBlacklist(.country, id: "JP", name: "Japan")
        defer {
            RecordSettings.excludeScreenshots = savedScreenshots
            RecordSettings.blacklist = savedBlacklist
        }
        let result = await PhotoImportCountryPreview().consume([
            "excluded": photo(35.6762, 139.6503),
            "screenshot": photo(48.8566, 2.3522, screenshot: true),
            "allowed": photo(37.7749, -122.4194)
        ])
        XCTAssertEqual(result, ["US"])
    }

    func testMicrostateAndSurroundingCountryRemainDistinctAcrossBatches() async {
        let preview = PhotoImportCountryPreview()
        let rome = await preview.consume(["rome": photo(41.8902, 12.4922)])
        let vatican = await preview.consume(["vatican": photo(41.90268, 12.45414)])
        XCTAssertEqual(rome, ["IT"])
        XCTAssertEqual(vatican, ["VA"])
    }

    func testCancelledPreviewDoesNotReportDiscoveries() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await PhotoImportCountryPreview().consume(["paris": photo(48.8566, 2.3522)])
        }
        let result = await task.value
        XCTAssertTrue(result.isEmpty)
    }

    func testPreviewOnlyChangesTheActivePhotoImportPresentation() {
        let model = ImportModel(source: .photos)
        model.phase = .importing
        model.progress = 0.25
        model.scanProcessed = 25
        model.scanTotal = 100
        model.showPhotoCountryPreview(["US"])
        model.showPhotoCountryPreview(["US", "FR"])
        XCTAssertEqual(model.detectedCountries, ["US", "FR"])
        XCTAssertTrue(model.countryVisits.isEmpty, "Preview must not create reviewed or committed visits")
        XCTAssertEqual(model.progress, 0.25)
        XCTAssertEqual(model.phase, .importing)
        model.phase = .review
        model.showPhotoCountryPreview(["JP"])
        XCTAssertEqual(model.detectedCountries, ["US", "FR"], "Late results cannot alter review")
    }

    func testCompletedGlobeBatchesAreVisibleWithoutAllowingStaleOrRegressingFills() {
        let coordinator = RealisticGlobeView.Coordinator()
        coordinator.requestedTheme = .satellite
        coordinator.requestedCountries = ["US", "FR", "JP"]
        XCTAssertTrue(coordinator.acceptsProgressiveRender(countries: ["US"], theme: .satellite))
        coordinator.appliedCountries = ["US", "FR"]
        XCTAssertFalse(coordinator.acceptsProgressiveRender(countries: ["US"], theme: .satellite))
        XCTAssertFalse(coordinator.acceptsProgressiveRender(countries: ["US", "FR"], theme: .cinematic))
        coordinator.requestedCountries = ["US"]
        XCTAssertFalse(coordinator.acceptsProgressiveRender(countries: ["US", "FR"], theme: .satellite))
        coordinator.requestedCountries = nil
        XCTAssertFalse(coordinator.acceptsProgressiveRender(countries: [], theme: .satellite))
    }

    func testImportScreenActuallyRendersCountriesWhileStillReadingInLightAndDark() async throws {
        let state = Self.presentationState
        let oldTheme = state.globeTheme
        state.globeTheme = .cinematic
        defer { state.globeTheme = oldTheme }
        for scheme in [ColorScheme.light, .dark] {
            let model = ImportModel(source: .photos)
            model.phase = .importing
            model.scanTotal = 1_000
            let view = ImportProgressView(model: model, onClose: {})
                .environment(state).environment(\.colorScheme, scheme)
            let host = UIHostingController(rootView: view)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let previousWindow = scene.keyWindow
            let window = UIWindow(windowScene: scene)
            window.frame = scene.screen.bounds
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.rootViewController = nil; previousWindow?.makeKey() }
            host.view.layoutIfNeeded()
            try await waitFor { self.sceneView(in: host.view) != nil }
            let globe = try XCTUnwrap(sceneView(in: host.view))
            defer { globe.isPlaying = false; globe.scene = nil }
            let material = try XCTUnwrap(globe.scene?.rootNode.childNode(withName: "globe", recursively: false)?.geometry?.firstMaterial)
            let preview = PhotoImportCountryPreview()
            for (index, entry) in [("US", photo(37.7749, -122.4194)), ("FR", photo(48.8566, 2.3522)), ("JP", photo(35.6762, 139.6503))].enumerated() {
                let countries = await preview.consume([entry.0: entry.1])
                model.scanProcessed = (index + 1) * 25
                model.progress = Double(model.scanProcessed) / Double(model.scanTotal)
                model.showPhotoCountryPreview(countries)
                // Texture keys now include color values so unchanged country sets can
                // be recolored. Verify the applied countries and import texture mode,
                // without hard-coding the private RGBA serialization.
                let expectedCountries = Set(model.detectedCountries)
                try await waitFor {
                    guard let signature = material.name,
                          signature.hasSuffix("|t:cinematic|import") else { return false }
                    let fills = signature.components(separatedBy: "|")[0]
                    let appliedCountries = Set(fills.split(separator: ";").compactMap {
                        $0.split(separator: ":", maxSplits: 1).first.map(String.init)
                    })
                    return appliedCountries == expectedCountries
                }
                let texture = try XCTUnwrap(material.emission.contents as? UIImage)
                XCTAssertEqual(texture.size.width, 2048)
                XCTAssertEqual(model.phase, .importing)
                XCTAssertLessThan(model.scanProcessed, model.scanTotal)
                let attachment = XCTAttachment(image: globe.snapshot())
                attachment.name = "import-\(scheme)-\(index + 1)-countries"
                attachment.lifetime = .keepAlways
                add(attachment)
                let screen = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                    host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                }
                let screenAttachment = XCTAttachment(image: screen)
                screenAttachment.name = "mapping-screen-\(scheme)-\(index + 1)-countries"
                screenAttachment.lifetime = .keepAlways
                add(screenAttachment)
            }
        }
    }

    func testSmallPreviewBatchesKeepCountryLookupWorkBounded() {
        guard BenchTiers.includes(.medium) else { return }
        let batch = Dictionary(uniqueKeysWithValues: (0..<25).map { ("photo-\($0)", photo(48.8566, 2.3522)) })
        var cells: [ImportEngine.GeoCell: (iso: String, region: String?)] = [:]
        var result: [ResolvedLocale] = []
        Bench.measure("import.countryPreview@medium", op: "import.countryPreview", tier: .medium,
                      iterations: 10, batch: 100) {
            result = ImportEngine.resolvePhotoRegions(PhotoMetadataStore.filteredPoints(batch), reusing: &cells, logResults: false)
        }
        XCTAssertEqual(Set(result.filter { $0.kind == .country }.map(\.countryISO2)), ["FR"])
        XCTAssertEqual(cells.count, 1)
    }

    private func sceneView(in view: UIView) -> SCNView? {
        if let scene = view as? SCNView { return scene }
        return view.subviews.lazy.compactMap { self.sceneView(in: $0) }.first
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(condition(), "Import globe must apply a real texture before reading completes")
    }
}
