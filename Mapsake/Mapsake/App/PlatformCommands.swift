//
//  PlatformCommands.swift
//  Mapsake
//
//  Hardware-keyboard and menu commands for iPad and Mac Catalyst. Commands post read-only
//  navigation requests into the existing shell; destructive data actions are deliberately absent.
//

import SwiftUI

enum PlatformCommand {
    static func post(_ name: Notification.Name, value: String? = nil) {
        NotificationCenter.default.post(name: name, object: value)
    }
}

extension Notification.Name {
    static let mapsakeSelectTab = Notification.Name("mapsake.command.selectTab")
    static let mapsakeOpenRecord = Notification.Name("mapsake.command.openRecord")
    static let mapsakeWorkspace = Notification.Name("mapsake.command.workspace")
    static let mapsakeOpenFiles = Notification.Name("mapsake.command.openFiles")
    static let mapsakeAtlasMode = Notification.Name("mapsake.command.atlasMode")
}

struct MapsakeCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Add a place") { PlatformCommand.post(.mapsakeOpenRecord) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            #if targetEnvironment(macCatalyst)
            Button("Travel workspace") { PlatformCommand.post(.mapsakeWorkspace) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            #else
            // AppDelegate replaces Catalyst's reserved Open menu command.
            Button("Review travel files…") { PlatformCommand.post(.mapsakeOpenFiles) }
                .keyboardShortcut("o", modifiers: .command)
            #endif
        }

        CommandMenu("Navigate") {
            tab("Atlas", symbol: "globe.americas.fill", key: "1", value: "atlas")
            tab("Passport", symbol: "book.pages.fill", key: "2", value: "passport")
            tab("Achievements", symbol: "rosette", key: "3", value: "achievements")
            tab("Friends", symbol: "person.2.fill", key: "4", value: "friends")
            tab("Profile", symbol: "person.crop.circle.fill", key: "5", value: "profile")
        }

        CommandMenu("Atlas Modes") {
            Button("Maplight") { PlatformCommand.post(.mapsakeAtlasMode, value: "maplight") }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Time Zones") { PlatformCommand.post(.mapsakeAtlasMode, value: "timeZones") }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Parks & Heritage") { PlatformCommand.post(.mapsakeAtlasMode, value: "parks") }
                .keyboardShortcut("p", modifiers: [.command, .shift])
        }
    }

    private func tab(
        _ title: LocalizedStringKey, symbol: String, key: KeyEquivalent, value: String
    ) -> some View {
        Button {
            PlatformCommand.post(.mapsakeSelectTab, value: value)
        } label: {
            Label(title, systemImage: symbol)
        }
        .keyboardShortcut(key, modifiers: .command)
    }
}
