//
//  MaplightCoverageEngine.swift
//  Mapsake
//
//  Equal-area Maplight coverage. Reveal circles become row intervals, overlaps are removed in date
//  order so each cell counts once for the first year that lit it, and the rest is intersected with
//  the bundled 2 km country spans. One pass produces both the totals and the yearly timeline.
//

import Foundation
import OSLog

nonisolated enum MaplightCoverageEngine {
    private static let earthRadiusKilometers = 6371.0088
    private static let fallbackLandSquareKilometers = 148_940_000.0

    private struct LandGrid: Codable, Sendable {
        var version: Int
        var cellKilometers: Double
        var columns: Int
        var rows: Int
        var earthLandSquareKilometers: Double
        var countries: [String]
        var continents: [String]
        var rowOffsets: [Int]
        /// Repeating triples: country index, inclusive start column, inclusive end column.
        var spans: [Int]
    }

    struct ColumnInterval: Hashable, Sendable {
        var start: Int
        var end: Int
    }

    /// A lit column run on one grid row, and the index of the origin group that lit it.
    private struct Reveal {
        var group: Int32
        var start: Int32
        var end: Int32
    }

    private struct CacheKey: Hashable {
        var generationID: UUID
        var radius: MaplightRadius
        var cutoffDay: Int32?
        var signature: UInt64
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var gridMemo: LandGrid?
    nonisolated(unsafe) private static var cache: [CacheKey: MaplightCoverageSnapshot] = [:]

    static func calculate(origins: [MaplightOrigin], generationID: UUID,
                          radius: MaplightRadius, cutoffDay: Int32? = nil,
                          includeTimeline: Bool = true) -> MaplightCoverageSnapshot {
        let origins = MaplightOriginMerge.union(origins)
        let key = CacheKey(generationID: generationID, radius: radius, cutoffDay: cutoffDay,
                           signature: signature(origins))
        lock.lock()
        if let hit = cache[key], includeTimeline == !hit.timeline.isEmpty || !includeTimeline {
            lock.unlock()
            // A cached result is still a successful coverage operation. Keep it visible to the UI
            // benchmark so launch-time precomputation cannot make the Passport path look missing.
            return Log.measure("maplight.coverage") { hit }
        }
        lock.unlock()

        let value = Log.measure("maplight.coverage") {
            calculateUncached(origins: origins, generationID: generationID, radius: radius,
                              cutoffDay: cutoffDay, includeTimeline: includeTimeline)
        }
        lock.lock()
        cache[key] = value
        if cache.count > 24 {
            let oldest = cache.min { $0.value.calculatedAt < $1.value.calculatedAt }?.key
            if let oldest { cache[oldest] = nil }
        }
        lock.unlock()
        return value
    }

    static func releaseMemoryCache() {
        lock.lock()
        cache.removeAll()
        gridMemo = nil
        lock.unlock()
    }

    private static func calculateUncached(origins: [MaplightOrigin], generationID: UUID,
                                          radius: MaplightRadius, cutoffDay: Int32?,
                                          includeTimeline: Bool) -> MaplightCoverageSnapshot {
        let selected = origins.filter { origin in
            guard let cutoffDay else { return true }
            guard let day = origin.earliestDay else { return false }
            return day <= cutoffDay
        }
        guard let grid = landGrid() else {
            let estimate = min(fallbackLandSquareKilometers,
                               Double(selected.count) * .pi * radius.kilometers * radius.kilometers)
            return MaplightCoverageSnapshot(
                generationID: generationID, radius: radius, cutoffDay: cutoffDay,
                landSquareKilometers: estimate,
                earthLandPercent: estimate / fallbackLandSquareKilometers * 100,
                countries: [], continents: [:], originCount: selected.count,
                sourceBreakdown: sourceBreakdown(selected), timeline: [],
                // Only the current map needs these. Cached historical snapshots must not each keep a
                // copy of a large library's cells.
                generalizedCells: includeTimeline ? generalizedCells(selected) : [],
                calculatedAt: .now)
        }

        // One group per timeline year, oldest first, then one for origins no year counts (undated).
        let years = includeTimeline && cutoffDay == nil ? timelineYears(selected) : []
        var groups = [[MaplightOrigin]](repeating: [], count: years.count + 1)
        for origin in selected {
            let year = origin.earliestDay.flatMap { day in years.firstIndex { day <= $0.cutoff } }
            groups[year ?? years.count].append(origin)
        }
        let newCells = newlyLitCells(groups: groups, radius: radius.kilometers, grid: grid)

        let cellArea = grid.cellKilometers * grid.cellKilometers
        let denominator = max(1, grid.earthLandSquareKilometers)
        var countryCells = [Int](repeating: 0, count: grid.countries.count)
        var totalCells = 0
        var originCount = 0
        var timeline: [MaplightYearSnapshot] = []
        for (index, group) in groups.enumerated() {
            for (country, cells) in newCells[index].enumerated() {
                countryCells[country] += cells
                totalCells += cells
            }
            originCount += group.count
            guard index < years.count else { continue }
            let area = Double(totalCells) * cellArea
            timeline.append(MaplightYearSnapshot(
                year: years[index].year, squareKilometers: area, landPercent: area / denominator * 100,
                countries: countryCells.filter { $0 > 0 }.count, origins: originCount))
        }

        let area = Double(totalCells) * cellArea
        var countryCoverage: [MaplightCountryCoverage] = []
        var continents: [String: Double] = [:]
        for (index, cells) in countryCells.enumerated() where cells > 0 {
            let countryArea = Double(cells) * cellArea
            countryCoverage.append(MaplightCountryCoverage(
                iso2: grid.countries[index], squareKilometers: countryArea))
            if index < grid.continents.count {
                continents[grid.continents[index], default: 0] += countryArea
            }
        }
        countryCoverage.sort {
            $0.squareKilometers == $1.squareKilometers
                ? $0.iso2 < $1.iso2
                : $0.squareKilometers > $1.squareKilometers
        }

        let snapshot = MaplightCoverageSnapshot(
            generationID: generationID, radius: radius, cutoffDay: cutoffDay,
            landSquareKilometers: area, earthLandPercent: area / denominator * 100,
            countries: countryCoverage, continents: continents, originCount: selected.count,
            sourceBreakdown: sourceBreakdown(selected), timeline: timeline,
            generalizedCells: includeTimeline ? generalizedCells(selected) : [],
            calculatedAt: .now)
        Log.maplight.info("Maplight coverage: \(Int(area), privacy: .public) km², \(countryCoverage.count, privacy: .public) countries, \(selected.count, privacy: .public) origins at \(radius.rawValue, privacy: .public) km")
        return snapshot
    }

    /// Every year an origin was first seen in, with the last day that year's row counts.
    private static func timelineYears(_ origins: [MaplightOrigin]) -> [(year: Int, cutoff: Int32)] {
        let calendar = Calendar(identifier: .gregorian)
        let years = Set(origins.compactMap(\.earliestDate).map { calendar.component(.year, from: $0) })
        return years.sorted().compactMap { year in
            MaplightDay.endOfYear(year, calendar: calendar).map { (year: year, cutoff: $0) }
        }
    }

    /// Land cells per country that each group is the first to light, indexed `[group][country]`.
    /// Adding groups up in order gives the coverage after each one without recalculating it.
    private static func newlyLitCells(groups: [[MaplightOrigin]], radius: Double,
                                      grid: LandGrid) -> [[Int]] {
        let latitudes = (0..<grid.rows).map { latitudeRadians(forRow: $0, grid: grid) }
        let sines = latitudes.map { sin($0) }
        let cosines = latitudes.map { cos($0) }
        var rows = [[Reveal]](repeating: [], count: grid.rows)
        for (index, group) in groups.enumerated() {
            for origin in group {
                addReveal(origin: origin, group: Int32(index), radius: radius, grid: grid,
                          sines: sines, cosines: cosines, rows: &rows)
            }
        }

        var cells = [[Int]](repeating: [Int](repeating: 0, count: grid.countries.count),
                            count: groups.count)
        var covered: [Reveal] = []
        var fresh: [Reveal] = []
        for (row, reveals) in rows.enumerated() where !reveals.isEmpty {
            covered.removeAll(keepingCapacity: true)
            fresh.removeAll(keepingCapacity: true)
            // Reveals were added in group order, so whatever is already covered belongs to an
            // earlier group (or this one) and must not count again.
            for reveal in reveals { claim(reveal, covered: &covered, fresh: &fresh) }
            fresh.sort { $0.start < $1.start }

            var freshIndex = 0
            for spanIndex in grid.rowOffsets[row]..<grid.rowOffsets[row + 1] {
                let offset = spanIndex * 3
                guard offset + 2 < grid.spans.count else { break }
                let country = grid.spans[offset]
                let landStart = grid.spans[offset + 1]
                let landEnd = grid.spans[offset + 2]
                while freshIndex < fresh.count && Int(fresh[freshIndex].end) < landStart {
                    freshIndex += 1
                }
                guard grid.countries.indices.contains(country) else { continue }
                var i = freshIndex
                while i < fresh.count && Int(fresh[i].start) <= landEnd {
                    let lo = max(landStart, Int(fresh[i].start))
                    let hi = min(landEnd, Int(fresh[i].end))
                    cells[Int(fresh[i].group)][country] += hi - lo + 1
                    i += 1
                }
            }
        }
        return cells
    }

    /// Appends the parts of `reveal` nothing covers yet to `fresh`, then merges it into `covered`,
    /// which stays sorted and free of overlaps.
    private static func claim(_ reveal: Reveal, covered: inout [Reveal], fresh: inout [Reveal]) {
        // Binary search for the first covered run that ends at or after this one starts.
        var first = 0
        var upper = covered.count
        while first < upper {
            let middle = (first + upper) / 2
            if covered[middle].end < reveal.start { first = middle + 1 } else { upper = middle }
        }
        var merged = reveal
        var uncovered = reveal.start
        var next = first
        while next < covered.count && covered[next].start <= reveal.end {
            let run = covered[next]
            if run.start > uncovered {
                fresh.append(Reveal(group: reveal.group, start: uncovered, end: run.start - 1))
            }
            uncovered = max(uncovered, run.end + 1)
            merged.start = min(merged.start, run.start)
            merged.end = max(merged.end, run.end)
            next += 1
        }
        if uncovered <= reveal.end {
            fresh.append(Reveal(group: reveal.group, start: uncovered, end: reveal.end))
        }
        covered.replaceSubrange(first..<next, with: CollectionOfOne(merged))
    }

    private static func sourceBreakdown(_ origins: [MaplightOrigin]) -> [MaplightSourceBreakdown] {
        MaplightSource.allCases.map { source in
            MaplightSourceBreakdown(source: source,
                                    origins: origins.reduce(0) {
                                        $0 + ($1.sourceMask & source.rawValue == 0 ? 0 : 1)
                                    })
        }
    }

    private static func generalizedCells(_ origins: [MaplightOrigin]) -> [String] {
        Set(origins.map { String($0.geohash.prefix(4)) }).sorted()
    }

    private static func addReveal(origin: MaplightOrigin, group: Int32, radius: Double, grid: LandGrid,
                                  sines: [Double], cosines: [Double], rows: inout [[Reveal]]) {
        let coordinate = origin.coordinate
        let lat0 = coordinate.latitude * .pi / 180
        let lon0 = coordinate.longitude * .pi / 180
        let sinLat0 = sin(lat0)
        let cosLat0 = cos(lat0)
        let delta = radius / earthRadiusKilometers
        let cosDelta = cos(delta)
        let minLat = max(-.pi / 2, lat0 - delta)
        let maxLat = min(.pi / 2, lat0 + delta)
        let minRow = max(0, row(forLatitudeRadians: minLat, grid: grid) - 1)
        let maxRow = min(grid.rows - 1, row(forLatitudeRadians: maxLat, grid: grid) + 1)
        guard minRow <= maxRow else { return }
        for row in minRow...maxRow {
            let denominator = cosines[row] * cosLat0
            let value: Double
            if abs(denominator) < 1e-12 {
                value = -1
            } else {
                value = (cosDelta - sines[row] * sinLat0) / denominator
            }
            if value > 1 { continue }
            let longitudeDelta = value <= -1 ? .pi : acos(max(-1, min(1, value)))
            forEachColumnInterval(longitudeRadians: lon0, delta: longitudeDelta,
                                  columns: grid.columns) {
                rows[row].append(Reveal(group: group, start: Int32($0.start), end: Int32($0.end)))
            }
        }
    }

    /// Exposed to unit tests: a wrapped longitude interval becomes one or two bounded column runs.
    /// Takes a closure because this runs about ten times per origin and must not allocate.
    static func forEachColumnInterval(longitudeRadians: Double, delta: Double, columns: Int,
                                      _ body: (ColumnInterval) -> Void) {
        guard columns > 0, delta >= 0 else { return }
        if delta >= .pi { return body(ColumnInterval(start: 0, end: columns - 1)) }
        func emit(_ lo: Double, _ hi: Double) {
            let interval = columnInterval(lo, hi, columns)
            if interval.end >= interval.start { body(interval) }
        }
        var center = longitudeRadians.truncatingRemainder(dividingBy: 2 * .pi)
        if center >= .pi { center -= 2 * .pi }
        if center < -.pi { center += 2 * .pi }
        let lo = center - delta
        let hi = center + delta
        if lo < -.pi {
            emit(lo + 2 * .pi, .pi)
            emit(-.pi, hi)
        } else if hi > .pi {
            emit(lo, .pi)
            emit(-.pi, hi - 2 * .pi)
        } else {
            emit(lo, hi)
        }
    }

    private static func columnInterval(_ lo: Double, _ hi: Double, _ columns: Int) -> ColumnInterval {
        let step = 2 * Double.pi / Double(columns)
        let start = Int(ceil((lo + .pi) / step - 0.5))
        let end = Int(floor((hi + .pi) / step - 0.5))
        return ColumnInterval(start: max(0, min(columns - 1, start)),
                              end: max(0, min(columns - 1, end)))
    }

    private static func row(forLatitudeRadians latitude: Double, grid: LandGrid) -> Int {
        let y = earthRadiusKilometers * sin(latitude)
        return Int(floor((y + earthRadiusKilometers) / grid.cellKilometers))
    }

    private static func latitudeRadians(forRow row: Int, grid: LandGrid) -> Double {
        let y = max(-earthRadiusKilometers, min(
            earthRadiusKilometers,
            -earthRadiusKilometers + (Double(row) + 0.5) * grid.cellKilometers))
        return asin(y / earthRadiusKilometers)
    }

    private static func signature(_ origins: [MaplightOrigin]) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for origin in origins {
            for byte in origin.geohash.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1099511628211
            }
            hash ^= UInt64(origin.sourceMask)
            hash &*= 1099511628211
            hash ^= UInt64(UInt32(bitPattern: origin.earliestDay ?? Int32.min))
            hash &*= 1099511628211
        }
        return hash
    }

    private static func landGrid() -> LandGrid? {
        lock.lock()
        if let gridMemo { lock.unlock(); return gridMemo }
        lock.unlock()
        guard let data = try? BundledMapData.load("maplight-land-grid-v1.json"),
              let grid = try? JSONDecoder().decode(LandGrid.self, from: data),
              grid.version == 1,
              grid.rowOffsets.count == grid.rows + 1 else {
            Log.maplight.error("Maplight land grid is missing or invalid")
            return nil
        }
        lock.lock(); gridMemo = grid; lock.unlock()
        Log.maplight.info("Maplight land grid loaded: \(grid.columns, privacy: .public) × \(grid.rows, privacy: .public), \(grid.spans.count / 3, privacy: .public) spans")
        return grid
    }
}
