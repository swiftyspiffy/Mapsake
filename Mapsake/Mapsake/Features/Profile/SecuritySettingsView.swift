//
//  SecuritySettingsView.swift
//  Mapsake
//

import SwiftUI

struct SecuritySettingsView: View {
    @State private var appLock = AppLockController.shared
    @State private var pinMode: AppLockPINMode?

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(
                    get: { appLock.biometricEnabled },
                    set: { enabled in
                        if enabled {
                            Task { _ = await appLock.enableBiometrics() }
                        } else {
                            appLock.disableBiometrics()
                        }
                    }
                )) {
                    Label {
                        switch appLock.biometryKind {
                        case .faceID: Text("Face ID")
                        case .touchID: Text("Touch ID")
                        case .unavailable: Text("Biometric unlock")
                        }
                    } icon: {
                        Image(systemName: biometricSymbol)
                    }
                }
                .disabled(appLock.biometryKind == .unavailable && !appLock.biometricEnabled)

                Toggle(isOn: Binding(
                    get: { appLock.pinEnabled },
                    set: { enabled in pinMode = enabled ? .set : .remove }
                )) {
                    Label("Mapsake PIN", systemImage: "number.square.fill")
                }

                if appLock.pinEnabled {
                    Button {
                        pinMode = .change
                    } label: {
                        Label("Change PIN", systemImage: "key.fill")
                    }
                }
            } header: {
                Text("App Lock")
            } footer: {
                Text("When App Lock is on, Mapsake covers the app switcher immediately. After the selected time away, App Lock requires Face ID, Touch ID, or an enabled Mapsake PIN. Your PIN stays only in this device's Keychain and is never included in backups or iCloud travel data.")
            }

            if appLock.isEnabled {
                Section {
                    Picker("Require unlock", selection: Binding(
                        get: { appLock.timeout },
                        set: { appLock.setTimeout($0) }
                    )) {
                        ForEach(AppLockTimeout.allCases) { timeout in
                            Text(timeout.title).tag(timeout)
                        }
                    }
                } header: {
                    Text("Lock after leaving Mapsake")
                } footer: {
                    Text("Mapsake locks at launch. This delay applies when returning after Mapsake was in the background or not in use.")
                }
            }

            Section {
                Toggle(isOn: Binding(
                    get: { appLock.pinProtectsApp },
                    set: { appLock.setPINProtectsApp($0) }
                )) {
                    Label("Use PIN for App Lock", systemImage: "apps.iphone.badge.plus")
                }
                .disabled(!appLock.pinEnabled)

                Toggle(isOn: Binding(
                    get: { appLock.exportProtectionEnabled },
                    set: { appLock.setExportProtectionEnabled($0) }
                )) {
                    Label("Require PIN for exports", systemImage: "square.and.arrow.up.badge.clock")
                }
                .disabled(!appLock.pinEnabled)
            } header: {
                Text("PIN protection")
            } footer: {
                if appLock.pinEnabled {
                    Text("Choose App Lock, exports, or both. Face ID and Touch ID continue to apply only to App Lock.")
                } else {
                    Text("Set a Mapsake PIN above to choose where PIN protection applies.")
                }
            }

            Section("Protection") {
                Label("The app switcher is covered as soon as Mapsake becomes inactive.",
                      systemImage: "rectangle.on.rectangle.slash")
                Label("App Lock protects casual access but does not encrypt the travel database.",
                      systemImage: "lock.doc")
            }
        }
        .navigationTitle("Security")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $pinMode) { mode in
            AppLockPINManagementView(mode: mode, appLock: appLock)
        }
        .alert("Security", isPresented: Binding(
            get: { appLock.errorMessage != nil },
            set: { if !$0 { appLock.errorMessage = nil } }
        )) {
            Button("OK") { appLock.errorMessage = nil }
        } message: {
            Text(verbatim: appLock.errorMessage ?? "")
        }
    }

    private var biometricSymbol: String {
        switch appLock.biometryKind {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .unavailable: "person.badge.key.fill"
        }
    }
}

enum AppLockPINMode: String, Identifiable {
    case set, change, remove
    var id: String { rawValue }
}

private enum AppLockPINStage {
    case current, new, confirm
}

private struct AppLockPINManagementView: View {
    let mode: AppLockPINMode
    let appLock: AppLockController
    @Environment(\.dismiss) private var dismiss
    @State private var stage: AppLockPINStage
    @State private var pin = ""
    @State private var newPIN = ""
    @State private var errorMessage: String?

    init(mode: AppLockPINMode, appLock: AppLockController) {
        self.mode = mode
        self.appLock = appLock
        _stage = State(initialValue: mode == .set ? .new : .current)
    }

    var body: some View {
        NavigationStack {
            AppLockPINPad(
                pin: $pin,
                title: title,
                detail: detail,
                actionTitle: actionTitle,
                action: submit)
                .overlay(alignment: .bottom) {
                    if let errorMessage {
                        Text(verbatim: errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.bottom, 18)
                            .accessibilityLabel(Text(verbatim: errorMessage))
                    }
                }
                .navigationTitle(navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(stage == .confirm)
    }

    @ViewBuilder private var title: some View {
        switch stage {
        case .current: Text("Enter current PIN")
        case .new: Text("Choose a PIN")
        case .confirm: Text("Confirm your PIN")
        }
    }

    @ViewBuilder private var detail: some View {
        switch stage {
        case .current: Text("Enter your existing Mapsake PIN to continue.")
        case .new: Text("Use 4 to 8 digits. The PIN stays only on this device.")
        case .confirm: Text("Enter the same PIN again.")
        }
    }

    private var actionTitle: LocalizedStringKey {
        if mode == .remove, stage == .current { return "Remove PIN" }
        return stage == .confirm ? "Save PIN" : "Continue"
    }

    private var navigationTitle: LocalizedStringKey {
        switch mode {
        case .set: "Set PIN"
        case .change: "Change PIN"
        case .remove: "Remove PIN"
        }
    }

    private func submit() {
        errorMessage = nil
        switch stage {
        case .current:
            guard appLock.matchesPINForSettings(pin) else {
                errorMessage = String(localized: "Incorrect PIN. Try again.")
                pin = ""
                return
            }
            if mode == .remove {
                if appLock.removePIN() { dismiss() }
            } else {
                pin = ""
                stage = .new
            }
        case .new:
            guard AppLockPINRecord.isValid(pin) else {
                errorMessage = String(localized: "Use 4 to 8 digits.")
                return
            }
            newPIN = pin
            pin = ""
            stage = .confirm
        case .confirm:
            guard pin == newPIN else {
                errorMessage = String(localized: "The PINs do not match. Start again.")
                pin = ""
                newPIN = ""
                stage = .new
                return
            }
            if appLock.setPIN(pin) { dismiss() }
        }
    }
}

struct AppLockPINPad<Title: View, Detail: View>: View {
    @Binding var pin: String
    let title: Title
    let detail: Detail
    let actionTitle: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 12)
            title
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            detail
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 13) {
                ForEach(0..<8, id: \.self) { index in
                    Circle()
                        .fill(index < pin.count ? Color.primary : Color.secondary.opacity(0.22))
                        .frame(width: 11, height: 11)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "PIN entry"))
            .accessibilityValue(String(localized: "\(pin.count) digits entered"))

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(72), spacing: 18), count: 3),
                      spacing: 14) {
                ForEach(1...9, id: \.self) { digit in numberButton(digit) }
                Color.clear.frame(width: 72, height: 58)
                numberButton(0)
                Button {
                    if !pin.isEmpty { pin.removeLast() }
                } label: {
                    Image(systemName: "delete.left.fill")
                        .font(.title2)
                        .frame(width: 72, height: 58)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete digit")
            }
            .frame(maxWidth: 280)

            Button(action: action) {
                Text(actionTitle).primaryCTA(fill: Theme.controlTint)
            }
            .buttonStyle(.pressableSoft)
            .disabled(!AppLockPINRecord.isValid(pin))
            .padding(.horizontal, 28)
            .accessibilityIdentifier("appLock.pin.action")
            Spacer(minLength: 46)
        }
        .padding(.top, 12)
        .background(Theme.background.ignoresSafeArea())
    }

    private func numberButton(_ digit: Int) -> some View {
        Button {
            if pin.count < 8 { pin.append(String(digit)) }
        } label: {
            Text(verbatim: String(digit))
                .font(.title2.weight(.semibold))
                .frame(width: 72, height: 58)
                .background(.thinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("appLock.pin.digit.\(digit)")
        .accessibilityLabel(String(digit))
    }
}

struct AppLockView: View {
    let appLock: AppLockController
    let accent: Color
    @State private var pin = ""

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(accent)
                    .symbolEffect(.breathe, options: .repeating)
                Text(verbatim: "Mapsake")
                    .font(.largeTitle.bold())
                Text("Mapsake is locked")
                    .font(.headline)
                if appLock.biometricEnabled {
                    Button {
                        Task { await appLock.authenticateIfNeeded() }
                    } label: {
                        Label(biometricUnlockTitle, systemImage: biometricSymbol)
                            .frame(maxWidth: 320)
                            .primaryCTA(fill: accent)
                    }
                    .buttonStyle(.pressableSoft)
                    .disabled(appLock.isAuthenticating)
                    .padding(.horizontal, 28)
                    .accessibilityIdentifier("appLock.biometricUnlock")
                }
                if appLock.pinEnabled && appLock.pinProtectsApp {
                    AppLockPINPad(
                        pin: $pin,
                        title: Text("Enter PIN"),
                        detail: Text("Use your device-only Mapsake PIN."),
                        actionTitle: "Unlock") {
                            if appLock.verifyPIN(pin) { pin = "" }
                            else { pin = "" }
                        }
                        .frame(maxHeight: 520)
                }
                if let errorMessage = appLock.errorMessage {
                    Text(verbatim: errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            }
        }
        .accessibilityIdentifier("appLock.screen")
        .accessibilityAddTraits(.isModal)
    }

    private var biometricUnlockTitle: LocalizedStringKey {
        switch appLock.biometryKind {
        case .faceID: "Unlock with Face ID"
        case .touchID: "Unlock with Touch ID"
        case .unavailable: "Unlock with device authentication"
        }
    }

    private var biometricSymbol: String {
        switch appLock.biometryKind {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .unavailable: "person.badge.key.fill"
        }
    }
}
