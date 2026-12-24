//
//  StampsBench.swift
//  MapsakeBenchTests
//
//  Passport stamp scanner benchmarks: StampMatcher token-to-country ranking over a
//  deterministic OCR-shaped token list, the TD3 MRZ parser over synthetic identity pages
//  (Fixtures/mrz-samples.txt), and, when the fixture image is bundled and Vision cooperates,
//  the OCR pass that feeds them (configured exactly like StampScanService).
//

import CoreGraphics
import UIKit
import Vision
import XCTest
@testable import Mapsake

final class StampsBench: XCTestCase {

    func test_singleAirportCodeIsSuggestionOnly() {
        let match = StampMatcher.match(tokens: [RecognizedToken(text: "MAD", box: .zero)])

        XCTAssertTrue(match.candidates.contains { $0.countryISO2 == "ES" })
        XCTAssertNil(StampMatcher.automaticCountryISO2(in: match))
    }

    func test_competingAirportCodesNeverChooseAnAutomaticCountry() {
        let match = StampMatcher.match(tokens: [
            RecognizedToken(text: "LHR", box: .zero),
            RecognizedToken(text: "CDG", box: .zero),
        ])

        XCTAssertGreaterThanOrEqual(match.candidates.count, 2)
        XCTAssertNil(StampMatcher.automaticCountryISO2(in: match))
    }

    func test_corroboratedCountryEvidenceCanChooseAutomatically() {
        let match = StampMatcher.match(tokens: [
            RecognizedToken(text: "IS", box: .zero),
            RecognizedToken(text: "KEF", box: .zero),
            RecognizedToken(text: "ICELAND", box: .zero),
        ])

        XCTAssertEqual(StampMatcher.automaticCountryISO2(in: match), "IS")
    }

    func test_lowConfidenceCountryNameRequiresConfirmation() {
        let match = StampMatcher.match(tokens: [
            RecognizedToken(text: "ICELAND", box: .zero, confidence: 0.4),
        ])

        XCTAssertNil(StampMatcher.automaticCountryISO2(in: match))
    }

    /// Deterministic stamp-page lines: IATA codes, bare ISO ovals, endonym aliases, gazetteer
    /// country names, local-language airport names (stem hits), dates, and stop words.
    private static let stampLines: [String] = [
        "IS", "KEF", "KEFLAVIKURFLUGVOLLUR", "15-06-2024", "ARRIVAL", "ICELAND",
        "REPUBLIQUE FRANCAISE", "CDG", "PARIS", "12.03.23", "ENTREE",
        "DEUTSCHLAND", "FLUGHAFEN FRANKFURT", "FRA", "01.11.22", "EINREISE",
        "ESPANA", "MAD", "AEROPUERTO MADRID BARAJAS", "ENTRADA",
        "SCHWEIZ", "ZRH", "ZURICH",
        "OSTERREICH", "VIE", "WIEN",
        "NIPPON", "NRT", "TOKYO NARITA", "IMMIGRATION",
        "TURKIYE", "IST", "ISTANBUL HAVALIMANI",
        "POLSKA", "WAW", "WARSZAWA LOTNISKO CHOPINA",
        "UNITED KINGDOM", "LHR", "LONDON HEATHROW", "05/09/2021",
    ]

    private static func stampTokens() -> [RecognizedToken] {
        stampLines.enumerated().map { i, text in
            RecognizedToken(text: text,
                            box: CGRect(x: 0.1, y: 0.95 - Double(i) * 0.022, width: 0.4, height: 0.02))
        }
    }

    /// A bundled fixture resource. Synchronized-group resources land at the bundle root, but
    /// try the Fixtures subdirectory too; skip (visibly) if the file was not bundled.
    private func fixtureURL(_ name: String, _ ext: String) throws -> URL {
        let bundle = Bundle(for: StampsBench.self)
        if let url = bundle.url(forResource: name, withExtension: ext) { return url }
        if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") { return url }
        throw XCTSkip("fixture \(name).\(ext) is not in the test bundle")
    }

    /// StampMatcher ranking over 40 recognized lines (gazetteer IATA + FTS + name lookups).
    func test_matcher() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let tokens = Self.stampTokens()
        var match: StampMatch?
        Bench.measure("stamps.matcher@fixture", iterations: 15) {
            match = StampMatcher.match(tokens: tokens)
        }
        let result = try XCTUnwrap(match, "matching should produce a result")
        XCTAssertGreaterThanOrEqual(result.candidates.count, 5, "the stamp lines span many countries")
        XCTAssertTrue(result.candidates.contains { $0.countryISO2 == "IS" },
                      "Iceland should be a candidate (IS oval + KEF + country name)")
        XCTAssertNotNil(result.date, "the dd-mm-yyyy stamp date should parse")
    }

    /// TD3 MRZ parsing over 10 synthetic identity pages (valid check digits, names, dates).
    func test_mrz() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let url = try fixtureURL("mrz-samples", "txt")
        let lines = try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n").map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        XCTAssertEqual(lines.count % 2, 0, "the MRZ fixture should hold whole line pairs")
        let pairs: [[RecognizedToken]] = stride(from: 0, to: lines.count, by: 2).map { i in
            [RecognizedToken(text: lines[i], box: .zero),
             RecognizedToken(text: lines[i + 1], box: .zero)]
        }
        XCTAssertGreaterThanOrEqual(pairs.count, 10, "expected ~10 fixture passports")

        var results: [PassportScanResult] = []
        Bench.measure("stamps.mrz@fixture", iterations: 50, batch: 10) {
            results = pairs.map { PassportMRZParser.parse(tokens: $0) }
        }
        XCTAssertEqual(results.count, pairs.count)
        for r in results {
            XCTAssertTrue(r.hasAnything, "every fixture passport should parse something")
            XCTAssertNotNil(r.passportNumber, "MRZ line 2 carries the document number")
            XCTAssertNotNil(r.issuingISO2, "the ISO3 issuing country should map to ISO2")
            XCTAssertNotNil(r.dateOfBirth)
            XCTAssertNotNil(r.dateOfExpiration)
        }
        XCTAssertEqual(results.first?.surname, "Bench")
        XCTAssertEqual(results.first?.issuingISO2, "IS")
    }

    /// Vision OCR on the bundled stamp-page.jpg, run synchronously with the exact request
    /// configuration StampScanService uses (the service wrapper itself is async-only, and
    /// Bench.measure takes a synchronous body, so the request is performed inline here).
    func test_ocr() throws {
        let url = try fixtureURL("stamp-page", "jpg")
        guard let image = UIImage(contentsOfFile: url.path), let cg = image.cgImage else {
            throw XCTSkip("stamp-page.jpg could not be decoded")
        }

        func recognize() throws -> [RecognizedToken] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = StampScanService.recognitionLanguages
            let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
            try handler.perform([request])
            return (request.results ?? []).compactMap { o in
                guard let top = o.topCandidates(1).first else { return nil }
                return RecognizedToken(text: top.string, box: o.boundingBox)
            }
        }

        // Probe once outside the measurement: Vision can be unavailable on some sim runtimes.
        let probe: [RecognizedToken]
        do { probe = try recognize() } catch {
            throw XCTSkip("Vision OCR unavailable: \(error.localizedDescription)")
        }
        try XCTSkipIf(probe.isEmpty, "Vision recognized no text on the fixture image")

        var tokens: [RecognizedToken] = []
        do {
            try Bench.measure("stamps.ocr@fixture", iterations: 3, warmup: 1) {
                tokens = try recognize()
            }
        } catch {
            throw XCTSkip("Vision OCR failed mid-measure: \(error.localizedDescription)")
        }
        let text = tokens.map(\.text).joined(separator: " ").uppercased()
        XCTAssertTrue(text.contains("ICELAND"), "OCR should read the fixture headline, got: \(text)")
        let match = StampMatcher.match(tokens: tokens)
        XCTAssertTrue(match.candidates.contains { $0.countryISO2 == "IS" },
                      "the OCR text should yield an Iceland candidate")
    }
}
