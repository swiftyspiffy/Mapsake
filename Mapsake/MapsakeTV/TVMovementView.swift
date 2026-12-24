import SwiftUI
import OSLog
import SwiftData
import MapKit
import CoreData

struct TVMovementView: View {
    @Environment(\.modelContext) private var context
    @State private var legs: [MovementLeg] = []
    @State private var days = 7
    @State private var error = false
    @State private var refresh = 0
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                Picker("Period", selection: $days) { Text("Today").tag(1); Text("This week").tag(7); Text("Last 30 days").tag(30) }
                    .accessibilityIdentifier("tv.movement.period")
                if error { Text("Movement history could not be read. Your saved data has not been changed.") }
                if legs.isEmpty {
                    ContentUnavailableView("Your movement history", systemImage: "figure.walk",
                        description: Text("Enable recording on your iPhone or Watch. Your routes and meaningful stops will appear here."))
                } else {
                    LabeledContent("Observed distance", value: Measurement(value: legs.filter { !$0.gap && !$0.excluded }.reduce(0) { $0 + $1.meters }, unit: UnitLength.meters).formatted())
                    Map {
                        ForEach(legs.filter { !$0.gap && !$0.excluded }.prefix(100)) { leg in
                            MapPolyline(coordinates: leg.points.enumerated().filter { $0.offset % max(1, leg.points.count / 100) == 0 }.map { CLLocationCoordinate2D(latitude: $0.element.latitude, longitude: $0.element.longitude) })
                                .stroke(.orange, lineWidth: 4)
                        }
                    }.frame(height: 500)
                    Text("Timeline").font(.title2)
                    ForEach(legs.reversed()) { leg in
                        HStack {
                            Label(leg.gap ? String(localized: "Gap in recording") : leg.name ?? leg.mode.title, systemImage: leg.gap ? "ellipsis" : leg.mode.icon)
                            Spacer()
                            Text(leg.start.formatted())
                            Text(Measurement(value: leg.meters, unit: UnitLength.meters).formatted())
                        }.padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12)).focusable()
                    }
                }
                Text("Recording and editing are available on your iPhone. Apple TV shows your private synced history.").foregroundStyle(.secondary)
            }.padding(40).frame(maxWidth: 1400).frame(maxWidth: .infinity)
        }.navigationTitle("Movement")
            .onReceive(NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification)) { note in
                guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event, event.endDate != nil else { return }
                refresh += 1
            }
            .task(id: "\(days):\(refresh)") {
                let container = context.container; let end = Date.now
                let start = Calendar.current.date(byAdding: .day, value: 1 - days, to: Calendar.current.startOfDay(for: end)) ?? end
                do {
                    let work = Task.detached {
                        let ctx = ModelContext(container)
                        let changes = try ctx.fetch(FetchDescriptor<MovementChange>(sortBy: [SortDescriptor(\.updatedAt)]))
                        let latest = Dictionary(grouping: changes, by: \.key).compactMapValues { $0.last }
                        let edits = latest.values
                            .filter { $0.key.hasPrefix("edit:") || $0.key.hasPrefix("delete:") }
                            .compactMap { try? JSONDecoder().decode(MovementEdit.self, from: $0.payload) }
                        let deletedPlaces = Set(changes.filter { $0.kind == "place" && (try? JSONDecoder().decode(MovementPrivatePlace.self, from: $0.payload).deleted) == true }.map(\.key))
                        let places = latest.values.filter { $0.kind == "place" && !deletedPlaces.contains($0.key) }.compactMap { try? JSONDecoder().decode(MovementPrivatePlace.self, from: $0.payload) }
                        var result: [MovementLeg] = []; var cursor = start
                        while cursor < end {
                            try Task.checkCancellation()
                            let upper = min(end, cursor.addingTimeInterval(86_400))
                            try autoreleasepool {
                                let page = ModelContext(container)
                                let lowerBound = cursor.addingTimeInterval(-300), upperBound = upper.addingTimeInterval(300)
                                var request = FetchDescriptor<MovementChunk>(predicate: #Predicate { $0.end >= lowerBound && $0.start <= upperBound }, sortBy: [SortDescriptor(\.privacyRevision, order: .reverse), SortDescriptor(\.updatedAt, order: .reverse)])
                                request.fetchLimit = 200
                                var packets: [MovementPacket] = []; var seen: Set<UUID> = []; var offset = 0
                                while true {
                                    try Task.checkCancellation(); request.fetchOffset = offset
                                    let chunks = try page.fetch(request); if chunks.isEmpty { break }
                                    for chunk in chunks where seen.insert(chunk.id).inserted { packets.append(try MovementCodec.decode(chunk.payload, digest: chunk.digest)) }
                                    offset += chunks.count
                                }
                                let filtered = MovementAnalytics.filter(MovementEngine.timeline(packets, edits: edits), by: MovementTimeFilter(start: cursor, end: upper))
                                for var leg in filtered {
                                    if leg.isStop, leg.name == nil, let point = leg.points.first,
                                       let place = places.first(where: { MovementEngine.distance(point, MovementSample(date: point.date, latitude: $0.latitude, longitude: $0.longitude, accuracy: 0)) <= $0.radius }) {
                                        leg.name = place.name
                                    }
                                    let step = max(1, Int(ceil(Double(leg.points.count) / 100)))
                                    leg.points = leg.points.enumerated().filter { $0.offset % step == 0 || $0.offset == leg.points.count - 1 }.map(\.element)
                                    leg.measures = []
                                    MovementEngine.append(leg, to: &result, splitBoundaries: Set(edits.compactMap(\.splitAt)), pointBudget: 100)
                                }
                            }
                            cursor = upper
                        }
                        return result
                    }
                    let result = try await withTaskCancellationHandler {
                        try await work.value
                    } onCancel: { work.cancel() }
                    guard !Task.isCancelled else { return }
                    legs = result
                    self.error = false
                } catch {
                    if !Task.isCancelled {
                        Log.movement.error("TV Movement history read failed")
                        self.error = true
                    }
                }
            }
    }
}
