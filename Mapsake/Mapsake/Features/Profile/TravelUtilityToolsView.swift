import SwiftUI
import CoreLocation
import OSLog
import Combine

struct CurrencyConverterToolView: View {
    @Environment(AppState.self) private var appState
    @State private var model = TravelCurrencyModel()
    @State private var amount = "100"
    @State private var source = "EUR"
    @State private var target = "USD"
    @State private var refresh = 0
    @State private var showPermission = false
    @FocusState private var amountFocused: Bool
    @Environment(\.locale) private var locale
    init(target: String = "USD") { _target = State(initialValue: target) }
    private var codes: [String] { Set((model.snapshot?.rates.keys.sorted() ?? ["EUR", "USD"]) + [source, target]).sorted() }
    private var value: Double? {
        TravelCurrencyRates.amount(amount, locale: locale)
    }
    var body: some View {
        @Bindable var appState = appState
        TravelToolPage(title: "Currency Converter") {
            TravelToolCard {
                TextField("Amount", text: $amount)
                    .focused($amountFocused)
                    #if !os(tvOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .font(.title.monospacedDigit()).accessibilityIdentifier("tools.currency.amount")
                Picker("From", selection: $source) { ForEach(codes, id: \.self) { code in Text(verbatim: currencyName(code)).tag(code) } }
                Button { swap(&source, &target) } label: { Label("Swap currencies", systemImage: "arrow.up.arrow.down") }
                    .accessibilityIdentifier("tools.currency.swap")
                Picker("To", selection: $target) { ForEach(codes, id: \.self) { code in Text(verbatim: currencyName(code)).tag(code) } }
                Divider()
                if let value, let result = model.snapshot?.convert(value, from: source, to: target) {
                    Text(result, format: .currency(code: target).locale(locale))
                        .font(.largeTitle.monospacedDigit().bold()).minimumScaleFactor(0.5).lineLimit(2)
                        .accessibilityIdentifier("tools.currency.result")
                    if let rate = model.snapshot?.convert(1, from: source, to: target) {
                        Text(verbatim: "1 \(source) = \(rate.formatted(.number.precision(.fractionLength(2...6)))) \(target)")
                            .foregroundStyle(.secondary)
                    }
                } else if value == nil {
                    Text("Enter a valid amount").foregroundStyle(.secondary)
                } else if model.snapshot != nil {
                    Text("Unavailable").foregroundStyle(.secondary)
                } else {
                    Text("Load reference rates to convert currencies.").foregroundStyle(.secondary)
                }
            }
            TravelToolCard {
                if let snapshot = model.snapshot {
                    LabeledContent("Rate date") { Text(verbatim: TravelToolFormat.date(snapshot.date(from: source, to: target), zone: .gmt)) }
                    Text(verbatim: snapshot.provider ?? String(localized: "European Central Bank")).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("tools.currency.provider")
                    if Date.now.timeIntervalSince(snapshot.date(from: source, to: target)) > 7 * 86400 {
                        Label("These rates may be out of date", systemImage: "clock.badge.exclamationmark")
                    }
                    Text("Downloaded rates remain available offline.").font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    if appState.currencyRatesEnabled { refresh += 1 }
                    else { showPermission = true }
                } label: {
                    Label("Refresh rates", systemImage: "arrow.clockwise")
                }.disabled(model.loading).accessibilityIdentifier("tools.currency.refresh")
                if model.loading { ProgressView("Loading rates…") }
                if model.failed {
                    Text("Rates could not be updated. Check your connection and try again. Previously downloaded rates are kept.")
                        .foregroundStyle(.secondary)
                }
                Toggle("Currency rates from Frankfurter", isOn: $appState.currencyRatesEnabled)
                    .accessibilityIdentifier("tools.currency.permission")
                Text("Frankfurter downloads the public rate table only when you refresh. Your amount, selected currencies and travel data are not sent. Cached rates remain available when this connection is off.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Reference estimates, not bank or card quotes. Fees and exchange margins are not included.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: refresh) { if refresh > 0 && appState.currencyRatesEnabled { await model.refresh(); normalizeCodes() } }
        .onChange(of: appState.currencyRatesEnabled) { _, enabled in
            appState.currencyRatesAsked = true
            if !enabled { refresh += 1 }
            Log.app.info("Frankfurter connection permission: \(enabled, privacy: .public)")
        }
        .alert("Allow currency rates from Frankfurter?", isPresented: $showPermission) {
            Button("Allow and refresh") {
                appState.currencyRatesEnabled = true
                appState.currencyRatesAsked = true
                refresh += 1
            }
            Button("Not now", role: .cancel) { appState.currencyRatesAsked = true }
        } message: {
            Text("Frankfurter downloads the public rate table only when you refresh. Your amount, selected currencies and travel data are not sent. Cached rates remain available when this connection is off.")
        }
        .onAppear { normalizeCodes(); Log.app.info("Tools: opened currency converter without a network request") }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { amountFocused = false }.accessibilityIdentifier("tools.currency.dismissKeyboard")
            }
        }
        #endif
    }
    private func normalizeCodes() {
        guard model.snapshot != nil else { return }
        if !codes.contains(source) { source = "EUR" }
        if !codes.contains(target) { target = codes.first { $0 != source } ?? "EUR" }
    }
    private func currencyName(_ code: String) -> String {
        "\(code) · \(locale.localizedString(forCurrencyCode: code) ?? code)"
    }
}

struct TravelCompassToolView: View {
    @State private var origin: TravelToolCity?
    @State private var destination: TravelToolCity?
    @State private var choosingOrigin = false
    @State private var choosingDestination = false
    #if os(iOS) && !targetEnvironment(macCatalyst)
    @StateObject private var sensor = TravelCompassSensor()
    #endif
    private var bearing: Double? {
        guard let origin, let destination else { return nil }
        return TravelToolBearing.degrees(fromLatitude: origin.latitude, fromLongitude: origin.longitude,
                                         toLatitude: destination.latitude, toLongitude: destination.longitude)
    }
    var body: some View {
        TravelToolPage(title: "Compass") {
            TravelToolCard(focusable: true) {
                #if os(iOS) && !targetEnvironment(macCatalyst)
                TravelCompassRose(heading: sensor.heading ?? 0, target: sensor.heading == nil || sensor.trueNorth ? bearing : nil).frame(height: 320)
                if let heading = sensor.heading {
                    Text(verbatim: "\(Int(heading.rounded()))°").font(.largeTitle.monospacedDigit())
                    Text(sensor.trueNorth ? "True north" : "Magnetic north")
                    Text("Accuracy: ±\(Int(sensor.accuracy.rounded()))°").font(.caption).foregroundStyle(.secondary)
                    Button("Stop compass") { sensor.stop() }
                } else {
                    Text("North-up reference").font(.headline)
                    Text(sensor.status).font(.callout).foregroundStyle(.secondary)
                    if sensor.active {
                        Button("Stop compass") { sensor.stop() }
                    } else if CLLocationManager.headingAvailable() {
                        Button("Use device compass") { sensor.start() }.accessibilityIdentifier("tools.compass.start")
                    }
                }
                #else
                TravelCompassRose(heading: 0, target: bearing).frame(height: 320)
                Text("North-up reference").font(.headline)
                Text("This device does not provide a live compass heading. Choose two cities to calculate a map bearing.")
                    .foregroundStyle(.secondary)
                #endif
            }
            TravelToolCard {
                Text("Direction between cities").font(.title3.bold())
                Button { choosingOrigin = true } label: { Label(origin?.name ?? String(localized: "Choose starting city"), systemImage: "location.circle") }
                    .accessibilityIdentifier("tools.compass.origin")
                Button { choosingDestination = true } label: { Label(destination?.name ?? String(localized: "Choose destination"), systemImage: "mappin.circle") }
                    .accessibilityIdentifier("tools.compass.destination")
                if let bearing {
                    Text("Initial bearing: \(Int(bearing.rounded()))°").font(.title2.bold())
                    Text("Clockwise from true north, along the shortest great-circle route.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if origin != nil && destination != nil {
                    Text("A unique bearing is unavailable for identical or opposite locations.")
                }
                if let origin { NavigationLink { SunMoonToolView(city: origin) } label: { Label("Sun & Moon", systemImage: "sun.horizon") } }
            }
        }
        .travelCityPicker(isPresented: $choosingOrigin) { origin = $0; choosingOrigin = false }
        .travelCityPicker(isPresented: $choosingDestination) { destination = $0; choosingDestination = false }
        .onAppear { Log.app.info("Tools: opened compass") }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .onDisappear { sensor.stop() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            sensor.updateOrientation()
        }
        #endif
    }
}

nonisolated enum BelowHorizonStyle: String, CaseIterable {
    case dim, hidden
    nonisolated static let defaultsKey = "tools.sunMoon.belowHorizonStyle"
    nonisolated func opacity(altitude: Double) -> Double {
        altitude >= 0 ? 1 : (self == .dim ? 0.3 : 0)
    }
}

struct TravelCompassRose: View {
    let heading: Double
    var sun: Double?
    var moon: Double?
    var target: Double?
    var sunAltitude: Double = 0
    var moonAltitude: Double = 0
    var belowHorizonStyle: BelowHorizonStyle = .dim
    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2 - 28
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func point(_ degrees: Double, _ length: Double) -> CGPoint {
                let angle = (degrees - heading - 90) * .pi / 180
                return CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
            }
            for degree in stride(from: 0, to: 360, by: 5) {
                var tick = Path(); tick.move(to: point(Double(degree), radius))
                tick.addLine(to: point(Double(degree), radius - (degree % 30 == 0 ? 12 : 5)))
                context.stroke(tick, with: .color(.secondary.opacity(0.5)), lineWidth: 2)
            }
            for (name, degree) in [(LocalizedStringKey("N"), 0.0), ("E", 90.0), ("S", 180.0), ("W", 270.0)] {
                context.draw(Text(name).font(.headline).foregroundStyle(degree == 0 ? Color.red : .primary), at: point(degree, radius + 18))
            }
            func marker(_ bearing: Double, _ symbol: String, _ color: Color) {
                var line = Path(); line.move(to: center); line.addLine(to: point(bearing, radius * 0.7))
                context.stroke(line, with: .color(color), lineWidth: 3)
                var image = context.resolve(Image(systemName: symbol))
                image.shading = .color(color)
                context.draw(image, at: point(bearing, radius * 0.82))
            }
            if let sun { marker(sun, "sun.max.fill", .orange.opacity(belowHorizonStyle.opacity(altitude: sunAltitude))) }
            if let moon { marker(moon, "moon.fill", .indigo.opacity(belowHorizonStyle.opacity(altitude: moonAltitude))) }
            if let target { marker(target, "location.fill", .blue) }
            context.fill(Path(ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)), with: .color(.primary))
        }.accessibilityHidden(true)
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
@MainActor private final class TravelCompassSensor: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var heading: Double?
    @Published var accuracy = 0.0
    @Published var trueNorth = false
    @Published private(set) var active = false
    @Published var status: LocalizedStringKey = "Start the compass to use this device's heading sensor. Location is used only on this device."
    private let manager = CLLocationManager()
    private var requested = false
    override init() {
        super.init(); manager.delegate = self; manager.headingFilter = 2; manager.desiredAccuracy = kCLLocationAccuracyKilometer
        if !CLLocationManager.headingAvailable() {
            status = "A live heading is unavailable. You can still calculate bearings between cities."
        }
    }
    func start() {
        requested = true
        if !active { active = true; UIDevice.current.beginGeneratingDeviceOrientationNotifications() }
        updateOrientation()
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            status = "Waiting for a heading. Keep the device away from magnets."
            manager.startUpdatingHeading(); manager.requestLocation()
        default:
            stop()
            status = "Location access is unavailable. You can still calculate bearings between cities."
        }
    }
    func stop() {
        requested = false; manager.stopUpdatingHeading(); manager.stopUpdatingLocation(); heading = nil
        if active { UIDevice.current.endGeneratingDeviceOrientationNotifications() }
        active = false
        status = CLLocationManager.headingAvailable()
            ? "Start the compass to use this device's heading sensor. Location is used only on this device."
            : "A live heading is unavailable. You can still calculate bearings between cities."
    }
    func updateOrientation() {
        guard active else { return }
        switch UIDevice.current.orientation {
        case .portrait: manager.headingOrientation = .portrait
        case .portraitUpsideDown: manager.headingOrientation = .portraitUpsideDown
        case .landscapeLeft: manager.headingOrientation = .landscapeLeft
        case .landscapeRight: manager.headingOrientation = .landscapeRight
        default: break
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { if requested { start() } }
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard requested else { return }
        guard newHeading.headingAccuracy >= 0 else {
            heading = nil; status = "Heading is unreliable. Move away from magnets and try again."; return
        }
        trueNorth = newHeading.trueHeading >= 0
        heading = trueNorth ? newHeading.trueHeading : newHeading.magneticHeading
        accuracy = newHeading.headingAccuracy
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Log.app.error("Compass: device location or heading unavailable")
        if heading == nil { status = "A live heading is unavailable. You can still calculate bearings between cities." }
    }
}
#endif
