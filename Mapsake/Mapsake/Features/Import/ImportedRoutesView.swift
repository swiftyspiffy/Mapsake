import SwiftUI
import SwiftData
import MapKit
import OSLog
#if !os(tvOS)
import UniformTypeIdentifiers
#endif

extension Notification.Name {
    static let importedRouteShowOnMap = Notification.Name("mapsake.importedRoute.showOnMap")
}

struct ImportedRouteMap: View {
    var paths: [ImportedRoutePath]
    var body: some View {
        Map(initialPosition: .automatic, interactionModes: []) {
            ForEach(paths) { path in
                MapPolyline(coordinates: path.levels[2].map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                    .stroke(.blue, lineWidth: 3)
            }
        }
        .frame(minHeight: 220, idealHeight: 280, maxHeight: 300)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("importedRoutes.map")
    }
}

struct ImportedRoutesView: View {
    @State private var store = ImportedRouteStore.shared
    var body: some View {
        List {
            #if !os(tvOS)
            NavigationLink { GPXRouteImportView() } label: { Label("GPX Routes", systemImage: "square.and.arrow.down") }
                .accessibilityIdentifier("importedRoutes.import")
            #endif
            if store.routes.isEmpty {
                ContentUnavailableView("No imported routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                    description: Text("Import a GPX file to keep its path on your map."))
            }
            ForEach(store.routes) { loaded in
                NavigationLink { ImportedRouteDetailView(routeID: loaded.id) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: loaded.route.name).font(.headline)
                        Text(Measurement(value: loaded.route.distanceMeters, unit: UnitLength.meters).formatted())
                            .foregroundStyle(.secondary)
                        if loaded.document == nil { Text("Syncing route").foregroundStyle(.secondary) }
                    }
                }.accessibilityIdentifier("importedRoutes.route.\(loaded.id)")
            }
        }
        .navigationTitle("Imported Routes")
        .background { ImportedRouteObserver() }
        .onAppear { Log.feature("importedRoutes", "opened") }
    }
}

struct ImportedRouteDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var store = ImportedRouteStore.shared
    let routeID: String
    @State private var name = ""
    @State private var error: String?
    @State private var confirmDelete = false
    @FocusState private var editingName: Bool
    private var loaded: LoadedImportedRoute? { store.routes.first { $0.id == routeID } }
    var body: some View {
        Form {
            if let loaded {
                if loaded.document != nil { ImportedRouteMap(paths: loaded.paths).listRowInsets(EdgeInsets()) }
                else { Label("Syncing route", systemImage: "icloud.and.arrow.down") }
                ImportedRouteSummary(route: loaded.route)
                #if !os(tvOS)
                Section {
                    TextField("Name", text: $name).focused($editingName).submitLabel(.done)
                        .onSubmit { rename() }
                        .accessibilityIdentifier("importedRoutes.name")
                    Button("Save name") { rename() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("importedRoutes.rename")
                    Toggle("Show on Map", isOn: Binding(get: { loaded.route.visible }, set: { value in change { $0.visible = value } }))
                        .accessibilityIdentifier("importedRoutes.visible")
                    Button("Show on Map") {
                        change { $0.visible = true }
                        guard error == nil else { return }
                        NotificationCenter.default.post(name: .importedRouteShowOnMap, object: routeID)
                    }.disabled(loaded.document == nil).accessibilityIdentifier("importedRoutes.showOnMap")
                    Button("Delete", role: .destructive) { confirmDelete = true }
                        .accessibilityIdentifier("importedRoutes.delete")
                }
                #endif
            } else { ProgressView() }
        }
        .accessibilityIdentifier("importedRoutes.form")
        #if !os(tvOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .navigationTitle("Imported Routes")
        .background { ImportedRouteObserver() }
        .onAppear { name = loaded?.route.name ?? "" }
        .onChange(of: loaded?.route.name) { _, value in name = value ?? "" }
        .alert("Delete route?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                guard let loaded else { return }
                do { try ImportedRouteStore.update(loaded.route, container: context.container, deleting: true); dismiss() }
                catch { show(error) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The imported path is removed from your devices. Places added from it are kept.") }
        .alert("Couldn't save route", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
    private func change(_ edit: (inout ImportedRoute) -> Void) {
        guard var route = loaded?.route else { return }
        edit(&route)
        do { error = nil; try ImportedRouteStore.update(route, container: context.container) }
        catch { show(error) }
    }
    private func rename() {
        let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
        guard !title.isEmpty else { return }
        change { $0.name = title }
        editingName = false
    }
    private func show(_ failure: Error) { error = failure.localizedDescription; Log.imports.error("Route edit failed") }
}

struct ImportedRouteSummary: View {
    var route: ImportedRoute
    var body: some View {
        LabeledContent("Distance") { Text(Measurement(value: route.distanceMeters, unit: UnitLength.meters).formatted()) }
        LabeledContent("Points", value: route.pointCount.formatted())
            .accessibilityIdentifier("importedRoutes.pointCount")
            .accessibilityValue(Text(verbatim: route.pointCount.formatted()))
        LabeledContent("Segments", value: route.pathCount.formatted())
        if let start = route.startDate { LabeledContent("Start") { Text(start, format: .dateTime.year().month().day().hour().minute()) } }
        if let end = route.endDate { LabeledContent("End") { Text(end, format: .dateTime.year().month().day().hour().minute()) } }
    }
}

#if !os(tvOS)
/// Keep the staged document alive while navigating into its saved route. Releasing the import
/// screen cleans it up; the existing places importer owns any file explicitly handed to it.
nonisolated private final class GPXRouteStagedFile {
    var url: URL?
    deinit { TemporaryFileStore.remove(url) }
}

struct GPXRouteImportView: View {
    @Environment(\.modelContext) private var context
    @Environment(ImportCoordinator.self) private var importer
    @State private var showPicker = false
    @State private var sourceURL: URL?
    @State private var filename = ""
    @State private var sourceData: Data?
    @State private var document: GPXDocument?
    @State private var paths: [ImportedRoutePath] = []
    @State private var previewDistance = 0.0
    @State private var previewDates: ClosedRange<Date>?
    @State private var alsoAddPlaces = false
    @State private var status = TravelStatus.visited.rawValue
    @State private var working = false
    @State private var error: String?
    @State private var savedID: String?
    @State private var task: Task<Void, Never>?
    @State private var stagedFile = GPXRouteStagedFile()
    var initialURL: URL? = nil
    var onReviewPlaces: ((URL, ImportTemplate) -> Void)? = nil
    var body: some View {
        Form {
            Section {
                Button { showPicker = true } label: {
                    Label(filename.isEmpty ? String(localized: "Choose a file") : filename, systemImage: "doc.badge.plus")
                }.disabled(working).accessibilityIdentifier("gpxRoutes.chooseFile")
            } footer: { Text("Keep the path from a GPX file, including routes from Komoot and other travel apps.") }
            if working { ProgressView().accessibilityIdentifier("gpxRoutes.working") }
            if let document {
                if document.hasRoute { ImportedRouteMap(paths: paths).listRowInsets(EdgeInsets()) }
                Text(verbatim: document.name.isEmpty ? URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent : document.name).font(.headline)
                LabeledContent("Distance") { Text(Measurement(value: previewDistance, unit: UnitLength.meters).formatted()) }
                LabeledContent("Points", value: document.points.count.formatted())
                    .accessibilityIdentifier("gpxRoutes.pointCount")
                    .accessibilityValue(Text(verbatim: document.points.count.formatted()))
                LabeledContent("Segments", value: document.paths.count.formatted())
                if let range = previewDates {
                    LabeledContent("Start") { Text(range.lowerBound, format: .dateTime.year().month().day().hour().minute()) }
                    LabeledContent("End") { Text(range.upperBound, format: .dateTime.year().month().day().hour().minute()) }
                }
                Section {
                    Toggle("Also add places", isOn: $alsoAddPlaces).disabled(!document.hasRoute)
                        .accessibilityIdentifier("gpxRoutes.alsoAddPlaces")
                    if alsoAddPlaces || !document.hasRoute {
                        Picker("Add places to", selection: $status) {
                            Text("Visited").tag(TravelStatus.visited.rawValue)
                            Text("Next").tag(TravelStatus.next.rawValue)
                        }.pickerStyle(.segmented)
                    }
                    Button(document.hasRoute ? "Save route" : "Review places") { save() }
                        .disabled(working).accessibilityIdentifier("gpxRoutes.save")
                } footer: {
                    Text(document.hasRoute ? "Saving a route does not mark places. Additional places are reviewed separately after the route is saved." : "This file contains waypoints without a path. You can review them as places.")
                }
            }
        }
        .accessibilityIdentifier("gpxRoutes.form")
        .navigationTitle("GPX Routes")
        .background { ImportedRouteObserver() }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { result in
            if case .success(let url) = result { prepare(url) }
            else if case .failure(let failure) = result { show(failure) }
        }
        .task { if let initialURL, sourceURL == nil { prepare(initialURL) } }
        .onDisappear { task?.cancel() }
        .navigationDestination(isPresented: Binding(get: { savedID != nil }, set: { if !$0 { savedID = nil } })) {
            if let savedID { ImportedRouteDetailView(routeID: savedID) }
        }
        .alert("Couldn't prepare this import", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
    private func prepare(_ url: URL) {
        task?.cancel(); document = nil; sourceData = nil; paths = []; working = true
        filename = url.lastPathComponent
        task = Task {
            defer { working = false }
            do {
                guard let staged = TemporaryFileStore.importCopy(of: url) else { throw GPXParser.Failure.invalid }
                TemporaryFileStore.remove(sourceURL); sourceURL = staged; stagedFile.url = staged
                let work = Task.detached(priority: .userInitiated) {
                    let data = try GPXParser.read(staged), document = try GPXParser.parse(data)
                    return (data, document, ImportedRouteGeometry.paths(document, id: GPXParser.digest(data)), document.distanceMeters, document.dateRange)
                }
                let result = try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
                guard !Task.isCancelled else { return }
                sourceData = result.0; document = result.1; paths = result.2
                previewDistance = result.3; previewDates = result.4
                Log.feature("importedRoutes", "preview ready", count: result.1.points.count)
            } catch is CancellationError {} catch { show(error) }
        }
    }
    private func save() {
        guard let document, let sourceData, let sourceURL, !working else { return }
        working = true
        let container = context.container, filename = self.filename
        task = Task {
            defer { working = false }
            do {
                if document.hasRoute {
                    let work = Task.detached(priority: .userInitiated) {
                        try ImportedRouteStore.save(document: document, source: sourceData,
                            filename: filename, container: container)
                    }
                    let route = try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
                    guard !Task.isCancelled else { return }
                    savedID = route.id
                }
                if alsoAddPlaces || !document.hasRoute {
                    var template = ImportTemplate.standard(.gpx); template.defaultStatus = status
                    stagedFile.url = nil
                    if let onReviewPlaces { onReviewPlaces(sourceURL, template) }
                    else { importer.start(.templated(sourceURL, template)) }
                }
            } catch is CancellationError {} catch { show(error) }
        }
    }
    private func show(_ failure: Error) { error = failure.localizedDescription; Log.imports.error("GPX route import failed") }
}
#endif
