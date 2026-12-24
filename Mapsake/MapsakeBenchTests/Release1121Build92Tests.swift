import XCTest
import UIKit
import SwiftData
@testable import Mapsake

@MainActor
final class Release1121Build92Tests: XCTestCase {
    func testIdenticalAchievementRefreshDoesNotRewriteOrNotifyCompanions() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic preferences are Simulator-only")
        let defaults = UserDefaults.standard
        let key = "achievement.explorer.snapshot.v1"
        let saved = defaults.data(forKey: key)
        let baseline = defaults.object(forKey: "achievement.explorer40.baselined")
        defer {
            AchievementExplorerSnapshotStore.reset()
            if let saved {
                if let snapshot = try? JSONDecoder().decode(AchievementExplorerSnapshot.self, from: saved) {
                    AchievementExplorerSnapshotStore.save(snapshot)
                }
                defaults.set(saved, forKey: key)
            }
            if let baseline { defaults.set(baseline, forKey: "achievement.explorer40.baselined") }
        }
        let metrics = ["explorer-polar": AchievementExplorerMetric(
            progress: 1, reachedAt: Date(timeIntervalSince1970: 100))]
        let first = AchievementExplorerSnapshot(version: 1, metrics: metrics,
                                                calculatedAt: Date(timeIntervalSince1970: 200))
        AchievementExplorerSnapshotStore.save(first)
        let originalBytes = defaults.data(forKey: key)
        let noNotification = expectation(description: "Unchanged metrics must not trigger exports")
        noNotification.isInverted = true
        let observer = NotificationCenter.default.addObserver(
            forName: .achievementDiscoveryDidChange, object: nil, queue: nil
        ) { _ in noNotification.fulfill() }
        AchievementExplorerSnapshotStore.save(.init(version: 1, metrics: metrics,
            calculatedAt: Date(timeIntervalSince1970: 300)))
        NotificationCenter.default.removeObserver(observer)
        XCTAssertEqual(defaults.data(forKey: key), originalBytes)
        XCTAssertEqual(AchievementExplorerSnapshotStore.load()?.calculatedAt, first.calculatedAt)
        wait(for: [noNotification], timeout: 0.01)
        var changed = metrics
        changed["explorer-polar"]?.reachedAt = Date(timeIntervalSince1970: 50)
        AchievementExplorerSnapshotStore.save(.init(version: 1, metrics: changed,
            calculatedAt: Date(timeIntervalSince1970: 400)))
        XCTAssertEqual(AchievementExplorerSnapshotStore.load()?.metrics, changed,
                       "Unlock dates as well as progress are meaningful changes")
    }

    func testRevisionMemoSharesPendingWorkAndRejectsSupersededResults() async {
        let memo = RevisionTaskMemo<Int, Int>()
        let latch = PreviewTestLatch()
        var starts = 0
        let first = Task { await memo.value(for: 1) {
            starts += 1
            return Task { await latch.wait(); return 10 }
        } }
        while starts == 0 { await Task.yield() }
        var joined = false
        let second = Task {
            joined = true
            return await memo.value(for: 1) {
            starts += 1
            return Task { 99 }
        } }
        while !joined { await Task.yield() }
        let replacement = await memo.value(for: 2) { starts += 1; return Task { 20 } }
        XCTAssertEqual(replacement, 20)
        await latch.release()
        let obsolete = await first.value
        let duplicate = await second.value
        XCTAssertNil(obsolete)
        XCTAssertNil(duplicate)
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(memo.cachedValue(for: 2), 20)
        XCTAssertNil(memo.cachedValue(for: 1))
        memo.invalidate()
        XCTAssertNil(memo.cachedValue(for: 2))
        let rebuilt = await memo.value(for: 2) { starts += 1; return Task { 21 } }
        XCTAssertEqual(rebuilt, 21)
        XCTAssertEqual(starts, 3)
    }

    func testPrivacyInvalidationRejectsSameKeyInFlightAfterReset() async {
        let memo = RevisionTaskMemo<Int, Int>()
        let latch = PreviewTestLatch()
        var started = false
        let previous = Task { await memo.value(for: 1) {
            started = true
            return Task { await latch.wait(); return 10 }
        } }
        while !started { await Task.yield() }
        memo.invalidate()
        let fresh = await memo.value(for: 1) { Task { 20 } }
        XCTAssertEqual(fresh, 20)
        await latch.release()
        let stale = await previous.value
        XCTAssertNil(stale, "A privacy/reset epoch must reject even a matching old key")
        XCTAssertEqual(memo.cachedValue(for: 1), 20)
    }

    func testPreviewIdentityIncludesSameCountReplacementLayoutAndPrivacy() {
        let thread = ConstellationThread(id: "same-id", placeKeys: ["a", "b"], family: .visualEcho,
            whyChips: [], pairs: [], score: 1, discoveredAt: .distantPast)
        let firstImage = UIImage(), replacement = UIImage()
        let layout = ["a": ConstellationPoint(x: 0, y: 0, z: 0)]
        func key(image: UIImage, photos: Int = 1,
                 positions: [String: ConstellationPoint]? = nil) -> ConstellationPreviewKey {
            .init(threads: [thread], layout: positions ?? layout, images: ["a": image], photos: photos)
        }
        XCTAssertEqual(key(image: firstImage), key(image: firstImage))
        XCTAssertNotEqual(key(image: firstImage), key(image: replacement))
        XCTAssertNotEqual(key(image: firstImage), key(image: firstImage, photos: 2))
        XCTAssertNotEqual(key(image: firstImage), key(image: firstImage,
            positions: ["a": .init(x: 1, y: 0, z: 0)]))
        XCTAssertNotEqual(key(image: firstImage), .init(threads: [], layout: layout,
            images: ["a": firstImage], photos: 1))
    }

    func testWarmAchievementRevisitsPreserveMetricsAndManualDataAtAllScales() async {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .stress ? 82_000 : tier == .medium ? 44_060 : 1_000
            let points = (0..<count).map { index in
                AchievementEvidencePoint(latitude: Double(index % 140) - 70,
                    longitude: Double(index % 350) - 175, countryISO2: nil,
                    regionCode: nil, cityID: nil, date: Date(timeIntervalSince1970: Double(index) * 3600),
                    altitudeMeters: nil, isPhoto: true)
            }
            let input = AchievementExplorerInput(countries: ["DE"], countryDates: [:], points: points)
            let mark = PlaceMark(status: .lived, kind: .city, gazetteerID: "manual-home",
                name: "Home", countryISO2: "DE", note: "Preserve my note", source: .manual)
            let before = BackupService.MarkDTO(mark)
            let preferences = UserDefaults.standard.dictionaryRepresentation() as NSDictionary
            let memo = RevisionTaskMemo<Int, AchievementExplorerSnapshot>()
            var starts = 0
            let expected = await memo.value(for: 1) {
                starts += 1
                return Task.detached { AchievementExplorerEngine.evaluate(input) }
            }
            for _ in 0..<10 {
                let actual = await memo.value(for: 1) {
                    starts += 1
                    return Task.detached { AchievementExplorerEngine.evaluate(input) }
                }
                XCTAssertEqual(actual?.metrics, expected?.metrics)
                XCTAssertEqual(actual?.calculatedAt, expected?.calculatedAt)
            }
            var hits = 0
            Bench.measure("achievements.warmRevisits@\(tier.rawValue)",
                op: "achievements.warmRevisits", tier: tier, iterations: 8, warmup: 1) {
                hits = 0
                for _ in 0..<1_000 {
                    if memo.cachedValue(for: 1) != nil { hits += 1 }
                }
            }
            XCTAssertEqual(hits, 1_000, "Measure cache work, not XCTest's value formatting")
            XCTAssertEqual(starts, 1)
            XCTAssertEqual(BackupService.MarkDTO(mark), before)
            XCTAssertEqual(UserDefaults.standard.dictionaryRepresentation() as NSDictionary, preferences)
            XCTAssertEqual(input.points.count, count)
            XCTAssertEqual(input.points.last?.date, points.last?.date)
        }
    }

    func testPreviewMemoRetainsOnlyOneRasterAndReleasesItOnMemoryWarning() async {
        guard BenchTiers.includes(.medium) else { return }
        let memo = RevisionTaskMemo<Int, UIImage>()
        weak var released: UIImage?
        var starts = 0
        for revision in 0..<3 {
            let result = await memo.value(for: revision) {
                starts += 1
                return Task { UIImage() }
            }
            if revision == 0 { released = result }
            if revision > 0 { XCTAssertNil(released) }
        }
        var hits = 0
        Bench.measure("passport.previewWarmRevisits@medium", op: "passport.previewWarmRevisits",
                      tier: .medium, iterations: 8, warmup: 1) {
            hits = 0
            for _ in 0..<10_000 {
                if memo.cachedValue(for: 2) != nil { hits += 1 }
            }
        }
        XCTAssertEqual(hits, 10_000)
        XCTAssertEqual(starts, 3)
        weak var final = memo.cachedValue(for: 2)
        memo.invalidate()
        XCTAssertNil(final)
    }

    func testProductionRefreshIdentityTracksEditsAndNeverUsesCountsAlone() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repository.appendingPathComponent("Mapsake/Features/Record/Achievements.swift")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "Simulator source contract")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("marksRevision: marks.revision"))
        XCTAssertTrue(source.contains("photos: PhotoMetadataStore.projectionFingerprint"))
        XCTAssertTrue(source.contains("reset: AchievementExplorerSnapshotStore.resetRevision"))
        XCTAssertTrue(source.contains("guard key == explorerSourceKey(marks) else { continue }"))
        XCTAssertFalse(source.contains("explorerRefreshPending = true"))
        XCTAssertTrue(source.contains(".task(id: marks.revision)"))
    }

    func testActualAchievementRefreshReusesThenInvalidatesAfterSameCountManualEdit() async throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Snapshot writes are Simulator-only")
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = Profile(displayName: "Synthetic performance fixture")
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "DE",
            name: "Germany", countryISO2: "DE", startDate: .distantPast,
            note: "Keep this manual note", source: .manual)
        context.insert(profile)
        context.insert(mark)
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain((container, controller))
        let before = BackupService.MarkDTO(mark)
        let startCount = BenchProbe.shared.achievementRefreshCount
        await Achievements.refreshExplorerDiscovery(controller)
        let first = AchievementExplorerSnapshotStore.load()
        await Achievements.refreshExplorerDiscovery(controller)
        XCTAssertEqual(BenchProbe.shared.achievementRefreshCount, startCount + 1)
        XCTAssertEqual(AchievementExplorerSnapshotStore.load()?.calculatedAt, first?.calculatedAt)
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
        // Same number of places: an explicitly changed historical date must refresh evidence.
        mark.startDate = Date(timeIntervalSince1970: 1_000_000)
        try context.save()
        controller.reload()
        let edited = BackupService.MarkDTO(mark)
        await Achievements.refreshExplorerDiscovery(controller)
        XCTAssertEqual(BenchProbe.shared.achievementRefreshCount, startCount + 2)
        XCTAssertEqual(BackupService.MarkDTO(mark), edited)
        XCTAssertEqual(controller.markCount, 1)
        XCTAssertEqual(mark.note, "Keep this manual note")
    }

    func testPassportDoesNotDiscardUnchangedRasterOnEveryTabSwitch() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repository.appendingPathComponent("Mapsake/Features/Passport/PassportView.swift")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "Simulator source contract")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(source.contains("if !active { constellationSnapshot = nil }"),
                       "Ordinary navigation must not discard the reusable preview")
    }
}

private actor PreviewTestLatch {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        released = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }
}
