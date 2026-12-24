#if !os(tvOS) && !APPCLIP
import Foundation
import CryptoKit
import Security

nonisolated enum YandexDiskError: LocalizedError, Equatable {
    case cancelled, invalidCallback, signedOut, accountChanged, badResponse, storage, provider(Int), accessDenied, limit, smallerFolder, photoTooLarge
    var errorDescription: String? {
        switch self {
        case .cancelled: String(localized: "Sign-in was cancelled.")
        case .invalidCallback: String(localized: "Yandex sign-in could not be verified. Please try again.")
        case .signedOut: String(localized: "Reconnect Yandex Disk in Record to continue. Your imported places are safe.")
        case .accountChanged: String(localized: "This import belongs to another Yandex account. Connect that account or choose a new folder.")
        case .badResponse: String(localized: "Yandex Disk returned an unexpected response. Please try again.")
        case .storage: String(localized: "Yandex credentials could not be saved securely. Please try again.")
        case .provider(let status): String(localized: "Yandex Disk could not complete the request (HTTP \(status)). Try again later, or reconnect your account.")
        case .accessDenied: String(localized: "Yandex sign-in succeeded, but Disk access was denied (HTTP 403). Check that Yandex Disk opens in your browser, then reconnect. An empty Disk does not require any photos to connect.")
        case .smallerFolder: String(localized: "This Yandex Disk folder is too large for one import. Choose a smaller folder and try again.")
        case .photoTooLarge: String(localized: "Yandex Disk returned an unexpected response. Please try again.")
        case .limit: String(localized: "The download limit for this scan was reached. Resume the import to continue with the saved progress.")
        }
    }
}

/// Provider messages may contain paths or credentials. Retain only known machine error labels.
nonisolated enum YandexDiskDiagnostics {
    static func providerCode(_ data: Data) -> StaticString {
        struct Failure: Decodable { let error: String }
        guard data.count <= 16_384, let value = try? JSONDecoder().decode(Failure.self, from: data) else { return "unavailable" }
        switch value.error {
        case "ForbiddenError": return "ForbiddenError"
        case "DiskNotFoundError": return "DiskNotFoundError"
        case "DiskBlockedError": return "DiskBlockedError"
        case "DiskNotActivatedError": return "DiskNotActivatedError"
        case "UnauthorizedError": return "UnauthorizedError"
        case "InsufficientScopeError": return "InsufficientScopeError"
        case "TooManyRequestsError": return "TooManyRequestsError"
        case "ServiceUnavailable": return "ServiceUnavailable"
        case "invalid_grant": return "invalid_grant"
        case "invalid_client": return "invalid_client"
        case "invalid_scope": return "invalid_scope"
        case "unauthorized_client": return "unauthorized_client"
        default: return "unrecognized"
        }
    }
}

nonisolated enum YandexDiskConfig {
    static let clientID = ""
    static let redirectURI = "vln://oauth/yandex"
    static let scopes = ["cloud_api:disk.read", "cloud_api:disk.info"]
    static let api = URL(string: "https://cloud-api.yandex.net/v1/disk")!
    static let tokenEndpoint = URL(string: "https://oauth.yandex.com/token")!
}

nonisolated struct YandexDiskTransaction: Sendable {
    let state: String
    let verifier: String
    let created: Date

    static func make(now: Date = .now) throws -> Self {
        func random() throws -> String {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                throw YandexDiskError.invalidCallback
            }
            return base64URL(Data(bytes))
        }
        return try .init(state: random(), verifier: random(), created: now)
    }
    static func base64URL(_ value: Data) -> String {
        value.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    var challenge: String { Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }
    var authorizationURL: URL {
        var c = URLComponents(string: "https://oauth.yandex.com/authorize")!
        c.queryItems = [
            .init(name: "response_type", value: "code"), .init(name: "client_id", value: YandexDiskConfig.clientID),
            .init(name: "redirect_uri", value: YandexDiskConfig.redirectURI),
            // The live provider and its Russian documentation require space-delimited scopes.
            // The English documentation incorrectly says commas, which returns invalid_scope.
            .init(name: "scope", value: YandexDiskConfig.scopes.joined(separator: " ")),
            .init(name: "state", value: state), .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "force_confirm", value: "yes")
        ]
        return c.url!
    }
    func code(from url: URL, now: Date = .now) throws -> String {
        guard DeepLink.isYandexOAuth(url), url.user == nil, url.password == nil,
              url.port == nil, url.fragment == nil,
              now >= created, now.timeIntervalSince(created) < 600,
              verifier.count >= 43,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw YandexDiskError.invalidCallback }
        let items = c.queryItems ?? []
        guard items.filter({ $0.name == "state" }).count == 1,
              items.first(where: { $0.name == "state" })?.value == state,
              !items.contains(where: { $0.name == "error" }),
              items.filter({ $0.name == "code" }).count == 1,
              let code = items.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else { throw YandexDiskError.invalidCallback }
        return code
    }
    func exchangeRequest(code: String) -> URLRequest {
        var r = URLRequest(url: YandexDiskConfig.tokenEndpoint)
        r.httpMethod = "POST"; r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Self.form(["grant_type": "authorization_code", "code": code,
            "client_id": YandexDiskConfig.clientID, "code_verifier": verifier])
        r.timeoutInterval = 30
        return r
    }
    static func form(_ values: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return Data(values.sorted(by: { $0.key < $1.key }).map {
            "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
        }.joined(separator: "&").utf8)
    }
}

nonisolated struct YandexDiskCredentials: Codable, Sendable {
    let accessToken: String
    let expires: Date
    let account: YandexDiskAccount
    var isValid: Bool { expires > Date.now.addingTimeInterval(60) }
}
#endif
