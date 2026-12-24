//
//  PublicMapLink.swift
//  Mapsake
//
//  Owns the PUBLIC share-link scheme: https://share.mapsake.app/m/<id>, where <id> is the opaque,
//  unguessable slug that also names the public CloudKit `PublicSnapshot` record.
//
//  Deliberately a SEPARATE host from Friends (FriendLink uses mapsake.app/f/<code>): a public link is
//  meant to open in a BROWSER for non-app users, so `share.mapsake.app` is intentionally NOT in the
//  app's `applinks:` Associated Domains (only `mapsake.app` is). The app never needs to parse these
//  links back; this is just the canonical builder so the link is defined in one place.
//

import Foundation

enum PublicMapLink {
    /// The public viewer host. Must match the website route + the (manual) Cloudflare DNS/tunnel entry.
    static let host = "share.mapsake.app"
    private static let pathPrefix = "m"

    /// Build the public viewer URL for a share id.
    static func url(for id: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "/\(pathPrefix)/\(id)"
        return comps.url
    }

    /// A short, display-friendly form of the link (no scheme), for the copy/share UI.
    static func display(for id: String) -> String { "\(host)/\(pathPrefix)/\(id)" }
}
