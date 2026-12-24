#if !os(tvOS) && !APPCLIP
import Foundation
import UIKit
import AuthenticationServices
import CryptoKit
import OSLog

enum GoogleCalendarConfig {
    // New sensitive-scope grants stay out of shipping builds until Google approves them.
    // A Release simulator build may explicitly enable consent for Google's review demo.
    // This flag cannot enable consent in an App Store or TestFlight device build.
    #if DEBUG || (GOOGLE_CALENDAR_REVIEW && targetEnvironment(simulator))
    static let allowsNewConnections = GoogleDriveConfig.isConfigured
    #else
    static let allowsNewConnections = false
    #endif

    static let scopes: Set<String> = [
        "https://www.googleapis.com/auth/calendar.events.readonly",
        "https://www.googleapis.com/auth/calendar.calendarlist.readonly"
    ]
    static func accepts(_ grants: Set<String>) -> Bool {
        scopes.isSubset(of: grants) && !grants.contains { $0.contains("/auth/calendar") && !$0.hasSuffix(".readonly") }
    }
    static func code(from callback: URL, state: String) throws -> String {
        guard callback.scheme == GoogleDriveConfig.redirectScheme, callback.host == nil,
              callback.path == "/oauth2redirect", let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.queryItems?.filter({ $0.name == "state" }).map(\.value) == [Optional(state)],
              parts.queryItems?.contains(where: { $0.name == "error" }) != true,
              let codes = parts.queryItems?.filter({ $0.name == "code" }), codes.count == 1,
              let code = codes[0].value, !code.isEmpty else { throw CalendarNextError.connection }
        return code
    }
}

/// Calendar consent and credentials are independent of Drive. No client secret, write scope,
/// account password, server relay, calendar token in UserDefaults, or token logging.
@Observable @MainActor
final class GoogleCalendarAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleCalendarAuth()
    private let credentialKey: String
    private var session: ASWebAuthenticationSession?
    private var continuation: CheckedContinuation<URL, Error>?
    private var pendingState: String?
    private var epoch = UUID()
    private var accessToken: String?
    private var expiry = Date.distantPast
    private var requiresSignIn = false
    private var restoredCredentials = false
    private(set) var connected = false
    private struct Credentials: Codable { let refreshToken: String; let scopes: Set<String> }

    init(credentialKey: String = "google.calendar.credentials.v1") {
        self.credentialKey = credentialKey
        super.init()
        restoreConnectionIfAvailable()
    }

    /// An unavailable Keychain during a locked launch is not a sign-out. Retry after unlock,
    /// and migrate existing credentials in place so background refresh can read them too.
    func restoreConnectionIfAvailable() {
        guard !requiresSignIn, !restoredCredentials,
              let value = Keychain.get(credentialKey), let data = value.data(using: .utf8),
              let saved = try? JSONDecoder().decode(Credentials.self, from: data),
              !saved.refreshToken.isEmpty, GoogleCalendarConfig.accepts(saved.scopes) else { return }
        restoredCredentials = Keychain.setDeviceOnlyForBackground(value, for: credentialKey)
        connected = true
        if restoredCredentials { Log.feature("calendarNext.restoreConnection", "succeeded") }
    }

    func signIn() async throws {
        guard GoogleCalendarConfig.allowsNewConnections else {
            Log.feature("calendarNext.googleSignIn", "pendingReview")
            throw CalendarNextError.googleReviewPending
        }
        guard pendingState == nil else { throw CalendarNextError.connection }
        let state = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var components = URLComponents(url: GoogleDriveConfig.authEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "client_id", value: GoogleDriveConfig.clientID),
            .init(name: "redirect_uri", value: GoogleDriveConfig.redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: GoogleCalendarConfig.scopes.sorted().joined(separator: " ")),
            .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state), .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent select_account")
        ]
        guard let url = components.url else { throw CalendarNextError.connection }
        let transaction = epoch
        pendingState = state
        defer { pendingState = nil; session = nil; continuation = nil }
        let callback = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (value: CheckedContinuation<URL, Error>) in
                continuation = value
                let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: GoogleDriveConfig.redirectScheme) { [weak self] callback, error in
                    Task { @MainActor in
                        guard let self, self.pendingState == state else { return }
                        if let callback { self.finish(.success(callback)) }
                        else { self.finish(.failure((error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                            ? CalendarNextError.cancelled : CalendarNextError.connection)) }
                    }
                }
                auth.presentationContextProvider = self
                auth.prefersEphemeralWebBrowserSession = true
                session = auth
                if !auth.start() { finish(.failure(CalendarNextError.connection)) }
            }
        } onCancel: { Task { @MainActor in self.cancel() } }
        try Task.checkCancellation()
        guard transaction == epoch else { throw CalendarNextError.cancelled }
        let code = try GoogleCalendarConfig.code(from: callback, state: state)
        let token = try await requestToken([
            "client_id": GoogleDriveConfig.clientID, "redirect_uri": GoogleDriveConfig.redirectURI,
            "code": code, "code_verifier": verifier, "grant_type": "authorization_code"
        ])
        let grants = Set((token.scope ?? "").split(separator: " ").map(String.init))
        guard GoogleCalendarConfig.accepts(grants),
              let refresh = token.refresh_token, !refresh.isEmpty else { throw CalendarNextError.connection }
        try Task.checkCancellation()
        guard transaction == epoch else { throw CalendarNextError.cancelled }
        let saved = Credentials(refreshToken: refresh, scopes: grants)
        guard let value = String(data: try JSONEncoder().encode(saved), encoding: .utf8),
              Keychain.setDeviceOnlyForBackground(value, for: credentialKey) else { throw CalendarNextError.storage }
        requiresSignIn = false; restoredCredentials = true
        accessToken = token.access_token; expiry = .now.addingTimeInterval(Double(token.expires_in)); connected = true
        Log.feature("calendarNext.googleSignIn", "succeeded")
    }
    func validAccessToken() async throws -> String {
        restoreConnectionIfAvailable()
        guard connected else { throw CalendarNextError.connection }
        if let accessToken, expiry > .now.addingTimeInterval(60) { return accessToken }
        guard let value = Keychain.get(credentialKey), let data = value.data(using: .utf8),
              let saved = try? JSONDecoder().decode(Credentials.self, from: data),
              GoogleCalendarConfig.scopes.isSubset(of: saved.scopes) else { throw CalendarNextError.connection }
        let transaction = epoch
        let token: Token
        do {
            token = try await requestToken(["client_id": GoogleDriveConfig.clientID,
                "refresh_token": saved.refreshToken, "grant_type": "refresh_token"])
        } catch CalendarNextError.connection {
            if transaction == epoch { connected = false; requiresSignIn = true }
            throw CalendarNextError.connection
        }
        try Task.checkCancellation()
        guard transaction == epoch else { throw CalendarNextError.cancelled }
        accessToken = token.access_token; expiry = .now.addingTimeInterval(Double(token.expires_in))
        return token.access_token
    }
    func cancel() {
        epoch = UUID(); session?.cancel(); finish(.failure(CalendarNextError.cancelled))
    }
    func signOut() throws {
        cancel()
        // Stop local access even if Keychain removal fails. In particular, a failed disconnect
        // must never leave an enabled background source able to reuse the old credential.
        accessToken = nil; expiry = .distantPast; connected = false; requiresSignIn = true
        var options = CalendarNextOptions.current
        options.googleCalendarIDs = []; options.automatic = false; CalendarNextOptions.current = options
        guard Keychain.setDeviceOnly(nil, for: credentialKey) else { throw CalendarNextError.storage }
        Log.feature("calendarNext.googleSignOut", "succeeded")
    }
    func invalidate(expectedToken: String) {
        guard accessToken == expectedToken else { return }
        connected = false; accessToken = nil; expiry = .distantPast; requiresSignIn = true
        Log.feature("calendarNext.googleAccess", "revoked")
    }
    private func finish(_ result: Result<URL, Error>) {
        let value = continuation; continuation = nil; value?.resume(with: result)
    }
    private struct Token: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
        let scope: String?
        let token_type: String
    }
    private func requestToken(_ fields: [String: String]) async throws -> Token {
        var request = URLRequest(url: GoogleDriveConfig.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        request.httpBody = fields.sorted(by: { $0.key < $1.key }).map {
            "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await CalendarHTTP.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 64_000,
              let token = try? JSONDecoder().decode(Token.self, from: data), !token.access_token.isEmpty,
              token.token_type.lowercased() == "bearer", token.expires_in > 0 else {
            Log.feature("calendarNext.googleToken", "failed")
            throw CalendarNextError.connection
        }
        return token
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}

private final class CalendarRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
enum CalendarHTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 90
        return URLSession(configuration: config, delegate: CalendarRedirectPolicy(), delegateQueue: nil)
    }()
}
#endif
