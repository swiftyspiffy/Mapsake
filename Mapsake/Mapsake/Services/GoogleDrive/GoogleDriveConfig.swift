//
//  GoogleDriveConfig.swift
//  Mapsake
//
//  Static configuration for the Google Drive photo import. We use the NON-SENSITIVE
//  `drive.file` scope: the app only sees explicitly selected files. From those, we read
//  only each photo's EXIF metadata (GPS + capture time) via the Drive REST API, WITHOUT
//  downloading the images themselves.
//
//  iOS OAuth clients have no client secret; we use PKCE. The redirect URI is the reversed client
//  id custom scheme, which must also be registered in Info.plist (CFBundleURLTypes).
//

import Foundation

#if !os(tvOS)
enum GoogleDriveConfig {
    /// iOS OAuth client id (from Google Cloud console, bundle id org.example.Mapsake).
    static let clientID = ""

    /// The system-browser Picker grants only the files the user selects. Runtime requests read
    /// metadata only; Calendar consent remains separate and never includes this scope.
    static let scope = "https://www.googleapis.com/auth/drive.file"

    /// The mobile Picker uses OAuth parameters, not the legacy embedded Picker's API key.
    static var isConfigured: Bool { !clientID.isEmpty }

    // MARK: OAuth endpoints

    static let authEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!

    /// Reversed-client-id custom scheme (Google's iOS convention).
    /// The matching URL scheme also belongs in Info.plist.
    static var redirectScheme: String {
        guard isConfigured else { return "com.googleusercontent.apps.example" }
        let prefix = clientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
        return "com.googleusercontent.apps.\(prefix)"
    }

    /// Full redirect URI passed to the OAuth request and intercepted by ASWebAuthenticationSession.
    static var redirectURI: String { "\(redirectScheme):/oauth2redirect" }
}

nonisolated struct GoogleDriveSelection {
    let code: String
    let fileIDs: [String]
    enum Invalid: Error { case callback, files, cancelled }

    init(callback: URL, state: String, redirectScheme: String) throws {
        guard callback.scheme == redirectScheme, callback.host == nil, callback.path == "/oauth2redirect",
              let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.queryItems?.filter({ $0.name == "state" }).map(\.value) == [Optional(state)] else { throw Invalid.callback }
        let errors = parts.queryItems?.filter { $0.name == "error" } ?? []
        if errors.count == 1, errors[0].value == "access_denied" { throw Invalid.cancelled }
        guard errors.isEmpty,
              let codes = parts.queryItems?.filter({ $0.name == "code" }), codes.count == 1,
              let code = codes[0].value, !code.isEmpty,
              let files = parts.queryItems?.filter({ $0.name == "picked_file_ids" }), files.count == 1,
              let ids = files[0].value else { throw Invalid.callback }
        self.code = code
        fileIDs = try Self.validatedIDs(ids.isEmpty ? [] : ids.components(separatedBy: ","))
    }

    static func validatedIDs(_ ids: [String]) throws -> [String] {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard ids.count <= 5000, ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256
            && $0.unicodeScalars.allSatisfy { allowed.contains($0) } }) else { throw Invalid.files }
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
#endif
