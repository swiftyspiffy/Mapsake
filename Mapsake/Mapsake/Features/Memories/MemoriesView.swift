//
//  MemoriesView.swift
//  Mapsake
//
//  "On This Day": a calm year-cards feed of where you were and the photos you took on this calendar
//  day in past years. Opens on today; swipe to nearby days or jump with the calendar. Each card
//  reuses the existing full-screen photo viewer and place stories. Presented as a sheet from the
//  Atlas calendar button and from the daily memory notification.
//

import SwiftUI
import OSLog

struct MemoriesView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss

    /// How many days either side of the anchor you can swipe to (the calendar jump handles the rest).
    private static let window = 45

    @State private var anchor = Calendar.current.startOfDay(for: .now)
    @State private var selection = 0           // day offset from `anchor`
    @State private var showDatePicker = false
    @State private var pickerDate = Date.now
    @State private var showNotifPrompt = false
    @State private var showNotificationSettings = false
    @AppStorage(SyncSettings.memoryExcludeLivedKey) private var excludeLived = false

    private var currentDate: Date {
        Calendar.current.date(byAdding: .day, value: selection, to: anchor) ?? anchor
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(-Self.window...Self.window, id: \.self) { off in
                    MemoryDayView(date: Calendar.current.date(byAdding: .day, value: off, to: anchor) ?? anchor,
                                  jumpTo: jump(to:))
                        .tag(off)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Theme.background)
            .navigationTitle(currentDate.formatted(.dateTime.month(.wide).day()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.subheadline.weight(.semibold)) }
                        .accessibilityLabel("Close")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showNotificationSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("On This Day settings")
                    Button { pickerDate = currentDate; showDatePicker = true } label: { Image(systemName: "calendar") }
                        .accessibilityLabel("Pick a date")
                }
            }
            .navigationDestination(for: PlacesNav.self) { nav in
                switch nav {
                case .mark(let m): PlaceStoryView(mark: m, status: m.status)
                case .country(let iso, let s): PlaceStoryView(countryISO2: iso, status: s)
                }
            }
            .sheet(isPresented: $showDatePicker) { datePickerSheet }
            .sheet(isPresented: $showNotificationSettings) {
                OnThisDayNotificationSettingsView()
            }
            .alert("Daily memories", isPresented: $showNotifPrompt) {
                Button("Turn on") { enableMemoryNotifications() }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("Get a gentle daily reminder of your travel memories on this day.")
            }
        }
        .task {
            Memories.markTodaySeen()   // opening it (any entry point) clears today's unread dot
            await maybeOfferNotifications()
        }
        .frameContext("memories")
    }

    private func jump(to date: Date) {
        anchor = Calendar.current.startOfDay(for: date)
        withAnimation { selection = 0 }
    }

    private var datePickerSheet: some View {
        NavigationStack {
            DatePicker("Pick a date", selection: $pickerDate, in: ...Date.now, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding()
                .navigationTitle("Pick a date")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { jump(to: pickerDate); showDatePicker = false }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showDatePicker = false }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: One-time, consent-based notification offer (only for people who actually have history)

    private func maybeOfferNotifications() async {
        let key = "memories.promptedNotif"
        guard !UserDefaults.standard.bool(forKey: key), !SyncSettings.memoryNotificationsEnabled else { return }
        let c = Calendar.current.dateComponents([.month, .day], from: .now)
        let hasHistory = await Memories.nearestMemoryDay(toMonth: c.month ?? 1, day: c.day ?? 1,
                                                         marks: marks.marks, excludeLived: excludeLived) != nil
        guard hasHistory else { return }
        UserDefaults.standard.set(true, forKey: key)
        showNotifPrompt = true
    }

    private func enableMemoryNotifications() {
        SyncSettings.atlasDigestFrequency = .daily
        Log.atlas.info("Memory notifications enabled from On This Day prompt")
        Task {
            await NotificationService.requestAuthorization()
            BackgroundSyncService.shared.scheduleMemoryNotification()
        }
    }
}

private struct OnThisDayNotificationSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var enabled: Bool
    @State private var deliveryTime: Date
    @State private var weekdays: Set<Int>
    @State private var excludeLived: Bool
    @State private var locationStyle: OnThisDayLocationStyle
    @State private var countryStyle: OnThisDayCountryStyle
    @State private var includeRegion: Bool
    @State private var yearPlacement: OnThisDayYearPlacement
    @State private var yearOrder: OnThisDayYearOrder
    @State private var includeMonthAndDay: Bool
    @State private var maximumPlaces: Int

    init() {
        let calendar = Calendar.current
        let time = calendar.date(from: DateComponents(
            year: 2001, month: 1, day: 1,
            hour: SyncSettings.memoryNotifyHour,
            minute: SyncSettings.memoryNotifyMinute
        )) ?? .now
        _enabled = State(initialValue: SyncSettings.memoryNotificationsEnabled)
        _deliveryTime = State(initialValue: time)
        _weekdays = State(initialValue: SyncSettings.memoryNotifyWeekdays)
        _excludeLived = State(initialValue: SyncSettings.memoryExcludeLived)
        let wording = SyncSettings.memoryNotificationConfiguration
        _locationStyle = State(initialValue: wording.locationStyle)
        _countryStyle = State(initialValue: wording.countryStyle)
        _includeRegion = State(initialValue: wording.includeRegion)
        _yearPlacement = State(initialValue: wording.yearPlacement)
        _yearOrder = State(initialValue: wording.yearOrder)
        _includeMonthAndDay = State(initialValue: wording.includeMonthAndDay)
        _maximumPlaces = State(initialValue: wording.maximumPlaces)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("On This Day notifications", isOn: Binding(
                        get: { enabled },
                        set: setEnabled
                    ))
                    .accessibilityIdentifier("memories.notifications.toggle")
                } footer: {
                    Text("Mapsake only schedules reminders on selected days that have a travel memory.")
                }

                Section {
                    Toggle("Exclude places marked as Lived", isOn: Binding(
                        get: { excludeLived },
                        set: setExcludeLived
                    ))
                    .accessibilityIdentifier("memories.excludeLived.toggle")
                } footer: {
                    Text("On This Day will focus on places you visited. Dates with both Lived and Visited places keep the Visited places.")
                }

                Section("Notification preview") {
                    Text(verbatim: OnThisDayNotificationFormatter.preview(configuration: wording))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("memories.notifications.preview")
                }

                Section {
                    Picker("Location detail", selection: $locationStyle) {
                        ForEach(OnThisDayLocationStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .accessibilityIdentifier("memories.notifications.locationStyle")
                    .onChange(of: locationStyle) { _, value in
                        SyncSettings.memoryLocationStyle = value
                        wordingChanged()
                    }

                    Picker("Country format", selection: $countryStyle) {
                        ForEach(OnThisDayCountryStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .disabled(locationStyle == .place)
                    .accessibilityIdentifier("memories.notifications.countryStyle")
                    .onChange(of: countryStyle) { _, value in
                        SyncSettings.memoryCountryStyle = value
                        wordingChanged()
                    }

                    Toggle("Include region or state", isOn: $includeRegion)
                        .disabled(locationStyle == .countryOnly)
                        .accessibilityIdentifier("memories.notifications.includeRegion")
                        .onChange(of: includeRegion) { _, value in
                            SyncSettings.memoryIncludeRegion = value
                            wordingChanged()
                        }

                    Picker("Maximum places", selection: $maximumPlaces) {
                        ForEach([1, 2, 3, 5, 10], id: \.self) { count in
                            Text(verbatim: String(count)).tag(count)
                        }
                        Text("All available places").tag(0)
                    }
                    .accessibilityIdentifier("memories.notifications.maximumPlaces")
                    .onChange(of: maximumPlaces) { _, value in
                        SyncSettings.memoryMaximumPlaces = value
                        wordingChanged()
                    }
                } header: {
                    Text("Location wording")
                } footer: {
                    Text("Country codes use the standard two-letter form, such as CA or US.")
                }

                Section("Date wording") {
                    Picker("Year position", selection: $yearPlacement) {
                        ForEach(OnThisDayYearPlacement.allCases) { placement in
                            Text(placement.label).tag(placement)
                        }
                    }
                    .accessibilityIdentifier("memories.notifications.yearPlacement")
                    .onChange(of: yearPlacement) { _, value in
                        SyncSettings.memoryYearPlacement = value
                        wordingChanged()
                    }

                    Picker("Year order", selection: $yearOrder) {
                        ForEach(OnThisDayYearOrder.allCases) { order in
                            Text(order.label).tag(order)
                        }
                    }
                    .accessibilityIdentifier("memories.notifications.yearOrder")
                    .onChange(of: yearOrder) { _, value in
                        SyncSettings.memoryYearOrder = value
                        wordingChanged()
                    }

                    Toggle("Include month and day", isOn: $includeMonthAndDay)
                        .accessibilityIdentifier("memories.notifications.includeMonthAndDay")
                        .onChange(of: includeMonthAndDay) { _, value in
                            SyncSettings.memoryIncludeMonthAndDay = value
                            wordingChanged()
                        }
                }

                Section("Time of day") {
                    DatePicker("Reminder time", selection: $deliveryTime, displayedComponents: .hourAndMinute)
                        .accessibilityIdentifier("memories.notifications.time")
                        .onChange(of: deliveryTime) { _, value in
                            let components = Calendar.current.dateComponents([.hour, .minute], from: value)
                            SyncSettings.memoryNotifyHour = components.hour ?? SyncSettings.defaultMemoryNotifyHour
                            SyncSettings.memoryNotifyMinute = components.minute ?? SyncSettings.defaultMemoryNotifyMinute
                            reschedule()
                        }
                }
                .disabled(!enabled)

                Section("Days of the week") {
                    ForEach(1...7, id: \.self) { weekday in
                        Button { toggle(weekday) } label: {
                            HStack {
                                Text(Calendar.current.weekdaySymbols[weekday - 1])
                                    .foregroundStyle(.primary)
                                Spacer()
                                if weekdays.contains(weekday) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
                                } else {
                                    Image(systemName: "circle").foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .accessibilityIdentifier("memories.notifications.weekday.\(weekday)")
                        .accessibilityValue(
                            weekdays.contains(weekday) ? String(localized: "On") : String(localized: "Off")
                        )
                    }
                }
                .disabled(!enabled)
            }
            .navigationTitle("On This Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var wording: OnThisDayNotificationConfiguration {
        OnThisDayNotificationConfiguration(
            locationStyle: locationStyle,
            countryStyle: countryStyle,
            includeRegion: includeRegion,
            yearPlacement: yearPlacement,
            yearOrder: yearOrder,
            includeMonthAndDay: includeMonthAndDay,
            maximumPlaces: maximumPlaces
        )
    }

    private func setEnabled(_ value: Bool) {
        enabled = value
        SyncSettings.memoryNotificationsEnabled = value
        Log.atlas.info("On This Day notifications \(value ? "enabled" : "disabled", privacy: .public)")
        if value {
            Task {
                await NotificationService.requestAuthorization()
                BackgroundSyncService.shared.scheduleMemoryNotification()
            }
        } else {
            reschedule()
        }
    }

    private func setExcludeLived(_ value: Bool) {
        excludeLived = value
        SyncSettings.memoryExcludeLived = value
        Log.atlas.info("On This Day Lived-place exclusion \(value ? "enabled" : "disabled", privacy: .public)")
        reschedule()
    }

    private func toggle(_ weekday: Int) {
        if weekdays.contains(weekday) {
            guard weekdays.count > 1 else { return }
            weekdays.remove(weekday)
        } else {
            weekdays.insert(weekday)
        }
        SyncSettings.memoryNotifyWeekdays = weekdays
        Log.atlas.info("On This Day notification weekdays updated: \(weekdays.count, privacy: .public) selected")
        reschedule()
    }

    private func wordingChanged() {
        Log.atlas.info("On This Day notification wording updated")
        reschedule()
    }

    private func reschedule() {
        BackgroundSyncService.shared.scheduleMemoryNotification()
    }
}

// MARK: - One day's memories (a page in the swipeable pager)

private struct MemoryDayView: View {
    let date: Date
    let jumpTo: (Date) -> Void
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @State private var years: [MemoryYear] = []
    @State private var loaded = false
    @State private var nearest: Date?
    @AppStorage(PhotoAccessSnapshotStore.revisionKey) private var photoAccessRevision = 0
    @AppStorage(SyncSettings.memoryExcludeLivedKey) private var excludeLived = false

    var body: some View {
        ScrollView {
            if !loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            } else if years.isEmpty {
                emptyState
            } else {
                VStack(spacing: 16) {
                    ForEach(years) { MemoryYearCard(year: $0, accent: appState.accent) }
                }
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .task(id: dayKey) { await load() }
    }

    private var dayKey: String {
        "\(date.formatted(.dateTime.year().month().day())):\(photoAccessRevision):\(excludeLived)"
    }

    private func load() async {
        loaded = false
        let c = Calendar.current.dateComponents([.month, .day], from: date)
        years = await Memories.onThisDay(month: c.month ?? 1, day: c.day ?? 1,
                                         marks: marks.marks, excludeLived: excludeLived)
        if years.isEmpty {
            nearest = await Memories.nearestMemoryDay(toMonth: c.month ?? 1, day: c.day ?? 1,
                                                       marks: marks.marks, excludeLived: excludeLived)
        }
        loaded = true
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 18) {
            ContentUnavailableView {
                Label("No memories on this day", systemImage: "calendar")
            } description: {
                Text("When you've traveled on \(date.formatted(.dateTime.month(.wide).day())) in another year, it'll show up here.")
            }
            if let nearest {
                Button { jumpTo(nearest) } label: {
                    Label("Jump to \(nearest.formatted(.dateTime.month(.wide).day()))", systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.controlTint)
                .foregroundStyle(Theme.controlForeground)
            }
        }
        .padding(.top, 60)
        .padding()
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - One year's card (the whole card opens the day's detail gallery)

private struct MemoryYearCard: View {
    let year: MemoryYear
    let accent: Color
    @State private var showDetail = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { showDetail = true } label: {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if !year.photos.isEmpty { photoPreview }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !year.places.isEmpty { placeChips }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(accent.opacity(0.15), lineWidth: 1))
        .sheet(isPresented: $showDetail) {
            NavigationStack { MemoryDayDetailView(year: year, accent: accent) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let iso = year.headline?.countryISO2 { Text(countryFlag(iso)).font(.largeTitle) }
            VStack(alignment: .leading, spacing: 2) {
                Text(MemoryFormat.headline(year)).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                Text(year.date.formatted(.dateTime.weekday(.wide).year())).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Text(yearsAgoText).font(.caption.weight(.semibold)).foregroundStyle(accent)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(accent.opacity(0.14), in: Capsule())
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
        }
    }

    /// A non-interactive preview; tapping anywhere on the card opens the full day gallery.
    private var photoPreview: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(year.photos.prefix(10).enumerated()), id: \.offset) { _, p in
                    AssetThumbnail(assetID: p.assetID, size: 96)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private var yearsAgoText: String {
        let now = Calendar.current.component(.year, from: .now)
        let diff = now - year.year
        if diff <= 0 { return String(localized: "This year") }
        return diff == 1 ? String(localized: "1 year ago") : String(localized: "\(diff) years ago")
    }

    private var placeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(year.places, id: \.id) { p in
                    NavigationLink(value: navValue(p)) { chip(p) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private func navValue(_ p: PlaceMark) -> PlacesNav {
        if p.kind == .country {
            return .country(iso2: normalizedISO2(p.countryISO2 ?? p.gazetteerID ?? ""), status: p.status)
        }
        return .mark(p)
    }

    private func chip(_ p: PlaceMark) -> some View {
        HStack(spacing: 5) {
            if p.kind == .country, let iso = p.countryISO2 {
                Text(countryFlag(iso)).font(.caption)
            } else {
                Image(systemName: p.kind.systemImage).font(.caption).foregroundStyle(accent)
            }
            Text(p.localizedName).font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(.primary)
            Image(systemName: "chevron.forward").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.secondary.opacity(0.12), in: Capsule())
    }
}

// MARK: - A day's full detail (year + location header, then a normal photo gallery)

private struct MemoryDayDetailView: View {
    let year: MemoryYear
    let accent: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                detailHeader
                if year.photos.isEmpty {
                    ContentUnavailableView("No photos that day", systemImage: "photo.on.rectangle.angled",
                                           description: Text("This place was on your map that day without photos."))
                        .padding(.top, 40)
                } else {
                    PhotoGrid(assetIDs: year.photoAssetIDs, metas: year.photoMetas, thumbSize: 110)
                }
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle(year.date.formatted(.dateTime.month(.wide).day().year()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private var detailHeader: some View {
        HStack(spacing: 14) {
            if let iso = year.headline?.countryISO2 { Text(countryFlag(iso)).font(.system(size: 46)) }
            VStack(alignment: .leading, spacing: 3) {
                Text(String(year.year)).font(.largeTitle.weight(.bold))
                Text(MemoryFormat.headline(year)).font(.title3).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Shared headline for a memory's finest place ("Lisbon, Portugal", or just "Portugal").
private enum MemoryFormat {
    @MainActor static func headline(_ year: MemoryYear) -> String {
        guard let h = year.headline else { return year.date.formatted(.dateTime.year()) }
        if h.kind == .country { return h.name }
        let country = h.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }
        return [h.name, country].compactMap { $0 }.joined(separator: ", ")
    }
}
