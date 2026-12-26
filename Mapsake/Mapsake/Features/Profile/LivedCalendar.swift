#if os(iOS) && !APPCLIP
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// A bounded set of calendar days. An envelope around scattered evidence isn't a stay.
struct PresenceLedger {
    enum Day: String {
        case lived, visited, next, preview, unknown
        var label: String {
            switch self {
            case .lived: String(localized: "Lived")
            case .visited: String(localized: "Visited")
            case .next: String(localized: "Next")
            case .preview: String(localized: "Preview")
            case .unknown: String(localized: "Unknown")
            }
        }
        var color: Color {
            switch self {
            case .lived: .green
            case .visited: .orange
            case .next: .blue
            case .preview: .purple
            case .unknown: .secondary
            }
        }
    }

    let iso: String
    let window: [Date]
    let month: [Date]
    let calendar: Calendar
    private(set) var days = [Date: Day]()
    private(set) var undated: [Int] = []
    var recorded: Int { window.filter { days[$0] == .lived || days[$0] == .visited }.count }
    var projected: Int { window.filter { days[$0] != nil }.count }

    init(iso: String, marks: [PlaceMark], plans: [TripPlan], end: Date, length: Int,
         preview: ClosedRange<Date>? = nil, calendar: Calendar = .current) {
        self.iso = iso
        self.calendar = calendar
        let last = calendar.startOfDay(for: end)
        let first = calendar.dateInterval(of: .month, for: last)?.start ?? last
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 0
        month = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
        window = (1 - max(1, length)...0).compactMap { calendar.date(byAdding: .day, value: $0, to: last) }
        let lower = min(first, window.first ?? last)
        let upper = max(last, month.last ?? last)
        func add(_ start: Date, _ finish: Date?, _ kind: Day) {
            var day = max(lower, calendar.startOfDay(for: start))
            let limit = min(upper, calendar.startOfDay(for: finish ?? start))
            while day <= limit {
                days[day] = kind
                guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
                day = next
            }
        }

        if let preview { add(preview.lowerBound, preview.upperBound, .preview) }
        var ownedDates = [UUID: TripPlan.NextDates]()
        for plan in plans where !plan.archived {
            if let dates = plan.nextDates {
                for id in dates.markIDs { ownedDates[id] = dates }
            }
            for day in plan.days {
                guard let date = plan.date(for: day.id)?.date(calendar: calendar) else { continue }
                for stop in day.stops where stop.completedAt == nil {
                    guard let place = stop.place, (place.kind == .country ? place.rawID : place.countryISO2) == iso else { continue }
                    add(date, nil, .next)
                }
            }
        }
        // Apply real evidence last so a projected day never displaces a visit.
        for status in [TravelStatus.next, .visited, .lived] {
            for mark in marks where mark.status == status && CanonicalPlaceResolver.effectiveCountryISO2(mark) == iso {
                let kind: Day = status == .lived ? .lived : (status == .next ? .next : .visited)
                if let value = mark.dayCountOverride {
                    if status != .next { undated.append(value) }
                } else if status == .next, let start = mark.startDate {
                    // A linked plan writes its entire date range to Next. The stops above
                    // supply the actual days for each country on a multi-country trip.
                    if let owner = ownedDates[mark.id], owner.start == start, owner.end == mark.endDate { continue }
                    add(start, mark.endDate, kind)
                } else if mark.hasVisitRange, let start = mark.startDate {
                    add(start, mark.endDate, kind)
                } else {
                    for date in mark.presenceDays { add(date, nil, kind) }
                }
            }
        }
    }

    var csv: Data {
        var text = "country,date,status\r\n"
        for date in window {
            let day = TripPlanDate(date, calendar: calendar)
            let value = String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
            text += "\(iso),\(value),\((days[date] ?? .unknown).rawValue)\r\n"
        }
        return Data(text.utf8)
    }
}

struct LivedCalendar: View {
    @Environment(MarkController.self) private var marks
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.tripPlan.") })
    private var records: [SyncedConfigurationRecord]
    @State private var country = ""
    @State private var end = Date.now
    @AppStorage("lived.window") private var length = 90
    @AppStorage("lived.limit") private var limit = 0
    @State private var preview = false
    @State private var start = Date.now
    @State private var finish = Date.now

    var body: some View {
        let homes = marks.countryCodes(status: .lived).sorted()
        let other = marks.countryCodes(status: .visited).union(marks.countryCodes(status: .next)).subtracting(homes)
        let codes = homes + other.sorted()
        let iso = codes.contains(country) ? country : (codes.first ?? "")
        let ledger = PresenceLedger(iso: iso, marks: marks.marks, plans: TripPlanStore.plans(records),
            end: end, length: length, preview: preview ? start...max(start, finish) : nil)
        Group {
            if codes.isEmpty {
                ContentUnavailableView("No places yet", systemImage: "calendar")
            } else {
                List {
                    Section {
                        Picker("Country", selection: Binding(get: { iso }, set: { country = $0 })) {
                            ForEach(codes, id: \.self) { code in
                                Text(verbatim: countryFlag(code) + " " + (GazetteerService.shared.countryName(forISO2: code) ?? code)).tag(code)
                            }
                        }
                        monthGrid(ledger)
                    }
                    Section("Rolling window") {
                        DatePicker("End date", selection: $end, displayedComponents: .date)
                        Picker("Days", selection: $length) {
                            ForEach([30, 90, 180, 365], id: \.self) { Text($0, format: .number).tag($0) }
                        }.pickerStyle(.segmented)
                        HStack {
                            metric("Days recorded", ledger.recorded, .green)
                            Spacer()
                            metric("With plans", ledger.projected, limit > 0 && ledger.projected > limit ? .red : .blue)
                        }
                        Toggle("Day limit", isOn: Binding(get: { limit > 0 }, set: { limit = $0 ? min(length, 90) : 0 }))
                        if limit > 0 {
                            Stepper(value: $limit, in: 1...365) { Text(limit, format: .number) }
                            ProgressView(value: Double(min(limit, ledger.projected)), total: Double(limit))
                                .tint(ledger.projected > limit ? .red : .green)
                        }
                        if !ledger.undated.isEmpty {
                            LabeledContent("Without dates", value: ledger.undated.map { $0.formatted() }.joined(separator: ", "))
                        }
                    }
                    Section {
                        Toggle("Preview a stay", isOn: $preview)
                        if preview {
                            DatePicker("Start", selection: $start, displayedComponents: .date)
                                .onChange(of: start) { _, date in finish = max(finish, date); end = finish }
                            DatePicker("End", selection: $finish, in: start..., displayedComponents: .date)
                                .onChange(of: finish) { _, date in end = date }
                        }
                    } footer: {
                        Text("Only dated days count. Blank days are unknown. A preview never changes your map.")
                    }
                    ProtectedFileExportButton(title: "Export timeline CSV", format: "CSV",
                        name: "Mapsake-\(iso)", type: .commaSeparatedText) { ledger.csv }
                }
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Lived calendar")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func metric(_ title: LocalizedStringKey, _ count: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(count, format: .number).font(.title.bold().monospacedDigit()).foregroundStyle(color)
        }
    }

    private func monthGrid(_ ledger: PresenceLedger) -> some View {
        let calendar = ledger.calendar
        let offset = (calendar.component(.weekday, from: ledger.month.first ?? end) - calendar.firstWeekday + 7) % 7
        return VStack(spacing: 12) {
            HStack {
                Button { end = calendar.date(byAdding: .month, value: -1, to: end) ?? end } label: {
                    Label("Previous", systemImage: "chevron.left").labelStyle(.iconOnly)
                }
                Spacer()
                Button { end = .now } label: { Text(end, format: .dateTime.month(.wide).year()).font(.headline) }
                    .accessibilityHint("Today")
                Spacer()
                Button { end = calendar.date(byAdding: .month, value: 1, to: end) ?? end } label: {
                    Label("Next", systemImage: "chevron.right").labelStyle(.iconOnly)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + i) % 7])
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }
                ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(ledger.month, id: \.self) { date in
                    let day = ledger.days[date] ?? .unknown
                    Button { end = date } label: {
                        Text(date, format: .dateTime.day()).font(.callout.monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(day.color.opacity(day == .unknown ? 0.05 : 0.25), in: .rect(cornerRadius: 9))
                            .overlay { if calendar.isDate(date, inSameDayAs: end) {
                                RoundedRectangle(cornerRadius: 9).stroke(.primary, lineWidth: 1.5)
                            } }
                    }.accessibilityLabel(Text(date, style: .date)).accessibilityValue(day.label)
                }
            }
            HStack {
                ForEach([PresenceLedger.Day.lived, .visited, .next] + (preview ? [.preview] : []), id: \.rawValue) { kind in
                    Label { Text(kind.label) } icon: { Circle().fill(kind.color).frame(width: 8, height: 8) }
                }
            }.font(.caption)
        }.buttonStyle(.plain).padding(.vertical, 8)
    }
}
#endif
