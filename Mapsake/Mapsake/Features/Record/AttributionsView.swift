//
//  AttributionsView.swift
//  Mapsake
//
//  Credits for the open datasets the bundled gazetteer is built from.
//

import SwiftUI

struct AttributionsView: View {
    private struct Source: Identifiable {
        let id = UUID()
        let name: String
        let license: String
        let detail: String
    }

    private let sources = [
        Source(name: "GeoNames", license: "CC BY 4.0",
               detail: String(localized: "Countries, first-level regions, and populated places (cities).")),
        Source(name: "Natural Earth", license: String(localized: "Public domain"),
               detail: String(localized: "Country boundary polygons used to fill the map.")),
        Source(name: "Timezone Boundary Builder", license: "ODbL 1.0",
               detail: String(localized: "Approximate time-zone boundaries derived from OpenStreetMap data.")),
        Source(name: "OurAirports", license: String(localized: "Public domain"),
               detail: String(localized: "Airport names, codes, and locations.")),
        Source(name: "Wikidata", license: "CC0 1.0",
               detail: String(localized: "Dated reference facts for driving side, emergency numbers, electricity, and plug standards.")),
        Source(name: "Open-Meteo", license: "CC BY 4.0",
               detail: String(localized: "Optional current weather for a country's bundled capital coordinate.")),
        Source(name: "SunCalc", license: "BSD-2-Clause",
               detail: String(localized: "Offline sun and moon calculations. The full license is available in the Sun & Moon tool.")),
        Source(name: "European Central Bank", license: String(localized: "Reference source"),
               detail: String(localized: "Dated currency reference rates, downloaded only when you refresh the converter.")),
        Source(name: "U.S. National Park Service", license: String(localized: "Public reference"),
               detail: String(localized: "Names and locations for the featured United States national parks catalog.")),
        Source(name: "Parks Canada", license: String(localized: "Open Government Licence"),
               detail: String(localized: "Names and locations for the featured Canadian national parks catalog.")),
        Source(name: "UNESCO World Heritage Centre", license: String(localized: "Reference source"),
               detail: String(localized: "Names and locations for the featured worldwide heritage catalog.")),
        Source(name: "Open Landmarks", license: "CC0 1.0",
               detail: String(localized: "Wikidata identities and cartographic categories for featured landmark highlights.")),
        Source(name: "Pinhead Map Icons", license: "CC0 1.0",
               detail: String(localized: "Public-domain vector symbols used for featured landmark map pins.")),
        Source(name: "flag-icons", license: "MIT",
               detail: String(localized: "Scalable country flag artwork used by the optional Atlas boundary flag style.")),
        Source(name: "Solar System Scope", license: "CC BY 4.0",
               detail: String(localized: "Earth texture used for the import globe.")),
        Source(name: "NFCPassportReader", license: "MIT",
               detail: String(localized: "On-device ePassport NFC reading, secure messaging, and chip data validation.")),
        Source(name: "OpenSSL", license: "Apache 2.0",
               detail: String(localized: "Cryptographic document-signature verification used by the passport reader.")),
    ]

    var body: some View {
        List {
            Section {
                Text("Place data in Mapsake is built from open datasets, normalized into a private on-device database. Nothing about your travels is sent to these providers.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                NavigationLink("Details") {
                    AttributionDetails()
                }
            }
            Section("Data sources") {
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(source.name).font(.headline)
                            Spacer()
                            Text(source.license).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(source.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle("Data & Attributions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Keep the complete credits and license terms accessible offline.
private struct AttributionDetails: View {
    private static let paragraphs: [String] = {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n\n")
    }()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(Self.paragraphs.indices, id: \.self) { index in
                    Text(verbatim: Self.paragraphs[index])
                        .font(.footnote)
                        .textSelection(.enabled)
                }
            }
            .padding()
        }
        .navigationTitle("Data & Attributions")
    }
}
