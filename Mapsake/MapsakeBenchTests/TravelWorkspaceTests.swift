import XCTest
@testable import Mapsake

@MainActor
final class TravelWorkspaceTests: XCTestCase {
    func testKMLContainsOnlySafeNamesAndValidPoints() {
        let mark = PlaceMark(status: .lived, kind: .city, name: "A & <B>\u{1}", latitude: 47.5,
                             longitude: -122.25, countryISO2: "US", note: "private")
        let item = WorkspaceRow(index: 1, row: BackupService.MarkDTO(mark))
        mark.name = "Invalid"
        mark.latitude = 91
        let invalid = WorkspaceRow(index: 2, row: BackupService.MarkDTO(mark))
        let kml = String(decoding: WorkspaceRow.kml([item, invalid]), as: UTF8.self)
        XCTAssertTrue(kml.contains("<name>A &amp; &lt;B&gt;</name>"))
        XCTAssertTrue(kml.contains("<coordinates>-122.25,47.5</coordinates>"))
        XCTAssertFalse(kml.contains("Invalid"))
        XCTAssertFalse(kml.contains("private"))
        XCTAssertTrue(kml.contains("<Folder><name>Lived</name>"))
    }

    func testFolderPreviewStagesOnlySupportedDirectFilesAndFlagsFailures() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let csv = folder.appendingPathComponent("Places.csv")
        try "City,Country\nParis,France\nLyon,France\n".write(to: csv, atomically: true, encoding: .utf8)
        try "invalid".write(to: folder.appendingPathComponent("Broken.json"), atomically: true, encoding: .utf8)
        try manager.copyItem(at: csv, to: folder.appendingPathComponent(".hidden.csv"))
        try manager.copyItem(at: csv, to: folder.appendingPathComponent("other.bin"))
        let files = WorkspaceFile.stage([folder], capacity: 25)
        defer { for file in files { TemporaryFileStore.remove(file.copy) } }
        XCTAssertEqual(files.map(\.name), ["Broken.json", "Places.csv"])
        XCTAssertEqual(files.map(\.ready), [false, true])
        let rows = try XCTUnwrap(files.last?.rows)
        XCTAssertEqual(rows.map(\.id), [1, 2])
        XCTAssertEqual(rows.first?.country, "FR")
        XCTAssertNotNil(rows.first?.coordinate)
        XCTAssertNotEqual(files.last?.copy, csv)
        XCTAssertEqual(WorkspaceFile.stage([folder], capacity: 0).count, 0)
    }
}
