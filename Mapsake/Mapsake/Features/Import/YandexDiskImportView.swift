#if !os(tvOS) && !APPCLIP
import SwiftUI
import OSLog

struct YandexDiskImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ImportCoordinator.self) private var importer
    @State private var auth = YandexDiskAuth.shared
    @State private var connecting = false
    @State private var choosing = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Group {
                if choosing, let account = auth.account {
                    YandexDiskFolderBrowser(account: account, path: "disk:/", name: String(localized: "Yandex Disk")) { selection in
                        importer.start(.yandexDisk(selection)); dismiss()
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 20) {
                            Image(systemName: "externaldrive.fill.badge.person.crop").font(.system(size: 56)).foregroundStyle(.orange)
                            Text("Import places from Yandex Disk").font(.title2.bold())
                            Text("Choose a folder to map its geotagged photos. Yandex grants read access to your entire Disk, but Mapsake reads only the folder you select and its subfolders.")
                            Text("We read GPS and capture dates from photo metadata. When GPS is missing, we temporarily download originals, up to 64 MB per photo. Unknown dates stay unknown. Photos remain in Yandex Disk and are not added to Photo Explorer.")
                            Text("Yandex may show a service verification warning. Sign-in is managed by Yandex, and you can revoke Mapsake access in your Yandex account. Reconnect when authorization expires.")
                            if let account = auth.account { Text(verbatim: account.title).font(.headline) }
                            Button {
                                connecting = true; error = nil
                                task = Task { @MainActor in
                                    defer { connecting = false; task = nil }
                                    do {
                                        if !auth.isSignedIn { try await auth.signIn() }
                                        try Task.checkCancellation()
                                        choosing = true
                                    } catch YandexDiskError.cancelled { }
                                    catch is CancellationError { }
                                    catch {
                                        self.error = (error as? LocalizedError)?.errorDescription ?? String(localized: "Yandex Disk returned an unexpected response. Please try again.")
                                        Log.feature("yandex.connectionUI", "failed", error: error)
                                    }
                                }
                            } label: {
                                HStack {
                                    if connecting { ProgressView() }
                                    Text(auth.isSignedIn ? String(localized: "Choose a folder") : String(localized: "Connect Yandex Disk"))
                                }.frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent).tint(Theme.controlTint).foregroundStyle(Theme.controlForeground)
                                .disabled(connecting)
                                #if !BENCH
                                .disabled(YandexDiskConfig.clientID.isEmpty)
                                #endif
                                .accessibilityIdentifier("record.yandex.connect")
                            if auth.account != nil {
                                Button("Disconnect Yandex Disk") {
                                    do { try auth.signOut(); choosing = false }
                                    catch { self.error = error.localizedDescription }
                                }.disabled(connecting)
                                Text("Disconnecting keeps your imported places and manual changes.").font(.caption)
                            }
                        }
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        .padding(24).frame(maxWidth: 640).frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle("Yandex Disk").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); auth.cancelSignIn(); dismiss() } } }
            .alert("Yandex Disk", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
        .onDisappear { task?.cancel(); auth.cancelSignIn() }
    }
}

private struct YandexDiskFolderBrowser: View {
    let account: YandexDiskAccount
    let path: String
    let name: String
    let onPick: (YandexDiskSelection) -> Void
    @State private var folders: [YandexDiskResource] = []
    @State private var loading = true
    @State private var error: String?
    var body: some View {
        List {
            Section {
                Button { onPick(.init(accountID: account.uid, path: path)) } label: {
                    Label("Import places from \(name)", systemImage: "square.and.arrow.down")
                }.disabled(loading || error != nil)
            } footer: {
                Text("Includes this folder and its subfolders. Only places are imported. Review before saving. Cancelled scans can be resumed; previously imported places are kept if files are later moved or deleted.")
            }
            Section("Folders") {
                if loading { ProgressView("Loading folders…") }
                else if folders.isEmpty && error == nil { Text("No subfolders here.").foregroundStyle(.secondary) }
                ForEach(folders) { folder in
                    NavigationLink {
                        YandexDiskFolderBrowser(account: account, path: folder.path, name: folder.name, onPick: onPick)
                    } label: { Label { Text(verbatim: folder.name) } icon: { Image(systemName: "folder") } }
                }
                if let error {
                    Text(verbatim: error).foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                }
            }
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }
    private func load() async {
        loading = true; error = nil
        defer { loading = false }
        do { folders = try await YandexDiskAuth.shared.client(for: account.uid).folders(in: path) }
        catch is CancellationError { }
        catch {
            Log.feature("yandex.folderUI", error is CancellationError ? "cancelled" : "failed", error: error)
            self.error = (error as? LocalizedError)?.errorDescription ?? String(localized: "Yandex Disk returned an unexpected response. Please try again.")
        }
    }
}
#endif
