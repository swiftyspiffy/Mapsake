//
//  PassportStamp.swift
//  Mapsake
//
//  A scanned (or picked) passport stamp, tied to a country. The model holds NO image bytes:
//  the stamp photo lives in the user's own source library (Apple Photos / Immich / Google Drive)
//  and we keep only a lightweight reference (so nothing image-sized ever syncs to CloudKit, the
//  way Profile.avatarData would). A small regenerable thumbnail is cached on disk for display
//  (see StampThumbnailCache); the full raw image is loaded on demand from the source. Because we
//  reference rather than copy, deleting the source photo removes the stamp here (StampStore.reconcile).
//
//  Enums are stored as raw strings (migration- and export-robust), accessed via typed computed vars.
//

import Foundation
import SwiftData

/// Where a stamp's image actually lives. Mirrors the namespacing PhotoMetadataStore already uses
/// (`immich:<id>`), extended to Google Drive, so the loaders can resolve any source uniformly.
enum StampSource: String, Codable, Sendable {
    case photos     // Apple Photos: assetLocalID = PHAsset.localIdentifier, assetCloudID = PHCloudIdentifier
    case immich     // Immich server: assetLocalID = "immich:<id>"
    case gdrive     // Google Drive: assetLocalID = "gdrive:<fileID>"
}

/// How the traveler crossed the border for this stamp. Optional metadata; auto-set to `.plane`
/// when the stamp was matched via an airport code.
enum EntryMethod: String, CaseIterable, Codable, Sendable, Identifiable {
    case plane, train, bus, car, ferry, foot, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .plane: String(localized: "Plane")
        case .train: String(localized: "Train")
        case .bus: String(localized: "Bus")
        case .car: String(localized: "Car")
        case .ferry: String(localized: "Ferry")
        case .foot: String(localized: "On foot")
        case .other: String(localized: "Other")
        }
    }
    var symbol: String {
        switch self {
        case .plane: "airplane"
        case .train: "tram.fill"
        case .bus: "bus.fill"
        case .car: "car.fill"
        case .ferry: "ferry.fill"
        case .foot: "figure.walk"
        case .other: "questionmark.circle"
        }
    }
}

/// What kind of stamp this is. Optional metadata.
enum StampType: String, CaseIterable, Codable, Sendable, Identifiable {
    case entry, exit, visa, residence, transit, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .entry: String(localized: "Entry")
        case .exit: String(localized: "Exit")
        case .visa: String(localized: "Visa")
        case .residence: String(localized: "Residence permit")
        case .transit: String(localized: "Transit")
        case .other: String(localized: "Other")
        }
    }
    var symbol: String {
        switch self {
        case .entry: "arrow.down.to.line"
        case .exit: "arrow.up.to.line"
        case .visa: "doc.text.fill"
        case .residence: "house.fill"
        case .transit: "arrow.left.arrow.right"
        case .other: "seal"
        }
    }
}

@Model
final class PassportStamp {
    var id: UUID = UUID()

    /// The country this stamp belongs to (mandatory in the UI). Denormalized for grouping/queries.
    var countryISO2: String = ""
    /// The matched gazetteer id (country iso2 / airport IATA / city geonameid), when known.
    var gazetteerID: String?
    /// Optional link to the PlaceMark this stamp confirmed (the travel mark stands on its own).
    var placeMarkID: UUID?

    // MARK: Source reference (namespaced like PhotoMetadataStore). NO image bytes.
    var sourceRaw: String = StampSource.photos.rawValue
    /// Photos: PHAsset.localIdentifier (device-local fast path). Immich/Drive: the namespaced id.
    var assetLocalID: String?
    /// Photos: the stable PHCloudIdentifier string, so the image resolves on the user's other devices.
    var assetCloudID: String?

    // MARK: Metadata (all optional, country aside)
    var pointOfEntryName: String?
    var pointOfEntryGazetteerID: String?
    var methodRaw: String?          // EntryMethod
    var directionRaw: String?       // StampType
    var entryDate: Date?
    var note: String?
    var pageNumber: Int?
    var isFavorite: Bool = false
    /// The PassportBook this stamp is filed under (by id; optional).
    var bookID: UUID?

    // MARK: OCR / future
    var ocrText: String?
    /// Normalized crop rect "x,y,w,h" within the source image. Reserved for the later full-page
    /// multi-stamp scan (one captured page, many cropped stamps); nil for a single-stamp capture.
    var cropRect: String?

    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now

    var source: StampSource {
        get { StampSource(rawValue: sourceRaw) ?? .photos }
        set { sourceRaw = newValue.rawValue }
    }
    var method: EntryMethod? {
        get { methodRaw.flatMap(EntryMethod.init(rawValue:)) }
        set { methodRaw = newValue?.rawValue }
    }
    var type: StampType? {
        get { directionRaw.flatMap(StampType.init(rawValue:)) }
        set { directionRaw = newValue?.rawValue }
    }

    /// The namespaced asset id the image loaders understand (`<localId>` / `immich:<id>` / `gdrive:<id>`).
    var assetKey: String? { assetLocalID }

    init(
        id: UUID = UUID(),
        countryISO2: String,
        gazetteerID: String? = nil,
        placeMarkID: UUID? = nil,
        source: StampSource = .photos,
        assetLocalID: String? = nil,
        assetCloudID: String? = nil,
        pointOfEntryName: String? = nil,
        pointOfEntryGazetteerID: String? = nil,
        method: EntryMethod? = nil,
        type: StampType? = nil,
        entryDate: Date? = nil,
        note: String? = nil,
        pageNumber: Int? = nil,
        isFavorite: Bool = false,
        bookID: UUID? = nil,
        ocrText: String? = nil,
        cropRect: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.countryISO2 = countryISO2
        self.gazetteerID = gazetteerID
        self.placeMarkID = placeMarkID
        self.sourceRaw = source.rawValue
        self.assetLocalID = assetLocalID
        self.assetCloudID = assetCloudID
        self.pointOfEntryName = pointOfEntryName
        self.pointOfEntryGazetteerID = pointOfEntryGazetteerID
        self.methodRaw = method?.rawValue
        self.directionRaw = type?.rawValue
        self.entryDate = entryDate
        self.note = note
        self.pageNumber = pageNumber
        self.isFavorite = isFavorite
        self.bookID = bookID
        self.ocrText = ocrText
        self.cropRect = cropRect
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
