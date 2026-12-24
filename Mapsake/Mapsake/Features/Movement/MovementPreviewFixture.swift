#if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
import Foundation
import SwiftData

/// Disposable, in-memory simulator evidence for populated UI checks. Absent from store builds.
@MainActor enum MovementPreviewFixture {
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("-movementPreview") }
    static func make(_ schema: Schema) -> ModelContainer {
        let container = try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let ctx = container.mainContext
        let profile = Profile(displayName: "Movement preview"); ctx.insert(profile)
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "AT", name: "Austria", countryISO2: "AT", source: .manual)
        mark.profile = profile; ctx.insert(mark)
        var points: [MovementSample] = []
        let start = Date.now.addingTimeInterval(-7200)
        for n in 0..<70 {
            let stop = (20..<45).contains(n)
            let longitude = n < 20 ? 16.37 + Double(n) * 0.0001 : n < 45 ? 16.3719 : 16.3719 + Double(n - 44) * 0.002
            points.append(MovementSample(date: start.addingTimeInterval(Double(n) * 30 + (n >= 65 ? 1200 : 0)), latitude: 48.2082,
                longitude: longitude, accuracy: 5, speed: stop ? 0 : n < 20 ? 1.5 : 12,
                mode: stop ? .stationary : n < 20 ? .walking : .vehicle, confidence: 2,
                offset: TimeZone.current.secondsFromGMT(), stationary: stop, steps: stop ? nil : 40))
        }
        for base in stride(from: 0, to: points.count, by: 8) {
            let packet = MovementPacket(deviceID: "phone:preview", samples: Array(points[base..<min(base + 8,points.count)]))
            let (data,digest) = try! MovementCodec.encode(packet)
            ctx.insert(MovementChunk(packet: packet, payload: data, digest: digest))
        }
        let edit = MovementEdit(start: points[45].date, end: points[64].date, mode: .train)
        ctx.insert(MovementChange(key: "edit:preview", payload: try! JSONEncoder().encode(edit)))
        try! ctx.save()
        UserDefaults.standard.set(true, forKey: "hasOnboarded"); WhatsNew.markLatestSeen()
        UserDefaults.standard.set(false, forKey: "movement.capture.enabled")
        DataSyncStatus.shared.setModelStoreMode(.local)
        MovementRepository.shared.configure(container)
        return container
    }
}
#endif
