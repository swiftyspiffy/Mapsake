#if !os(tvOS) && !APPCLIP
import Foundation

/// OAuth requests never redirect credentials to a different origin. Signed image requests carry
/// no bearer token and may follow Yandex's own HTTPS download hosts.
nonisolated final class YandexDiskRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let original = task.originalRequest
        let carriesCredential = original?.value(forHTTPHeaderField: "Authorization") != nil || original?.httpMethod == "POST"
        let approved = request.url?.scheme == "https" && request.url?.user == nil && request.url?.password == nil &&
            request.url?.port == nil && request.url?.host.map { host in
                carriesCredential ? host == original?.url?.host :
                    ["yandex.net", "yandex.ru", "yandex.com"].contains { host == $0 || host.hasSuffix("." + $0) }
            } == true
        completionHandler(approved ? request : nil)
    }
}
#endif
