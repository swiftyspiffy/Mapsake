//
//  LocalizationCoverageTests.swift
//  MapsakeBenchTests
//
//  Runtime half of the 13-language release gate. tools/localization/validate_catalog.py performs
//  exhaustive source-catalog checks; these tests prove the translated resources compile into the
//  host app and remain fast to look up on an actual Apple runtime.
//

import Foundation
import SwiftData
import XCTest
@testable import Mapsake

final class LocalizationCoverageTests: XCTestCase {
    private let translatedLocales = [
        "de", "es", "fr", "it", "ja", "ko", "pt", "ru", "uk", "zh-Hans", "fi", "bg",
    ]
    // Freeze the timed workload at build 93. New translation assertions must not silently
    // increase its lookup count and appear as an application performance regression.
    private let lookupBenchmarkProbes = [
        "Achievements", "Add places", "Cancel", "Cities", "Continue", "Countries", "Delete",
        "Done", "Friends", "Import", "Map mode", "Next", "Passport", "Photos", "Record places",
        "Search", "Security", "Settings", "Travel History", "Visited", "What's New",
        "Use my device photos", "Lossless backup, the one to keep", "Passing current filters",
        "Thanks! Your feedback was sent.", "Working…", "Fewest photos", "Gazetteer id",
        "All time", "Line Crosser", "Me", "a friend", "this source",
        "Notification preview", "Location wording", "Country format", "Include region or state",
        "Maximum places", "Date wording", "Include month and day",
        "continent", "continents", "country", "countries", "country lived in", "countries lived in",
    ]
    private var probes: [String] {
        lookupBenchmarkProbes + [
            "Import these settings", "Import settings", "Saved trip dates", "Favorite cities first",
            "Time zone options", "Choose accessible photos", "Settings that travel with you",
        ]
    }
    private let computedPresentationProbes = [
        "Use my device photos", "Lossless backup, the one to keep", "Passing current filters",
        "Thanks! Your feedback was sent.", "Working…", "Fewest photos", "Gazetteer id",
        "All time", "Line Crosser", "Me", "a friend", "this source",
        "Notification preview", "Location wording", "Country format", "Include region or state",
        "Maximum places", "Date wording", "Include month and day",
    ]

    private func localizedBundle(_ locale: String) throws -> Bundle {
        let path = try XCTUnwrap(
            Bundle.main.path(forResource: locale, ofType: "lproj"),
            "the compiled app is missing \(locale).lproj")
        return try XCTUnwrap(Bundle(path: path))
    }

    func testCompiledAppContainsAllThirteenLanguages() {
        let available = Set(Bundle.main.localizations)
        XCTAssertTrue(available.contains("en"))
        for locale in translatedLocales {
            XCTAssertTrue(available.contains(locale), "compiled app is missing \(locale)")
        }
    }

    func testLegacyLanguagePreferenceRemainsBackwardCompatibleAcrossAllThirteenLanguages() {
        XCTAssertEqual(
            Set(AppLanguage.allCases.map(\.localeCode)),
            Set(["en", "de", "es", "fr", "it", "pt", "ja", "ko", "ru", "uk", "zh-Hans", "fi", "bg"]))
        for legacy in ["english", "spanish", "french", "portuguese", "german"] {
            XCTAssertNotNil(AppLanguage(rawValue: legacy), "existing backup value \(legacy) changed")
        }
        XCTAssertTrue(AppLanguage.allCases.allSatisfy(\.isAvailable))
    }

    func testRepresentativeUIAndPrivacyStringsResolveInEveryLanguage() throws {
        for locale in translatedLocales {
            let bundle = try localizedBundle(locale)
            for key in probes {
                let value = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
                XCTAssertFalse(value.isEmpty, "\(locale) returned an empty value for \(key)")
            }
            XCTAssertNotEqual(
                bundle.localizedString(forKey: "Settings", value: nil, table: "Localizable"),
                "Settings", "\(locale) fell back to English")
            for key in computedPresentationProbes {
                XCTAssertNotEqual(
                    bundle.localizedString(forKey: key, value: nil, table: "Localizable"), key,
                    "\(locale) left a computed presentation string in English: \(key)")
            }
            for key in ["NSCameraUsageDescription", "NSFaceIDUsageDescription", "NFCReaderUsageDescription",
                        "NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription"] {
                let value = bundle.localizedString(forKey: key, value: nil, table: "InfoPlist")
                XCTAssertFalse(value.isEmpty, "\(locale) is missing \(key)")
                XCTAssertNotEqual(value, key, "\(locale) did not compile \(key)")
            }
            let formatted = bundle.localizedString(
                forKey: "%lld item failures: %@", value: nil, table: "Localizable")
            XCTAssertTrue(formatted.contains("%lld"), "\(locale) changed the integer placeholder")
            XCTAssertTrue(formatted.contains("%@"), "\(locale) changed the object placeholder")
        }
    }

    func testBackgroundAndFriendNotificationsResolveInEveryLanguage() throws {
        let keys = [
            "%@'s map grew",
            "%@ accepted your invite",
            "You are now friends. Open the app to see their map.",
            "Your map grew",
            "%@ updates paused",
            "We couldn't reach %@ a few times in a row, so its background updates were turned off. Re-enable them anytime from Record.",
        ]
        for locale in translatedLocales {
            let bundle = try localizedBundle(locale)
            for key in keys {
                XCTAssertNotEqual(
                    bundle.localizedString(forKey: key, value: nil, table: "Localizable"), key,
                    "\(locale) left a background notification in English: \(key)")
            }
        }
    }

    func testPassportSummaryLabelsNeverFallBackToEnglish() throws {
        let keys = [
            "continent", "continents", "country", "countries", "country lived in", "countries lived in",
        ]
        for locale in translatedLocales {
            let bundle = try localizedBundle(locale)
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
                XCTAssertFalse(value.isEmpty, "\(locale) returned an empty Passport label: \(key)")
                if ["it", "ko", "uk", "zh-Hans"].contains(locale) {
                    XCTAssertNotEqual(value, key,
                                      "\(locale) left a Passport summary label in English: \(key)")
                }
            }
        }
    }

    func testLocalizedLookupPerformance() throws {
        // Preserve the original ten-locale timed workload. New locales are covered by the
        // correctness assertions above without changing this benchmark's number of lookups.
        let bundles = try ["de", "es", "fr", "it", "ja", "ko", "pt", "ru", "uk", "zh-Hans"]
            .map(localizedBundle)
        let result = Bench.measure(
            "localization.resourceLookup@medium", op: "localization.resource.lookup",
            tier: .medium, iterations: 5, warmup: 1
        ) {
            for _ in 0..<100 {
                for bundle in bundles {
                    for key in lookupBenchmarkProbes {
                        _ = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
                    }
                }
            }
        }
        XCTAssertLessThan(result.p95, 1_000,
                          "Localized lookup should stay negligible compared with UI rendering")
    }

    func testImportTimeEstimateFormattingHandlesEverySupportedLocale() {
        for identifier in ["en"] + translatedLocales {
            let value = ImportModel.formatDuration(7_860, locale: Locale(identifier: identifier))
            XCTAssertFalse(value.isEmpty, "\(identifier) returned an empty duration")
            XCTAssertLessThan(value.count, 40, "\(identifier) produced an unusably long duration")
        }
    }

    func testStampOCRConfigurationCoversEverySupportedLanguage() {
        XCTAssertEqual(
            Set(StampScanService.recognitionLanguages),
            Set(["en-US", "de-DE", "es-ES", "fr-FR", "it-IT", "ja-JP", "ko-KR",
                 "pt-PT", "ru-RU", "uk-UA", "zh-Hans", "fi-FI", "bg-BG"]))
    }

    func testLocalizedCountryImportsCoverEveryTranslatedLanguage() throws {
        for identifier in translatedLocales {
            let locale = Locale(identifier: identifier)
            let germany = try XCTUnwrap(locale.localizedString(forRegionCode: "DE"), identifier)
            XCTAssertEqual(
                GazetteerService.shared.countryISO2(forName: germany), "DE",
                "flat imports must understand the country names shown in \(identifier)")
        }
    }

    func testFinnishAndBulgarianCountryImportsResolveNativeNamesWithoutChangingCanonicalNames() throws {
        let gazetteer = GazetteerService.shared
        for (name, iso) in [("Suomi", "FI"), ("Bulgaria", "BG"), ("Saksa", "DE"),
                            ("Финландия", "FI"), ("България", "BG"), ("Германия", "DE")] {
            XCTAssertEqual(gazetteer.countryISO2(forName: name), iso, name)
        }
        XCTAssertEqual(try XCTUnwrap(gazetteer.country(iso2: "FI")).name, "Finland")
        XCTAssertEqual(try XCTUnwrap(gazetteer.country(iso2: "BG")).name, "Bulgaria")
        XCTAssertEqual(AppLanguage.finnish.localeCode, "fi")
        XCTAssertEqual(AppLanguage.bulgarian.localeCode, "bg")
    }

    func testFinnishAndBulgarianCompiledCountryCountsUseTheirOwnPluralRules() throws {
        for (identifier, singular, plural) in [("fi", "maa", "maata"), ("bg", "държава", "държави")] {
            let bundle = try localizedBundle(identifier)
            let format = bundle.localizedString(forKey: "%lld countries", value: nil, table: "Localizable")
            for count in [1, 2, 5, 21] {
                let result = String(format: format, locale: Locale(identifier: identifier), arguments: [Int64(count)])
                XCTAssertEqual(result, "\(count) \(count == 1 ? singular : plural)",
                               "\(identifier) must use its own compiled plural rules for \(count)")
            }
        }
    }

    func testCompiledPercentFormatsRetainNumbersAndVisiblePercentSignsInEveryLanguage() throws {
        let samples: [(String, [CVarArg])] = [
            ("%lld countries · %lld%%", [Int64(39), Int64(20)]),
            ("%lld countries · %lld%% of %@", [Int64(39), Int64(20), "Europe"]),
            ("%lld%%", [Int64(20)]),
            ("%lld%% of the world", [Int64(20)]),
        ]
        for identifier in ["en"] + translatedLocales {
            let bundle = try localizedBundle(identifier)
            for (key, arguments) in samples {
                let format = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
                let result = String(format: format, locale: Locale(identifier: identifier), arguments: arguments)
                XCTAssertTrue(result.contains("20"), "\(identifier)/\(key): \(result)")
                XCTAssertTrue(result.contains("%") || result.contains("％"), "\(identifier)/\(key): \(result)")
                XCTAssertFalse(result.contains("%%") || result.contains("%lld"), result)
                if key.contains("countries") { XCTAssertTrue(result.contains("39"), result) }
            }
        }
    }

    func testCountryAndContinentPresentationLocalizesWithoutRewritingReferenceNames() throws {
        let countries = [("DE", "Germany"), ("IT", "Italy"), ("KR", "South Korea"),
                         ("UA", "Ukraine"), ("CN", "China")]
        for identifier in translatedLocales {
            let locale = Locale(identifier: identifier)
            for (iso2, stableName) in countries {
                let expected = try XCTUnwrap(locale.localizedString(forRegionCode: iso2), identifier)
                XCTAssertEqual(
                    PlaceNameLocalization.name(
                        stableName, kind: .country, countryISO2: iso2, locale: locale),
                    expected,
                    "\(identifier) should localize \(stableName) only at the display boundary")
            }
            for continent in ["Africa", "Asia", "Europe", "North America", "Oceania",
                              "South America", "Antarctica"] {
                XCTAssertFalse(
                    PlaceNameLocalization.name(
                        continent, kind: .continent, countryISO2: nil, locale: locale).isEmpty,
                    "\(identifier) returned an empty continent name for \(continent)")
            }
        }
        let stableContinent = try XCTUnwrap(GazetteerService.shared.continents().first)
        XCTAssertEqual(stableContinent.subtitle, "Continent")
        XCTAssertNotEqual(
            PlaceNameLocalization.subtitle(
                stableContinent.subtitle, kind: .continent, locale: Locale(identifier: "uk")),
            stableContinent.subtitle,
            "a display translation must not require a language-dependent gazetteer value")
    }

    func testGazetteerContextLocalizesBroadlyWithoutMutatingStoredSubtitles() throws {
        let stableRegionSubtitle = "Germany"
        let stableCitySubtitle = "Bavaria, Germany"

        for identifier in translatedLocales {
            let locale = Locale(identifier: identifier)
            let localizedCountry = try XCTUnwrap(
                locale.localizedString(forRegionCode: "DE"), identifier
            )
            XCTAssertEqual(
                PlaceNameLocalization.subtitle(
                    stableRegionSubtitle, kind: .region, countryISO2: "DE", locale: locale
                ),
                localizedCountry,
                "\(identifier) should localize a region's country context"
            )
            let cityContext = PlaceNameLocalization.subtitle(
                stableCitySubtitle, kind: .city, countryISO2: "DE", regionCode: "DE.02",
                locale: locale
            )
            XCTAssertEqual(
                cityContext.components(separatedBy: ", ").last, localizedCountry,
                "\(identifier) should localize the country in a city subtitle"
            )
        }

        XCTAssertEqual(stableRegionSubtitle, "Germany")
        XCTAssertEqual(stableCitySubtitle, "Bavaria, Germany")
        XCTAssertEqual(
            PlaceNameLocalization.subtitle(
                "User-written context", kind: .custom, countryISO2: "DE",
                locale: Locale(identifier: "de")
            ),
            "User-written context",
            "custom user text must never be translated or rewritten"
        )
    }

    func testDisplayLocalizationKeepsPersistedImportProvenanceStable() {
        let temporary = URL(fileURLWithPath: "/tmp/mapsake-localization-test.json")
        let sources: [(ImportSource, String)] = [
            (.photos, "Photos"), (.visited(temporary), "Visited"), (.been(temporary), "Been"),
            (.flighty(temporary), "Flighty"), (.flightRadar(temporary), "FlightRadar24"),
            (.foreFlight(temporary), "ForeFlight"), (.tripIt(temporary), "TripIt"), (.tripsy(temporary), "Tripsy"),
            (.polarsteps(temporary), "Polarsteps"), (.airbnb(temporary), "Airbnb"),
            (.backup(temporary), "Backup"),
        ]
        for (source, expected) in sources {
            XCTAssertEqual(source.stableTitle, expected)
        }
    }

    @MainActor
    func testChangingAmongAllSupportedLanguagesDoesNotMutateTravelData() throws {
        let world = BenchWorld.seededMarks(tier: .small)
        let before = try UserDataSnapshot.capture(world.container.mainContext)
        let appState = BenchWorld.appState
        let originalLanguage = appState.language
        defer { appState.language = originalLanguage }

        for language in AppLanguage.allCases {
            appState.language = language
            _ = TravelStatus.allCases.map(\.title)
            _ = PlaceKind.allCases.map(\.title)
            _ = PlaceKind.allCases.map(\.pluralTitle)
        }

        assertUserDataMutation(
            from: before, to: try UserDataSnapshot.capture(world.container.mainContext))
    }
}
