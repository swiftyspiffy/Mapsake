//
//  PassportBook.swift
//  Mapsake
//
//  A physical passport book a user owns. People hold several over a lifetime (renewals) and
//  sometimes more than one at once (dual nationality), so stamps are filed under a named book
//  with validity dates. When a stamp's date falls inside a book's validity we auto-suggest that
//  book at confirm time. The cover is a style/color PRESET, never a photo, so no image bytes sync
//  to CloudKit.
//

import Foundation
import SwiftData

/// A passport cover style/color preset (NOT an image). Drives the book's look on the stamp wall.
enum BookCover: String, CaseIterable, Codable, Sendable, Identifiable {
    case navy, burgundy, green, black, brown, blue
    var id: String { rawValue }
    var title: String {
        switch self {
        case .navy: String(localized: "Navy")
        case .burgundy: String(localized: "Burgundy")
        case .green: String(localized: "Green")
        case .black: String(localized: "Black")
        case .brown: String(localized: "Brown")
        case .blue: String(localized: "Blue")
        }
    }
    /// Hex for the cover (rendered via the ColorHex helper). Real passports cluster around these tones.
    var hex: String {
        switch self {
        case .navy: "1B2A4A"
        case .burgundy: "5A1A22"
        case .green: "1E3D2F"
        case .black: "1C1C1E"
        case .brown: "4A3320"
        case .blue: "12407A"
        }
    }
}

@Model
final class PassportBook {
    var id: UUID = UUID()
    /// User-facing nickname shown at the top (e.g. "First passport"). Mandatory-ish in the UI.
    var name: String = ""
    /// The issuing country (the passport's nationality), if the user sets it.
    var issuingCountryISO2: String?
    /// Date of issue (validFrom) and date of expiration (validTo); valid/expired is derived from validTo.
    var validFrom: Date?
    var validTo: Date?
    /// The book the user is currently travelling on (used to default new stamps).
    var isCurrent: Bool = false
    var coverStyleRaw: String = BookCover.navy.rawValue

    // MARK: Identity-page fields (optional; filled by the passport scanner or by hand)
    /// Document type letter from the MRZ ("P" for passport).
    var docType: String?
    var passportNumber: String?
    var surname: String?
    var givenNames: String?
    /// The holder's nationality (ISO2), distinct from the issuing country in rare cases.
    var nationalityISO2: String?
    var dateOfBirth: Date?
    var placeOfBirth: String?

    // MARK: Identity-page photo reference (NO image bytes, mirroring PassportStamp). The scanned page
    // lives in the user's own library; we keep only a reference + a regenerable on-disk thumbnail.
    var photoSourceRaw: String?
    var photoAssetLocalID: String?
    var photoAssetCloudID: String?

    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now

    var cover: BookCover {
        get { BookCover(rawValue: coverStyleRaw) ?? .navy }
        set { coverStyleRaw = newValue.rawValue }
    }

    var photoSource: StampSource? {
        get { photoSourceRaw.flatMap(StampSource.init(rawValue:)) }
        set { photoSourceRaw = newValue?.rawValue }
    }

    /// True once the passport's expiry date has passed (nil expiry = unknown, treated as not expired).
    var isExpired: Bool {
        guard let validTo else { return false }
        return validTo < .now
    }

    /// The holder's full name "GIVEN SURNAME" when known, else the nickname.
    var holderName: String? {
        let parts = [givenNames, surname].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// True when `date` falls within this book's validity (used to auto-suggest a book for a stamp).
    /// An open-ended bound (nil from/to) counts as satisfied on that side.
    func covers(_ date: Date) -> Bool {
        if let from = validFrom, date < from { return false }
        if let to = validTo, date > to { return false }
        return true
    }

    init(
        id: UUID = UUID(),
        name: String = "",
        issuingCountryISO2: String? = nil,
        validFrom: Date? = nil,
        validTo: Date? = nil,
        isCurrent: Bool = false,
        cover: BookCover = .navy,
        docType: String? = nil,
        passportNumber: String? = nil,
        surname: String? = nil,
        givenNames: String? = nil,
        nationalityISO2: String? = nil,
        dateOfBirth: Date? = nil,
        placeOfBirth: String? = nil,
        photoSource: StampSource? = nil,
        photoAssetLocalID: String? = nil,
        photoAssetCloudID: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.issuingCountryISO2 = issuingCountryISO2
        self.validFrom = validFrom
        self.validTo = validTo
        self.isCurrent = isCurrent
        self.coverStyleRaw = cover.rawValue
        self.docType = docType
        self.passportNumber = passportNumber
        self.surname = surname
        self.givenNames = givenNames
        self.nationalityISO2 = nationalityISO2
        self.dateOfBirth = dateOfBirth
        self.placeOfBirth = placeOfBirth
        self.photoSourceRaw = photoSource?.rawValue
        self.photoAssetLocalID = photoAssetLocalID
        self.photoAssetCloudID = photoAssetCloudID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
