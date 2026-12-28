//
//  GoogleAuth.swift
//  Mapsake
//
//  Minimal Google OAuth 2.0 for installed apps, using PKCE (no client secret) via
//  ASWebAuthenticationSession. The refresh token is kept in the Keychain so sign-in persists;
//  the short-lived access token is held in memory and refreshed on demand. No GoogleSignIn SDK,
//  so the app stays dependency-free.
//
//  Device-only: ASWebAuthenticationSession needs a real Google sign-in; the Simulator can't
//  complete it, so this whole flow is verified on device.
//

import Foundation
import OSLog

#if !os(tvOS) && canImport(UIKit)
import UIKit
import AuthenticationServices
import CryptoKit

@MainActor
final class GoogleAuth: NSObject {
    static let shared = GoogleAuth()

    private let refreshKey = "google.drive.refreshToken"
    private let scopeKey = "google.drive.scope"
    private var accessToken: String?
    private var accessExpiry: Date?
    private var authSession: ASWebAuthenticationSession?
    private var pending: CheckedContinuation<URL, Error>?
    private var epoch = UUID()

    /// Whether the user has a stored Google session for the CURRENT scope. If the app's scope has
    /// changed since they signed in (e.g. drive.file -> drive.readonly), this returns false so they
    /// re-consent once and get a token with the new permissions.
    var isSignedIn: Bool {
        Keychain.get(refreshKey) != nil && UserDefaults.standard.string(forKey: scopeKey) == GoogleDriveConfig.scope
    }

    enum AuthError: LocalizedError {
        case notConfigured, cancelled, badResponse, noCode, tokenExchange(String), signedOut
        var errorDescription: String? {
            switch self {
            case .notConfigured: String(localized: "Google Drive import isn't configured yet.")
            case .cancelled: String(localized: "Sign-in was cancelled.")
            case .badResponse: String(localized: "Google returned an unexpected response.")
            case .noCode: String(localized: "Google didn't return an authorization code.")
            case .tokenExchange(let m): String(localized: "Couldn't complete sign-in: \(m)")
            case .signedOut: String(localized: "You're signed out of Google Drive.")
            }
        }
    }

    // MARK: Public

    /// Google's mobile Picker combines OAuth and explicit photo selection in the system browser.
    func selectPhotos() async throws -> [String] {
        guard GoogleDriveConfig.isConfigured, authSession == nil else { throw AuthError.badResponse }
        let transaction = epoch
        let state = UUID().uuidString
        let verifier = Self.codeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        var comps = URLComponents(url: GoogleDriveConfig.authEndpoint, resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            .init(name: "client_id", value: GoogleDriveConfig.clientID),
            .init(name: "redirect_uri", value: GoogleDriveConfig.redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: GoogleDriveConfig.scope),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "access_type", value: "offline"),
            .init(name: "prompt", value: "consent"),
            .init(name: "state", value: state),
            .init(name: "include_granted_scopes", value: "false"),
            .init(name: "trigger_onepick", value: "true"),
            .init(name: "allow_multiple", value: "true"),
            .init(name: "allow_folder_selection", value: "false"),
            .init(name: "mimetypes", value: "image/jpeg,image/png,image/heic,image/heif,image/tiff,image/webp,image/avif"),
        ]
        guard let url = comps.url else { throw AuthError.badResponse }

        defer { authSession = nil; pending = nil }
        let callback = try await authorize(url: url)
        try Task.checkCancellation()
        guard transaction == epoch else { throw AuthError.cancelled }
        let selection: GoogleDriveSelection
        do { selection = try GoogleDriveSelection(callback: callback, state: state, redirectScheme: GoogleDriveConfig.redirectScheme) }
        catch GoogleDriveSelection.Invalid.cancelled { throw AuthError.cancelled }
        catch { throw AuthError.badResponse }
        guard !selection.fileIDs.isEmpty else { return [] }
        try await exchange(code: selection.code, verifier: verifier, transaction: transaction)
        Log.feature("drive.photoSelection", "succeeded", count: selection.fileIDs.count)
        return selection.fileIDs
    }

    /// A valid access token, refreshing it if needed. Throws `.signedOut` if there's no session.
    func validAccessToken() async throws -> String {
        if let accessToken, let exp = accessExpiry, exp > Date().addingTimeInterval(60) {
            return accessToken
        }
        guard isSignedIn, let refresh = Keychain.get(refreshKey) else { throw AuthError.signedOut }
        try await refreshAccessToken(refresh, transaction: epoch)
        guard let accessToken else { throw AuthError.signedOut }
        return accessToken
    }

    func signOut() {
        cancelSelection()
        Keychain.set(nil, for: refreshKey)
        UserDefaults.standard.removeObject(forKey: scopeKey)
        accessToken = nil
        accessExpiry = nil
        Log.network.info("Google Drive signed out")
    }

    func cancelSelection() {
        epoch = UUID(); authSession?.cancel()
        finish(.failure(AuthError.cancelled))
    }

    private func finish(_ value: Result<URL, Error>) {
        let continuation = pending; pending = nil
        continuation?.resume(with: value)
    }

    // MARK: ASWebAuthenticationSession

    private func authorize(url: URL) async throws -> URL {
        let authorizationEpoch = epoch
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
              pending = cont
              let session = ASWebAuthenticationSession(url: url,
                                                       callbackURLScheme: GoogleDriveConfig.redirectScheme) { [weak self] callback, error in
                  Task { @MainActor in
                      guard let self, self.epoch == authorizationEpoch else { return }
                      if let callback { self.finish(.success(callback)) }
                      else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                          self.finish(.failure(AuthError.cancelled))
                      } else { self.finish(.failure(AuthError.badResponse)) }
                  }
              }
              session.presentationContextProvider = self
              session.prefersEphemeralWebBrowserSession = false
              self.authSession = session
              if !session.start() { finish(.failure(AuthError.badResponse)) }
            }
        } onCancel: { Task { @MainActor in self.cancelSelection() } }
    }

    // MARK: Token exchange / refresh

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
        let scope: String?
    }

    private func exchange(code: String, verifier: String, transaction: UUID) async throws {
        let body = [
            "client_id": GoogleDriveConfig.clientID,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": GoogleDriveConfig.redirectURI,
        ]
        let token = try await postToken(body)
        try Task.checkCancellation()
        guard transaction == epoch else { throw AuthError.cancelled }
        guard Set((token.scope ?? "").split(separator: " ").map(String.init)) == [GoogleDriveConfig.scope],
              !token.access_token.isEmpty, token.expires_in > 0 else { throw AuthError.badResponse }
        // Never reuse an older whole-Drive refresh credential for a selected-file grant.
        let refresh = token.refresh_token ?? (isSignedIn ? Keychain.get(refreshKey) : nil)
        guard let refresh, !refresh.isEmpty, Keychain.setDeviceOnly(refresh, for: refreshKey) else { throw AuthError.badResponse }
        UserDefaults.standard.set(GoogleDriveConfig.scope, forKey: scopeKey)   // remember the granted scope
        accessToken = token.access_token
        accessExpiry = Date().addingTimeInterval(TimeInterval(token.expires_in))
    }

    private func refreshAccessToken(_ refresh: String, transaction: UUID) async throws {
        let body = [
            "client_id": GoogleDriveConfig.clientID,
            "refresh_token": refresh,
            "grant_type": "refresh_token",
        ]
        let token = try await postToken(body)
        try Task.checkCancellation()
        guard transaction == epoch else { throw AuthError.cancelled }
        if let scope = token.scope, Set(scope.split(separator: " ").map(String.init)) != [GoogleDriveConfig.scope] {
            throw AuthError.badResponse
        }
        accessToken = token.access_token
        accessExpiry = Date().addingTimeInterval(TimeInterval(token.expires_in))
    }

    private func postToken(_ fields: [String: String]) async throws -> TokenResponse {
        var req = URLRequest(url: GoogleDriveConfig.tokenEndpoint)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = fields.map { "\($0.key)=\(Self.formEncode($0.value))" }.joined(separator: "&").data(using: .utf8)
        req.timeoutInterval = 60
        let (data, resp) = try await URLSession.sameOriginHTTPS.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200, data.count <= 1_000_000 else {
            Log.feature("drive.tokenExchange", "failed", status: (resp as? HTTPURLResponse)?.statusCode ?? -1)
            throw AuthError.tokenExchange("\((resp as? HTTPURLResponse)?.statusCode ?? -1)")
        }
        guard let token = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw AuthError.badResponse
        }
        return token
    }

    // MARK: PKCE helpers

    private static func codeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }
    private static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }
    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    private static func formEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

extension GoogleAuth: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        return window ?? ASPresentationAnchor()
    }
}
#endif
