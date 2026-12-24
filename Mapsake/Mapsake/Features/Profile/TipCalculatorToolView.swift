import SwiftUI
import OSLog

struct TipCalculatorToolView: View {
    @Environment(\.locale) private var locale
    @Environment(MarkController.self) private var marks
    @State private var country = Locale.current.region?.identifier ?? "US"
    @State private var compareCountry = ""
    @State private var currency = Locale.current.currency?.identifier ?? "USD"
    @State private var bill = "100"
    @State private var percent = "0"
    @State private var people = 1
    @State private var serviceIncluded = false
    private enum Field: Hashable { case bill, percent }
    @FocusState private var focused: Field?
    init(country: String? = nil) {
        let code = country ?? Locale.current.region?.identifier ?? "US"
        _country = State(initialValue: code)
        _currency = State(initialValue: GazetteerService.shared.countryTravelFacts(iso2: code)?.currencyCode ?? "USD")
    }
    private var countries: [GazetteerPlace] { GazetteerService.shared.countries().sorted { $0.localizedName < $1.localizedName } }
    private var result: TravelTipCalculator.Result? {
        guard let bill = TravelTipCalculator.amount(bill, locale: locale),
              let percent = TravelTipCalculator.amount(percent, locale: locale) else { return nil }
        return TravelTipCalculator.calculate(bill: bill, percent: percent, people: people, currency: currency)
    }
    var body: some View {
        TravelToolPage(title: "Tip Calculator") {
            TravelToolCard {
                Picker("Country", selection: $country) { countryOptions }
                    .accessibilityIdentifier("tools.tip.country")
                Picker("Currency", selection: $currency) {
                    ForEach(Locale.commonISOCurrencyCodes.sorted(), id: \.self) { Text(verbatim: $0).tag($0) }
                }
                TextField("Bill amount", text: $bill).focused($focused, equals: .bill)
                    #if !os(tvOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .accessibilityIdentifier("tools.tip.bill")
                Toggle("Service already included", isOn: $serviceIncluded)
                    .accessibilityIdentifier("tools.tip.serviceIncluded")
                TextField("Additional tip percentage", text: $percent).focused($focused, equals: .percent)
                    #if !os(tvOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .accessibilityIdentifier("tools.tip.percent")
                Text("Marking service as included sets the extra tip to zero. You can still enter an extra percentage.")
                    .font(.caption).foregroundStyle(.secondary)
                #if os(tvOS)
                Picker("People: \(people)", selection: $people) {
                    ForEach(1...100, id: \.self) { Text(verbatim: String($0)).tag($0) }
                }.accessibilityIdentifier("tools.tip.people")
                #else
                Stepper("People: \(people)", value: $people, in: 1...100)
                    .accessibilityIdentifier("tools.tip.people")
                #endif
            }
            TravelToolCard(focusable: true) {
                if let result {
                    LabeledContent("Tip", value: money(result.tip))
                    LabeledContent("Total", value: money(result.total)).font(.title2.bold())
                        .accessibilityIdentifier("tools.tip.total")
                    LabeledContent("Per person", value: result.extraPeople == 0 ? money(result.lowerShare) : "\(money(result.lowerShare)) – \(money(result.upperShare))")
                        .accessibilityIdentifier("tools.tip.perPerson")
                    if result.extraPeople > 0 {
                        Text("To match the total exactly, \(result.extraPeople) people pay \(money(result.upperShare)) and the rest pay \(money(result.lowerShare)).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else { Text("Check the amount, percentage, and currency precision.") }
            }
            guide(country)
            TravelToolCard {
                Picker("Compare with", selection: $compareCountry) {
                    Text("No comparison").tag("")
                    countryOptions
                }
            }
            if !compareCountry.isEmpty { guide(compareCountry) }
            Text("Restaurant customs vary by venue and region. Check your bill for service charges and taxes. Guidance is a starting point, and you choose the tip.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onSubmit { focused = nil; Log.feature("tools.tip", "editing_finished") }
        .onAppear {
            let home = marks.profile?.homeCountryISO2 ?? ""
            compareCountry = home == country ? "" : home
            applyGuide()
            Log.feature("tools.tip", "opened")
        }
        .onChange(of: country) { _, _ in applyGuide(); Log.feature("tools.tip.guide", "changed") }
        .onChange(of: serviceIncluded) { _, included in if included { percent = "0" }; Log.feature("tools.tip.serviceIncluded", included ? "enabled" : "disabled") }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focused = nil }.accessibilityIdentifier("tools.tip.keyboardDone") } }
        #endif
    }
    private var countryOptions: some View {
        ForEach(countries) { Text(verbatim: $0.localizedName).tag($0.rawID) }
    }
    private func applyGuide() {
        let guide = TravelTipGuide.guide(for: country)
        if let guide { currency = guide.currency }
        else if let code = Locale(identifier: "en_\(country)").currency?.identifier { currency = code }
        percent = String(serviceIncluded ? 0 : guide?.percent ?? 0)
    }
    private func money(_ value: Decimal) -> String { value.formatted(.currency(code: currency).locale(locale)) }
    private func guide(_ iso: String) -> some View {
        TravelToolCard(focusable: true) {
            Text(verbatim: locale.localizedString(forRegionCode: iso) ?? iso).font(.headline)
            if let guide = TravelTipGuide.guide(for: iso) {
                Text(verbatim: guide.detail)
                Link("Tourism guidance source", destination: guide.source).font(.caption)
                Text("Guidance checked October 2026").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Country guidance is not available here. Choose the percentage that fits your bill.")
            }
        }
    }
}
