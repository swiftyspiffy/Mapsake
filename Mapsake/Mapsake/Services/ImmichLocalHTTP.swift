import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Only an explicitly configured Immich server may use HTTP. Keep these address
/// ranges in sync with the ATS exceptions in Info.plist and TV-Info.plist.
nonisolated struct ImmichLocalHTTP {
    private let url: URL
    private let host: String

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "http", url.user == nil, url.password == nil,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              (1...65535).contains(components.port ?? 80),
              let encodedHost = components.percentEncodedHost, !encodedHost.contains("%") else { return nil }
        let authority = url.absoluteString.dropFirst("http://".count).prefix { !"/?#".contains($0) }
        guard authority == encodedHost + (components.port.map { ":\($0)" } ?? "") else { return nil }
        let host: String
        if encodedHost.hasPrefix("[") {
            guard encodedHost.contains(":"), encodedHost.hasSuffix("]") else { return nil }
            host = String(encodedHost.dropFirst().dropLast())
        } else {
            host = encodedHost.lowercased()
        }
        let name = host.hasSuffix(".") ? String(host.dropLast()) : host
        guard Self.isPrivateAddress(host) || name == "localhost" || Self.isLocalName(name) else { return nil }
        self.url = url
        self.host = name
    }

    private static func isLocalName(_ name: String) -> Bool {
        guard name.hasSuffix(".local"), name.utf8.count <= 253 else { return false }
        return name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    private static func isPrivateAddress(_ host: String) -> Bool {
        if !host.contains(":") {
            // Only canonical dotted decimal. Some URL stacks also accept octal or abbreviated forms.
            let parts = host.split(separator: ".", omittingEmptySubsequences: false)
            let bytes = parts.compactMap { UInt8($0) }
            guard parts.count == 4, bytes.count == 4, bytes.map(String.init).joined(separator: ".") == host else {
                return false
            }
            return bytes[0] == 127 || bytes[0] == 10
                || (bytes[0] == 172 && (16...31).contains(bytes[1]))
                || (bytes[0] == 192 && bytes[1] == 168)
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, host, &v6) == 1 else { return false }
        return withUnsafeBytes(of: v6) { bytes in
            bytes[0] & 0xfe == 0xfc || (bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] == 1)
        }
    }

    /// Send to the checked IP itself. A second lookup of the same .local name
    /// could return a different, public address after the key has been attached.
    func destination(resolve: (String) async -> [String] = lookup) async throws -> URL {
        if Self.isPrivateAddress(host) { return url }
        let addresses = host == "localhost" ? ["127.0.0.1"] : await resolve(host + ".")
        guard let ip = addresses.first(where: Self.isPrivateAddress),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw URLError(.cannotFindHost)
        }
        components.host = ip.contains(":") ? "[\(ip)]" : ip
        guard let destination = components.url else { throw URLError(.badURL) }
        return destination
    }

    private static func lookup(_ name: String) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var hints = addrinfo()
                hints.ai_protocol = Int32(IPPROTO_TCP)
                var first: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(name, nil, &hints, &first) == 0, let first else {
                    continuation.resume(returning: [])
                    return
                }
                defer { freeaddrinfo(first) }
                var addresses: [String] = []
                var current: UnsafeMutablePointer<addrinfo>? = first
                while let entry = current?.pointee {
                    var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(entry.ai_addr, entry.ai_addrlen, &buffer, socklen_t(buffer.count),
                                   nil, 0, NI_NUMERICHOST) == 0 {
                        addresses.append(String(cString: buffer))
                    }
                    current = entry.ai_next
                }
                continuation.resume(returning: addresses)
            }
        }
    }

    /// The HTTPS delegate refuses every redirect from a cleartext origin.
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: HTTPSRedirectPolicy.sameOrigin, delegateQueue: nil)
    }()
}
