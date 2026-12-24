// Run on macOS: swift tools/resources/pack_maps.swift --write (or --verify).
// Canonical sources stay in git. Only their verified, lossless LZFSE copies ship.
import Foundation
import CryptoKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let directory = root.appendingPathComponent("Mapsake/Mapsake/Resources")
let names = ["countries-10m.geojson", "states-10m.geojson", "timezones-1970-2026c.geojson",
             "maplight-land-grid-v1.json", "featured-destination-boundaries.json"]
guard CommandLine.arguments.count == 2, ["--write", "--verify"].contains(CommandLine.arguments[1]) else {
    fatalError("Specify --write or --verify; no other files may be changed")
}
var rawTotal = 0, packedTotal = 0
for name in names {
    let rawURL = directory.appendingPathComponent(name)
    let packedURL = rawURL.appendingPathExtension("lzfse")
    let raw = try Data(contentsOf: rawURL)
    let packed: Data
    if CommandLine.arguments[1] == "--write" {
        packed = try (raw as NSData).compressed(using: .lzfse) as Data
    } else {
        packed = try Data(contentsOf: packedURL)
    }
    let restored = try (packed as NSData).decompressed(using: .lzfse) as Data
    guard restored == raw, packed.count < raw.count else {
        fatalError("Resource is not a smaller exact round trip: \(name)")
    }
    if CommandLine.arguments[1] == "--write" { try packed.write(to: packedURL, options: .atomic) }
    rawTotal += raw.count; packedTotal += packed.count
    let digest = SHA256.hash(data: restored).map { String(format: "%02x", $0) }.joined()
    print("\(name): \(raw.count) -> \(packed.count) bytes; sha256 \(digest)")
}
print("Total \(rawTotal) -> \(packedTotal) bytes; saved \(rawTotal - packedTotal)")
