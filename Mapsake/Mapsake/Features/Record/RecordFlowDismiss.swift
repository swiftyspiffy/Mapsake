//
//  RecordFlowDismiss.swift
//  Mapsake
//
//  A "Done" affordance for the manual add / browse flow. The Record sheet drills several levels
//  deep (continent -> country -> region -> city / airport), and backing out one level at a time to
//  close felt like changes weren't saved. RecordView publishes its sheet-dismiss through the
//  environment, and each detail screen shows a "Done" that closes the whole sheet back to Atlas.
//  It's a no-op outside that flow (the value is nil), so the same screens used elsewhere are unaffected.
//

import SwiftUI

private struct RecordFlowDismissKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// When set (by the Record sheet), closing the whole flow from any pushed detail screen.
    var recordFlowDismiss: (() -> Void)? {
        get { self[RecordFlowDismissKey.self] }
        set { self[RecordFlowDismissKey.self] = newValue }
    }
}

extension View {
    /// Adds a "Done" toolbar button that closes the whole Record sheet, but only when shown inside
    /// that flow (i.e. `recordFlowDismiss` is set). A no-op everywhere else.
    func recordFlowDoneToolbar() -> some View { modifier(RecordFlowDoneToolbar()) }
}

private struct RecordFlowDoneToolbar: ViewModifier {
    @Environment(\.recordFlowDismiss) private var recordFlowDismiss

    func body(content: Content) -> some View {
        content.toolbar {
            if let recordFlowDismiss {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { recordFlowDismiss() }
                }
            }
        }
    }
}
