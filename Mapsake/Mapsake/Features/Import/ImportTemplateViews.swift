//
//  ImportTemplateViews.swift
//  Mapsake
//
//  Template library/editor plus the local-or-web file dry-run flow. The first write remains in
//  ImportModel.commit, after both this schema/sample review and the existing country review.
//

import SwiftUI
import UniformTypeIdentifiers
import OSLog

struct ImportTemplateFlowView: View {
    @Environment(AppState.self) private var appState
    @Environment(ImportCoordinator.self) private var importer
    @State private var store = ImportTemplateStore.shared

    @State private var fileType: ImportTemplateFileType = .csv
    @State private var gpxStatus = TravelStatus.visited.rawValue
    @State private var selectedTemplateID: UUID?
    @State private var sourceURL: URL?
    @State private var remoteURL = ""
    @State private var useRemoteURL = false
    @State private var showFilePicker = false
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var showError = false
    @State private var dryRun: ImportTemplateDryRun?
    @State private var inferredTemplate: ImportTemplate?

    private var templates: [ImportTemplate] { store.templates(for: fileType) }
    private var selectedTemplate: ImportTemplate? {
        templates.first { $0.id == selectedTemplateID } ?? templates.first
    }

    var body: some View {
        List {
            Section {
                Picker("File type", selection: $fileType) {
                    ForEach(ImportTemplateFileType.allCases) { type in
                        Text(type.title).tag(type)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("templateImport.type")
            } header: {
                Text("Format")
            } footer: {
                Text("Choose the format of the file itself. The selected template controls how its fields become Mapsake places.")
            }

            if fileType == .gpx {
                Section {
                    Picker("Add places to", selection: $gpxStatus) {
                        Text("Visited").tag(TravelStatus.visited.rawValue)
                        Text("Next").tag(TravelStatus.next.rawValue)
                    }.pickerStyle(.segmented)
                } footer: { Text("Resolve GPX waypoints, routes, and tracks into places on your device. Review every addition before saving.") }
            }
            Section {
                Picker("Source", selection: $useRemoteURL) {
                    Text("Files").tag(false)
                    Text("Web URL").tag(true)
                }
                .pickerStyle(.segmented)

                if useRemoteURL {
                    TextField("example.com/travels.csv", text: $remoteURL)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("templateImport.remoteURL")
                } else {
                    Button { showFilePicker = true } label: {
                        Label(sourceURL?.lastPathComponent ?? String(localized: "Choose a file"),
                              systemImage: sourceURL == nil ? "doc.badge.plus" : "checkmark.circle.fill")
                    }
                    .accessibilityIdentifier("templateImport.chooseFile")
                }
            } header: {
                Text("Source file")
            } footer: {
                Text("Files can come from this device, iCloud Drive, or another Files provider. Web addresses may use HTTP, HTTPS, or no scheme and are limited to 25 MB.")
            }

            Section {
                if templates.isEmpty {
                    ContentUnavailableView(
                        "No templates for this format",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("Create one manually or let Mapsake build one from your selected file.")
                    )
                } else {
                    Picker("Template", selection: Binding(
                        get: { selectedTemplate?.id },
                        set: { selectedTemplateID = $0 }
                    )) {
                        ForEach(templates) { template in
                            Text(template.name).tag(Optional(template.id))
                        }
                    }
                    .accessibilityIdentifier("templateImport.template")
                }

                if let selectedTemplate {
                    NavigationLink {
                        ImportFormatGuideView(template: selectedTemplate)
                    } label: {
                        Label("View file format examples", systemImage: "tablecells")
                    }
                    .accessibilityIdentifier("templateImport.example")
                }

                Button { infer() } label: {
                    Label("Build a template from this file", systemImage: "wand.and.stars")
                }
                .disabled(isWorking || !hasSourceDescription)
                .accessibilityIdentifier("templateImport.infer")

                NavigationLink {
                    ImportTemplateManagerView(initialFileType: fileType)
                } label: {
                    Label("Manage templates", systemImage: "doc.on.doc")
                }
            } header: {
                Text("Mapping template")
            } footer: {
                Text("Templates are reusable. You can create, edit, and delete as many as you need for each format.")
            }

            Section {
                Button { runDryRun() } label: {
                    HStack {
                        Label("Run dry import", systemImage: "checklist.checked")
                        Spacer()
                        if isWorking { ProgressView() }
                    }
                }
                .disabled(isWorking || selectedTemplate == nil || !hasSourceDescription)
                .accessibilityIdentifier("templateImport.dryRun")
            } footer: {
                Text("Nothing is added during a dry import. Mapsake compares the file with the template, checks every row, and shows samples before you continue.")
            }
        }
        .navigationTitle("Custom import")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { selectFirstTemplate() }
        .onChange(of: fileType) { _, _ in
            selectedTemplateID = nil
            dryRun = nil
            replaceSource(nil)
            selectFirstTemplate()
        }
        .onChange(of: remoteURL) { _, _ in
            if useRemoteURL { replaceSource(nil); dryRun = nil }
        }
        .onChange(of: useRemoteURL) { _, _ in dryRun = nil }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: allowedTypes) { result in
            handlePickedFile(result)
        }
        .sheet(item: $inferredTemplate) { template in
            NavigationStack {
                ImportTemplateEditorView(initialTemplate: template, showsCancelButton: true) { saved in
                    let diagnostics = store.upsert(saved)
                    if !diagnostics.contains(where: { $0.severity == .error }) {
                        selectedTemplateID = saved.id
                        dryRun = nil
                        inferredTemplate = nil
                    }
                }
            }
            .environment(appState)
        }
        .navigationDestination(isPresented: Binding(
            get: { dryRun != nil },
            set: { if !$0 { dryRun = nil } }
        )) {
            if let result = dryRun {
                ImportTemplateDryRunView(
                    result: result,
                    onContinue: {
                        guard let sourceURL else { return }
                        var template = result.template
                        if template.fileType == .gpx { template.defaultStatus = gpxStatus }
                        importer.start(.templated(sourceURL, template))
                    },
                    onEdit: { inferredTemplate = result.template }
                )
            }
        }
        .alert("Couldn't prepare this import", isPresented: $showError) {
            Button("OK") {}
        } message: {
            Text(errorText ?? String(localized: "Something went wrong."))
        }
    }

    private var hasSourceDescription: Bool {
        useRemoteURL ? !remoteURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : sourceURL != nil
    }

    private var allowedTypes: [UTType] {
        switch fileType {
        case .csv: [.commaSeparatedText, .plainText, .data]
        case .json: [.json, .data]
        case .excel: [UTType(filenameExtension: "xlsx") ?? .data]
        case .html: [.html, .plainText, .data]
        case .gpx: [UTType(filenameExtension: "gpx") ?? .xml, .xml, .data]
        }
    }

    private func selectFirstTemplate() {
        guard selectedTemplateID == nil || !templates.contains(where: { $0.id == selectedTemplateID }) else { return }
        selectedTemplateID = templates.first?.id
    }

    private func replaceSource(_ newURL: URL?) {
        if sourceURL != newURL { TemporaryFileStore.remove(sourceURL) }
        sourceURL = newURL
    }

    private func handlePickedFile(_ result: Result<URL, Error>) {
        guard case .success(let picked) = result else { return }
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let copy = TemporaryFileStore.makeURL(fileName: picked.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: picked, to: copy)
            replaceSource(copy)
            dryRun = nil
            Log.imports.info("Selected custom import file \(picked.lastPathComponent, privacy: .public)")
        } catch {
            show(error)
        }
    }

    private func preparedSource() async throws -> URL {
        if useRemoteURL {
            if let sourceURL { return sourceURL }
            let downloaded = try await ImportRemoteFileLoader.fetch(remoteURL, fileType: fileType)
            replaceSource(downloaded)
            return downloaded
        }
        guard let sourceURL else { throw ImportTemplateEngineError.unreadableFile }
        return sourceURL
    }

    private func infer() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let source = try await preparedSource()
                let suggested = source.deletingPathExtension().lastPathComponent
                let template = try await Task.detached(priority: .userInitiated) {
                    try ImportTemplateEngine.inferTemplate(
                        url: source, fileType: fileType,
                        suggestedName: String(localized: "\(suggested) template")
                    )
                }.value
                inferredTemplate = template
            } catch {
                show(error)
            }
        }
    }

    private func runDryRun() {
        guard let template = selectedTemplate else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                let source = try await preparedSource()
                let result = try await Task.detached(priority: .userInitiated) {
                    try ImportTemplateEngine.dryRun(url: source, template: template)
                }.value
                dryRun = result
            } catch {
                show(error)
            }
        }
    }

    private func show(_ error: Error) {
        errorText = error.localizedDescription
        showError = true
        Log.imports.error("Custom import preparation failed: \(error.localizedDescription, privacy: .public)")
    }
}

struct ImportTemplateManagerView: View {
    @Environment(AppState.self) private var appState
    @State private var store = ImportTemplateStore.shared
    @State private var adding: ImportTemplate?
    let initialFileType: ImportTemplateFileType

    var body: some View {
        List {
            ForEach(ImportTemplateFileType.allCases) { type in
                Section(type.title) {
                    let templates = store.templates(for: type)
                    if templates.isEmpty {
                        Text("No templates").foregroundStyle(.secondary)
                    } else {
                        ForEach(templates) { template in
                            NavigationLink {
                                ImportTemplateEditorView(initialTemplate: template) { value in
                                    _ = store.upsert(value)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(template.name)
                                    Text("\(template.mappings.count) mapped fields")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets { store.delete(templates[index].id) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Import templates")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach([initialFileType] + ImportTemplateFileType.allCases.filter { $0 != initialFileType }) { type in
                        Button(type.title) { adding = ImportTemplate.standard(type) }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New import template")
            }
        }
        .sheet(item: $adding) { template in
            NavigationStack {
                ImportTemplateEditorView(initialTemplate: template, showsCancelButton: true) { value in
                    let diagnostics = store.upsert(value)
                    if !diagnostics.contains(where: { $0.severity == .error }) { adding = nil }
                }
            }
            .environment(appState)
        }
    }
}

struct ImportTemplateEditorView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ImportTemplate
    @State private var attemptedSave = false
    let showsCancelButton: Bool
    var onSave: (ImportTemplate) -> Void

    init(
        initialTemplate: ImportTemplate,
        showsCancelButton: Bool = false,
        onSave: @escaping (ImportTemplate) -> Void
    ) {
        _draft = State(initialValue: initialTemplate)
        self.showsCancelButton = showsCancelButton
        self.onSave = onSave
    }

    private var diagnostics: [ImportTemplateDiagnostic] {
        ImportTemplateValidation.diagnostics(for: draft)
    }
    private var hasErrors: Bool { diagnostics.contains { $0.severity == .error } }
    private var unusedFields: [ImportTemplateField] {
        ImportTemplateField.allCases.filter { field in !draft.mappings.contains { $0.target == field } }
    }

    var body: some View {
        Form {
            Section("Template") {
                TextField("Template name", text: $draft.name)
                Picker("File type", selection: $draft.fileType) {
                    ForEach(ImportTemplateFileType.allCases) { type in Text(type.title).tag(type) }
                }
            }

            Section {
                if draft.fileType != .json {
                    Stepper("Header row: \(draft.headerRow)", value: $draft.headerRow, in: 1...100)
                }
                if draft.fileType == .csv {
                    TextField("Delimiter", text: $draft.delimiter)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if draft.fileType == .json {
                    TextField("Records path, for example data.trips", text: $draft.jsonRootPath)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                TextField("Date format, or leave blank for automatic", text: $draft.dateFormat)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Format options")
            } footer: {
                Text("A custom date format uses patterns such as yyyy-MM-dd or dd.MM.yyyy. Automatic accepts common dates and Excel date cells.")
            }

            Section("Defaults") {
                Picker("Travel status", selection: $draft.defaultStatus) {
                    Text("Visited").tag(TravelStatus.visited.rawValue)
                    Text("Lived").tag(TravelStatus.lived.rawValue)
                    Text("Next").tag(TravelStatus.next.rawValue)
                }
                Picker("Place type", selection: $draft.defaultKind) {
                    Text("Country").tag(PlaceKind.country.rawValue)
                    Text("Region").tag(PlaceKind.region.rawValue)
                    Text("City").tag(PlaceKind.city.rawValue)
                    Text("Airport").tag(PlaceKind.airport.rawValue)
                    Text("Custom place").tag(PlaceKind.custom.rawValue)
                }
            }

            Section {
                ForEach(draft.mappings.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Mapsake field", selection: $draft.mappings[index].target) {
                            ForEach(ImportTemplateField.allCases) { field in Text(field.title).tag(field) }
                        }
                        TextField(draft.fileType == .json ? "Source JSON path" : "Source column name",
                                  text: $draft.mappings[index].sourceField)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                .onDelete { draft.mappings.remove(atOffsets: $0) }

                if let next = unusedFields.first {
                    Button {
                        draft.mappings.append(ImportTemplateMapping(target: next, sourceField: next.rawValue))
                    } label: {
                        Label("Add field mapping", systemImage: "plus")
                    }
                }
            } header: {
                Text("Field mappings")
            } footer: {
                Text("Place name is required. Country names are accepted as well as two-letter country codes.")
            }

            if attemptedSave || !diagnostics.isEmpty {
                Section("Validation") {
                    ForEach(diagnostics) { diagnostic in
                        ImportTemplateDiagnosticRow(diagnostic: diagnostic)
                    }
                    if diagnostics.isEmpty {
                        Label("Template is valid", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
        }
        .navigationTitle("Edit template")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCancelButton {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    attemptedSave = true
                    guard !hasErrors else { return }
                    onSave(draft)
                    dismiss()
                }
            }
        }
        .tint(Theme.controlTint)
    }
}

struct ImportTemplateDryRunView: View {
    let result: ImportTemplateDryRun
    var onContinue: () -> Void
    var onEdit: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    metric(String(result.totalRows), String(localized: "Rows"))
                    metric(String(result.marks.count), String(localized: "Ready"))
                    metric(String(result.skippedRows), String(localized: "Skipped"))
                    metric(String(result.resolvedCoordinates), String(localized: "Matched"))
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } header: {
                Text(result.canImport
                     ? String(localized: "Dry import passed")
                     : String(localized: "Template needs changes"))
            } footer: {
                if result.unresolvedCoordinates > 0 {
                    Text("\(result.unresolvedCoordinates) places have no map coordinates yet. Their dates and names can still be imported.")
                } else {
                    Text("No data has been added. Continue only after the counts and sample rows look right.")
                }
            }

            Section {
                if result.diagnostics.isEmpty {
                    Label("The file matches this template", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                } else {
                    ForEach(result.diagnostics) { diagnostic in
                        ImportTemplateDiagnosticRow(diagnostic: diagnostic)
                    }
                }
                if !result.canImport {
                    Button(action: onEdit) {
                        Label("Edit this template", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("templateImport.editFromDiff")
                }
            } header: {
                Text("Expected versus found")
            } footer: {
                Text("Errors block the import. Warnings identify ignored fields or values so you can adjust the template before continuing.")
            }

            Section("Sample rows") {
                if result.samples.isEmpty {
                    Text("No sample rows are available.").foregroundStyle(.secondary)
                } else {
                    ForEach(result.samples) { sample in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Row \(sample.rowNumber)").font(.headline)
                                Spacer()
                                Label(sample.importable ? "Ready" : "Skipped",
                                      systemImage: sample.importable ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(sample.importable ? .green : .orange)
                            }
                            ForEach(ImportTemplateField.allCases) { field in
                                if let value = sample.values[field.rawValue] {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(field.title).foregroundStyle(.secondary)
                                        Spacer()
                                        Text(value).multilineTextAlignment(.trailing).lineLimit(2)
                                    }
                                    .font(.caption)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Dry import review")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("templateImport.result")
        .safeAreaInset(edge: .bottom) {
            Button {
                onContinue()
                dismiss()
            } label: {
                Label("Continue with \(result.marks.count) places", systemImage: "arrow.right.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(.orange, in: Capsule())
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
            .disabled(!result.canImport)
            .opacity(result.canImport ? 1 : 0.45)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
            .accessibilityIdentifier("templateImport.continue")
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.title3.bold()).contentTransition(.numericText())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct ImportTemplateDiagnosticRow: View {
    let diagnostic: ImportTemplateDiagnostic

    private var color: Color {
        switch diagnostic.severity {
        case .error: .red
        case .warning: .orange
        case .information: .blue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label {
                Text(diagnostic.title).font(.subheadline.weight(.semibold))
            } icon: {
                Image(systemName: diagnostic.severity == .error
                      ? "xmark.octagon.fill"
                      : diagnostic.severity == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .foregroundStyle(color)
            }
            if diagnostic.expected != nil || diagnostic.actual != nil {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                    if let field = diagnostic.field {
                        GridRow { Text("Field").foregroundStyle(.secondary); Text(field) }
                    }
                    if let expected = diagnostic.expected {
                        GridRow { Text("Expected").foregroundStyle(.secondary); Text(expected) }
                    }
                    if let actual = diagnostic.actual {
                        GridRow { Text("Found").foregroundStyle(.secondary); Text(actual) }
                    }
                    if let row = diagnostic.row {
                        GridRow { Text("Row").foregroundStyle(.secondary); Text(String(row)) }
                    }
                }
                .font(.caption)
            }
        }
        .padding(.vertical, 3)
    }
}
