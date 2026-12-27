import Foundation
import KeelDomain
import Synchronization

/// The sole file in Keel allowed to use `URLSession` (`RULES.md` rule 13, opened 2026-12-26 for GitHub release updates).
///
/// Enforces `https` only on `api.github.com`, `github.com`, and subdomains ending in `.githubusercontent.com`,
/// verified before sending and at every redirect hop. Uses an ephemeral session with no cookies, no disk cache,
/// no stored credentials, `User-Agent: Keel`, and a hard 1 MB response body cutoff.
public final class ReleaseTransport: ReleaseTransportProtocol, Sendable {
    public static let maxResponseBytes = 1_048_576
    public static let maxRedirects = 5
    public static let userAgent = "Keel"
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/0xnoahzhu/keel/releases/latest")

    /// Production host/scheme validation: `https` only, GitHub release hosts only.
    public static func isAllowedURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else { return false }
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "api.github.com" || host == "github.com" {
            return true
        }
        let suffix = ".githubusercontent.com"
        guard host.hasSuffix(suffix), host.count > suffix.count else { return false }
        let prefix = host.dropLast(suffix.count)
        return !prefix.isEmpty && !prefix.hasPrefix(".") && !prefix.hasSuffix(".")
    }

    package struct HostPolicy: Sendable {
        let allows: @Sendable (URL) -> Bool
        package static let production = HostPolicy(allows: ReleaseTransport.isAllowedURL)
    }

    private let endpoint: URL?
    private let policy: HostPolicy
    private let log: KeelLog

    public var hasAddress: Bool {
        endpoint != nil
    }

    /// Creates a release transport targeting `endpoint` (or `nil` so no request is ever sent).
    /// The endpoint is never read from the environment, settings, or a file.
    public init(endpoint: URL?, log: KeelLog = .silent) {
        self.endpoint = endpoint
        self.policy = .production
        self.log = log
    }

    /// Package-internal initializer allowing local loopback tests to exercise redirects, cutoffs, and error paths
    /// against `SocketListener` without relaxing production host checks.
    package init(endpoint: URL?, policy: HostPolicy, log: KeelLog = .silent) {
        self.endpoint = endpoint
        self.policy = policy
        self.log = log
    }

    public func fetchLatestRelease(etag: String?) async throws -> ReleaseHTTPResponse {
        guard let endpoint else {
            throw ReleaseTransportError.noAddress
        }
        guard policy.allows(endpoint) else {
            log.write(.fault, "release-url-refused", ["why": refusalReason(for: endpoint)])
            throw ReleaseTransportError.disallowedURL
        }

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = nil

        var request = Self.cleanRequest(for: endpoint)
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let delegate = TransferDelegate(
            policy: policy,
            maxBytes: Self.maxResponseBytes,
            maxRedirects: Self.maxRedirects,
            log: log
        )
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: request)
        delegate.attach(session: session, task: task)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.install(continuation: continuation)
            }
        } onCancel: {
            delegate.cancel()
        }
    }

    private static func cleanRequest(for url: URL, acceptEncoding: String? = nil) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        if let acceptEncoding, !acceptEncoding.isEmpty {
            request.setValue(acceptEncoding, forHTTPHeaderField: "Accept-Encoding")
        }
        return request
    }

    private func refusalReason(for url: URL) -> String {
        url.scheme?.lowercased() == "https" ? "host-not-allowed" : "not-https"
    }

    private final class TransferDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private struct State {
            var continuation: CheckedContinuation<ReleaseHTTPResponse, any Error>?
            var session: URLSession?
            var task: URLSessionDataTask?
            var response: HTTPURLResponse?
            var data = Data()
            var redirectCount = 0
            var terminalError: ReleaseTransportError?
            var completedResult: Result<ReleaseHTTPResponse, any Error>?
            var isCancelled = false
            var isFinished = false
        }

        private let policy: HostPolicy
        private let maxBytes: Int
        private let maxRedirects: Int
        private let log: KeelLog
        private let state = Mutex(State())

        init(policy: HostPolicy, maxBytes: Int, maxRedirects: Int, log: KeelLog) {
            self.policy = policy
            self.maxBytes = maxBytes
            self.maxRedirects = maxRedirects
            self.log = log
        }

        func attach(session: URLSession, task: URLSessionDataTask) {
            state.withLock {
                $0.session = session
                $0.task = task
            }
        }

        func install(continuation: CheckedContinuation<ReleaseHTTPResponse, any Error>) {
            let outcome: (
                immediate: Result<ReleaseHTTPResponse, any Error>?,
                taskToResume: URLSessionDataTask?,
                taskToCancel: URLSessionDataTask?,
                sessionToCancel: URLSession?
            ) = state.withLock { s in
                if s.isFinished {
                    return (s.completedResult ?? .failure(CancellationError()), nil, nil, nil)
                }
                if s.isCancelled || Task.isCancelled {
                    s.isCancelled = true
                    s.isFinished = true
                    s.completedResult = .failure(CancellationError())
                    let task = s.task
                    let sess = s.session
                    s.task = nil
                    s.session = nil
                    return (.failure(CancellationError()), nil, task, sess)
                }
                s.continuation = continuation
                return (nil, s.task, nil, nil)
            }
            if let immediate = outcome.immediate {
                outcome.taskToCancel?.cancel()
                outcome.sessionToCancel?.invalidateAndCancel()
                switch immediate {
                case .success(let response):
                    continuation.resume(returning: response)
                case .failure(let err):
                    continuation.resume(throwing: err)
                }
            } else {
                outcome.taskToResume?.resume()
            }
        }

        func cancel() {
            let action: (
                continuation: CheckedContinuation<ReleaseHTTPResponse, any Error>?,
                session: URLSession?,
                task: URLSessionDataTask?
            ) = state.withLock { s in
                s.isCancelled = true
                guard !s.isFinished else { return (nil, nil, nil) }
                s.isFinished = true
                s.completedResult = .failure(CancellationError())
                let cont = s.continuation
                let sess = s.session
                let task = s.task
                s.continuation = nil
                s.session = nil
                s.task = nil
                return (cont, sess, task)
            }
            action.task?.cancel()
            action.session?.invalidateAndCancel()
            action.continuation?.resume(throwing: CancellationError())
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            let decision: URLRequest? = state.withLock { s in
                s.redirectCount += 1
                guard s.redirectCount <= maxRedirects else {
                    s.terminalError = .redirectRefused
                    log.write(.fault, "release-redirect-refused", ["why": "too-many-redirects"])
                    return nil
                }
                guard let target = request.url else {
                    s.terminalError = .redirectRefused
                    log.write(.fault, "release-redirect-refused", ["why": "missing-url"])
                    return nil
                }
                guard policy.allows(target) else {
                    s.terminalError = .redirectRefused
                    let why = target.scheme?.lowercased() == "https" ? "host-not-allowed" : "not-https"
                    log.write(.fault, "release-redirect-refused", ["why": why])
                    return nil
                }
                return ReleaseTransport.cleanRequest(
                    for: target,
                    acceptEncoding: request.value(forHTTPHeaderField: "Accept-Encoding")
                )
            }
            completionHandler(decision)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            let disposition: URLSession.ResponseDisposition = state.withLock { s in
                if s.terminalError != nil {
                    return .cancel
                }
                if let http = response as? HTTPURLResponse {
                    s.response = http
                }
                if response.expectedContentLength > Int64(maxBytes) {
                    s.terminalError = .responseTooLarge
                    log.write(.error, "release-response-too-large", ["bytes": Int(min(response.expectedContentLength, Int64(Int.max)))])
                    return .cancel
                }
                return .allow
            }
            completionHandler(disposition)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let shouldCancel = state.withLock { s -> Bool in
                if s.terminalError != nil { return true }
                if s.data.count + data.count > maxBytes {
                    s.terminalError = .responseTooLarge
                    s.data.removeAll(keepingCapacity: false)
                    log.write(.error, "release-response-too-large", ["limit": maxBytes])
                    return true
                }
                s.data.append(data)
                return false
            }
            if shouldCancel {
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let completion: (CheckedContinuation<ReleaseHTTPResponse, any Error>?, URLSession?, Result<ReleaseHTTPResponse, any Error>) = state.withLock { s in
                guard !s.isFinished else { return (nil, nil, .failure(CancellationError())) }
                s.isFinished = true
                let cont = s.continuation
                let sess = s.session
                s.continuation = nil
                s.session = nil
                s.task = nil

                let result: Result<ReleaseHTTPResponse, any Error>
                if let terminal = s.terminalError {
                    result = .failure(terminal)
                } else if s.isCancelled {
                    result = .failure(CancellationError())
                } else if let error {
                    result = .failure(ReleaseTransportError.networkError(error.localizedDescription))
                } else if let http = s.response {
                    var headers: [String: String] = [:]
                    for (rawKey, rawValue) in http.allHeaderFields {
                        if let key = rawKey as? String, let value = rawValue as? String {
                            headers[key.lowercased()] = value
                        }
                    }
                    result = .success(ReleaseHTTPResponse(statusCode: http.statusCode, headers: headers, body: s.data))
                } else {
                    result = .failure(ReleaseTransportError.networkError("missing HTTP response"))
                }
                s.completedResult = result
                return (cont, sess, result)
            }
            completion.1?.finishTasksAndInvalidate()
            if let cont = completion.0 {
                switch completion.2 {
                case .success(let response):
                    cont.resume(returning: response)
                case .failure(let err):
                    cont.resume(throwing: err)
                }
            }
        }
    }
}
