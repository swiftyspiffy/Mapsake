#if !os(tvOS) && !APPCLIP
import Foundation
import AuthenticationServices
import UIKit
import OSLog

@Observable @MainActor final class YandexDiskAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = YandexDiskAuth()
    private static let key = "yandex.disk.credentials.v1"
    private(set) var account: YandexDiskAccount?
    private var needsReauthorization = false
    private var session: ASWebAuthenticationSession?
    private var pending: YandexDiskTransaction?
    private var continuation: CheckedContinuation<URL, Error>?

    override init() {
        super.init()
        account = credentials()?.account
    }
    private func credentials() -> YandexDiskCredentials? {
        guard let string = Keychain.get(Self.key), let data = string.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(YandexDiskCredentials.self, from: data)
    }
    var isSignedIn: Bool { !needsReauthorization && credentials()?.isValid == true }
    func client(for accountID: String? = nil) throws -> YandexDiskClient {
        guard !needsReauthorization, let saved = credentials(), saved.isValid else { throw YandexDiskError.signedOut }
        if let accountID, saved.account.uid != accountID { throw YandexDiskError.accountChanged }
        return YandexDiskClient(token: saved.accessToken, accountID: saved.account.uid)
    }
    func signIn() async throws {
        Log.feature("yandex.signIn", "started")
        do { try await performSignIn(); Log.feature("yandex.signIn", "succeeded") }
        catch {
            Log.feature("yandex.signIn", (error as? YandexDiskError) == .cancelled || error is CancellationError ? "cancelled" : "failed", error: error)
            throw error
        }
    }
    private func performSignIn() async throws {
        #if BENCH && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "benchUI"), ProcessInfo.processInfo.arguments.contains("-benchYandexAccessDenied") {
            throw YandexDiskError.accessDenied
        }
        #endif
        guard !YandexDiskConfig.clientID.isEmpty, pending == nil else { throw YandexDiskError.badResponse }
        let transaction = try YandexDiskTransaction.make()
        pending = transaction
        defer { pending = nil; session = nil; continuation = nil }
        let callback = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (value: CheckedContinuation<URL, Error>) in
                continuation = value
                let auth = ASWebAuthenticationSession(url: transaction.authorizationURL, callbackURLScheme: "vln") { [weak self] url, error in
                    Task { @MainActor in
                        guard let self, self.pending?.state == transaction.state else { return }
                        if let url { self.finishCallback(url) }
                        else { self.finish(error: (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin ? YandexDiskError.cancelled : YandexDiskError.badResponse) }
                    }
                }
                auth.presentationContextProvider = self
                auth.prefersEphemeralWebBrowserSession = true
                session = auth
                if !auth.start() { finish(error: YandexDiskError.badResponse) }
            }
        } onCancel: {
            Task { @MainActor in
                if self.pending?.state == transaction.state { self.cancelSignIn() }
            }
        }
        try Task.checkCancellation()
        let code = try transaction.code(from: callback)
        Log.feature("yandex.callback", "validated")
        Log.feature("yandex.tokenExchange", "started")
        let (data, response) = try await YandexDiskClient.defaultSession.data(for: transaction.exchangeRequest(code: code))
        guard let response = response as? HTTPURLResponse else { throw YandexDiskError.badResponse }
        guard response.statusCode == 200 else {
            Log.feature("yandex.tokenExchange", "failed", status: response.statusCode, detail: YandexDiskDiagnostics.providerCode(data))
            Log.network.error("Yandex token exchange failed: HTTP \(response.statusCode, privacy: .public)")
            throw YandexDiskError.provider(response.statusCode)
        }
        struct Token: Decodable { let access_token: String; let expires_in: Int; let token_type: String; let scope: String? }
        let token = try JSONDecoder().decode(Token.self, from: data)
        guard !token.access_token.isEmpty, token.expires_in > 0, token.token_type.lowercased() == "bearer" else { throw YandexDiskError.badResponse }
        Log.feature("yandex.tokenExchange", "succeeded", status: response.statusCode)
        if let scope = token.scope {
            let grants = Set(scope.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init))
            guard Set(YandexDiskConfig.scopes).isSubset(of: grants) else {
                Log.feature("yandex.scopes", "failed", detail: "missing_required_scope")
                throw YandexDiskError.badResponse
            }
            Log.feature("yandex.scopes", "verified", count: grants.count)
        }
        let owner = try await YandexDiskClient(token: token.access_token, accountID: "").account()
        try Task.checkCancellation()
        let saved = YandexDiskCredentials(accessToken: token.access_token, expires: Date.now.addingTimeInterval(Double(token.expires_in)), account: owner)
        guard let string = String(data: try JSONEncoder().encode(saved), encoding: .utf8), Keychain.setDeviceOnly(string, for: Self.key) else { throw YandexDiskError.storage }
        account = owner; needsReauthorization = false
        Log.feature("yandex.credentials", "saved")
        // Public-client refresh without a secret is not documented by Yandex. Reauthorize when
        // this token expires; never bundle a secret or silently promise a working refresh flow.
        Log.network.info("Yandex Disk connected with read-only access")
    }
    @discardableResult func handleCallback(_ url: URL) -> Bool {
        guard DeepLink.isYandexOAuth(url) else { return false }
        finishCallback(url)
        return true
    }
    private func finishCallback(_ url: URL) {
        guard let pending, continuation != nil else { return }
        do { _ = try pending.code(from: url) }
        catch { Log.feature("yandex.callback", "failed", error: error); finish(error: error); return }
        let value = continuation; continuation = nil
        value?.resume(returning: url)
    }
    private func finish(error: Error) {
        let value = continuation; continuation = nil
        value?.resume(throwing: error)
    }
    func cancelSignIn() {
        session?.cancel(); finish(error: YandexDiskError.cancelled)
    }
    /// A late failure from an old client must not disconnect a newly chosen account.
    func invalidate(expectedToken: String) throws {
        guard credentials()?.accessToken == expectedToken else { return }
        needsReauthorization = true
        Log.feature("yandex.credentials", "revoked")
        guard Keychain.setDeviceOnly(nil, for: Self.key) else { throw YandexDiskError.storage }
        Log.network.info("Yandex authorization revoked; reconnect required")
    }
    func signOut() throws {
        cancelSignIn()
        guard Keychain.setDeviceOnly(nil, for: Self.key) else { throw YandexDiskError.storage }
        account = nil; needsReauthorization = false
        Log.feature("yandex.signOut", "succeeded")
        Log.network.info("Yandex Disk disconnected; imported places preserved")
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first ?? ASPresentationAnchor()
    }
}
#endif
