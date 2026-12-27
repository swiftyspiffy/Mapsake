#if targetEnvironment(macCatalyst)
import SwiftUI
import MapKit
import UniformTypeIdentifiers

struct TravelWorkspace: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    let review: ([URL]) -> Void
    @State private var showFiles = false
    @State private var files = [WorkspaceFile]()
    @State private var reading = false
    @State private var picker = false
    @State private var loading: Task<Void, Never>?
    @State private var error: String?
    @State private var targeted = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    Picker("Show", selection: $showFiles) {
                        Text("Saved places").tag(false)
                        Text("Files").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 340)
                    Spacer()
                    NavigationLink { ChangeHistoryView() } label: {
                        Label("Change History", systemImage: "clock.arrow.circlepath")
                    }
                    Button { picker = true } label: {
                        Label("Add files", systemImage: "folder.badge.plus")
                    }.disabled(reading)
                }.padding()
                Divider()
                if showFiles {
                    if reading {
                        ProgressView().padding()
                    } else if files.isEmpty {
                        ContentUnavailableView("Add files", systemImage: "folder.badge.plus",
                            description: Text("Drop files or a folder here. Review up to 25 CSV, Excel, JSON or HTML files at a time."))
                    } else {
                        WorkspaceFileReview(files: $files) { urls in
                            files.removeAll { file in file.copy.map(urls.contains) == true }
                            review(urls)
                            dismiss()
                        }
                    }
                } else {
                    WorkspacePlaces()
                }
            }
            .navigationTitle("Travel workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            .overlay { if targeted { RoundedRectangle(cornerRadius: 16).stroke(.tint, lineWidth: 4).padding(4) } }
            .dropDestination(for: URL.self) { urls, _ in
                guard !reading, !urls.isEmpty else { return false }
                stage(urls)
                return true
            } isTargeted: { targeted = $0 }
            .fileImporter(isPresented: $picker, allowedContentTypes: [.folder, .json, .commaSeparatedText, .plainText, .spreadsheet, .html],
                          allowsMultipleSelection: true) { result in
                do { stage(try result.get()) } catch { self.error = error.localizedDescription }
            }
            .alert("File import", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
        .onDisappear {
            loading?.cancel()
            for file in files { TemporaryFileStore.remove(file.copy) }
        }
    }

    private func stage(_ urls: [URL]) {
        showFiles = true
        let capacity = BatchImportInput.maximumSources - files.count
        reading = true
        let task = Task.detached(priority: .userInitiated) { WorkspaceFile.stage(urls, capacity: capacity + 1) }
        loading = Task {
            let staged = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            if Task.isCancelled {
                for file in staged { TemporaryFileStore.remove(file.copy) }
                return
            }
            reading = false
            guard !staged.isEmpty, staged.count <= capacity else {
                for file in staged { TemporaryFileStore.remove(file.copy) }
                error = String(localized: "Drop files or a folder here. Review up to 25 CSV, Excel, JSON or HTML files at a time.")
                return
            }
            files.append(contentsOf: staged)
        }
    }
}

private struct WorkspacePlaces: View {
    @Environment(MarkController.self) private var marks
    @State private var search = ""
    @State private var status: TravelStatus?
    @State private var kind: PlaceKind?
    @State private var selected = Set<UUID>()
    @State private var editing = false
    @State private var sort = [KeyPathComparator(\Row.name)]

    struct Row: Identifiable {
        let id: UUID
        let name: String
        let country: String
        let kind: String
        let status: String
        let source: PlaceMark
    }

    private var visible: [Row] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return marks.marks.compactMap { mark -> Row? in
            guard status == nil || status == mark.status, kind == nil || kind == mark.kind else { return nil }
            let iso = mark.countryISO2 ?? ""
            guard query.isEmpty || mark.name.localizedStandardContains(query)
                    || iso.localizedStandardContains(query) || mark.gazetteerID?.localizedStandardContains(query) == true
                    || mark.subtitle?.localizedStandardContains(query) == true else { return nil }
            return Row(id: mark.id, name: mark.name, country: iso, kind: mark.kind.title,
                       status: mark.status.title.capitalized, source: mark)
        }.sorted(using: sort)
    }

    var body: some View {
        let rows = visible
        let chosen = rows.filter { selected.contains($0.id) }
        let mapRows = (chosen.isEmpty ? Array(rows.prefix(500)) : chosen).enumerated().map {
            WorkspaceRow(index: $0.offset, row: BackupService.MarkDTO($0.element.source))
        }
        let points = mapRows.filter { $0.coordinate != nil }
        VStack(spacing: 0) {
            HStack {
                TextField("Search saved places", text: $search).textFieldStyle(.roundedBorder)
                Text("Status").foregroundStyle(.secondary)
                Picker("Status", selection: $status) {
                    Text("All").tag(TravelStatus?.none)
                    ForEach(TravelStatus.allCases) { Text($0.localizedTitle).tag(Optional($0)) }
                }.labelsHidden().fixedSize()
                Text("Type").foregroundStyle(.secondary)
                Picker("Type", selection: $kind) {
                    Text("All").tag(PlaceKind?.none)
                    ForEach(PlaceKind.allCases) { Text($0.pluralTitle).tag(Optional($0)) }
                }.labelsHidden().fixedSize()
            }.padding()
            Divider()
            GeometryReader { bounds in
                HStack(spacing: 0) {
                    Table(rows, selection: $selected, sortOrder: $sort) {
                        TableColumn("Place", value: \.name) { row in
                            Label(row.name, systemImage: row.source.kind.systemImage)
                        }.width(min: 130, ideal: 230)
                        TableColumn("Country", value: \.country).width(min: 58, ideal: 82)
                        TableColumn("Type", value: \.kind).width(min: 68, ideal: 98)
                        TableColumn("Status", value: \.status) { row in
                            Text(row.status).foregroundStyle(row.source.status.defaultAccent)
                        }.width(min: 62, ideal: 80)
                    }
                    .frame(width: bounds.size.width * 0.58)
                    Divider()
                    WorkspaceMap(rows: mapRows, total: chosen.isEmpty ? rows.count : chosen.count)
                }
            }
            Divider()
            HStack(spacing: 14) {
                LabeledContent("Selected", value: "\(chosen.count) / \(rows.count)").fixedSize()
                Button("Select All") { selected = Set(rows.map(\.id)) }.keyboardShortcut("a", modifiers: .command)
                Button("Clear selection") { selected.removeAll() }.disabled(chosen.isEmpty)
                Spacer()
                ProtectedFileExportButton(title: "Export KML", format: "KML", name: "Mapsake.kml",
                    type: UTType(filenameExtension: "kml") ?? .xml) { WorkspaceRow.kml(points) }
                    .disabled(chosen.isEmpty || points.isEmpty)
                Button { editing = true } label: { Label("Bulk edit places", systemImage: "pencil") }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.controlTint)
                    .foregroundStyle(Theme.controlForeground)
                    .disabled(chosen.isEmpty)
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }.padding()
        }
        .onChange(of: rows.map(\.id)) { _, ids in selected.formIntersection(ids) }
        .sheet(isPresented: $editing) {
            NavigationStack {
                BulkPlaceEditView(selectedIDs: Set(chosen.map(\.id)))
                    .toolbar { Button("Done") { editing = false } }
            }.environment(marks)
        }
    }
}

private struct WorkspaceFileReview: View {
    @Binding var files: [WorkspaceFile]
    let review: ([URL]) -> Void
    @State private var selectedFile: UUID?
    @State private var selectedRows = Set<Int>()
    @State private var excluded = Set<UUID>()

    var body: some View {
        let current = files.first { $0.id == selectedFile } ?? files.first
        let included = files.filter { !excluded.contains($0.id) }.compactMap(\.copy)
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(files) { file in
                        HStack {
                            if file.ready {
                                Toggle("Import", isOn: Binding(get: { !excluded.contains(file.id) }, set: { on in
                                    if on { excluded.remove(file.id) } else { excluded.insert(file.id) }
                                })).labelsHidden()
                            }
                            Button {
                                selectedFile = file.id
                                selectedRows.removeAll()
                            } label: {
                                Label(file.name, systemImage: file.ready ? "doc.text" : "exclamationmark.triangle")
                                    .foregroundStyle(file.ready ? Color.primary : .red)
                            }.buttonStyle(.plain)
                            Button {
                                files.removeAll { $0.id == file.id }
                                TemporaryFileStore.remove(file.copy)
                                selectedRows.removeAll()
                            } label: { Label("Remove", systemImage: "xmark.circle").labelStyle(.iconOnly) }
                            .buttonStyle(.plain)
                        }.padding(10).background(current?.id == file.id ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),
                                                 in: RoundedRectangle(cornerRadius: 9))
                    }
                }.padding()
            }
            Divider()
            if let current, current.ready {
                let rows = current.rows
                HStack(spacing: 0) {
                    Table(rows, selection: $selectedRows) {
                        TableColumn("Row") { Text($0.id, format: .number) }.width(45)
                        TableColumn("Place", value: \.name)
                        TableColumn("Country", value: \.country).width(75)
                        TableColumn("Status") { Text(TravelStatus(rawValue: $0.status)?.title.capitalized ?? $0.status) }.width(82)
                        TableColumn("Map") { row in
                            Image(systemName: row.coordinate == nil ? "questionmark.circle" : "mappin.circle.fill")
                                .foregroundStyle(row.coordinate == nil ? Color.orange : .green)
                        }.width(46)
                    }
                    Divider()
                    WorkspaceMap(rows: rows.filter { selectedRows.isEmpty || selectedRows.contains($0.id) })
                        .containerRelativeFrame(.horizontal) { width, _ in width * 0.42 }
                }
            } else if let current {
                ContentUnavailableView {
                    Label("File import", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("\(current.name) didn't contain any places Mapsake could import.")
                }
            }
            Divider()
            HStack {
                Text("Select rows to locate them. Review includes every row in the checked files.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: "\(included.count) / \(files.count)").monospacedDigit()
                Button("Review") { review(included) }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.controlTint)
                    .foregroundStyle(Theme.controlForeground)
                    .disabled(included.isEmpty)
            }.padding()
        }
    }
}

private struct WorkspaceMap: View {
    let rows: [WorkspaceRow]
    var total: Int? = nil

    var body: some View {
        let pins = rows.filter { $0.coordinate != nil }
        Map {
            ForEach(pins.prefix(500)) { row in
                if let coordinate = row.coordinate {
                    Marker(row.name, coordinate: coordinate).tint(TravelStatus(rawValue: row.status)?.defaultAccent ?? .accentColor)
                }
            }
        }
        .id(pins.prefix(500).map { $0.name + String($0.coordinate?.latitude ?? 0) + String($0.coordinate?.longitude ?? 0) })
        .mapControls { MapCompass(); MapScaleView() }
        .overlay(alignment: .bottomLeading) {
            HStack {
                Label("Map", systemImage: "mappin.circle.fill")
                Text(verbatim: "\(min(500, pins.count)) / \(total ?? rows.count)").monospacedDigit()
            }.font(.callout).padding(10).background(.regularMaterial, in: Capsule()).padding()
        }
    }
}
#endif
