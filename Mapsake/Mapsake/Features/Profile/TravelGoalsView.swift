import SwiftUI
import SwiftData
import OSLog

struct TravelGoalsView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var records: [SyncedConfigurationRecord]
    @State private var editing: TravelGoal?
    @State private var deleting: GoalDeletionRequest?
    @State private var error: String?
    @State private var explanation: MetricExplanation?
    @State private var showHistory = false
    @State private var now = Date.now
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ScaledMetric(relativeTo: .largeTitle) private var progressSize: CGFloat = 46
    private var goals: [TravelGoal] {
        TravelPersonalization.winners(records).filter { $0.key.hasPrefix(TravelPersonalization.prefix + "goal.") }.values.compactMap {
            TravelPersonalization.decode(TravelGoal.self, record: $0)
        }.sorted { $0.endDate == $1.endDate ? $0.id.uuidString < $1.id.uuidString : $0.endDate < $1.endDate }
    }
    private var visibleGoals: [TravelGoal] {
        let filtered = goals.filter { ($0.state(progress: $0.contributingIdentities(marks.marks, now: now).count, now: now) != .active) == showHistory }
        return showHistory ? Array(filtered.reversed()) : filtered
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Picker("Goals", selection: $showHistory) {
                    Text("Active").tag(false)
                    Text("History").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("goals.lifecycle")
                if goals.isEmpty {
                    ContentUnavailableView("Where will this year take you?", systemImage: "globe.americas",
                        description: Text("Set a destination goal and watch your travels bring it closer."))
                }
                if !goals.isEmpty && visibleGoals.isEmpty {
                    ContentUnavailableView(showHistory ? String(localized: "No goal history yet") : String(localized: "No active goals"), systemImage: "target")
                }
                ForEach(visibleGoals) { goal in
                    goalCard(goal)
                }
                Button(action: addGoal) {
                    Label("Create a goal", systemImage: "plus.circle.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding()
                        .background(appState.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
                }.buttonStyle(.plain).accessibilityIdentifier("goals.create")
                Text("Goals count new places you visit or live in during the goal period. Planned places remain in Next until you visit.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding().frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .background(Theme.background).navigationTitle("Goals")
        .task(id: "\(marks.revision)|\(records.map { "\($0.key)|\($0.updatedAt.timeIntervalSinceReferenceDate)|\($0.isTombstone)" }.sorted())") {
            while !Task.isCancelled {
                now = .now
                guard let deadline = goals.filter({ $0.state(progress: $0.contributingIdentities(marks.marks, now: now).count, now: now) == .active }).map(\.endDate).min() else { return }
                do { try await Task.sleep(for: .seconds(max(0.01, min(86_400, deadline.timeIntervalSinceNow + 0.01)))) } catch { return }
            }
        }
        .onChange(of: phase) { _, phase in if phase == .active { now = .now } }
        .sheet(item: $explanation) { MetricExplanationView(explanation: $0).environment(marks) }
        .sheet(item: $editing) { goal in
            TravelGoalEditor(goal: goal, isNew: TravelPersonalization.winners(records)[TravelPersonalization.goalKey(goal.id)] == nil) { value, recovery in
                try TravelPersonalization.save(value, key: TravelPersonalization.goalKey(value.id), container: context.container, expected: recovery.revision)
                recovery.complete()
                showHistory = value.state(progress: value.progress(marks.marks)) != .active
                editing = nil
            }
        }
        .confirmationDialog("Delete this goal?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete goal", role: .destructive) {
                guard let request = deleting else { return }
                do { try TravelPersonalization.write(nil, key: TravelPersonalization.goalKey(request.goal.id), container: context.container, expected: request.revision) }
                catch { self.error = error.localizedDescription; Log.data.error("Goal deletion failed: \(error.localizedDescription)") }
                deleting = nil
            }
        } message: { Text("Your places and travel history are kept.") }
        .alert("Couldn't save changes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func addGoal() {
        editing = TravelGoal(title: "", kind: PlaceKind.country.rawValue, target: 5, startDate: .now,
            endDate: Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now,
            baseline: TravelGoal.identities(marks.marks, kind: .country))
    }

    private func goalCard(_ goal: TravelGoal) -> some View {
        let revision = PersonalizationRevision(TravelPersonalization.winners(records)[TravelPersonalization.goalKey(goal.id)])
        let progress = goal.contributingIdentities(marks.marks, now: now).count
        let state = goal.state(progress: progress, now: now)
        let complete = progress >= goal.target
        let progressLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(goal.title, systemImage: complete ? "checkmark.seal.fill" : "target").font(.headline)
                Spacer()
                Menu {
                    Button("Edit goal") { editing = goal }
                    Button("Repeat goal", systemImage: "repeat") {
                        do {
                            let repeated = try goal.repeated(marks: marks.marks)
                            try TravelPersonalization.save(repeated, key: TravelPersonalization.goalKey(repeated.id), container: context.container,
                                expected: PersonalizationRevision(nil), historyTitle: String(localized: "Repeat goal"))
                            showHistory = false
                        } catch { self.error = error.localizedDescription }
                    }
                    Button(goal.archivedAt == nil ? String(localized: "Archive goal") : String(localized: "Restore goal"), systemImage: "archivebox") {
                        var value = goal
                        value.archivedAt = goal.archivedAt == nil ? .now : nil
                        do {
                            try TravelPersonalization.save(value, key: TravelPersonalization.goalKey(goal.id), container: context.container,
                                expected: revision, historyTitle: goal.archivedAt == nil
                                    ? String(localized: "Archive goal") : String(localized: "Restore goal"))
                        } catch { self.error = error.localizedDescription }
                    }
                    Button("Delete goal", role: .destructive) {
                        deleting = GoalDeletionRequest(goal: goal, revision: revision)
                    }
                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Goal actions")
            }
            Button { explanation = MetricExplanationProjection.goal(goal, marks: marks.marks) } label: {
              progressLayout {
                Text(progress.formatted()).font(.system(size: progressSize, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text("of \(goal.target)").font(.title3).foregroundStyle(.secondary)
                if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                Image(systemName: "info.circle").font(.title2)
              }
            }.buttonStyle(.plain).accessibilityLabel("Explain goal progress")
             .accessibilityValue(Text("\(progress) of \(goal.target)"))
            ProgressView(value: Double(min(progress, goal.target)), total: Double(max(1, goal.target))).tint(appState.accent)
            HStack {
                Text(PlaceKind(rawValue: goal.kind)?.pluralTitle ?? "")
                Spacer()
                Text(goal.endDate, style: .date)
            }.font(.caption).foregroundStyle(.secondary)
            if state != .active { Text(state.title).font(.subheadline.bold()).foregroundStyle(appState.accent) }
        }
        .padding(22).background(appState.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(appState.accent.opacity(0.20)))
    }
}

private struct GoalDeletionRequest {
    var goal: TravelGoal
    var revision: PersonalizationRevision
}

private struct TravelGoalEditor: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @State var goal: TravelGoal
    @State private var duration = 1
    @State private var years = true
    @State private var draftRecovery = PersonalDraftController()
    @State private var error: String?
    @State private var initialized = false
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var records: [SyncedConfigurationRecord]
    let draftKey: String
    let save: (TravelGoal, PersonalDraftController) throws -> Void
    private let kinds: [PlaceKind] = [.country, .region, .city, .airport]

    init(goal: TravelGoal, isNew: Bool, save: @escaping (TravelGoal, PersonalDraftController) throws -> Void) {
        _goal = State(initialValue: goal)
        draftKey = isNew ? "personal.goal.new" : TravelPersonalization.goalKey(goal.id)
        let months = max(1, Calendar.current.dateComponents([.month], from: goal.startDate, to: goal.endDate).month ?? 12)
        let wholeYears = months >= 12 && months.isMultiple(of: 12)
        _years = State(initialValue: wholeYears)
        _duration = State(initialValue: min(wholeYears ? 20 : 240, wholeYears ? months / 12 : months))
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Your goal") {
                    TextField("Give your goal a name", text: $goal.title)
                    Picker("Places", selection: Binding(get: { goal.kind }, set: { raw in
                        goal.kind = raw
                        goal.baseline = TravelGoal.identities(marks.marks, kind: PlaceKind(rawValue: raw) ?? .country)
                    })) {
                        ForEach(kinds) { Text($0.pluralTitle).tag($0.rawValue) }
                    }
                    Stepper("Target: \(goal.target)", value: $goal.target, in: 1...1000)
                }
                Section("Time to explore") {
                    DatePicker("Starts", selection: Binding(get: { goal.startDate }, set: { goal.startDate = $0; updateEnd() }), displayedComponents: .date)
                    Picker("Period", selection: Binding(get: { years }, set: { years = $0; updateEnd() })) {
                        Text("Years").tag(true); Text("Months").tag(false)
                    }.pickerStyle(.segmented)
                    Stepper("Duration: \(duration)", value: Binding(get: { duration }, set: { duration = $0; updateEnd() }), in: 1...(years ? 20 : 240))
                    DatePicker("Ends", selection: $goal.endDate, in: goal.startDate..., displayedComponents: .date)
                }
            }
            .navigationTitle("Your next chapter")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var value = goal
                        if value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            value.title = String(localized: "A world of possibilities")
                        }
                        value.title = String(value.title.prefix(200))
                        do { try save(value, draftRecovery) }
                        catch {
                            self.error = error.localizedDescription
                            Log.data.error("Goal save failed: \(error.localizedDescription, privacy: .public)")
                        }
                    }.disabled(goal.endDate < goal.startDate || !draftRecovery.canSave)
                }
            }
            .onAppear {
                guard !initialized else { return }
                if draftKey != "personal.goal.new" {
                    guard let saved = TravelPersonalization.decode(TravelGoal.self,
                        record: TravelPersonalization.winners(records)[draftKey]) else {
                        error = PersonalizationError.changedSinceEditing.localizedDescription
                        return
                    }
                    goal = saved
                    updateDurationControls()
                }
                initialized = true
            }
            .onChange(of: draftRecovery.recoveryPresented) { old, new in
                if old && !new {
                    updateDurationControls()
                }
            }
            .alert("Couldn't save changes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .personalDraft($goal, key: draftKey, records: records, ready: initialized, controller: draftRecovery) { value in
                [value.title, PlaceKind(rawValue: value.kind)?.pluralTitle ?? "",
                 String(localized: "Target: \(value.target)"),
                 value.startDate.formatted(date: .abbreviated, time: .omitted),
                 value.endDate.formatted(date: .abbreviated, time: .omitted)].joined(separator: "\n")
            }
        }
    }
    private func updateDurationControls() {
        let months = max(1, Calendar.current.dateComponents([.month], from: goal.startDate, to: goal.endDate).month ?? 12)
        years = months >= 12 && months.isMultiple(of: 12)
        duration = min(years ? 20 : 240, years ? months / 12 : months)
    }
    private func updateEnd() {
        goal.endDate = Calendar.current.date(byAdding: years ? .year : .month, value: duration, to: goal.startDate) ?? goal.startDate
    }
}
