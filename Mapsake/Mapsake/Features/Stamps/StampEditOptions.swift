//
//  StampEditOptions.swift
//  Mapsake
//
//  When the user crops / rotates / censors an existing stamp photo, we ask how to save it: overwrite the
//  original in their library (revertable in Photos), save a new edited copy (keeps the original), or keep
//  the original untouched and show the edit only on this device. The choice can be remembered (skipping
//  the prompt next time) and changed in Settings.
//

#if !os(tvOS) && !APPCLIP
import SwiftUI

enum StampEditAction: String, CaseIterable, Identifiable, Sendable {
    case overwrite      // edit the original photo in Photos (revertable there)
    case newCopy        // save the edit as a new photo, keep the original
    case inAppOnly      // keep the original untouched; show the edit only on this device

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .overwrite: "Overwrite the original"
        case .newCopy: "Save a new copy"
        case .inAppOnly: "Show edit on this device only"
        }
    }
    var detail: LocalizedStringKey {
        switch self {
        case .overwrite: "Edits the photo in your library. You can revert to the original in Photos."
        case .newCopy: "Keeps your original and saves the edited version as a new photo."
        case .inAppOnly: "Keeps your original untouched. The edit shows only on this device, not on others."
        }
    }
    var icon: String {
        switch self {
        case .overwrite: "square.and.pencil"
        case .newCopy: "plus.square.on.square"
        case .inAppOnly: "iphone"
        }
    }
}

/// The remembered default for the stamp-edit save prompt (nil = ask each time). Backed by UserDefaults so
/// it persists; also settable from Settings.
enum StampEditSettings {
    private static let key = "stamp.editDefaultAction"
    static var defaultAction: StampEditAction? {
        get { UserDefaults.standard.string(forKey: key).flatMap(StampEditAction.init(rawValue:)) }
        set {
            if let v = newValue { UserDefaults.standard.set(v.rawValue, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
            ConfigurationSyncSignal.changed()
        }
    }
}

/// The "how should we save this edit?" prompt, with a remember-my-choice toggle.
struct StampEditSaveOptionsView: View {
    var onChoice: (StampEditAction, Bool) -> Void
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var remember = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Text("How should we save your edit?")
                        .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(StampEditAction.allCases) { action in
                        Button { onChoice(action, remember) } label: { row(action) }
                            .buttonStyle(.plain)
                    }
                    Toggle("Always do this (you can change it in Settings)", isOn: $remember)
                        .font(.subheadline).padding(.top, 6)
                }
                .padding()
                .frame(maxWidth: 520).frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Save edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }
    }

    private func row(_ action: StampEditAction) -> some View {
        HStack(spacing: 14) {
            Image(systemName: action.icon).font(.title3).foregroundStyle(appState.accent).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(action.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
#endif
