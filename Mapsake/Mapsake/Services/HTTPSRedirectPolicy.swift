import Foundation

extension URL {
    /// Network destinations must have a host and must not embed credentials.
    nonisolated var isHTTPS: Bool {
        guard scheme?.lowercased() == "https", user == nil, password == nil,
              let host = URLComponents(url: self, resolvingAgainstBaseURL: true)?.host,
              !host.isEmpty, !host.contains(where: { $0.isWhitespace }),
              (1...65535).contains(port ?? 443) else { return false }
        return true
    }
}

/// Check every hop before URLSession sends the next request. Only unauthenticated
/// downloads may move to another HTTPS origin, for example a file provider's CDN.
nonisolated final class HTTPSRedirectPolicy: NSObject, URLSessionTaskDelegate {
    static let sameOrigin = HTTPSRedirectPolicy(allowOtherHosts: false)
    static let download = HTTPSRedirectPolicy(allowOtherHosts: true)

    private let allowOtherHosts: Bool

    private init(allowOtherHosts: Bool) {
        self.allowOtherHosts = allowOtherHosts
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let original = task.originalRequest?.url, original.isHTTPS,
              let target = request.url, target.isHTTPS else {
            completionHandler(nil)
            return
        }
        let sameOrigin = original.host?.lowercased() == target.host?.lowercased()
            && (original.port ?? 443) == (target.port ?? 443)
        completionHandler(allowOtherHosts || sameOrigin ? request : nil)
    }
}

extension URLSession {
    /// Install the redirect policy on the session so every task uses it.
    nonisolated static let sameOriginHTTPS: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: HTTPSRedirectPolicy.sameOrigin, delegateQueue: nil)
    }()
    nonisolated static let httpsDownloads = URLSession(
        configuration: .default, delegate: HTTPSRedirectPolicy.download, delegateQueue: nil)
}
