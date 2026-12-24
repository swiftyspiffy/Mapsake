//
//  BatchFileImportView.swift
//  Mapsake
//
//  Builds one ordered import from any mix of local Files documents and remote web addresses.
//  Remote sources are downloaded before handoff; ImportModel then parses every document and shows
//  one combined country review before the first write.
//

import SwiftUI
import UniformTypeIdentifiers
import OSLog

nonisolated enum BatchImportOrigin: Equatable, Sendable {
    case local(URL)
    case remote(String)
}

nonisolated enum BatchImportPreparation: Equatable, Sendable {
    case waiting
    case loading
    case ready
    case failed(String)
}

nonisolated struct BatchImportItem: Identifiable, Equatable, Sendable {
    var id = UUID()
    var origin: BatchImportOrigin
    var displayName: String
    var preparedURL: URL?
    var preparation: BatchImportPreparation
    var fileType: ImportTemplateFileType?
    var templateID: UUID?
    var gpxStatus = TravelStatus.visited.rawValue

    nonisolated static func local(_ url: URL, displayName: String? = nil) -> Self {
        Self(origin: .local(url), displayName: displayName ?? url.lastPathComponent,
             preparedURL: url, preparation: .ready,
             fileType: BatchImportInput.detectedFileType(fileName: displayName ?? url.lastPathComponent, url: url),
             templateID: nil)
    }

    nonisolated static func remote(_ value: String) -> Self {
        let candidates = try? ImportRemoteFileLoader.candidateURLs(value)
        let candidate = candidates?.first
        let path = candidate?.lastPathComponent ?? ""
        let name = !path.isEmpty ? path : (candidate?.host ?? value)
        return Self(origin: .remote(value), displayName: name,
                    preparedURL: nil, preparation: .waiting,
                    fileType: BatchImportInput.detectedFileType(fileName: name), templateID: nil)
    }

    var title: String { displayName }

    var detail: String {
        switch origin {
        case .local: return String(localized: "From Files")
        case .remote(let value): return value
        }
    }
}

nonisolated enum BatchImportInput {
    nonisolated static let maximumSources = 25

    nonisolated static func URLs(in value: String) -> [String] {
        value.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    nonisolated static func detectedFileType(fileName: String, url: URL? = nil) -> ImportTemplateFileType? {
        let ext = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        if let type = ImportTemplateFileType.allCases.first(where: { $0.fileExtensions.contains(ext) }) {
            return type
        }
        guard let url, let data = try? Data(contentsOf: url, options: [.mappedIfSafe]), !data.isEmpty else {
            return nil
        }
        if data.starts(with: [0x50, 0x4b]) { return .excel }
        let prefix = String(decoding: data.prefix(1_024), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if prefix.hasPrefix("{") || prefix.hasPrefix("[") { return .json }
        if prefix.hasPrefix("<!doctype html") || prefix.hasPrefix("<html") || prefix.contains("<table") {
            return .html
        }
        return .csv
    }
}

@MainActor
private final class BatchImportTemporaryFiles {
    private var urls: Set<URL> = []
    private var handedOff = false

    func track(_ url: URL) {
        guard TemporaryFileStore.isManaged(url) else { return }
        urls.insert(url)
    }

    func remove(_ url: URL?) {
        guard let url else { return }
        urls.remove(url)
        TemporaryFileStore.remove(url)
    }

    func releaseToImporter() {
        handedOff = true
        urls.removeAll()
    }

    func reclaim(_ values: [URL]) {
        handedOff = false
        values.forEach(track)
    }

    deinit {
        guard !handedOff else { return }
        urls.forEach(TemporaryFileStore.remove)
    }
}

struct BatchFileImportView: View {
    private enum FilePickerRoute { case sources, templateSample }
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(ImportCoordinator.self) private var importer
    @State private var templateStore = ImportTemplateStore.shared

    @State private var items: [BatchImportItem] = []
    @State private var urlInput = ""
    @State private var showFilePicker = false
    @State private var filePickerRoute: FilePickerRoute?
    @State private var showURLPrompt = false
    @State private var templateURLInput = ""
    @State private var showTemplateURLPrompt = false
    @State private var isGeneratingTemplate = false
    @State private var generatedTemplate: ImportTemplate?
    @State private var isPreparing = false
    @State private var preparationProgress = 0
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State private var preparationTask: Task<Void, Never>?
    @State private var templateGenerationTask: Task<Void, Never>?
    @State private var temporaryFiles = BatchImportTemporaryFiles()

    private var remainingCapacity: Int { max(0, BatchImportInput.maximumSources - items.count) }
    private var remoteCount: Int {
        items.filter { if case .remote = $0.origin { true } else { false } }.count
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Button { filePickerRoute = .sources; showFilePicker = true } label: {
                        Label("Files", systemImage: "doc.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isPreparing || remainingCapacity == 0)
                    .accessibilityIdentifier("batchImport.addFiles")

                    Button { showURLPrompt = true } label: {
                        Label("Web URL", systemImage: "globe")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isPreparing || remainingCapacity == 0)
                    .accessibilityIdentifier("batchImport.showURLPrompt")
                }

                if items.isEmpty {
                    ContentUnavailableView(
                        "No sources yet",
                        systemImage: "tray.and.arrow.down",
                        description: Text("Add files, web addresses, or a mix of both.")
                    )
                } else {
                    ForEach($items) { item in
                        sourceRow(item)
                    }
                    .onDelete(perform: deleteItems)
                    .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                }
            } header: {
                HStack {
                    Text("Sources")
                    Spacer()
                    Text(verbatim: "\(items.count) / \(BatchImportInput.maximumSources)")
                        .accessibilityLabel(String(items.count))
                        .accessibilityIdentifier("batchImport.sourceCount")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Files can come from this device, iCloud Drive, or another Files provider. Web addresses may use HTTP, HTTPS, or no scheme and are limited to 25 MB.")
                    Text("Sources are processed in this order. If several lossless backups include settings, the last source wins.")
                }
            }

            Section {
                NavigationLink {
                    ImportTemplateManagerView(initialFileType: suggestedManagerFileType)
                } label: {
                    Label("Manage templates", systemImage: "doc.text.magnifyingglass")
                }
                .accessibilityIdentifier("batchImport.manageTemplates")
            } header: {
                Text("Mapping template")
            } footer: {
                Text("Each source uses a template for its file type. Mapsake remembers the last template you use for CSV, JSON, Excel, and HTML.")
            }

            Section {
                HStack(spacing: 12) {
                    Button { filePickerRoute = .templateSample; showFilePicker = true } label: {
                        Label("Files", systemImage: "doc.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isGeneratingTemplate || isPreparing)
                    .accessibilityIdentifier("batchImport.generateTemplateFile")

                    Button { showTemplateURLPrompt = true } label: {
                        Label("Web URL", systemImage: "globe")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isGeneratingTemplate || isPreparing)
                    .accessibilityIdentifier("batchImport.generateTemplateURL")
                }

                if isGeneratingTemplate {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .accessibilityIdentifier("batchImport.generatingTemplate")
                }
            } header: {
                Label("Generate template", systemImage: "wand.and.stars")
            } footer: {
                Text("Choose a sample file or web URL. Mapsake detects its structure, field mappings, and date/time format, then opens a template for you to review before saving.")
            }

            Section {
                Button { prepareAndImport() } label: {
                    HStack {
                        Label("Review sources", systemImage: "checklist.checked")
                        Spacer()
                        if isPreparing {
                            ProgressView(value: Double(preparationProgress), total: Double(max(1, remoteCount)))
                                .frame(width: 54)
                        }
                    }
                }
                .disabled(items.isEmpty || isPreparing)
                .accessibilityIdentifier("batchImport.start")
            } footer: {
                Text("Web files are downloaded first. Mapsake then combines every place into one review; nothing is added until you confirm it.")
            }

        }
        .navigationTitle("Import files and URLs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !items.isEmpty { EditButton() } }
        .tint(Theme.controlTint)
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: allowedTypes,
            allowsMultipleSelection: true,
            onCompletion: handleFilePickerResult
        )
        .sheet(item: $generatedTemplate) { template in
            NavigationStack {
                ImportTemplateEditorView(initialTemplate: template, showsCancelButton: true) { value in
                    let diagnostics = templateStore.upsert(value)
                    if !diagnostics.contains(where: { $0.severity == .error }) {
                        generatedTemplate = nil
                    }
                }
            }
            .environment(appState)
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK") {}
        } message: {
            Text(alertMessage)
        }
        .alert("Web URL", isPresented: $showURLPrompt) {
            TextField("example.com/travels.csv", text: $urlInput)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .accessibilityIdentifier("batchImport.urlInput")
            Button("Cancel", role: .cancel) { urlInput = "" }
            Button("Add") { addURLs() }
                .disabled(BatchImportInput.URLs(in: urlInput).isEmpty)
        }
        .alert("Web URL", isPresented: $showTemplateURLPrompt) {
            TextField("example.com/travels.csv", text: $templateURLInput)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .accessibilityIdentifier("batchImport.templateURLInput")
            Button("Cancel", role: .cancel) { templateURLInput = "" }
            Button("Generate template") { generateTemplateFromURL() }
                .disabled(BatchImportInput.URLs(in: templateURLInput).count != 1)
        }
        // Inject everything the review reads, matching the app-level import cover. This cover opens
        // from inside the Record or Settings sheet, so it must not rely on inheriting MarkController,
        // which the review reads as soon as it opens.
        .fullScreenCover(isPresented: batchImportPresented) {
            if let model = importer.model {
                ImportView(model: model, coordinator: importer)
                    .environment(appState)
                    .environment(marks)
                    .onAppear { Log.imports.info("Batch import review presented with app and mark environments") }
            }
        }
        .onAppear {
            restoreReturnedBatchIfNeeded()
            ensureTemplateSelections()
        }
        .onChange(of: templateStore.templates) { _, _ in ensureTemplateSelections() }
        .onChange(of: importer.presented) { _, presented in
            if !presented { restoreReturnedBatchIfNeeded() }
        }
        .onDisappear {
            preparationTask?.cancel()
            templateGenerationTask?.cancel()
        }
    }

    private var suggestedManagerFileType: ImportTemplateFileType {
        items.compactMap(\.fileType).first ?? .csv
    }

    private var batchImportPresented: Binding<Bool> {
        Binding(
            get: { importer.presented && importer.returnsToBatch },
            set: { presented in
                if !presented, importer.presented, importer.returnsToBatch {
                    importer.returnToBatch()
                }
            }
        )
    }

    private var allowedTypes: [UTType] {
        var types: [UTType] = [.json, .commaSeparatedText, .html, .plainText, .data]
        if let xlsx = UTType(filenameExtension: "xlsx") { types.append(xlsx) }
        return types
    }

    @ViewBuilder
    private func sourceRow(_ item: Binding<BatchImportItem>) -> some View {
        let value = item.wrappedValue
        let templates = value.fileType.map(templateStore.templates(for:)) ?? []
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: {
                    switch value.origin {
                    case .local: "doc.fill"
                    case .remote: "globe"
                    }
                }())
                .foregroundStyle(appState.accent)
                .frame(width: 24)

                VStack(alignment: .leading, spacing: 3) {
                    Text(value.title).lineLimit(1)
                    Text(value.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    if case .failed(let message) = value.preparation {
                        Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
                    }
                }
                Spacer()
                switch value.preparation {
                case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
                case .loading: ProgressView()
                case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }

            Divider()

            HStack {
                Text("File type").foregroundStyle(.secondary)
                Spacer()
                Picker("File type", selection: Binding(
                    get: { item.wrappedValue.fileType },
                    set: { newType in
                        item.wrappedValue.fileType = newType
                        item.wrappedValue.templateID = newType.flatMap { templateStore.preferredTemplate(for: $0)?.id }
                    }
                )) {
                    Text("Automatic").tag(Optional<ImportTemplateFileType>.none)
                    ForEach(ImportTemplateFileType.allCases) { type in
                        Text(type.title).tag(Optional(type))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .accessibilityIdentifier("batchImport.fileType.\(value.id.uuidString)")
            }

            if item.wrappedValue.fileType == .gpx {
                Picker("Add places to", selection: item.gpxStatus) {
                    Text("Visited").tag(TravelStatus.visited.rawValue)
                    Text("Next").tag(TravelStatus.next.rawValue)
                }.pickerStyle(.segmented)
            }
            HStack {
                Text("Template").foregroundStyle(.secondary)
                Spacer()
                if templates.isEmpty {
                    Text("No templates").foregroundStyle(.secondary)
                } else {
                    Picker("Template", selection: item.templateID) {
                        ForEach(templates) { template in
                            Text(template.name).tag(Optional(template.id))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("batchImport.template.\(value.id.uuidString)")
                }
            }

            if let selectedID = item.wrappedValue.templateID,
               let selectedTemplate = templates.first(where: { $0.id == selectedID }) {
                NavigationLink {
                    ImportFormatGuideView(template: selectedTemplate)
                } label: {
                    Label("View file format examples", systemImage: "tablecells")
                        .font(.subheadline)
                }
                .accessibilityIdentifier("batchImport.example.\(value.id.uuidString)")
            }
        }
        .accessibilityIdentifier("batchImport.source.\(value.id.uuidString)")
    }

    private func handlePickedFiles(_ result: Result<[URL], Error>) {
        guard case .success(let pickedURLs) = result else { return }
        var failures: [String] = []
        let capacity = remainingCapacity
        for picked in pickedURLs.prefix(capacity) {
            let scoped = picked.startAccessingSecurityScopedResource()
            let size = (try? picked.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= ImportTemplateEngine.maximumFileBytes else {
                failures.append(picked.lastPathComponent)
                if scoped { picked.stopAccessingSecurityScopedResource() }
                continue
            }
            let copy = TemporaryFileStore.makeURL(fileName: picked.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: picked, to: copy)
                temporaryFiles.track(copy)
                items.append(.local(copy, displayName: picked.lastPathComponent))
                ensureTemplateSelection(at: items.index(before: items.endIndex))
            } catch {
                failures.append(picked.lastPathComponent)
                TemporaryFileStore.remove(copy)
            }
            if scoped { picked.stopAccessingSecurityScopedResource() }
        }
        if pickedURLs.count > capacity {
            failures.append(String(localized: "You can import up to 25 sources at once."))
        }
        if !failures.isEmpty {
            show(
                title: String(localized: "Some files weren't added"),
                message: failures.joined(separator: "\n")
            )
        }
    }

    private func handleFilePickerResult(_ result: Result<[URL], Error>) {
        let route = filePickerRoute
        filePickerRoute = nil
        switch route {
        case .sources:
            handlePickedFiles(result)
        case .templateSample:
            switch result {
            case .success(let urls):
                guard let first = urls.first else { return }
                handleTemplateFile(.success(first))
            case .failure(let error):
                handleTemplateFile(.failure(error))
            }
        case nil:
            break
        }
    }

    private func handleTemplateFile(_ result: Result<URL, Error>) {
        guard case .success(let picked) = result else { return }
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let size = (try? picked.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= ImportTemplateEngine.maximumFileBytes else {
            show(title: String(localized: "Couldn't prepare this import"),
                 message: ImportTemplateEngineError.fileTooLarge.localizedDescription)
            return
        }
        let copy = TemporaryFileStore.makeURL(fileName: picked.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: picked, to: copy)
            temporaryFiles.track(copy)
            generateTemplate(from: copy, sourceName: picked.lastPathComponent)
        } catch {
            TemporaryFileStore.remove(copy)
            show(title: String(localized: "Couldn't prepare this import"), message: error.localizedDescription)
        }
    }

    private func generateTemplateFromURL() {
        guard let value = BatchImportInput.URLs(in: templateURLInput).first else { return }
        let remoteName = (try? ImportRemoteFileLoader.candidateURLs(value).first?.lastPathComponent)
            .flatMap { $0.isEmpty ? nil : $0 }
        templateURLInput = ""
        isGeneratingTemplate = true
        templateGenerationTask = Task {
            do {
                let downloaded = try await ImportRemoteFileLoader.fetch(value)
                guard !Task.isCancelled else {
                    TemporaryFileStore.remove(downloaded)
                    isGeneratingTemplate = false
                    return
                }
                temporaryFiles.track(downloaded)
                templateGenerationTask = nil
                generateTemplate(from: downloaded, sourceName: remoteName ?? downloaded.lastPathComponent)
            } catch {
                guard !Task.isCancelled else { return }
                isGeneratingTemplate = false
                templateGenerationTask = nil
                show(title: String(localized: "Couldn't prepare this import"), message: error.localizedDescription)
            }
        }
    }

    private func generateTemplate(from url: URL, sourceName: String) {
        isGeneratingTemplate = true
        templateGenerationTask?.cancel()
        templateGenerationTask = Task {
            defer {
                temporaryFiles.remove(url)
                isGeneratingTemplate = false
                templateGenerationTask = nil
            }
            do {
                guard let type = BatchImportInput.detectedFileType(fileName: sourceName, url: url) else {
                    throw ImportTemplateEngineError.unsupportedFormat
                }
                let baseName = URL(fileURLWithPath: sourceName).deletingPathExtension().lastPathComponent
                let template = try await Task.detached(priority: .userInitiated) {
                    try ImportTemplateEngine.inferTemplate(
                        url: url,
                        fileType: type,
                        suggestedName: String(localized: "\(baseName) template")
                    )
                }.value
                guard !Task.isCancelled else { return }
                generatedTemplate = template
                Log.imports.info("Generated import template from \(type.rawValue, privacy: .public) sample")
            } catch {
                guard !Task.isCancelled else { return }
                show(title: String(localized: "Couldn't prepare this import"), message: error.localizedDescription)
            }
        }
    }

    private func addURLs() {
        let entered = BatchImportInput.URLs(in: urlInput)
        var invalid: [String] = []
        var added = 0
        var exceededLimit = false
        let capacity = remainingCapacity
        for value in entered {
            guard (try? ImportRemoteFileLoader.candidateURLs(value)) != nil else {
                invalid.append(value)
                continue
            }
            guard !items.contains(where: {
                if case .remote(let existing) = $0.origin {
                    return existing.caseInsensitiveCompare(value) == .orderedSame
                }
                return false
            }) else { continue }
            guard added < capacity else {
                exceededLimit = true
                continue
            }
            items.append(.remote(value))
            ensureTemplateSelection(at: items.index(before: items.endIndex))
            added += 1
        }
        urlInput = ""
        if exceededLimit {
            invalid.append(String(localized: "You can import up to 25 sources at once."))
        }
        if !invalid.isEmpty {
            show(title: String(localized: "Some addresses weren't added"), message: invalid.joined(separator: "\n"))
        }
    }

    private func deleteItems(_ offsets: IndexSet) {
        for index in offsets { temporaryFiles.remove(items[index].preparedURL) }
        items.remove(atOffsets: offsets)
    }

    private func prepareAndImport() {
        isPreparing = true
        preparationProgress = 0
        preparationTask = Task {
            defer { preparationTask = nil }
            for index in items.indices {
                guard !Task.isCancelled else {
                    isPreparing = false
                    return
                }
                guard case .remote(let value) = items[index].origin else { continue }
                if items[index].preparedURL != nil, items[index].preparation == .ready {
                    preparationProgress += 1
                    continue
                }
                items[index].preparation = .loading
                do {
                    let downloaded = try await ImportRemoteFileLoader.fetch(value)
                    guard !Task.isCancelled else {
                        TemporaryFileStore.remove(downloaded)
                        isPreparing = false
                        return
                    }
                    items[index].preparedURL = downloaded
                    temporaryFiles.track(downloaded)
                    items[index].preparation = .ready
                    if items[index].fileType == nil {
                        items[index].fileType = BatchImportInput.detectedFileType(
                            fileName: items[index].displayName, url: downloaded
                        )
                    }
                    ensureTemplateSelection(at: index)
                } catch {
                    items[index].preparation = .failed(error.localizedDescription)
                }
                preparationProgress += 1
            }
            isPreparing = false
            let failed = items.filter { if case .failed = $0.preparation { true } else { false } }
            guard failed.isEmpty else {
                show(
                    title: String(localized: "Some downloads failed"),
                    message: String(localized: "Remove the failed sources or try the review again.")
                )
                return
            }
            let urls = items.compactMap(\.preparedURL)
            guard urls.count == items.count else {
                show(title: String(localized: "Couldn't prepare this import"),
                     message: String(localized: "One or more sources are not ready."))
                return
            }
            ensureTemplateSelections()
            let documents = items.compactMap { item -> TemplatedImportSource? in
                guard let url = item.preparedURL,
                      let type = item.fileType,
                      let templateID = item.templateID,
                      let template = templateStore.templates(for: type).first(where: { $0.id == templateID })
                else { return nil }
                templateStore.rememberPreferredTemplate(templateID, for: type)
                var selected = template
                if type == .gpx { selected.defaultStatus = item.gpxStatus }
                return TemplatedImportSource(url: url, template: selected)
            }
            guard documents.count == items.count else {
                show(title: String(localized: "Couldn't prepare this import"),
                     message: String(localized: "Choose a file type and template for every source."))
                return
            }
            temporaryFiles.releaseToImporter()
            Log.imports.info("Starting combined templated import with \(documents.count) source(s)")
            importer.start(.templatedBatch(documents), returningToBatch: items)
        }
    }

    private func restoreReturnedBatchIfNeeded() {
        guard let returned = importer.takeBatchReturnItems() else { return }
        items = returned
        temporaryFiles.reclaim(returned.compactMap(\.preparedURL))
        ensureTemplateSelections()
    }

    private func ensureTemplateSelections() {
        for index in items.indices { ensureTemplateSelection(at: index) }
    }

    private func ensureTemplateSelection(at index: Int) {
        guard items.indices.contains(index) else { return }
        if items[index].fileType == nil, let url = items[index].preparedURL {
            items[index].fileType = BatchImportInput.detectedFileType(
                fileName: items[index].displayName, url: url
            )
        }
        guard let type = items[index].fileType else { return }
        let templates = templateStore.templates(for: type)
        if let selected = items[index].templateID, templates.contains(where: { $0.id == selected }) { return }
        items[index].templateID = templateStore.preferredTemplate(for: type)?.id
    }

    private func show(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        showAlert = true
    }
}

#Preview {
    NavigationStack { BatchFileImportView() }
        .environment(AppState())
        .environment(MarkController())
        .environment(ImportCoordinator())
}
