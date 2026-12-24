import Foundation
import CryptoKit
import OSLog

/// Lossless located GPX evidence, separate from place resolution and display simplification.
nonisolated struct GPXPoint: Codable, Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var elevation: Double?
    var time: String?
    var name = ""
    var note = ""
    var date: Date? {
        guard let time else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: time) ?? ISO8601DateFormatter().date(from: time)
    }
}

nonisolated struct GPXPath: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case track, route }
    var kind: Kind
    var name: String
    var indices: [Int]
}

nonisolated struct GPXDocument: Codable, Equatable, Sendable {
    var name = ""
    var points: [GPXPoint] = []
    var paths: [GPXPath] = []
    var hasRoute: Bool { paths.contains { $0.indices.count >= 2 } }
    var dateRange: ClosedRange<Date>? {
        let standard = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var first: Date?, last: Date?
        for point in points {
            guard let time = point.time, let date = fractional.date(from: time) ?? standard.date(from: time) else { continue }
            first = min(first ?? date, date); last = max(last ?? date, date)
        }
        return first.flatMap { first in last.map { first...$0 } }
    }
    var distanceMeters: Double {
        paths.reduce(0) { total, path in
            total + zip(path.indices, path.indices.dropFirst()).reduce(0) { sum, pair in
                sum + Self.distance(points[pair.0], points[pair.1])
            }
        }
    }
    static func distance(_ a: GPXPoint, _ b: GPXPoint) -> Double {
        let rad = Double.pi / 180
        let value = pow(sin((b.latitude - a.latitude) * rad / 2), 2)
            + cos(a.latitude * rad) * cos(b.latitude * rad) * pow(sin((b.longitude - a.longitude) * rad / 2), 2)
        return 6_371_008.8 * 2 * asin(sqrt(min(1, max(0, value))))
    }
    func validated() throws -> Self {
        guard !points.isEmpty, points.count <= GPXParser.maximumPoints,
              name.count <= 512, paths.count <= GPXParser.maximumPoints,
              points.allSatisfy({ $0.latitude.isFinite && $0.longitude.isFinite
                  && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
                  && ($0.elevation?.isFinite ?? true) && $0.name.count <= 512
                  && $0.note.count <= 4096 && ($0.time?.count ?? 0) <= 128 }),
              paths.allSatisfy({ $0.name.count <= 512 && $0.indices.count <= points.count
                  && $0.indices.allSatisfy(points.indices.contains)
                  && zip($0.indices, $0.indices.dropFirst()).allSatisfy { $0.0 < $0.1 } }),
              paths.reduce(0, { $0 + $1.indices.count }) <= points.count else { throw GPXParser.Failure.invalid }
        return self
    }
}

nonisolated enum GPXParser {
    static let maximumPoints = 100_000
    static let maximumFileBytes = 25_000_000
    enum Failure: LocalizedError {
        case invalid, tooMany
        var errorDescription: String? {
            switch self {
            case .invalid: String(localized: "Choose a valid GPX file containing located waypoints, routes, or tracks.")
            case .tooMany: String(localized: "This GPX file has more than 100,000 points. Split it into smaller files and try again.")
            }
        }
    }
    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: GPXParser.maximumFileBytes + 1) ?? Data()
        guard data.count <= GPXParser.maximumFileBytes else { throw GPXParser.Failure.invalid }
        return data
    }
    static func parse(_ data: Data) throws -> GPXDocument {
        try Log.measure("import.gpxDocument") {
            try Task.checkCancellation()
            guard data.count <= GPXParser.maximumFileBytes else { throw GPXParser.Failure.invalid }
            // Inspect supported XML encodings before XMLParser can process an internal subset.
            guard String(data: data, encoding: .utf8) != nil || String(data: data, encoding: .utf16) != nil
                    || String(data: data, encoding: .utf32) != nil else { throw GPXParser.Failure.invalid }
            let declarations = data.range(of: Data([0])) == nil ? data : Data(data.filter { $0 != 0 })
            // XML declaration keywords are case-sensitive, including in UTF-16/32 documents.
            guard declarations.range(of: Data("<!DOCTYPE".utf8)) == nil,
                  declarations.range(of: Data("<!ENTITY".utf8)) == nil else { throw GPXParser.Failure.invalid }
            let reader = Reader()
            let parser = XMLParser(data: data)
            parser.shouldProcessNamespaces = true
            parser.shouldResolveExternalEntities = false
            parser.delegate = reader
            guard parser.parse(), reader.rootIsGPX, !reader.invalid else {
                try Task.checkCancellation()
                Log.imports.error("GPX document rejected")
                throw reader.tooLarge ? GPXParser.Failure.tooMany : GPXParser.Failure.invalid
            }
            let document = try reader.document.validated()
            Log.imports.info("GPX document: \(document.points.count, privacy: .public) points, \(document.paths.count, privacy: .public) paths")
            return document
        }
    }
    private final class Reader: NSObject, XMLParserDelegate {
        var document = GPXDocument()
        var rootIsGPX = false
        var invalid = false
        var tooLarge = false
        private var stack: [String] = []
        private var texts: [String] = []
        private var point: GPXPoint?
        private var pointDepth: Int?
        private var path: Int?
        private var trackName = ""
        private var namespace: String?
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            if Task.isCancelled { parser.abortParsing(); return }
            let parent = stack.last
            guard stack.count < 64 else { invalid = true; parser.abortParsing(); return }
            stack.append(name); texts.append("")
            if stack.count == 1 {
                namespace = namespaceURI
                rootIsGPX = name == "gpx" && [nil, "", "http://www.topografix.com/GPX/1/0", "http://www.topografix.com/GPX/1/1"].contains(namespaceURI)
            }
            guard namespaceURI == namespace else { return }
            if name == "trk", parent == "gpx" { trackName = "" }
            if (name == "trkseg" && parent == "trk" && stack.count == 3 && stack[1] == "trk") || (name == "rte" && parent == "gpx" && stack.count == 2) {
                guard document.paths.count < GPXParser.maximumPoints else { tooLarge = true; parser.abortParsing(); return }
                path = document.paths.count
                document.paths.append(GPXPath(kind: name == "rte" ? .route : .track, name: name == "rte" ? "" : trackName, indices: []))
            }
            if (name == "wpt" && parent == "gpx" && stack.count == 2)
                || (name == "rtept" && parent == "rte" && stack.count == 3 && path != nil)
                || (name == "trkpt" && parent == "trkseg" && stack.count == 4 && path != nil) {
                guard document.points.count < GPXParser.maximumPoints else { tooLarge = true; parser.abortParsing(); return }
                guard let lat = Double(attributes["lat"] ?? ""), let lon = Double(attributes["lon"] ?? ""),
                      lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else {
                    invalid = true; parser.abortParsing(); return
                }
                point = GPXPoint(latitude: lat, longitude: lon); pointDepth = stack.count
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if let last = texts.indices.last, texts[last].count < 4096 { texts[last] += String(string.prefix(4096 - texts[last].count)) }
        }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let text = String(data: CDATABlock, encoding: .utf8) { self.parser(parser, foundCharacters: text) }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let depth = stack.count
            let rawText = texts.removeLast()
            let text = rawText.isEmpty ? "" : rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            stack.removeLast()
            guard namespaceURI == namespace else { return }
            let parent = stack.last
            if let pointDepth, depth == pointDepth + 1, point != nil {
                switch name {
                case "name": point?.name = String(text.prefix(512))
                case "desc": point?.note = text
                case "time": point?.time = String(text.prefix(128))
                case "ele":
                    if let value = Double(text), value.isFinite { point?.elevation = value }
                default: break
                }
            }
            if name == "name" {
                if parent == "metadata" || parent == "gpx" { document.name = String(text.prefix(512)) }
                if parent == "trk" { trackName = String(text.prefix(512)) }
                if parent == "rte", let path { document.paths[path].name = String(text.prefix(512)) }
            }
            if depth == pointDepth, let point {
                if name != "wpt", let path { document.paths[path].indices.append(document.points.count) }
                document.points.append(point); self.point = nil; pointDepth = nil
            }
            if (name == "trkseg" && depth == 3) || (name == "rte" && depth == 2) { path = nil }
        }
    }
}
