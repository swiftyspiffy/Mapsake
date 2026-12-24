//
//  RecordMarkPresentation.swift
//  Mapsake
//
//  Side-effect-free projection for Record. A photo re-scan followed by restoring an older
//  lossless backup can legitimately leave two stored rows for the same exact visit. Both rows
//  remain in SwiftData and in exports; Record presents one stable representative so the user does
//  not see duplicate intake rows. Separate dates, names, notes, and day overrides never collapse.
//

import Foundation

struct RecordMarkPresentationRow {
    let mark: PlaceMark
    let storedRecordCount: Int

    /// A read-only explanation of repeat visits represented by one aggregate photo mark.
    /// Import and iCloud keep the original mark intact; Record and Travel History can still show
    /// each separated occurrence without manufacturing new user records.
    var visitWindows: [RecordVisitWindow] {
        RecordVisitProjection.windows(for: mark)
    }
}

struct RecordVisitWindow: Equatable, Sendable {
    let start: Date
    let end: Date
}

nonisolated enum RecordVisitProjection {
    static func windows(
        for mark: PlaceMark,
        gapDays: Int = TripGroupingEngine.defaultGapDays,
        calendar: Calendar = .current
    ) -> [RecordVisitWindow] {
        if mark.hasVisitRange, let start = mark.startDate {
            return [RecordVisitWindow(start: start, end: max(start, mark.endDate ?? start))]
        }
        let recordedDays = mark.presenceDays
        let days = recordedDays.count < 2
            ? recordedDays
            : Array(Set(recordedDays.map(calendar.startOfDay(for:)))).sorted()

        guard days.count > 1, let first = days.first else {
            guard let start = mark.startDate ?? days.first else { return [] }
            return [RecordVisitWindow(start: start, end: max(start, mark.endDate ?? start))]
        }

        var result: [RecordVisitWindow] = []
        var start = first
        var end = first
        for day in days.dropFirst() {
            let gap = calendar.dateComponents([.day], from: end, to: day).day ?? .max
            if gap <= gapDays {
                end = max(end, day)
            } else {
                result.append(RecordVisitWindow(start: start, end: end))
                start = day
                end = day
            }
        }
        result.append(RecordVisitWindow(start: start, end: end))
        return result
    }
}

enum RecordMarkPresentation {
    private struct VisitFingerprint: Hashable {
        let identity: String
        let status: String
        let manualName: String?
        let startDate: Date?
        let endDate: Date?
        let presenceDays: [Date]
        let note: String?
        let dayCountOverride: Int?
        let usesVisitDates: Bool?

        init(_ mark: PlaceMark) {
            identity = CanonicalPlaceResolver.placeIdentity(mark, includeDates: false)
            status = mark.statusRaw
            // Bundled/import/photo names can differ only because one source used a localized
            // label (for example Salzburg vs State of Salzburg). Collapse those read-only rows by
            // canonical identity. A user's manual name remains a distinct piece of authored data.
            manualName = mark.source == .manual
                ? mark.name.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            startDate = mark.startDate
            endDate = mark.endDate
            let days = mark.presenceDays
            if days.count < 2 || zip(days, days.dropFirst()).allSatisfy({ $0 < $1 }) {
                presenceDays = days
            } else {
                presenceDays = Array(Set(days)).sorted()
            }
            let trimmedNote = mark.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            note = trimmedNote?.isEmpty == false ? trimmedNote : nil
            dayCountOverride = mark.dayCountOverride
            usesVisitDates = mark.usesVisitDates
        }
    }

    /// Presentation only: no model field is changed and every input row remains exportable.
    static func rows(_ marks: [PlaceMark]) -> [RecordMarkPresentationRow] {
        var grouped: [VisitFingerprint: [PlaceMark]] = [:]
        grouped.reserveCapacity(marks.count)
        for mark in marks {
            grouped[VisitFingerprint(mark), default: []].append(mark)
        }
        return grouped.values.map { group in
            let mark = group.sorted(by: preferredRepresentative)[0]
            // Read SwiftData-backed sort keys once per row instead of during every comparison.
            return (row: RecordMarkPresentationRow(mark: mark, storedRecordCount: group.count),
                    updatedAt: mark.updatedAt, id: mark.id.uuidString)
        }
        .sorted {
            if $0.updatedAt != $1.updatedAt {
                return $0.updatedAt > $1.updatedAt
            }
            return $0.id < $1.id
        }
        .map(\.row)
    }

    private static func preferredRepresentative(_ lhs: PlaceMark, _ rhs: PlaceMark) -> Bool {
        let lhsManual = lhs.source == .manual
        let rhsManual = rhs.source == .manual
        if lhsManual != rhsManual { return lhsManual }
        if lhs.photoCount != rhs.photoCount { return lhs.photoCount > rhs.photoCount }
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
