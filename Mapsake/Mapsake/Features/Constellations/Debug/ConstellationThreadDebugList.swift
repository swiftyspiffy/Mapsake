//
//  ConstellationThreadDebugList.swift
//  Mapsake
//
//  DEBUG-only raw view of the thread store: what the engine found, scores, families, chips,
//  and a dismiss action to exercise the never-comes-back contract on device. Strings are
//  Text(verbatim:) so nothing lands in the localization catalog.
//

#if DEBUG
import SwiftUI

struct ConstellationThreadDebugList: View {
    @State private var threads: [ConstellationThread] = []
    @State private var places: [String: ConstellationPlace] = [:]
    @State private var dismissedCount = 0

    var body: some View {
        List {
            Section {
                HStack { Text(verbatim: "Threads"); Spacer(); Text(verbatim: "\(threads.count)").foregroundStyle(.secondary) }
                HStack { Text(verbatim: "Dismissed (permanent)"); Spacer(); Text(verbatim: "\(dismissedCount)").foregroundStyle(.secondary) }
            }
            ForEach(threads) { thread in
                Section {
                    Text(verbatim: thread.placeKeys.map { places[$0]?.name ?? $0 }.joined(separator: " · "))
                        .font(.headline)
                    Text(verbatim: "family \(thread.family.token) | score \(String(format: "%.2f", thread.score))")
                        .font(.caption.monospaced())
                    Text(verbatim: chipText(thread.whyChips))
                        .font(.caption.monospaced())
                    Text(verbatim: "\(thread.pairs.count) photo pair(s), best d=\(thread.pairs.map(\.distance01).min().map { String(format: "%.3f", $0) } ?? "-")")
                        .font(.caption.monospaced())
                    Button(role: .destructive) {
                        ConstellationThreadStore.dismiss(thread.id)
                        refresh()
                    } label: { Text(verbatim: "Dismiss forever") }
                }
            }
        }
        .navigationTitle(Text(verbatim: "Threads"))
        .onAppear { refresh() }
    }

    private func refresh() {
        let store = ConstellationThreadStore.load()
        threads = store.threads
        dismissedCount = store.dismissedIDs.count
        places = ConstellationIndex.loadPlaces()
    }

    private func chipText(_ chips: [WhyChip]) -> String {
        chips.map { chip in
            switch chip {
            case .motif(let m): "motif:\(m.rawValue)"
            case .light(let l): "light:\(l.rawValue)"
            case .season(let s): "season:\(s)"
            case .ritualWeek(let w): "week:\(w)"
            case .distanceKm(let km): "\(km)km"
            case .yearSpan(let a, let b): "\(a)-\(b)"
            }
        }.joined(separator: " | ")
    }
}
#endif
