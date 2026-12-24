//
//  FriendLink.swift
//  Mapsake
//
//  One place that owns the Friends universal-link scheme. A friend invite is a link of the
//  form `https://<host>/f/<shareCode>`, where the path component is the sender's opaque,
//  stable share code (the recordName of their public `SharedMap` record). Tapping the link
//  opens the app (via an Associated Domain), which extracts the code and adds the friend.
//
//  IMPORTANT (host): `host` is the ONLY thing tying this to a real domain. It must match,
//  exactly, three places: (1) the `applinks:` value in Mapsake.entitlements, (2) the
//  `apple-app-site-association` file hosted at https://<host>/.well-known/apple-app-site-association,
//  and (3) the landing page served at /f/<code>.
//

import Foundation

enum FriendLink {
    /// The invite domain. Serves /.well-known/apple-app-site-association (claiming /f/*) and must
    /// match the `applinks:` entry in the entitlements. The marketing site at this apex hosts both.
    static let host = "mapsake.app"

    /// The path prefix carrying the share code: https://<host>/f/<code>.
    private static let pathPrefix = "f"

    /// Build the universal invite link for a share code.
    static func url(for code: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/\(pathPrefix)/\(code)"
        return comps.url
    }

    /// Extract a share code from an incoming universal link, if it is one of ours. Returns nil
    /// for any URL that isn't `https://<our host>/f/<code>` (so unrelated links are ignored).
    static func code(from url: URL) -> String? {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.scheme?.lowercased() == "https",
              comps.host?.lowercased() == host.lowercased() else { return nil }
        // Path is "/f/<code>"; split and validate the prefix.
        let parts = comps.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 2, parts[0] == pathPrefix else { return nil }
        let code = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return code.isEmpty ? nil : code
    }
}
