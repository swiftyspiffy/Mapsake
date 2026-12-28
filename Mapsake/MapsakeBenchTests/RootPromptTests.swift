import XCTest
@testable import Mapsake

@MainActor
final class RootPromptTests: XCTestCase {
    private let checkpoint = ImportCheckpointManifest(
        kind: .photos, sourceIdentity: "sample", processed: 2, total: 10,
        nextPage: 1, downloadComplete: false, batchFiles: [], updatedAt: .now)

    func testResultAndRecoveryUseSeparatePresentations() {
        var prompts = RootPrompts()
        prompts.checkpoint = checkpoint
        prompts.result = InviteResult(title: "Result", message: "Sample")
        prompts.presentNext()
        XCTAssertEqual(prompts.presented?.title, "Result")
        XCTAssertFalse(prompts.isWaiting)
        prompts.presentNext()
        XCTAssertEqual(prompts.presented?.title, "Result")

        prompts.presented = nil
        XCTAssertTrue(prompts.isWaiting)
        prompts.presentNext()
        guard case .checkpoint(let shown) = prompts.presented else { return XCTFail("Missing recovery prompt") }
        XCTAssertEqual(shown, checkpoint)
        prompts.presented = nil
        XCTAssertFalse(prompts.isWaiting)
    }

    func testRecoveryActionTakesPrecedenceOverIncomingResult() {
        var prompts = RootPrompts()
        prompts.checkpoint = checkpoint
        prompts.presentNext()
        prompts.result = InviteResult(title: "Result", message: "Sample")
        prompts.presentNext()
        guard case .checkpoint(let shown) = prompts.presented else { return XCTFail("Recovery prompt replaced") }
        prompts.resume = (shown, true)
        XCTAssertFalse(prompts.isWaiting)
        prompts.presented = nil
        prompts.presentNext()
        XCTAssertNil(prompts.presented)
        XCTAssertEqual(prompts.resume?.checkpoint, checkpoint)
        prompts.resume = nil
        prompts.presentNext()
        XCTAssertEqual(prompts.presented?.title, "Result")
    }

    func testStartOverCannotClearNewerProgress() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ImportCheckpointRepository(directory: directory)
        repository.begin(kind: .photos, sourceIdentity: "sample")
        let original = try XCTUnwrap(repository.pending)
        repository.update(processed: 2, total: 10)
        XCTAssertFalse(repository.clear(ifMatching: original))
        let newer = try XCTUnwrap(repository.pending)
        XCTAssertEqual(newer.processed, 2)
        XCTAssertTrue(repository.clear(ifMatching: newer))
        XCTAssertNil(repository.pending)
    }
}
