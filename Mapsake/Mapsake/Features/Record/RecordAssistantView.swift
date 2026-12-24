#if !os(tvOS) && !APPCLIP
import SwiftUI
import SwiftData
import OSLog

struct RecordAssistantView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var conversation: [RecordAssistantTurn] = []
    @State private var clarification: String?
    @State private var lastInputWasVoice = false
    @State private var resolutions: [RecordAssistantPlanner.Resolution] = []
    @State private var snapshot: RecordAssistantPlanner.Snapshot?
    @State private var plan: RecordAssistantPlanner.Plan?
    @State private var processing = false
    @State private var saved = false
    @State private var error: String?
    @State private var unavailable: String?
    @State private var work: Task<Void, Never>?
    @State private var workID = UUID()
    @State private var voice = RecordVoiceInput()
    @State private var voicePrefix = ""
    @State private var showManual = false
    @FocusState private var focused: Bool

    private var examples: [String] {
        [String(localized: "I visited Baku, Azerbaijan and Tbilisi, Georgia in October 2025."),
         String(localized: "Add Japan and Italy to my Next list."),
         String(localized: "I lived in California, United States."),
         String(localized: "Remove Paris, France from Visited and add Yellowstone National Park to Next."),
         String(localized: "Add JFK airport to Visited."),
         String(localized: "Set my home to Seattle, United States.")]
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        introduction
                        if let unavailable {
                            message(unavailable, icon: "info.circle")
                                .accessibilityIdentifier("record.assistant.unavailable")
                            Button("Manually Add Places") { showManual = true }
                        }
                        if submittedQuery.isEmpty {
                            examplesView
                        } else {
                            ForEach(Array(conversation.enumerated()), id: \.offset) { _, turn in
                                HStack {
                                    if turn.role == "user" { Spacer(minLength: 30) }
                                    Text(verbatim: turn.text).padding(14)
                                        .background(turn.role == "user" ? appState.accent.opacity(0.12) : Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                                    if turn.role != "user" { Spacer(minLength: 30) }
                                }
                            }
                        }
                        if processing {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text("Preparing your preview…").foregroundStyle(.secondary)
                            }.padding()
                        }
                        if !resolutions.isEmpty { choicesView }
                        if let plan { preview(plan) }
                        if saved {
                            Label("Changes saved", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green).font(.headline)
                                .accessibilityIdentifier("record.assistant.saved")
                        }
                        if clarification != nil {
                            Button("Cancel", role: .cancel) { reset() }
                                .accessibilityIdentifier("record.assistant.cancelClarification")
                        }
                        if let error {
                            message(error, icon: "exclamationmark.circle")
                            if resolutions.isEmpty && plan == nil && !conversation.isEmpty {
                                HStack {
                                    Button("Update") { editRequest() }.accessibilityIdentifier("record.assistant.update")
                                    Button("Cancel", role: .cancel) { reset() }.accessibilityIdentifier("record.assistant.cancel")
                                }.buttonStyle(.bordered)
                            }
                        }
                        if let voiceError = voice.error { message(voiceError, icon: "mic.slash") }
                        Color.clear.frame(height: 1).id("record.assistant.end")
                    }
                    .padding(20).frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: conversation.count) { _, _ in
                    scroll.scrollTo("record.assistant.end", anchor: .bottom)
                }
                .onChange(of: plan?.id) { _, id in
                    if id != nil { scroll.scrollTo("record.assistant.preview", anchor: .top) }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .navigationTitle("Record with Apple Intelligence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 12) {
                        Button("Close") { cancelWork(); dismiss() }.keyboardShortcut(.cancelAction)
                        HStack(spacing: 6) {
                            Image(systemName: "apple.intelligence").symbolRenderingMode(.multicolor)
                                .accessibilityHidden(true)
                            Text("Tell Mapsake what to change").font(.subheadline.weight(.semibold))
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .task { refreshAvailability() }
            .sheet(isPresented: $showManual) {
                ManualAddSheet().environment(appState).environment(marks)
            }
            .onChange(of: query) { _, _ in
                // Editing a command always invalidates its old approval button.
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { plan = nil; resolutions = []; snapshot = nil; saved = false }
            }
            .onChange(of: voice.transcript) { _, text in
                query = [voicePrefix, text].filter { !$0.isEmpty }.joined(separator: " ")
            }
            .onChange(of: voice.completionID) { _, _ in
                guard scenePhase == .active, !processing, !voice.completedTranscript.isEmpty else { return }
                query = [voicePrefix, voice.completedTranscript].filter { !$0.isEmpty }.joined(separator: " ")
                submit(fromVoice: true)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { cancelWork() }
                if phase == .inactive && voice.isListening { voice.stop() }
                if phase == .active { refreshAvailability() }
            }
            .onDisappear { cancelWork() }
        }
        .tint(appState.accent)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add or remove places in Visited, Lived, or Next, or change your primary home. Every change is reviewed before saving.")
                .foregroundStyle(.secondary)
            Label("Processed privately on this device", systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var examplesView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try saying or typing").font(.subheadline.weight(.semibold))
            ForEach(examples, id: \.self) { example in
                Button {
                    query = example; focused = true
                } label: {
                    Text(verbatim: example).font(.subheadline)
                        .multilineTextAlignment(.leading).foregroundStyle(.primary)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain).disabled(unavailable != nil || processing)
            }
        }
    }

    private var choicesView: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(resolutions.filter(\.needsChoice)) { resolution in
                VStack(alignment: .leading, spacing: 8) {
                    Text("Choose the place for \(resolution.request.name)").font(.headline)
                    if resolution.candidates.isEmpty {
                        Text("No matching place was found. Add a country or region to your request and review again.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(resolution.candidates) { place in
                            Button {
                                if let index = resolutions.firstIndex(where: { $0.id == resolution.id }) {
                                    resolutions[index].selectedID = place.id
                                    rebuildPreview()
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: place.localizedName).font(.subheadline.weight(.semibold))
                                    Text(verbatim: "\(place.kind.title) · \(place.localizedSubtitle)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            }.buttonStyle(.bordered)
                        }
                    }
                }
                .padding(14).background(.background, in: RoundedRectangle(cornerRadius: 18))
            }
            if plan == nil {
                HStack {
                    Button("Update") { editRequest() }.accessibilityIdentifier("record.assistant.update")
                    Button("Cancel", role: .cancel) { reset() }.accessibilityIdentifier("record.assistant.cancel")
                }.buttonStyle(.bordered)
            }
        }
    }

    private func preview(_ plan: RecordAssistantPlanner.Plan) -> some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            Text("Review changes").font(.title3.bold())
                .id("record.assistant.preview")
                .accessibilityIdentifier("record.assistant.preview")
            if !plan.hasChanges {
                Text("These places already match your request. Nothing needs to change.")
                    .foregroundStyle(.secondary)
            }
            if plan.changesHome {
                Label(plan.homeAfter?.name == nil
                      ? String(localized: "Clear primary home")
                      : String(localized: "Set primary home"), systemImage: "house.fill")
                    .font(.headline)
                if let name = plan.homeAfter?.name { Text(verbatim: name) }
                if let name = plan.snapshot.home?.name {
                    Text("Current home: \(name)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if plan.changes.contains(where: \.automatic) {
                Text("Missing parent regions, countries, and continents are included below.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if plan.linkedTripCount > 0 {
                Text("Some removed records are linked to saved trips. Their existing trip links will remain available for recovery.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(plan.changes) { change in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: change.action == .add ? "plus.circle.fill" : "minus.circle.fill")
                        .foregroundStyle(change.action == .add ? Color.green : Color.red)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        let status = TravelStatus(rawValue: change.row.status) ?? .visited
                        Text(change.action == .add
                             ? String(localized: "Add \(change.row.name) to \(status.title)")
                             : String(localized: "Remove \(change.row.name) from \(status.title)"))
                            .font(.subheadline.weight(.semibold))
                        Text(verbatim: placeCaption(change.row))
                            .font(.caption).foregroundStyle(.secondary)
                        if let start = change.row.startDate {
                            Text(verbatim: "\(start.formatted(date: .abbreviated, time: .omitted)) – \((change.row.endDate ?? start).formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let note = change.row.note, !note.isEmpty {
                            Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
                        }
                        if change.automatic { Text("Included parent place").font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                }
                Divider()
            }
            ViewThatFits(in: .horizontal) {
                HStack { reviewButtons(plan) }
                VStack(alignment: .leading) { reviewButtons(plan) }
            }
        }
        .padding(16).background(.background, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private func reviewButtons(_ plan: RecordAssistantPlanner.Plan) -> some View {
        Button("Update") { editRequest() }.buttonStyle(.bordered).accessibilityIdentifier("record.assistant.update")
        Button("Cancel", role: .cancel) { reset() }
            .buttonStyle(.bordered).accessibilityIdentifier("record.assistant.cancel")
        Button("Approve changes") { approve(plan) }.buttonStyle(.borderedProminent)
            .tint(Theme.controlTint).foregroundStyle(Theme.controlForeground)
            .disabled(!plan.hasChanges || processing || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("record.assistant.approve")
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if voice.isListening { Label("Listening on this device…", systemImage: "waveform").font(.caption) }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Describe the places to change", text: $query, axis: .vertical)
                    .lineLimit(1...5).focused($focused).padding(12)
                    .background(.background, in: RoundedRectangle(cornerRadius: 16))
                    .disabled(processing || unavailable != nil || voice.isListening)
                    .accessibilityIdentifier("record.assistant.input")
                Button {
                    focused = false
                    if voice.isListening { voice.finish() }
                    else if voice.isStarting { voice.stop() }
                    else {
                        voicePrefix = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        work = Task { await voice.start(locale: locale) }
                    }
                } label: {
                    Image(systemName: voice.isListening ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.system(size: 34)).frame(minWidth: 44, minHeight: 44)
                        .foregroundStyle(voice.isListening ? Color.red : appState.accent)
                }
                .disabled(processing || unavailable != nil)
                .accessibilityLabel(voice.isListening
                                    ? String(localized: "Stop voice input")
                                    : String(localized: "Start voice input"))
                .accessibilityIdentifier("record.assistant.microphone")
                Button { submit() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 34))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || processing || voice.isListening || voice.isStarting || unavailable != nil)
                .accessibilityLabel("Review request").accessibilityIdentifier("record.assistant.submit")
                .keyboardShortcut(.return, modifiers: .command)
            }
            if processing { Button("Cancel") { cancelWork() } }
        }
        .padding(12).frame(maxWidth: 704).frame(maxWidth: .infinity).background(.bar)
    }

    private func message(_ text: String, icon: String) -> some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: icon) }
            .font(.subheadline).foregroundStyle(.secondary).padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    private func placeCaption(_ row: BackupService.MarkDTO) -> String {
        let destination = FeaturedDestinationCatalog.destinations.first { "destination:\($0.id)" == row.gazetteerID }
        let kind = destination?.kind.rowTitle ?? (PlaceKind(rawValue: row.kind) ?? .custom).title
        return [kind, row.subtitle ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func refreshAvailability() { unavailable = RecordAssistantInterpreter.unavailability(locale: locale) }

    private func submit(fromVoice: Bool = false) {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !processing else { return }
        if clarification == nil { conversation = [] }
        let priorContext = conversation
        lastInputWasVoice = fromVoice
        Log.feature("record.submit", "started", detail: fromVoice ? "voice" : "text")
        clarification = nil
        cancelWork(); error = nil; saved = false; plan = nil; resolutions = []; snapshot = nil
        submittedQuery = input; query = ""
        conversation.append(.init(role: "user", text: input))
        focused = false; processing = true
        let id = UUID(); workID = id
        let text = submittedQuery, status = appState.currentStatus
        work = Task { @MainActor in
            defer { if workID == id { processing = false; work = nil } }
            do {
                let requests = try await RecordAssistantInterpreter.interpret(text, status: status, locale: locale, context: priorContext)
                try Task.checkCancellation()
                guard workID == id else { return }
                let reviewed = try RecordAssistantPlanner.snapshot(context: context, profileID: marks.profile?.id)
                let choices = try RecordAssistantPlanner.resolve(requests, snapshot: reviewed)
                snapshot = reviewed; resolutions = choices
                rebuildPreview()
            } catch let followUp as RecordAssistantClarification {
                guard workID == id else { return }
                clarification = followUp.question
                conversation.append(.init(role: "assistant", text: followUp.question))
                processing = false
                Log.feature("record.clarification", "requested")
                if lastInputWasVoice, scenePhase == .active {
                    voicePrefix = ""
                    await voice.start(locale: locale)
                } else { focused = true }
            } catch is CancellationError {
                Log.feature("record.interpret", "cancelled")
            } catch {
                guard workID == id else { return }
                self.error = (error as? RecordAssistantError)?.localizedDescription
                    ?? String(localized: "Your request could not be interpreted. Try naming the places and the list you want to change.")
                Log.feature("record.interpret", "failed", detail: RecordAssistantInterpreter.failureCode(error), error: error)
            }
        }
    }

    private func rebuildPreview() {
        guard let snapshot, !resolutions.contains(where: \.needsChoice) else {
            plan = nil; Log.feature("record.preview", "awaiting_place_choice", count: resolutions.filter(\.needsChoice).count); return
        }
        do {
            plan = try RecordAssistantPlanner.preview(resolutions, snapshot: snapshot); error = nil
            Log.feature("record.preview", "prepared", count: plan?.changes.count ?? 0)
        }
        catch {
            plan = nil; self.error = error.localizedDescription
            Log.feature("record.preview", "failed", detail: RecordAssistantInterpreter.failureCode(error), error: error)
        }
    }

    private func editRequest() {
        cancelWork()
        let editable = RecordAssistantInterpreter.userRequests(conversation).joined(separator: "\n")
        plan = nil; resolutions = []; snapshot = nil; error = nil; saved = false
        query = editable; clarification = nil; conversation = []; focused = true
        Log.feature("record.review", "editing")
    }

    private func approve(_ plan: RecordAssistantPlanner.Plan) {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !processing, !voice.isListening, !voice.isStarting else { return }
        do {
            // Pending UI edits must be reviewed again rather than committed as a side effect.
            guard !context.hasChanges else { throw RecordAssistantError.changed }
            try RecordAssistantPlanner.apply(plan, container: context.container)
            marks.reload(deduplicating: false)
            self.plan = nil; resolutions = []; snapshot = nil; saved = true; error = nil
            Log.feature("record.approval", "saved", count: plan.changes.count)
        } catch {
            self.plan = nil; self.error = error.localizedDescription
            Log.feature("record.approval", "failed", detail: RecordAssistantInterpreter.failureCode(error), error: error)
        }
    }

    private func cancelWork() {
        workID = UUID(); work?.cancel(); work = nil; processing = false; voice.stop()
    }
    private func reset() {
        Log.feature("record.review", "cancelled")
        cancelWork(); plan = nil; resolutions = []; snapshot = nil
        query = ""; submittedQuery = ""; conversation = []; clarification = nil; error = nil; voice.error = nil; saved = false
    }
}
#endif
