//
//  PassportChipReader.swift
//  Mapsake
//
//  Thin adapter around NFCPassportReader. The access key and full MRZ live only for the duration
//  of the NFC session and are never logged or persisted.
//

import Foundation

#if os(iOS) && !targetEnvironment(macCatalyst) && canImport(NFCPassportReader)
import UIKit
import NFCPassportReader

@MainActor
enum PassportChipReader {
    static var isAvailable: Bool { NFCReaderAvailability.available }

    static func read(
        access: PassportChipAccess,
        capturedAccess: PassportChipCapturedAccess? = nil
    ) async throws -> PassportChipRecord {
        let valid = try access.validated()
        let mrzKey = if let capturedAccess {
            try capturedAccess.resolvedMRZKey(for: valid)
        } else {
            valid.mrzKey
        }
        let trustBundleURL = PassportChipTrustStore.verifiedURL()
        let reader = PassportReader(masterListURL: trustBundleURL)
        let passport = try await reader.readPassport(
            mrzKey: mrzKey,
            tags: [],
            skipSecureElements: true,
            skipCA: false,
            skipPACE: false,
            useExtendedMode: false
        ) { message in
            displayMessage(message)
        }

        let issueDate: Date?
        if let dg12 = passport.getDataGroup(.DG12) as? DataGroup12, let raw = dg12.dateOfIssue {
            issueDate = parseDate(raw, formats: ["yyyyMMdd", "yyMMdd"])
        } else {
            issueDate = nil
        }

        let expiration = parseDate(passport.documentExpiryDate, formats: ["yyMMdd"])
            ?? valid.dateOfExpiration
        let birth = parseDate(passport.dateOfBirth, formats: ["yyMMdd"])
            ?? valid.dateOfBirth
        let document = PassportChipAccess.normalizeDocumentNumber(passport.documentNumber)
        let issuer = CountryCodes.iso2(fromISO3: passport.issuingAuthority)
        let nationality = CountryCodes.iso2(fromISO3: passport.nationality)

        return PassportChipRecord(
            id: UUID(), scannedAt: .now,
            documentType: passport.documentType,
            issuingISO2: issuer, nationalityISO2: nationality,
            givenNames: passport.firstName.trimmingCharacters(in: .whitespacesAndNewlines),
            surname: passport.lastName.trimmingCharacters(in: .whitespacesAndNewlines),
            dateOfBirth: birth, dateOfIssue: issueDate, dateOfExpiration: expiration,
            documentNumberSuffix: String(document.suffix(4)),
            gender: passport.gender == "?" ? nil : passport.gender,
            portraitJPEG: privatePortrait(passport.passportImage),
            security: PassportChipSecurity(
                accessProtocol: accessProtocol(pace: passport.PACEStatus, bac: passport.BACStatus),
                dataIntegrityVerified: passport.passportDataNotTampered,
                documentSignatureVerified: passport.documentSigningCertificateVerified,
                activeAuthentication: passport.activeAuthenticationSupported
                    ? passport.activeAuthenticationPassed : nil,
                chipAuthentication: passport.isChipAuthenticationSupported
                    ? passport.chipAuthenticationStatus == .success : nil,
                issuerTrustChecked: trustBundleURL != nil,
                issuerTrustVerified: trustBundleURL == nil ? nil : passport.passportCorrectlySigned,
                dataGroups: passport.dataGroupsPresent.sorted()
            )
        )
    }

    private static func accessProtocol(
        pace: PassportAuthenticationStatus, bac: PassportAuthenticationStatus
    ) -> String {
        if case .success = pace { return "PACE" }
        if case .success = bac { return "BAC" }
        return String(localized: "Chip access")
    }

    private static func displayMessage(_ message: NFCViewDisplayMessage) -> String? {
        switch message {
        case .requestPresentPassport:
            String(localized: "Place the top of your iPhone on the passport's chip page and hold it still.")
        case .authenticatingWithPassport:
            String(localized: "Opening the passport chip securely…")
        case .readingDataGroupProgress(let group, let progress):
            String(localized: "Reading \(String(describing: group))… \(progress)%")
        case .activeAuthentication:
            String(localized: "Checking the chip…")
        case .successfulRead:
            String(localized: "Passport chip read complete.")
        case .error:
            String(localized: "The chip read stopped. Move the phone away, then try again and hold it still.")
        }
    }

    private static func parseDate(_ value: String, formats: [String]) -> Date? {
        for format in formats {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }

    /// A private keepsake does not need the chip's full-resolution biometric. Downsampling bounds
    /// vault size and memory while remaining crisp in every Mapsake card.
    private static func privatePortrait(_ image: UIImage?) -> Data? {
        guard let image else { return nil }
        let maxSide: CGFloat = 640
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: 0.82)
    }
}

private enum NFCReaderAvailability {
    static var available: Bool {
        // NFCPassportReader performs the authoritative Core NFC availability check when reading.
        // Simulator previews remain disabled without beginning a system NFC session.
        #if targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }
}
#else
@MainActor
enum PassportChipReader {
    static var isAvailable: Bool { false }
    static func read(
        access: PassportChipAccess,
        capturedAccess: PassportChipCapturedAccess? = nil
    ) async throws -> PassportChipRecord {
        throw PassportChipVaultError.unavailable
    }
}
#endif
